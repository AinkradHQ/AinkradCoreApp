import CoreKit
import CoreUI
import Foundation
import Shell

/// Everything done to a session. Each needs a live Touch ID (the Core marks them destructive): ask first when the session is
/// not elevated, and once more if the Core still says `step_up_required`.
extension AgentsModel {
    func elevated<T>(_ reason: String, _ op: () async throws -> T) async throws -> T {
        if let host, let n = await host.elevate(reason: reason, force: false) { throw ElevationDeclined(notice: n) }
        do { return try await op() } catch {
            guard CoreError.unwrapping(error)?.needsProof == true, let host else { throw error }
            if let n = await host.elevate(reason: reason, force: true) { throw ElevationDeclined(notice: n) }
            return try await op()
        }
    }

    /// The words for something that went wrong, in place.
    static func notice(_ error: any Error, doing: String) -> InlineNotice {
        if let d = error as? ElevationDeclined { return d.notice }
        return InlineNotice(title: "\(doing) did not go through.", detail: sentence(plain(error)))
    }

    /// The Core's refusals are short lower-case phrases: say the known ones plainly, and make the rest a sentence.
    static func sentence(_ words: String) -> String {
        switch words {
        case "only a lost or interrupted session is resumed":
            return "Only a session that was lost or interrupted can be resumed. This one is running or finished."
        case "the session's account is full: resume again when one of its sessions ends":
            return "The account this session runs on is full. Try again when one of its sessions ends."
        default:
            guard let first = words.first else { return words }
            let s = first.uppercased() + words.dropFirst()
            return s.hasSuffix(".") || s.hasSuffix("?") || s.hasSuffix("!") ? s : s + "."
        }
    }

    func note(_ id: String, _ n: InlineNotice?) { notices[id] = n }

    // MARK: composer

    /// A live session takes a message at any time (it queues while a turn runs). Wake and Resume are recovery only.
    public func canReply(_ s: AgentSessionInfo) -> Bool { canWrite(s) }

    /// The message as an older Core gets it: the words, then each attached file as an `@path` the tool reads on this Mac.
    /// A Core with attachments (API minor 80) takes the files themselves (`AgentsAPI.send(_:text:files:)`).
    public static func outgoing(words: String, files: [URL]) -> String {
        let refs = files.map { "@" + $0.path }.joined(separator: " ")
        if refs.isEmpty { return words }
        return words.isEmpty ? refs : words + "\n\n" + refs
    }
    public func outgoing(_ id: String) -> String {
        Self.outgoing(words: drafts[id] ?? "", files: attachments[id] ?? [])
    }

    public func canSend(_ id: String) -> Bool {
        let text = outgoing(id)
        guard let s = sessions.session(id) else { return false }
        return canReply(s) && !text.isEmpty && text.utf8.count <= Self.messageLimit && !sending.contains(id)
    }
    public static let messageLimit = 16 * 1024

    public func send(_ id: String) async {
        if id == Self.draftID, canSend(id) { return await sendDraft() }
        guard let api, canSend(id) else { return }
        let text = drafts[id] ?? ""
        let files = attachments[id] ?? []
        sending.insert(id)
        note(id, nil)
        defer { sending.remove(id) }
        do {
            let s = try await elevated(
                "Send a message to \(AgentWords.toolName(sessions.session(id)?.harness ?? "the AI"))."
            ) {
                try await api.send(id, text: text, files: files)
            }
            // What was typed while this was in flight stays; only what was sent goes.
            if drafts[id] == text { drafts[id] = "" }
            if attachments[id] == files { attachments[id] = nil }
            nameFromFirstMessage(id, text)
            sessions.upsert(s)
            if let t = transcripts[id] { await t.refresh(api, knownLast: s.lastSeq) }
        } catch {
            note(id, Self.notice(error, doing: "Sending"))
        }
    }

    /// Sends `text` to the session as you, leaving your draft as it is: the actions that speak to the agent for you (revert
    /// a file, a review comment, retry, approve a plan). Same Touch ID step-up and errors as a typed message.
    /// True when the tool took it.
    @discardableResult
    /// Answers a question from the AI session. The Core cannot carry an answer back in the request, so the request is closed
    /// and the answer goes as your message; the draft (the "Other" words) is cleared.
    func answerQuestion(_ r: ApprovalRequest, _ words: String) {
        drafts[r.session] = ""
        questionStates[r.session] = nil
        Task {
            await decide(r, approved: false)
            _ = await say(r.session, words)
        }
    }

    public func say(_ id: String, _ text: String, files: [URL] = []) async -> Bool {
        guard let api, let s = sessions.session(id), canReply(s), !text.isEmpty || !files.isEmpty, !sending.contains(id)
        else {
            return false
        }
        sending.insert(id)
        note(id, nil)
        defer { sending.remove(id) }
        do {
            let s = try await elevated("Send a message to \(AgentWords.toolName(s.harness)).") {
                try await api.send(id, text: text, files: files)
            }
            sessions.upsert(s)
            if let t = transcripts[id] { await t.refresh(api, knownLast: s.lastSeq) }
            return true
        } catch {
            note(id, Self.notice(error, doing: "Sending"))
            return false
        }
    }

    // MARK: cancel, kill, resume, wake

    /// Cancel acts at once (no question, no Undo: it cannot be taken back) and says what happens: what the agent already did
    /// stays in the transcript, and it stops after the tool call in flight. Kill still asks.
    public func cancel(_ id: String) {
        guard let s = sessions.session(id) else { return }
        run(id, "Cancelling", stop: .cancelling, discardable: { try await $0.cancel(id, discard: true) }) {
            try await $0.cancel(id)
        }
        shell.showToast(
            "Cancelling the \(AgentWords.toolName(s.harness)) session. What it did stays in the transcript.",
            kind: .info)
    }

    /// ⇧⌘E asks first (a key is easy to hit by mistake); the End button and the row's End… end at once.
    public func confirmEnd(_ id: String) {
        guard let s = sessions.session(id), s.live else { return }
        shell.presentSheet(
            title: "End this session?",
            message:
                "The \(AgentWords.toolName(s.harness)) process exits and the composer closes. The transcript stays.",
            actions: [
                ShellSheetAction("Keep Running"),
                ShellSheetAction("End Session", primary: true, destructive: true) { [weak self] in
                    self?.end(id)
                },
            ])
    }

    public func confirmKill(_ id: String) {
        guard let s = sessions.session(id) else { return }
        shell.presentSheet(
            title: "Kill this session?",
            message:
                "Cancel asks \(AgentWords.toolName(s.harness)) to stop. Kill stops it at once on \(runnerName(s.runner)) and can leave files half-written. Use it only if Cancel did not work.",
            actions: [
                ShellSheetAction("Keep Running"),
                ShellSheetAction("Kill Session", primary: true, destructive: true) { [weak self] in
                    self?.run(id, "Killing", stop: .killing, discardable: { try await $0.kill(id, discard: true) }) {
                        try await $0.kill(id)
                    }
                },
            ])
    }

    public func resume(_ id: String) { run(id, "Resuming") { try await $0.resume(id) } }

    /// Wake with no message: the session continues from its last turn.
    public func wake(_ id: String) { Task { await wake(id, text: nil) } }

    /// The next turn on a finished session (the harness runs one turn at a time). With `text` the draft is cleared once the
    /// Core takes it.
    func wake(_ id: String, text: String?) async {
        guard let api else { return }
        note(id, nil)
        do {
            try await elevated(
                "Wake \(sessions.session(id).map { AgentWords.toolName($0.harness) } ?? "the AI session")."
            ) {
                try await api.wake(id, key: UUID().uuidString, text: text)
            }
            if text != nil { drafts[id] = "" }
            shell.showToast(
                text == nil ? "Wake sent. The session starts again from its last turn." : "Waiting for the AI session…")
            await refreshSession(id)
        } catch { note(id, Self.notice(error, doing: "Waking")) }
    }

    /// An ended session cannot be resumed: start a new one with the same prompt, runner and agent. The prompt is the session's
    /// first message, read from the Core when the transcript held here starts later than that.
    public func startAgain(_ id: String) {
        guard let s = sessions.session(id) else { return }
        let held = transcripts[id].flatMap { $0.hasEarlier ? nil : Self.firstPrompt($0.entries) }
        Task { [weak self] in
            guard let self else { return }
            var prompt = held
            if prompt == nil, let api = self.api, let page = try? await api.transcript(id, after: 0, limit: 20) {
                prompt = Self.firstPrompt(page.entries)
            }
            guard let prompt, !prompt.isEmpty else {
                self.note(
                    id,
                    InlineNotice(
                        title: "Starting again did not go through.",
                        detail: "The first message could not be read. Try again in a moment."))
                return
            }
            let agent = s.route?.agent
            let new = NewAgentSession(
                runner: s.runner, harness: s.harness, model: s.model, prompt: prompt,
                chain: agent == nil ? s.route?.chainID : nil, agent: agent)
            if let n = await self.create(new) { self.note(id, n) }
        }
    }

    static func firstPrompt(_ entries: [TranscriptEntry]) -> String? {
        entries.lazy.compactMap { e -> String? in
            if case .user(let t) = e.kind { return t } else { return nil }
        }.first
    }

    /// `discardable`: the same stop with `discard`, offered when the Core refuses it for unsaved work.
    private func run(
        _ id: String, _ doing: String, stop: StopKind? = nil,
        discardable: (@Sendable (any AgentsAPI) async throws -> AgentSessionInfo)? = nil,
        _ op: @escaping @Sendable (any AgentsAPI) async throws -> AgentSessionInfo
    ) {
        guard let api else { return }
        note(id, nil)
        let h = sessions.session(id).map { AgentWords.toolName($0.harness) } ?? "the AI session"
        if let stop { stopping[id] = stop }
        Task { [weak self] in
            guard let self else { return }
            do {
                let s = try await self.elevated("\(doing) \(h).") { try await op(api) }
                self.sessions.upsert(s)
                if s.over { self.stopping[id] = nil }
                self.syncDerived()
            } catch {
                if stop != nil { self.stopping[id] = nil }
                if let discardable, self.askAboutUnsaved(id, error, stop: stop, discard: discardable) { return }
                self.note(id, Self.notice(error, doing: doing))
            }
        }
    }

    /// 409 `unsaved_work` (2026-12-03: "the session should not end while it holds an uncommitted or unfinished work"):
    /// asks to continue, which keeps the session open so it can commit and push, or to discard that work and end it.
    /// False for any other error.
    func askAboutUnsaved(
        _ id: String, _ error: Error, stop: StopKind?,
        discard: @escaping @Sendable (any AgentsAPI) async throws -> AgentSessionInfo
    ) -> Bool {
        guard case CoreError.http(status: 409, code: "unsaved_work", message: let message) = error else { return false }
        let tool = sessions.session(id).map { AgentWords.toolName($0.harness) } ?? "The AI session"
        let place = message.split(separator: ":").first.map {
            String($0).replacingOccurrences(of: "the session has ", with: "")
        }
        shell.presentSheet(
            title: "This session has unsaved work",
            message:
                "\(place.map { "It has \($0)." } ?? "Its repos hold changes.") Continue keeps it open so \(tool) can commit and push them. Discard ends it and deletes them.",
            actions: [
                ShellSheetAction("Continue", primary: true),
                ShellSheetAction("Discard and End", destructive: true) { [weak self] in
                    self?.run(id, "Ending", stop: stop, discard)
                },
            ])
        return true
    }

    // MARK: approvals

    /// ⌘Return and ⌘⌫ land here, as do the buttons. The choice shows at once; the Core confirms it with an event.
    public func decide(_ r: ApprovalRequest, approved: Bool) async {
        guard let api, !deciding.contains(r.key) else { return }
        deciding.insert(r.key)
        approvalNotices[r.key] = nil
        let t = store(r.session)
        defer { deciding.remove(r.key) }
        do {
            _ = try await elevated(
                "\(sessions.session(r.session).map { AgentWords.toolName($0.harness) } ?? "An AI session") asks to use \(r.tool)."
            ) {
                t.mark(r.id, approved: approved)
                return try await api.decide(r.session, request: r.id, approved: approved)
            }
            await refreshSession(r.session)
            syncDerived()
        } catch {
            t.unmark(r.id)
            if let gone = Self.closedApproval(error) {
                // Not a failure: the question is already closed. Re-read what the Core still holds so the card goes away.
                approvalNotices[r.key] = gone
                await loadHeld(r.session)
                await t.refresh(api, knownLast: lastSeq(r.session))
                t.close(r.id)  // still unanswered after a re-read: nobody can answer it any more
                syncDerived()
            } else {
                approvalNotices[r.key] = Self.notice(error, doing: approved ? "Approving" : "Denying")
            }
        }
    }

    /// 404: the Core does not know the request (it was answered long ago, or its session is gone). 409 `approval_closed`: it was
    /// answered or timed out a moment ago. Both are plain news, so nothing here reads as an error.
    static func closedApproval(_ error: Error) -> InlineNotice? {
        guard let e = CoreError.unwrapping(error), case .http(let status, let code, _) = e else { return nil }
        let title: String
        switch (status, code) {
        case (404, _): title = "The Core no longer has this request."
        case (409, "approval_closed"): title = "This request was already answered or timed out."
        default: return nil
        }
        return InlineNotice(
            title: title, detail: "Nothing was changed.", symbol: "clock.badge.exclamationmark", tone: .queue)
    }

    // MARK: new session

    public func loadRunners() async {
        if let api, let r = try? await api.runners() { runners = r }
        if let api { setChains((try? await api.chains()) ?? []) }
        if let api { agentNames = (try? await api.agents()) ?? [] }
    }

    /// Starts a session. The error comes back as words for the sheet; nothing is half done.
    /// Every way of starting a session comes here (New Session's sheet, the launcher's Ask AI, a project's Start, Start
    /// Again). The words go as the session's first message, not as the Core's start prompt: a prompt is kept out of the
    /// transcript, so the conversation never showed it (2026-12-01). See `sendFirst`.
    public func create(_ request: NewAgentSession) async -> InlineNotice? {
        guard let api else { return InlineNotice(title: "Connect to a Core first.") }
        let words = request.prompt
        var new = request
        new.prompt = ""
        if new.branchName == nil { new.branchName = words }
        do {
            let s = try await elevated(
                "Start \(AgentWords.toolName(new.harness)) on \(new.runner.map(runnerName) ?? "the Core")."
            ) {
                try await api.create(new)
            }
            sessions.upsert(s)
            if let t = AgentWords.title(prompt: words) { titles[s.id] = t }
            openSession(s.id)
            shell.showToast("AI session started")
            if !words.isEmpty { Task { [weak self] in await self?.sendFirst(s.id, words: words, files: []) } }
            return nil
        } catch {
            if let e = CoreError.unwrapping(error) {
                if case .http(_, let code, let message) = e {
                    let said = message.hasSuffix(".") ? message : message + "."
                    return InlineNotice(title: Self.refusal(code), detail: "\(said) \(Self.fix(code))")
                }
                if case .forbiddenScope = e {
                    return InlineNotice(
                        title: "Only an admin can start an AI session from an account order.",
                        detail:
                            "Use a device that holds the admin scope, or start a plain AI session by choosing a tool.")
                }
            }
            return Self.notice(error, doing: "Starting the session")
        }
    }

    /// The Core's refusal words, by its code; a code this build does not know shows as it is.
    static func refusal(_ code: String) -> String {
        switch code {
        case "runner_offline": "That runner is offline"
        case "unsupported_command": "That runner cannot run AI sessions"
        case "runner_busy": "That runner is too busy right now"
        default: "The Core refused: \(code)"
        }
    }

    /// What to do about it, in a sentence.
    static func fix(_ code: String) -> String {
        switch code {
        case "runner_offline": "Pick another runner, or bring this one back online."
        case "unsupported_command": "Pick a runner that can run AI sessions."
        case "runner_busy": "Wait a moment and choose Try again, or pick another runner."
        default: "Check what you chose and choose Try again."
        }
    }
}
