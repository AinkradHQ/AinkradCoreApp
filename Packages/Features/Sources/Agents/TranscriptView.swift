import CoreUI
import Shell
import SwiftUI

/// The streamed transcript: a lazy column, one row per entry with the seq as its identity, so an appended entry adds a row and
/// leaves the rest alone. It follows the end while you are at the end; scrolling up loads earlier entries.
struct TranscriptView: View {
    @Environment(\.coreAccent) private var paneAccent
    @Bindable var model: AgentsModel
    let store: TranscriptStore?
    let session: AgentSessionInfo
    var jump = 0
    /// An entry to bring into view and mark: the find bar's current match or a turn jump.
    var focus: Int64?
    @State private var atEnd = true
    /// A scroll to the end is queued for the next frame: a burst of entries asks once, not once each.
    @State private var scrollQueued = false
    /// Runs of tool steps the person opened or folded (by first seq); ⌥⌘→ / ⌥⌘← set them all.
    @State private var runOpen: [Int64: Bool] = [:]
    @State private var runsAll: Bool?
    /// What each finished turn changed, worked out once (a finished turn never changes).
    @State private var turnChanges = TurnChangeCache()
    /// Reduce Motion: a brief dip in opacity around a jump to the end, so it never snaps with no transition.
    @State private var jumpDim = false
    @Environment(\.sessionUI) private var ui
    @Environment(\.screen) private var screen
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Group {
            if let store { content(store) } else { Color.clear }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func content(_ store: TranscriptStore) -> some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        header(store)
                        // Everything the rows need, worked out once per pass (the scroll stuttered when each row
                        // rescanned the transcript: n × n work on every redraw, Ahmed 2026-11-16).
                        let turns = ConversationWords.turns(store.entries, counted: !store.hasEarlier)
                        let latest = Self.latest(store.entries)
                        let thoughts = ConversationWords.thinkingSeconds(store.entries)
                        let changes = TurnChanges.byTurnEnd(store.entries, cache: turnChanges)
                        let rows = columnRows(store)
                        let liveRun = liveRunSeq(store, rows)
                        let turnStart = ConversationWords.turnStart(store.entries)
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, c in
                            Group {
                                switch c.kind {
                                case .entry(let e, let inRun):
                                    marked(e) {
                                        row(
                                            e, store, turn: turns[e.seq], latest: latest.contains(e.seq),
                                            changes: changes[e.seq], thought: thoughts[e.seq])
                                    }
                                    .padding(.leading, inRun ? 20 : 0)
                                case .run(let es, let open):
                                    ToolRunHeader(
                                        entries: es, open: open, live: liveRun == es[0].seq, since: turnStart
                                    ) {
                                        withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) {
                                            runOpen[es[0].seq] = !open
                                        }
                                    }
                                case .subs(let es):
                                    SubSessionsCard(model: model, session: session, entries: es)
                                }
                            }
                            .padding(.top, Self.gap(rows, i, changes: changes))
                            .id(c.id)
                            // A new entry rises 6 pt as it fades in; with Reduce Motion it only fades.
                            .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                        }
                        // The Core's own holds are not transcript entries: they stand after the last one, newest last.
                        ForEach(store.heldList.filter { $0.status(now: Date(), sessionOver: session.over) != .pending })
                        { r in
                            ApprovalHistoryLine(
                                request: r, who: AgentWords.harnessName(session.harness),
                                status: r.status(now: Date(), sessionOver: session.over)
                            )
                            .padding(.top, 2)
                            .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                        }
                        // The answer being written, word by word, until its own entry replaces it (Core API 114).
                        if let p = model.partials[session.id] {
                            MarkdownText(p.text, streaming: true).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 18).id("partial")
                        }
                        // The foot of an ended conversation: its end card, or the held messages that did not send.
                        Group {
                            if let cue = EndCue.of(
                                session, runner: model.runnerName(session.runner),
                                files: model.filesTouched(session.id).count,
                                seconds: ConversationWords.lastTurnSeconds(turns), canCompact: screen.compact != nil,
                                excerpt: Self.failedExcerpt(store.entries))
                            {
                                EndCueView(model: model, session: session, cue: cue, compact: screen.compact) {
                                    screen.review()
                                }
                                .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                            }
                            SendFailedCue(model: model, id: session.id)
                            // Never "Thinking" while it starts or waits for an account: the cue above says what it waits for.
                            if let live = liveKind(store, liveRun: liveRun) { LiveLine(kind: live) }
                        }
                        .padding(.top, 18)
                        Color.clear.frame(height: 1).id("end")
                            .onAppear { atEnd = true }
                            .onDisappear { if !Self.tracksEdge { atEnd = false } }
                    }
                    .threadColumn()
                    .padding(.horizontal, Space.s4).padding(.top, 8).padding(.bottom, Space.s3)
                }
                .shortStartsAtTop(follow: atEnd)
                .followsEnd($atEnd)
                .opacity(jumpDim ? 0.6 : 1)
                .scrollIndicators(.never)
                // Soft edges by the system (drawn on the GPU while scrolling), not a mask: a mask made the whole
                // scrolling layer render offscreen on every frame.
                .softScrollEdges()
                // New rows bring their own transition; animating the whole column on every entry made streaming jitter.
                .onChange(of: store.lastSeq) { old, _ in
                    // A message the person sent brings the end back into view, wherever they had scrolled.
                    if store.entries.reversed().prefix(while: { $0.seq > old }).contains(where: {
                        if case .user = $0.kind { true } else { false }
                    }) {
                        atEnd = true
                    }
                    follow(proxy)
                }
                .onChange(of: model.partials[session.id]?.text.count) { _, _ in follow(proxy) }
                .onChange(of: jump) { _, _ in toEnd(proxy) }
                .onChange(of: ui?.steps.gen) { _, _ in
                    guard let ui else { return }
                    withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) {
                        runOpen = [:]
                        runsAll = ui.steps.open
                    }
                }
                .onChange(of: focus) { _, f in
                    guard let f else { return }
                    // A match inside a folded run opens it (columnRows), so the entry itself is in the column.
                    let target =
                        columnRows(store).first { row in
                            if case .subs(let es) = row.kind { return es.contains { $0.seq == f } }
                            return false
                        }?.id ?? f
                    withAnimation(Motion.calm(Motion.out(Motion.move), reduce)) {
                        proxy.scrollTo(target, anchor: .center)
                    }
                }
                .onChange(of: store.heldList.count) { _, _ in if atEnd { toEnd(proxy) } }
                if !atEnd {
                    // A quiet glass control centred over the composer, not an action tile.
                    Button(action: { toEnd(proxy) }) { Label("Jump to Latest", systemImage: "chevron.down") }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "⌘↓")
                        .keyboardShortcut(.downArrow, modifiers: .command)
                        .coreGlass(radius: Radius.chip)
                        .help("Jump to the newest message (⌘↓)")
                        .padding(.bottom, Space.s2)
                        .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                }
            }
        }
    }

    /// Keeps the newest words in view while the reader is at the end: at most one scroll per frame.
    /// Where the scroll geometry tells "at the end" (macOS 15): the 1 pt end marker left the view whenever new output grew
    /// the content before the follow scroll ran, which stopped following mid-answer (Ahmed, 2026-12-02).
    static var tracksEdge: Bool { if #available(macOS 15, *) { true } else { false } }

    private func follow(_ proxy: ScrollViewProxy) {
        guard atEnd, !scrollQueued else { return }
        scrollQueued = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(16))
            scrollQueued = false
            toEnd(proxy)
        }
    }

    /// What the live line says, or nil when nothing is working: not while it waits for an account, nor once it is over, nor
    /// while the turn's own run line ("Working · 0:42 · …") already says it.
    private func liveKind(_ store: TranscriptStore, liveRun: Int64?) -> LiveLine.Kind? {
        guard session.live, store.load == .ready else { return nil }
        // While an approval waits, say so where the work would show (the turn is not running).
        if let asked = model.pending.first(where: { $0.session == session.id })?.requestedAt {
            return .answer(since: asked)
        }
        guard !session.idle, !model.waiting(session.id), session.route?.waiting == nil else { return nil }
        switch session.state {
        case .starting: return .starting(runner: model.runnerName(session.runner), resuming: false)
        case .interrupted: return .starting(runner: model.runnerName(session.runner), resuming: true)
        default:
            if liveRun != nil { return nil }
            return .working(
                since: ConversationWords.turnStart(store.entries) ?? session.updatedAt, cost: session.turnCostMicros)
        }
    }

    /// The run of the turn in flight (no turn end after it) while the AI session works: its line counts up and names the step.
    private func liveRunSeq(_ store: TranscriptStore, _ rows: [ColumnRow]) -> Int64? {
        guard session.live, !session.idle, store.load == .ready, session.state == .running else { return nil }
        guard let run = rows.last(where: { if case .run = $0.kind { true } else { false } }),
            case .run(let es, _) = run.kind
        else { return nil }
        let lastEnd = store.entries.last { if case .turnEnded = $0.kind { true } else { false } }?.seq ?? 0
        return es[0].seq > lastEnd ? es[0].seq : nil
    }

    /// The air above row `i`: 18 pt between blocks; a turn's steps sit close under their line; the meta sits close under the card.
    static func gap(_ rows: [ColumnRow], _ i: Int, changes: [Int64: [FileTouch]]) -> CGFloat {
        guard i > 0 else { return 0 }
        guard case .entry(let e, let inRun) = rows[i].kind else { return 18 }
        if inRun {
            if case .run = rows[i - 1].kind { return 6 }
            return 2
        }
        if case .turnEnded = e.kind { return changes[e.seq] == nil ? 10 : 18 }
        return 18
    }

    /// The tail of the last failed step's output, for the failed end card's code well.
    /// The failed tool's last lines when that failure is what the session stopped on: anything said,
    /// asked or restarted after it means the AI got past it, and an old error read as the cause
    /// (2026-12-03). The harness's `<tool_use_error>` tags are not shown.
    static func failedExcerpt(_ entries: [TranscriptEntry]) -> String? {
        for e in entries.reversed() {
            let out: String
            switch e.kind {
            case .toolDone(_, _, _, false, _, let o, _), .toolResult(_, _, false, _, let o, _): out = o
            case .ended, .note, .hidden, .gap, .turnEnded, .thinking, .approvalDecided: continue
            default: return nil
            }
            let text = out.replacingOccurrences(of: "<tool_use_error>", with: "")
                .replacingOccurrences(of: "</tool_use_error>", with: "")
            let lines = text.split(separator: "\n", omittingEmptySubsequences: true).suffix(3)
            if !lines.isEmpty { return lines.joined(separator: "\n") }
        }
        return nil
    }

    private func columnRows(_ store: TranscriptStore) -> [ColumnRow] {
        let pending = { (id: String) in
            // A question is asked in the column, where the AI asked it; only an approval is pinned.
            guard let r = store.approvals[id], AgentQuestion.parse(r) == nil || !model.canWrite(session) else {
                return false
            }
            return r.status(now: Date(), sessionOver: session.over) == .pending
        }
        let shown = Self.visible(store.entries, pending: pending, hideEnded: session.over)
        return ColumnRow.rows(TranscriptItem.items(Self.dropPlanTodos(shown))) { seq, es in
            // A run holding the find bar's match opens, so the mark can show.
            if let focus, es.contains(where: { $0.seq == focus }) { return true }
            return runOpen[seq] ?? runsAll ?? ColumnRow.openByDefault(es)
        }
    }

    /// Your latest message and the latest answer: the two rows that carry the action row. One backward pass.
    static func latest(_ entries: [TranscriptEntry]) -> Set<Int64> {
        var user: Int64?
        var answer: Int64?
        for e in entries.reversed() {
            switch e.kind {
            case .user where user == nil: user = e.seq
            case .assistant where answer == nil: answer = e.seq
            default: break
            }
            if user != nil && answer != nil { break }
        }
        // The newest turn's footer carries Retry.
        return Set([user, answer, lastTurnEnd(entries)].compactMap { $0 })
    }

    /// The newest finished turn: the review card stands above its footer.
    static func lastTurnEnd(_ entries: [TranscriptEntry]) -> Int64? {
        entries.last { if case .turnEnded = $0.kind { true } else { false } }?.seq
    }

    /// The find bar's or a turn jump's mark behind an entry.
    private func marked(_ e: TranscriptEntry, @ViewBuilder _ c: () -> some View) -> some View {
        c().background {
            if e.seq == focus {
                coreShape(Radius.control).fill(GlassInk.accent(paneAccent).opacity(0.16)).padding(-Space.s1)
            }
        }
    }

    /// What the column shows: an answer folds into its request's card, and the Core's "approval escalated" notes say
    /// nothing the card does not (N33: one approval, one card).
    /// The entries that draw something. A pending request is pinned above the composer, so its row would only add the stack's
    /// spacing: an empty gap in the column.
    /// A task list that follows a plan card and holds its steps says nothing the card does not: the card ticks them off.
    static func dropPlanTodos(_ entries: [TranscriptEntry]) -> [TranscriptEntry] {
        var plan: PlanDraft?
        return entries.filter {
            switch $0.kind {
            case .assistant(let t):
                if let p = PlanDraft.fenced(t)?.plan { plan = p }
                return true
            case .toolTodos(_, let items):
                guard let plan, !items.isEmpty else { return true }
                return plan.progress(items).contains(nil)
            case .user(let t):
                // Start: the card says it started, so no bubble repeats it (Ahmed, 2026-12-03).
                return plan == nil || t != PlanActions.startWords
            default: return true
            }
        }
    }

    static func visible(
        _ entries: [TranscriptEntry], pending: (String) -> Bool = { _ in false }, hideEnded: Bool = false
    ) -> [TranscriptEntry] {
        entries.filter {
            switch $0.kind {
            case .approvalDecided, .hidden: false
            // The end card says it all once the session is over.
            case .ended: !hideEnded
            case .approvalRequest(let id, _, _, _): !pending(id)
            case .note(let type, _): !type.hasPrefix("approval")
            default: true
            }
        }
    }

    @ViewBuilder private func row(
        _ e: TranscriptEntry, _ store: TranscriptStore, turn: ConversationWords.Turn?, latest: Bool,
        changes: [FileTouch]?, thought: Int?
    ) -> some View {
        if case .approvalRequest(let id, _, _, _) = e.kind, let r = store.approvals[id] {
            // A pending approval is pinned above the composer (PinnedApprovals); a pending question is asked here, where
            // the AI asked it. Answered or expired, an approval stays here as history; an answered question shows as your
            // message.
            let status = r.status(now: Date(), sessionOver: session.over)
            let qs = AgentQuestion.parse(r)
            if status == .pending, let qs, model.canWrite(session) {
                BoxQuestion(
                    who: AgentWords.harnessName(session.harness), questions: qs,
                    state: Binding(
                        get: { model.questionStates[session.id] ?? QuestionState() },
                        set: { model.questionStates[session.id] = $0 }),
                    typed: model.drafts[session.id] ?? "", inline: true
                ) {
                    let typed = model.drafts[session.id] ?? ""
                    model.answerQuestion(
                        r, (model.questionStates[session.id] ?? QuestionState()).message(qs, typed: typed))
                }
                .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
            } else if status != .pending, qs == nil || status == .expired {
                ApprovalHistoryLine(request: r, who: AgentWords.harnessName(session.harness), status: status)
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
            }
        } else {
            VStack(alignment: .leading, spacing: Space.s2 + 2) {
                // The turn's changes card, then its meta: "3 files changed +61 −3", "31 s · $0.46 · 12K tokens".
                if let changes {
                    ReviewCard(files: changes, branch: session.branch, undo: undo(changes)) { screen.review() }
                        .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                }
                EntryRow(
                    entry: e, harness: session.harness, runner: model.runnerName(session.runner),
                    folder: session.folder,
                    ranOn: ranOn(e), thought: thought, turn: turn, latest: latest,
                    streaming: e.seq == store.entries.last(where: { $0.kind != .hidden })?.seq && latest && session.live
                        && model.partials[session.id] == nil
                        && !session.idle,
                    openConnections: { model.shell.launcher.entry("connections")?.run() },
                    actions: EntryActions.make(model, session, ui: ui)
                )
                .equatable()
                // A new entry rises 6 pt as it fades in; with Reduce Motion it only fades.
                .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
            }
        }
    }

    /// Undo puts the turn's files back; it shows only when the Core has the revert route and this session takes writes.
    private func undo(_ files: [FileTouch]) -> (() -> Void)? {
        guard model.sessionTools, model.canWrite(session) else { return nil }
        let id = session.id
        let paths = files.map(\.path)
        return { Task { await model.revert(id, paths: paths) } }
    }

    /// A tool step's "ran on X": the session's job that started inside the step's run window (`at` to `at` + its duration).
    private func ranOn(_ e: TranscriptEntry) -> JobPlace? {
        let end: Date?
        switch e.kind {
        case .toolUse: end = nil
        case .toolDone(_, _, _, _, _, _, let ms), .toolResult(_, _, _, _, _, let ms):
            end = e.at.addingTimeInterval(Double(ms ?? 0) / 1000)
        default: return nil
        }
        return model.shell.hardwareDeck.place(session: session.id, from: e.at, until: end)
    }

    /// Scrolls to the newest entry: eased, or at once under Reduce Motion.
    private func toEnd(_ proxy: ScrollViewProxy) {
        if reduce {
            jumpDim = true
            proxy.scrollTo("end", anchor: .bottom)
            withAnimation(.easeOut(duration: 0.18)) { jumpDim = false }
        } else {
            withAnimation(Motion.out(Motion.move)) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    @ViewBuilder
    private func header(_ store: TranscriptStore) -> some View {
        switch store.load {
        case .idle, .loading:
            VStack(spacing: Space.s2) {
                ForEach(0..<3, id: \.self) { _ in CoreSkeleton(coreShape(Radius.control)).frame(height: 28) }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Loading the transcript")
        case .failed(let why):
            VStack(alignment: .leading, spacing: Space.s2) {
                NoticeBanner(notice: InlineNotice(title: "Could not load the transcript", detail: why, tone: .fail))
                Button("Try Again") { model.retryTranscript(session.id) }
                    .buttonStyle(CoreButtonStyle(.secondary, size: .small))
            }
        case .ready:
            if store.hasEarlier {
                // Earlier entries also load by themselves as this scrolls into view; the button loads them at once.
                Button(action: { model.loadEarlier(session.id) }) {
                    Label("Load Earlier", systemImage: "chevron.up")
                }
                .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "⌘↑")
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Load the earlier part of this conversation (⌘↑)")
                .frame(maxWidth: .infinity)
                // Keyed by the earliest loaded entry: after each page it appears afresh, so the next page loads too.
                .id(store.heldAfter)
                .onAppear { model.loadEarlier(session.id) }
            }
        }
    }
}

extension View {
    fileprivate func meta(_ p: Palette) -> some View { coreFont(size: MacTextSize.meta).foregroundStyle(p.text2) }
}

extension View {
    /// Keeps `atEnd` from the scroll geometry: within 24 pt of the bottom is at the end; only a scroll that moves away from
    /// the bottom with the content unchanged (the person's own) leaves it. Growing content never does.
    @ViewBuilder func followsEnd(_ atEnd: Binding<Bool>) -> some View {
        if #available(macOS 15, *) {
            onScrollGeometryChange(for: ScrollEdge.self) { g in
                ScrollEdge(
                    gap: g.contentSize.height + g.contentInsets.bottom - g.contentOffset.y - g.containerSize.height,
                    height: g.contentSize.height)
            } action: { old, new in
                if new.gap < 24 {
                    if !atEnd.wrappedValue { atEnd.wrappedValue = true }
                } else if new.height == old.height, new.gap > old.gap, atEnd.wrappedValue {
                    atEnd.wrappedValue = false
                }
            }
        } else {
            self
        }
    }
}

struct ScrollEdge: Equatable {
    let gap: CGFloat
    let height: CGFloat
}
