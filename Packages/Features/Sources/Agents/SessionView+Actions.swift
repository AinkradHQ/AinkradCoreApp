import AppKit
import CoreUI
import SwiftUI

/// The session screen's shortcuts, find, turn jumps and plan actions (split from SessionView).
extension SessionView {
    /// Opens the session panel on a tab (the review card's Review, ⇧⌘R). Without room for the panel it says so.
    func openPanel(_ tab: PanelTab) {
        UserDefaults.standard.set(tab.rawValue, forKey: "agents.panel.tab")
        guard panelRoom else {
            model.shell.showToast("The panel needs a wider window", actionTitle: "")
            return
        }
        if !panelOn { togglePanel() }
    }

    /// The transcript is loaded and empty, and the session takes messages: the home hero shows instead of the conversation.
    /// The first message of a session started from New Session, while the Core's transcript does not have it yet: the
    /// screen keeps showing it as sent (the same view as during the start), so nothing flashes.
    func waitingFirst(_ s: AgentSessionInfo) -> String? {
        guard let words = model.startedWithWords[s.id], s.live else { return nil }
        let said =
            model.transcripts[s.id]?.entries.contains { if case .user = $0.kind { true } else { false } } ?? false
        return said ? nil : words
    }

    func isFresh(_ s: AgentSessionInfo) -> Bool {
        if s.id == AgentsModel.draftID { return true }
        if model.startedWithWords[s.id] != nil { return false }
        guard let t = model.transcripts[s.id], case .ready = t.load else { return false }
        // The start line ("Today 9:32 · mac-studio") and hidden bookkeeping never count as something said.
        let said = TranscriptView.visible(t.entries).contains {
            switch $0.kind {
            case .started, .ended: return false  // bookkeeping lines, not something said
            default: return true
            }
        }
        return !said && !t.hasEarlier && model.canWrite(s)
    }

    /// What the transcript's cards can ask of this screen: open the panel on a tab, review, compact.
    func screen(_ s: AgentSessionInfo) -> SessionScreen {
        SessionScreen(
            openPanel: { openPanel($0) },
            review: {
                openPanel(.changes)
                ui.reviewing = true
            },
            compact: model.canWrite(s) ? { _ = run(.compact, s) } : nil)
    }

    /// Runs a session shortcut; false when it does not apply now, so the key goes on (to the text field, say).
    func run(_ key: SessionShortcut, _ s: AgentSessionInfo) -> Bool {
        let pending = (model.transcripts[s.id]?.approvalList ?? [])
            .contains { $0.status(now: Date(), sessionOver: s.over) == .pending }
        switch key {
        case .find: openFind()
        case .findNext, .findPrevious:
            guard finding else { return false }
            findStep(key == .findNext ? 1 : -1)
        // A waiting approval's own buttons hold ⌘⏎ and ⌘⌫; with none, ⌘⏎ and ⇧⌘⏎ answer the newest plan.
        case .goAhead, .changePlan:
            guard !pending, model.canReply(s), latestPlan != nil else { return false }
            let a = planActions(s)
            if key == .goAhead { a.goAhead() } else { a.change() }
        case .stopTurn:
            guard model.canStopTurn(s) else { return false }
            model.stopTurn(s.id)
        case .endSession:
            guard s.live, model.stopping[s.id] == nil else { return false }
            model.confirmEnd(s.id)
        case .terminal:
            guard s.live || s.state != .lost else { return false }
            model.host?.openTerminal(on: s.runner, session: s.id)
        case .openIn:
            guard s.live || s.state != .lost else { return false }
            ui.openIn.toggle()
        case .review:
            guard !model.filesTouched(s.id).isEmpty else { return false }
            openPanel(.changes)
            ui.reviewing.toggle()
        case .attach:
            guard model.canWrite(s) else { return false }
            ui.attach += 1
        case .model:
            guard s.harness == "claude", model.canWrite(s) else { return false }
            ui.modelMenu.toggle()
        case .compact:
            guard model.canWrite(s) else { return false }
            model.drafts[s.id] = "/compact "
            composing = true
        case .copyAnswer:
            guard let text = lastAnswer else { return false }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            model.shell.showToast("Copied the last answer", actionTitle: "")
        case .expandSteps, .collapseSteps:
            ui.steps = (ui.steps.gen + 1, key == .expandSteps)
        case .details:
            withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { showDetails.toggle() }
        case .panel:
            guard panelRoom else { return false }
            togglePanel()
        case .tabTerminal:
            // Terminal is no longer a panel tab: ⌥⌘4 opens the Terminals app in the session's folder.
            model.host?.openTerminal(on: s.runner, session: s.id)
        case .tabOverview, .tabChanges, .tabFiles:
            guard let i = [SessionShortcut.tabOverview, .tabChanges, .tabFiles, .tabTerminal].firstIndex(of: key),
                let tab = PanelRules.tab(forDigit: i + 1)
            else { return false }
            openPanel(tab)
        case .more: ui.more.toggle()
        // A narrow pane keeps the sidebar hidden whatever this says.
        case .sidebar: toggleSidebar()
        case .shortcuts: ui.shortcuts.toggle()
        case .palette: ui.palette.toggle()
        case .inbox: model.openInbox()
        case .copyTranscript: model.copyTranscript(s.id)
        case .followUp1, .followUp2, .followUp3:
            guard let chip = followUps(s).first(where: { $0.id == key }) else { return false }
            fill(chip, s)
        }
        return true
    }

    /// The chips above the composer: only while the field is empty, so a chip never overwrites what you are typing.
    func followUps(_ s: AgentSessionInfo) -> [FollowUp] {
        guard model.canReply(s), (model.drafts[s.id] ?? "").isEmpty else { return [] }
        return FollowUps.chips(
            entries: entries, idle: s.live && s.idle, filesChanged: model.filesTouched(s.id).count, branch: s.branch)
    }

    /// A chip puts its words in the message field and leaves the sending to you.
    func fill(_ chip: FollowUp, _ s: AgentSessionInfo) {
        model.drafts[s.id] = chip.prompt
        ui.focusComposer += 1
    }

    func closePalette(_ s: AgentSessionInfo) {
        ui.palette = false
        focusStart(s)
    }

    func paletteChoose(_ a: PaletteAction, _ s: AgentSessionInfo) {
        closePalette(s)
        switch a {
        case .openSession(let id): model.switchSession(from: sessionID, to: id)
        case .showEntry(let id, let seq):
            if id == sessionID {
                focusSeq = seq
            } else {
                model.pendingJump[id] = seq
                model.switchSession(from: sessionID, to: id)
            }
        case .newSession: model.openNewSession()
        case .openInbox: model.openInbox()
        case .copyTranscript: model.copyTranscript(sessionID)
        }
    }

    /// The newest plan the agent proposed, if the conversation has one.
    var latestPlan: Int64? {
        entries.last {
            switch $0.kind {
            case .plan: true
            case .assistant(let t): PlanDraft.fenced(t) != nil
            default: false
            }
        }?.seq
    }

    /// The AI's newest task list: the newest plan's steps tick off from it.
    var latestTodos: [TodoItem] { Self.planProgress(entries) }

    /// What the newest plan ticks off from: the newest of the AI's step lines (after that plan) and its task list.
    static func planProgress(_ entries: [TranscriptEntry]) -> [TodoItem] {
        var steps: [String]?
        for e in entries.reversed() {
            switch e.kind {
            case .toolTodos(_, let items): return items
            case .assistant(let t):
                if let plan = PlanDraft.fenced(t)?.plan {
                    steps = plan.steps.map(\.title)
                    // A mark after the plan in the same answer counts; nothing before it does.
                    let after = t.components(separatedBy: "```plan").last ?? ""
                    if let m = StepMark.marks(after).last { return StepMark.todos(plan.steps.map(\.title), m) }
                    return []
                }
                if let m = StepMark.marks(t).last {
                    guard let titles = steps ?? Self.planBefore(e.seq, entries) else { return [] }
                    return StepMark.todos(titles, m)
                }
            default: continue
            }
        }
        return []
    }

    /// The newest plan once it started (Start was pressed, or the AI marks or lists its steps): its steps as they stand,
    /// for the side panel. Nil before Start.
    static func startedPlan(_ entries: [TranscriptEntry]) -> [TodoItem]? {
        guard
            let i = entries.lastIndex(where: {
                if case .assistant(let t) = $0.kind { PlanDraft.fenced(t) != nil } else { false }
            }),
            case .assistant(let t) = entries[i].kind, let plan = PlanDraft.fenced(t)?.plan
        else { return nil }
        let progress = planProgress(entries)
        if !progress.isEmpty { return progress }
        let started = entries[(i + 1)...].contains {
            if case .user(let u) = $0.kind { u == PlanActions.startWords } else { false }
        }
        return started ? plan.steps.map { TodoItem(text: $0.title, status: .pending) } : nil
    }

    /// The step titles of the newest plan before `seq`.
    private static func planBefore(_ seq: Int64, _ entries: [TranscriptEntry]) -> [String]? {
        for e in entries.reversed() where e.seq < seq {
            if case .assistant(let t) = e.kind, let plan = PlanDraft.fenced(t)?.plan { return plan.steps.map(\.title) }
            if case .plan(_, let t) = e.kind, let plan = PlanDraft.markdown(t) { return plan.steps.map(\.title) }
        }
        return nil
    }

    /// The agent's last words, for ⇧⌘C.
    var lastAnswer: String? {
        for e in entries.reversed() { if case .assistant(let t) = e.kind { return NextLine.strip(t) } }
        return nil
    }

    var entries: [TranscriptEntry] { model.transcripts[sessionID]?.entries ?? [] }
    var hits: [Int64] { ConversationSearch.hits(entries, findQuery) }

    /// The composer asks for focus while `composing` is on, so it would take the cursor back from the find field: let it go.
    func openFind() {
        composing = false
        // The message field is AppKit's first responder and SwiftUI's focus does not take it from it: let it go first.
        if let field = KeyTextView.focusedField { field.window?.makeFirstResponder(nil) }
        finding = true
        ui.finding = true
    }

    func findStep(_ d: Int) {
        guard !hits.isEmpty else { return }
        findIndex = (findIndex + d + hits.count) % hits.count
        focusSeq = hits[findIndex]
    }

    func turnStep(_ d: Int) {
        let turns = ConversationSearch.turns(entries)
        guard !turns.isEmpty else { return }
        let at = focusSeq.flatMap { f in turns.firstIndex { $0 >= f } } ?? turns.count
        focusSeq = turns[min(max(at + d, 0), turns.count - 1)]
    }

    func planActions(_ s: AgentSessionInfo) -> PlanActions {
        let plan = latestPlan
        let started = entries.first {
            guard let plan, $0.seq > plan, case .user(let t) = $0.kind else { return false }
            return t == PlanActions.startWords
        }
        return PlanActions(
            latest: plan,
            goAhead: {
                let plan = model.transcripts[s.id]?.approvalList.first {
                    $0.tool.lowercased() == "exitplanmode" && $0.status(now: Date(), sessionOver: s.over) == .pending
                }
                Task {
                    if let plan {
                        await model.decide(plan, approved: true)
                    } else {
                        await model.say(s.id, PlanActions.startWords)
                    }
                    openPanel(.overview)
                    // Approving the plan leaves Plan mode: the next turn builds (the Core keeps `plan` until told).
                    if model.sessions.session(s.id)?.plan == true {
                        await model.setMode(s.id, policy: nil, plan: false)
                    }
                }
            },
            change: {
                model.drafts[s.id] = "Change the plan: "
                composing = true
            },
            say: { words in Task { _ = await model.say(s.id, words) } },
            ask: {
                model.drafts[s.id] = "About the plan: "
                composing = true
            },
            startedAt: started?.at,
            working: s.state == .running || s.state == .starting || s.state == .interrupted,
            showSteps: { openPanel(.overview) })
    }

    func focusStart(_ s: AgentSessionInfo) {
        if s.live { composing = true } else { paneFocus = true }
    }

    func write(_ s: AgentSessionInfo) -> KeyPress.Result {
        guard model.canReply(s) else { return .ignored }
        composing = true
        return .handled
    }

    /// A text field has the keyboard: the window's real first responder, not SwiftUI's focus state (which drifts).
    var typing: Bool {
        KeyTextView.focusedField != nil || (NSApp.keyWindow ?? NSApp.mainWindow)?.firstResponder is NSText
    }

    func latest() -> KeyPress.Result {
        jump += 1
        return .handled
    }
}
