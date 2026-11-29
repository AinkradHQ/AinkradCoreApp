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
    /// The newest run of tool steps: it stays as you saw it (open) when it finishes, and folds when the next one starts.
    @State private var keptRun: Int64?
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
                    LazyVStack(alignment: .leading, spacing: Space.s4) {
                        header(store)
                        // Everything the rows need, worked out once per pass (the scroll stuttered when each row
                        // rescanned the transcript: n × n work on every redraw, Ahmed 2026-11-16).
                        let turns = ConversationWords.turns(store.entries, counted: !store.hasEarlier)
                        let latest = Self.latest(store.entries)
                        let lastEnd = Self.lastTurnEnd(store.entries)
                        let thoughts = ConversationWords.thinkingSeconds(store.entries)
                        ForEach(columnRows(store)) { c in
                            Group {
                                switch c.kind {
                                case .entry(let e, let inRun):
                                    marked(e) {
                                        row(
                                            e, store, turn: turns[e.seq], latest: latest.contains(e.seq), lastEnd: e.seq == lastEnd,
                                            thought: thoughts[e.seq])
                                    }
                                    .padding(.leading, inRun ? Space.s4 : 0)
                                case .run(let es, let open):
                                    ToolRunHeader(entries: es, open: open) {
                                        withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) {
                                            runOpen[es[0].seq] = !open
                                        }
                                    }
                                case .subs(let es):
                                    SubSessionsCard(model: model, session: session, entries: es)
                                }
                            }
                            .id(c.id)
                            // A new entry rises 6 pt as it fades in; with Reduce Motion it only fades.
                            .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                        }
                        // The Core's own holds are not transcript entries: they stand after the last one, newest last.
                        ForEach(store.heldList.filter { $0.status(now: Date(), sessionOver: session.over) != .pending })
                        {
                            r in
                            ApprovalEntryCard(model: model, request: r)
                                .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                        }
                        // The foot of an ended conversation: its end card, or the held messages that did not send.
                        if let cue = EndCue.of(
                            session, runner: model.runnerName(session.runner), files: model.filesTouched(session.id).count,
                            seconds: ConversationWords.lastTurnSeconds(turns), canCompact: screen.compact != nil)
                        {
                            EndCueView(model: model, session: session, cue: cue, compact: screen.compact) {
                                screen.review()
                            }
                            .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                        }
                        SendFailedCue(model: model, id: session.id)
                        // Never "Thinking" while it starts or waits for an account: the cue above says what it waits for.
                        if let live = liveKind(store) { LiveLine(kind: live) }
                        Color.clear.frame(height: 1).id("end")
                            .onAppear { atEnd = true }
                            .onDisappear { atEnd = false }
                    }
                    .readingColumn()
                    .padding(.horizontal, Space.s4).padding(.bottom, Space.s3)
                }
                .shortStartsAtTop(follow: atEnd)
                .opacity(jumpDim ? 0.6 : 1)
                .scrollIndicators(.never)
                // Soft edges by the system (drawn on the GPU while scrolling), not a mask: a mask made the whole
                // scrolling layer render offscreen on every frame.
                .softScrollEdges()
                .animation(Motion.out(Motion.ui), value: store.entries.count)
                .onChange(of: store.lastSeq) { _, _ in
                    rememberLatestRun(store)
                    guard atEnd, !scrollQueued else { return }
                    scrollQueued = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(16))
                        scrollQueued = false
                        toEnd(proxy)
                    }
                }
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
                    let target = columnRows(store).first { row in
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

    /// What the live line says, or nil when nothing is working: not while it waits for an account, nor once it is over.
    private func liveKind(_ store: TranscriptStore) -> LiveLine.Kind? {
        guard session.live, store.load == .ready else { return nil }
        // While an approval waits, say so where the work would show (the turn is not running).
        if let asked = model.pending.first(where: { $0.session == session.id })?.requestedAt { return .answer(since: asked) }
        guard !session.idle, !model.waiting(session.id), session.route?.waiting == nil else { return nil }
        switch session.state {
        case .starting: return .starting(runner: model.runnerName(session.runner), resuming: false)
        case .interrupted: return .starting(runner: model.runnerName(session.runner), resuming: true)
        default:
            return .working(
                since: ConversationWords.turnStart(store.entries) ?? session.updatedAt, cost: session.turnCostMicros)
        }
    }

    private func columnRows(_ store: TranscriptStore) -> [ColumnRow] {
        let pending = { (id: String) in
            store.approvals[id]?.status(now: Date(), sessionOver: session.over) == .pending
        }
        return ColumnRow.rows(TranscriptItem.items(Self.visible(store.entries, pending: pending, hideEnded: session.over))) { seq, es in
            // A run holding the find bar's match opens, so the mark can show.
            if let focus, es.contains(where: { $0.seq == focus }) { return true }
            return runOpen[seq] ?? runsAll ?? (ColumnRow.openByDefault(es) || seq == keptRun)
        }
    }

    /// Keeps the newest run open once it has finished (U-45): older ones fold when a newer run starts.
    private func rememberLatestRun(_ store: TranscriptStore) {
        let rows = columnRows(store)
        for r in rows.reversed() {
            if case .run(let es, let open) = r.kind {
                if open, keptRun != es[0].seq { keptRun = es[0].seq }
                return
            }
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
        return Set([user, answer].compactMap { $0 })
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
        _ e: TranscriptEntry, _ store: TranscriptStore, turn: ConversationWords.Turn?, latest: Bool, lastEnd: Bool,
        thought: Int?
    ) -> some View {
        if case .approvalRequest(let id, _, _, _) = e.kind, let r = store.approvals[id] {
            // A pending one is pinned above the composer (PinnedApprovals); answered or expired, it stays here as history.
            if r.status(now: Date(), sessionOver: session.over) != .pending {
                ApprovalEntryCard(model: model, request: r)
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
            }
        } else {
            VStack(alignment: .leading, spacing: Space.s2) {
                if lastEnd, !session.over, case let files = model.filesTouched(session.id), !files.isEmpty {
                    ReviewCard(files: files, branch: session.branch) { screen.review() }
                        .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s2)))
                }
                EntryRow(
                    entry: e, harness: session.harness, runner: model.runnerName(session.runner), folder: session.folder,
                    ranOn: ranOn(e), thought: thought, turn: turn, latest: latest,
                    streaming: e.seq == store.entries.last(where: { $0.kind != .hidden })?.seq && latest && session.live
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
            } else if store.entries.isEmpty {
                NewSessionHero(model: model, session: session).padding(.top, Space.s8 * 3)
            }
        }
    }
}

extension View {
    fileprivate func meta(_ p: Palette) -> some View { coreFont(size: MacTextSize.meta).foregroundStyle(p.text2) }
}
