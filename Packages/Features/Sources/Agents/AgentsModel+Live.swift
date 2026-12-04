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
                title: { [self] in title($0) }, runnerName: { [self] in runnerName($0) },
                project: { [self] in projectName($0) }))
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
        guard let pick = pickRunner(runner) else { return Self.noRunner }
        let chain = defaultChain
        return await create(
            NewAgentSession(
                runner: pick, harness: prefs.harness, model: chain == nil && !prefs.model.isEmpty ? prefs.model : nil,
                prompt: prompt, mode: prefs.mode, chain: chain?.id, projectID: projectID))
    }

    static let noRunner = InlineNotice(
        title: "No runner is online.", detail: "Bring a runner online, or choose one in New AI session (advanced).")

    /// The runner a quick session goes to: the one asked for, the saved one when online, else the best ready one.
    func pickRunner(_ runner: String? = nil) -> String? {
        let prefs = AgentPrefs.shared
        // A full runner is passed over (2026-12-01: the default was a runner whose slots were all taken).
        return runner
            ?? (prefs.runner.isEmpty ? nil : runners.first { $0.id == prefs.runner && $0.online && !$0.full }?.id)
            ?? runners.first { $0.online && $0.runsAgents && !$0.degraded && !$0.full }?.id
            ?? runners.first { $0.online && !$0.full }?.id ?? runners.first { $0.online }?.id
    }

    // MARK: the draft (New Session before its first message)

    static let draftID = "draft"

    /// ⌘N shows the empty session at once, but nothing is started on the Core until the first message is sent.
    func openDraft() async {
        // At once from the runners already known; the Core is asked only when none is (the wait was a network round trip).
        if pickRunner() == nil { await loadRunners() } else { Task { await loadRunners() } }
        // The project menu lists what exists now: a project made since the list loaded shows (2026-12-01).
        Task { [weak self] in
            guard let self, let api = self.api, let names = try? await api.projectNames() else { return }
            self.projectNames = names
        }
        guard let pick = pickRunner() else {
            shell.presentSheet(
                title: Self.noRunner.title, message: Self.noRunner.detail,
                actions: [
                    ShellSheetAction("Close"),
                    ShellSheetAction("Advanced…", primary: true) { [weak self] in self?.openNewSession(advanced: true)
                    },
                ])
            return
        }
        let prefs = AgentPrefs.shared
        let now = Date()
        sessions.draft = AgentSessionInfo(
            id: Self.draftID, runner: pick, harness: prefs.harness,
            model: defaultChain == nil && !prefs.model.isEmpty ? prefs.model : nil, state: .waiting, createdAt: now,
            updatedAt: now, title: "New Session", policy: prefs.mode)
        selected = Self.draftID
        shell.closeDialog()
        show(
            PaneSpec(
                id: Self.paneID(Self.draftID), title: "New Session", sub: "New Session",
                symbol: Self.harnessSymbol(prefs.harness), minWidth: 460
            ) { SessionView(model: self, sessionID: Self.draftID) })
    }

    /// Changes what the draft starts with (the tray under its field: project, folder, branch, runner).
    func editDraft(_ change: (inout AgentSessionInfo) -> Void) {
        guard var d = sessions.draft else { return }
        change(&d)
        sessions.draft = d
    }

    /// The draft's first Send: start the session on the Core, then send the words and files as its first message once it is
    /// up, so the message is in the conversation like any other (a prompt given at the start is not: the Core keeps it out
    /// of the transcript, and it never showed, 2026-12-01). The words stay on screen as sent while the session comes up.
    func sendDraft() async {
        guard let d = sessions.draft, !starting else { return }
        let words = drafts[Self.draftID] ?? ""
        let files = attachments[Self.draftID] ?? []
        starting = true
        draftSending = words
        // The field clears at Send: the words show above as sent (Ahmed, 2026-12-02: they stayed in the box for seconds).
        drafts[Self.draftID] = ""
        attachments[Self.draftID] = nil
        defer { draftSending = nil }
        let chain = defaultChain
        let id: String? = await {
            defer { starting = false }
            guard let api else { return nil }
            do {
                let s = try await elevated("Start \(AgentWords.toolName(d.harness)) on \(runnerName(d.runner)).") {
                    var new = NewAgentSession(
                        runner: d.runner, harness: d.harness, model: d.model, prompt: "",
                        mode: d.policy ?? AgentPrefs.shared.mode, chain: chain?.id,
                        // A Core project builds the workspace itself; otherwise a folder or repo, and its branch.
                        project: d.projectID == nil ? d.repo : nil, branch: d.projectID == nil ? d.branch : nil,
                        projectID: d.projectID)
                    new.plan = d.plan
                    new.branchName = words
                    return try await api.create(new)
                }
                sessions.upsert(s)
                return s.id
            } catch {
                // Not started: the words go back into the field.
                drafts[Self.draftID] = words
                attachments[Self.draftID] = files
                note(Self.draftID, Self.notice(error, doing: "Starting the AI session"))
                return nil
            }
        }()
        guard let id else { return }
        if let t = AgentWords.title(prompt: words) { titles[id] = t }
        drafts[Self.draftID] = nil
        attachments[Self.draftID] = nil
        DraftStore.save(Self.draftID, "")
        sessions.draft = nil
        startedWithWords[id] = words
        openSession(id)
        await sendFirst(id, words: words, files: files)
    }

    /// The first message of a session just started: shown at once as sent (`startedWithWords`), and sent once the
    /// session is on its runner. "starting" is not enough: the Core refuses a message then ("the session is not on its
    /// runner yet", 2026-12-01). Up to three minutes, as a project's repos are cloned first, asking the Core every 5 s in
    /// case the live feed missed the change; a session that ends meanwhile stops the wait. Not sent: the words go back to
    /// the field and the reason says why.
    func sendFirst(_ id: String, words: String, files: [URL]) async {
        startedWithWords[id] = words
        for tick in 0..<360 {
            if tick % 10 == 9, let api, let fresh = try? await api.session(id) { sessions.upsert(fresh) }
            guard let st = sessions.session(id)?.state else { break }
            if st == .waiting || st == .running || !(sessions.session(id)?.live ?? false) { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        // Sent straight from the words, not through the field: the field stays empty while the session comes up.
        var sent = false
        if let st = sessions.session(id)?.state, st == .waiting || st == .running {
            sent = await say(id, words, files: files)
            if sent { nameFromFirstMessage(id, words) }
        }
        if !sent {
            startedWithWords[id] = nil
            if drafts[id]?.isEmpty ?? true { drafts[id] = words }
            if attachments[id]?.isEmpty ?? true { attachments[id] = files }
            if notices[id] == nil {
                note(
                    id,
                    InlineNotice(
                        title: "The session is still starting.",
                        detail: "Your message is in the field: send it once it is up.", tone: .warn))
            }
        }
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
                if self.askAboutUnsaved(
                    id, error, stop: .cancelling, discard: { try await $0.cancel(id, discard: true) })
                {
                    return
                }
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
