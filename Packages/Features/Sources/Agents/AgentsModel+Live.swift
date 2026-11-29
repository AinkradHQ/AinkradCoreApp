import CoreKit
import CoreUI
import Foundation
import Shell

/// Live AI sessions: one long conversation per session, like typing in `claude` in a terminal. The composer stays open while the
/// session is live, a turn can be stopped without ending the session, and only "End Session…" closes it.
extension AgentsModel {
    // MARK: list state

    /// The sidebar's counts and groups for what is loaded now.
    func makeIndex(now: Date = Date()) -> SessionIndex {
        let needs = Set(pending.map(\.session))
        return SessionIndex(
            SessionIndex.Inputs(
                items: sessions.items, needsYou: needs, pinned: pinned, archived: archived, now: now,
                archiveDays: AgentPrefs.shared.keepDays,
                title: { [self] in title($0) }, runnerName: { [self] in runnerName($0) }, project: { [self] in projectName($0) }))
    }

    func togglePin(_ id: String) {
        if pinned.contains(id) { pinned.remove(id) } else { pinned.insert(id) }
        defaults.set(Array(pinned), forKey: "aisessions.pinned")
    }

    /// Archive by hand (A); again on an archived one brings it back.
    func toggleArchive(_ id: String) {
        if archived.contains(id) { archived.remove(id) } else { archived.insert(id) }
        defaults.set(Array(archived), forKey: "aisessions.archived")
    }

    // MARK: new session

    /// ⌘N: a live session at once with the defaults and an empty composer. The best ready runner, the default tool and order.
    /// `projectID` starts it for a Core project: the Core builds the workspace from the project's repos.
    public func startLiveSession(runner: String? = nil, prompt: String = "", projectID: Int64? = nil) async
        -> InlineNotice?
    {
        guard !starting else { return nil }  // a second press while the first is in flight starts nothing more
        starting = true
        defer { starting = false }
        await loadRunners()
        let prefs = AgentPrefs.shared
        let pick =
            runner ?? (prefs.runner.isEmpty ? nil : runners.first { $0.id == prefs.runner && $0.online }?.id)
            ?? runners.first { $0.online && $0.runsAgents && !$0.degraded }?.id ?? runners.first { $0.online }?.id
        guard let pick else {
            return InlineNotice(
                title: "No runner is online.",
                detail: "Bring a runner online, or choose one in New AI session (advanced).")
        }
        let chain = defaultChain
        return await create(
            NewAgentSession(
                runner: pick, harness: prefs.harness, model: chain == nil && !prefs.model.isEmpty ? prefs.model : nil,
                prompt: prompt, mode: prefs.mode, chain: chain?.id, projectID: projectID))
    }

    // MARK: the live conversation

    /// The composer is open for any live session (it queues while a turn runs). A finished one is recovered, not written to.
    /// Live, lost or ended for being idle: the Core reopens the last two with the next message.
    public func canWrite(_ s: AgentSessionInfo) -> Bool { s.live || s.idleEnded || s.state == .lost }

    /// What Esc and "Stop turn" apply to: a turn is running (not idle) in a live session.
    public func canStopTurn(_ s: AgentSessionInfo) -> Bool {
        switch s.state {
        case .running, .starting: true
        default: false
        }
    }

    /// Stops the turn in flight; the session goes back to "Waiting for you".
    public func stopTurn(_ id: String) {
        guard let api, let s = sessions.session(id), canStopTurn(s) else { return }
        note(id, nil)
        Task { [weak self] in
            guard let self else { return }
            do {
                let s = try await self.elevated("Stop the AI's turn.") { try await api.stopTurn(id) }
                self.sessions.upsert(s)
                self.syncDerived()
            } catch { self.note(id, Self.notice(error, doing: "Stopping the turn")) }
        }
    }

    /// Stops one working helper; the rest of the turn goes on. Its entry says how it ended when the tool reports it.
    public func stopSubagent(_ id: String, _ subagent: String) {
        guard let api, let s = sessions.session(id), s.canStopSubagents, canStopTurn(s) else { return }
        note(id, nil)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.elevated("Stop a helper of the \(AgentWords.toolName(s.harness)) session.") {
                    try await api.stopSubagent(id, subagent)
                }
            } catch { self.note(id, Self.notice(error, doing: "Stopping the helper")) }
        }
    }

    /// Ends the session for good, at once: the live process exits and the composer closes. It cannot be taken back, so the
    /// toast says what happened and offers no Undo.
    public func end(_ id: String) {
        guard let api, let info = sessions.session(id), info.live else { return }
        note(id, nil)
        stopping[id] = .cancelling
        Task { [weak self] in
            guard let self else { return }
            do {
                let s = try await self.elevated("End \(AgentWords.toolName(self.sessions.session(id)?.harness ?? "")).")
                {
                    try await api.end(id)
                }
                self.sessions.upsert(s)
                if s.over { self.stopping[id] = nil }
                self.syncDerived()
                self.shell.showToast(
                    "Ended the \(AgentWords.toolName(info.harness)) session. The transcript stays; start a new one from it.",
                    kind: .info)
            } catch {
                self.stopping[id] = nil
                self.note(id, Self.notice(error, doing: "Ending the session"))
            }
        }
    }

    /// The last message you sent, for ↑ in the composer.
    func lastUserMessage(_ id: String) -> String? {
        transcripts[id]?.entries.last { if case .user = $0.kind { true } else { false } }
            .flatMap { if case .user(let t) = $0.kind { t } else { nil } }
    }

    /// Names a session from its first message when nobody did: the Core's title if it keeps one, else this Mac's.
    func nameFromFirstMessage(_ id: String, _ text: String) {
        guard sessions.session(id)?.title == nil, titles[id] == nil, let t = AgentWords.title(prompt: text) else {
            return
        }
        titles[id] = t
        refreshHeads()
        guard let api else { return }
        Task { _ = try? await api.rename(id, title: t) }
    }

    public func rename(_ id: String, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        titles[id] = t
        refreshHeads()
        guard let api else { return }
        Task { [weak self] in
            if let s = try? await api.rename(id, title: t) { self?.sessions.upsert(s) }
        }
    }

    // MARK: side panel facts

    /// What the context window holds now: the input and output of the latest turn, not the sum of every turn (F-14). Nil when no
    /// turn is loaded, so the meter hides rather than lie.
    func contextTokens(_ id: String) -> Int64? {
        transcripts[id]?.entries.last { if case .turnEnded(_, let t?) = $0.kind { t > 0 } else { false } }
            .flatMap { if case .turnEnded(_, let t) = $0.kind { t } else { nil } }
    }

    /// Files this session touched, newest edit last, with the lines each added and removed.
    func filesTouched(_ id: String) -> [FileTouch] {
        guard let t = transcripts[id] else { return [] }
        let revision = t.revision  // reading it is what makes a view follow the transcript
        if let c = touchCache[id], c.revision == revision { return c.files }
        var cache = touchCache[id] ?? TouchCache()
        cache.files = computeTouched(t.entries, &cache.counts)
        cache.revision = revision
        touchCache[id] = cache
        return cache.files
    }

    /// The diff of an edit is worked out once per entry (by seq and result), not on every pass.
    private func computeTouched(_ entries: [TranscriptEntry], _ counts: inout [Int64: (added: Int, removed: Int)])
        -> [FileTouch]
    {
        var order: [String] = []
        var by: [String: FileTouch] = [:]
        func add(_ path: String, _ name: String, _ added: Int, _ removed: Int) {
            guard !path.isEmpty else { return }
            var t = by[path] ?? FileTouch(path: path, added: 0, removed: 0, created: name.lowercased() == "write")
            t.added += added
            t.removed += removed
            if by[path] == nil { order.append(path) }
            by[path] = t
        }
        // Every edit the conversation shows counts: a diff (toolEdit), or a plain Edit/Write step whose summary is the
        // path and whose output may say "+40 -6" (the review found the panel saying "Nothing changed yet" beside them).
        for e in entries {
            switch e.kind {
            case .toolEdit(_, let name, let path, let old, let new, let ok, _) where ok != false:
                let key = e.seq
                if counts[key] == nil {
                    let d = DiffLines.make(old: old, new: new)
                    counts[key] = (d.filter { $0.kind == .added }.count, d.filter { $0.kind == .removed }.count)
                }
                add(path, name, counts[key]?.added ?? 0, counts[key]?.removed ?? 0)
            case .toolDone(_, let name, let summary, true, _, let output, _) where Self.isEdit(name):
                let n = Self.lineCounts(output)
                add(summary, name, n.added, n.removed)
            default: break
            }
        }
        return order.compactMap { by[$0] }
    }

    static func isEdit(_ tool: String) -> Bool {
        ["edit", "write", "multiedit", "notebookedit"].contains(tool.lowercased())
    }

    /// "+40 -6" (or "+40 −6") in a tool's output: the lines it added and removed; zeros when it does not say.
    static func lineCounts(_ output: String) -> (added: Int, removed: Int) {
        let words = output.replacingOccurrences(of: "−", with: "-").split(whereSeparator: \.isWhitespace)
        let added = words.first { $0.hasPrefix("+") }.flatMap { Int($0.dropFirst()) } ?? 0
        let removed = words.first { $0.hasPrefix("-") }.flatMap { Int($0.dropFirst()) } ?? 0
        return (added, removed)
    }

    /// Cost of each turn with its number, from the turn separators. A turn without a cost keeps its number, so the
    /// card's "Turn 2" is the transcript's "Turn 2 done".
    func turnCosts(_ id: String) -> [(turn: Int, cost: Int64)] {
        let costs = (transcripts[id]?.entries ?? []).compactMap { e -> Int64?? in
            if case .turnEnded(let c, _) = e.kind { c } else { nil }
        }
        return costs.enumerated().compactMap { i, c in c.map { (i + 1, $0) } }
    }
}

/// A session's files touched as of one transcript revision, and the diff counts already worked out.
struct TouchCache {
    var revision = -1
    var files: [FileTouch] = []
    var counts: [Int64: (added: Int, removed: Int)] = [:]
}

struct FileTouch: Equatable, Identifiable {
    var path: String
    var added: Int
    var removed: Int
    var created: Bool
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}
