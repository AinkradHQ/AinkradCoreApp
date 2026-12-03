import CoreUI
import SwiftUI

/// The panel's Overview (v7, mockup `Designs/core/session-v6/panel/`): what the session does now with its turns as a slim
/// strip, what waits on you, the plan, what runs, context and cost as two tiles, then activity and approvals folded. Each
/// part shows only when it has something; a fresh session shows one line.
struct OverviewTab: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]
    /// Opens another view of the panel (the whole Tasks list).
    let open: (PanelTab) -> Void

    var body: some View {
        let waiting = model.pending.filter { $0.session == session.id }
        let turns = TurnStrip.turns(entries, running: session.live && !session.idle && waiting.isEmpty)
        let tasks = SessionTask.all(entries)
        // A started plan's steps (the AI's step lines, or its task list); else the newest task list.
        let todos = SessionView.startedPlan(entries) ?? TodoStrip.latest(entries)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                NowCard(model: model, session: session, entries: entries, turns: turns, waiting: !waiting.isEmpty)
                ForEach(waiting) { r in NeedsYouCard(model: model, request: r) }
                if turns.isEmpty && tasks.isEmpty && todos == nil {
                    Text("The plan, changes, helpers and cost show here as the session works.")
                        .coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2).padding(
                            .horizontal, Space.s1)
                } else {
                    if let todos { plan(todos) }
                    if !tasks.isEmpty { running(tasks) }
                    // Side by side at one height (the approved panel's two tiles).
                    HStack(alignment: .top, spacing: Space.s2) {
                        ContextTile(model: model, session: session)
                        CostTile(model: model, session: session, entries: entries)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if entries.contains(where: { ToolStep($0) != nil }) { ActivityCard(entries: entries) }
                    ApprovalsCard(model: model, session: session, entries: entries)
                }
            }
            .padding(.bottom, Space.s4)
        }
        .scrollIndicators(.never).softScrollEdges()
    }

    private func plan(_ todos: [TodoItem]) -> some View {
        let done = todos.filter { $0.status == .completed }.count
        return section("Plan", trailing: "\(done) of \(todos.count)") {
            VStack(alignment: .leading, spacing: Space.s3) {
                CoreMeter(todos.isEmpty ? 0 : Double(done) / Double(todos.count), label: "Steps done")
                TodoRows(items: todos)
            }
            .overviewCard()
        }
    }

    /// Running first, then the latest finished; the whole list is one click away.
    private func running(_ tasks: [SessionTask]) -> some View {
        let live = tasks.filter { $0.running(over: session.over) }
        let shown = Array((live + tasks.filter { !$0.running(over: session.over) }.reversed()).prefix(4))
        return section(
            live.isEmpty ? "Helpers" : "Running", trailing: live.isEmpty ? "\(tasks.count)" : "\(live.count)"
        ) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(spacing: 0) {
                    ForEach(shown) { t in
                        Button {
                            open(.tasks)
                        } label: {
                            HStack(spacing: Space.s2) {
                                TaskSquare(ok: t.ok, over: session.over)
                                Text(t.title).coreFont(size: MacTextSize.body).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: Space.s2)
                                Text(t.detail(now: ctx.date, over: session.over).capitalizedFirst)
                                    .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                                    .monospacedDigit()
                                    .lineLimit(1).fixedSize()
                                // The approved row: a running helper stops from here; the rest keep its room.
                                if t.kind == .helper, t.running(over: session.over), session.canStopSubagents {
                                    CoreIconButton(symbol: "stop", label: "Stop") {
                                        model.stopSubagent(session.id, t.id)
                                    }
                                    .help("Stop this helper; the rest of the turn goes on")
                                } else {
                                    Color.clear.frame(width: MacSize.controlMd, height: 1)
                                }
                            }
                            .padding(.horizontal, Space.s2).frame(minHeight: 30).contentShape(Rectangle())
                        }
                        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
                        .help("Open \(t.title) in Tasks")
                    }
                    if tasks.count > shown.count {
                        Button("Show All \(tasks.count)") { open(.tasks) }.buttonStyle(
                            CoreButtonStyle(.plain, size: .small)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, Space.s1)
                    }
                }
            }
            .padding(Space.s1 + 2).frame(maxWidth: .infinity, alignment: .leading)
            .background(SessionInk.card, in: coreShape(Radius.cardMac))
        }
    }

    private func section<C: View>(_ title: String, trailing: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack {
                Text(title).coreFont(size: 11.5, weight: .semibold)
                Spacer()
                Text(trailing).coreFont(size: 11.5).monospacedDigit()
            }
            .foregroundStyle(SessionInk.text2).padding(.horizontal, Space.s1).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// What the session is doing, for how long, on what, and its turns as one slim strip (each as wide as it took; click one
/// to jump to it). Stop ends the running turn (esc in the conversation).
private struct NowCard: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]
    let turns: [TurnStrip.Turn]
    let waiting: Bool
    @Environment(\.sessionUI) private var ui

    var body: some View {
        let st = SidebarGroups.stateWord(session, waiting: waiting)
        let busy = model.canStopTurn(session)
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(spacing: Space.s2) {
                ThreadSquare(kind: st.kind)
                Text(turns.isEmpty && session.live ? "Waiting for your first message" : st.word)
                    .coreFont(size: MacTextSize.title, weight: .semibold).lineLimit(1)
                Spacer(minLength: Space.s2)
                if busy {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(
                            AgentWords.clock(
                                ctx.date.timeIntervalSince(ConversationWords.turnStart(entries) ?? session.updatedAt))
                        )
                        .coreFont(size: 12, design: .monospaced).foregroundStyle(SessionInk.text2)
                    }
                    Button("Stop") { model.stopTurn(session.id) }.buttonStyle(CoreButtonStyle(.plain, size: .small))
                        .environment(\.coreKeycap, "esc").help("Stop this turn; the session stays open (esc)")
                }
            }
            // "Sonnet 4.5 · Azure · ⑂ feat/x" (approved panel v7): the branch with its glyph.
            HStack(spacing: Space.s1) {
                Text(place).lineLimit(1).truncationMode(.middle)
                if let b = session.branch {
                    Text("·")
                    Image(systemName: "arrow.triangle.branch").coreFont(size: 10.5).accessibilityHidden(true)
                    Text(BranchWords.friendly(b)).lineLimit(1).truncationMode(.middle)
                }
                if session.repos.count > 1 { Text("· \(session.repos.count) repos") }
            }
            .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).padding(.leading, Space.s4)
            .help(session.branch.map { "\(place) · branch \($0)" } ?? place)
            if !turns.isEmpty {
                SlimTurns(turns: turns) { ui?.jumpTo = $0 }.padding(.top, Space.s2)
                HStack {
                    Text("Turn \(turns.count) of \(turns.count)")
                    Spacer()
                    Text(ConversationWords.took(turns.map(\.seconds).reduce(0, +)))
                }
                .coreFont(size: 11.5).foregroundStyle(SessionInk.text2).monospacedDigit()
            }
        }
        .overviewCard()
    }

    /// "Sonnet 4.5 · Azure", then the folder when there is no branch (the branch follows with its glyph).
    private var place: String {
        [
            session.model.map(AgentWords.modelName) ?? AgentWords.toolName(session.harness),
            model.runnerName(session.runner),
            session.branch == nil ? session.project.map(PathWords.short) ?? "a fresh folder" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The turns as one 6 pt strip: each as wide as it took, the running one in the accent.
private struct SlimTurns: View {
    let turns: [TurnStrip.Turn]
    let jump: (Int64) -> Void
    @Environment(\.coreAccent) private var accent

    var body: some View {
        GeometryReader { g in
            let total = CGFloat(max(turns.map { max($0.seconds, 1) }.reduce(0, +), 1))
            let free = max(g.size.width - CGFloat(turns.count - 1) * 3, 0)
            HStack(spacing: 3) {
                ForEach(turns) { t in
                    Button {
                        jump(t.start)
                    } label: {
                        coreShape(2).fill(
                            t.running ? GlassInk.accent(accent) : SessionInk.text2.opacity(t.interrupted ? 0.35 : 0.6)
                        )
                        .frame(width: max(free * CGFloat(max(t.seconds, 1)) / total, 3), height: 6)
                        .contentShape(Rectangle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .help(
                        "Turn \(t.number) · " + (t.running ? "now" : ConversationWords.took(t.seconds))
                            + " · click to jump to it")
                }
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(turns.count) turns")
    }
}

/// A request waiting on you, at the top so it is never missed: what and where, then Deny and Allow. A question from the AI
/// is not a permission: it shows what is asked and points at the answer box under the conversation.
private struct NeedsYouCard: View {
    @Bindable var model: AgentsModel
    let request: ApprovalRequest

    var body: some View {
        let questions = AgentQuestion.parse(request)
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                ThreadSquare(kind: .needs)
                if let q = questions?.first {
                    Text(q.text).coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(2).help(q.text)
                } else {
                    Text(request.input).coreFont(size: 12.5, weight: .semibold, design: .monospaced).lineLimit(2)
                        .truncationMode(.tail).help(request.input)
                }
            }
            HStack(spacing: Space.s2) {
                if let questions {
                    Text(
                        (questions.count == 1 ? "A question" : "\(questions.count) questions")
                            + " · answer under the conversation"
                    )
                    .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                } else {
                    Text(request.tool).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                    Spacer(minLength: Space.s2)
                    Button("Deny") { Task { await model.decide(request, approved: false) } }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small))
                    Button("Allow") { Task { await model.decide(request, approved: true) } }
                        .buttonStyle(CoreButtonStyle(.prominent, size: .small))
                }
            }
            .padding(.leading, Space.s4)
        }
        .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
        .background(ThreadWash.amber, in: coreShape(Radius.cardMac))
    }
}

/// Context used as a big number and a meter, with what is used of the window; Compact appears once it is filling up.
/// Everything is on the tile: there is no page behind it (Ahmed, 2026-12-01).
private struct ContextTile: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo

    var body: some View {
        let used = model.contextTokens(session.id) ?? 0
        let window = ContextWindow.tokens(model: session.model)
        let fill = min(max(Double(used) / Double(max(window, 1)), 0), 1)
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack {
                Text("Context").coreFont(size: 11.5, weight: .semibold).foregroundStyle(SessionInk.text2)
                Spacer(minLength: 0)
                if fill > 0.7 && model.canWrite(session) {
                    Button("Compact") { model.drafts[session.id] = "/compact " }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small))
                        .help("Put /compact in the message field (⇧⌘K)")
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(Int((fill * 100).rounded()))").coreFont(size: 20, weight: .semibold).monospacedDigit()
                    .contentTransition(.numericText())
                Text("%").coreFont(size: 12).foregroundStyle(SessionInk.text2)
            }
            CoreMeter(fill, low: fill > 0.8, label: "Context used").padding(.vertical, Space.s1)
            Text("\(AgentWords.tokens(used)) of \(AgentWords.tokens(window)) tokens").coreFont(size: 11.5)
                .foregroundStyle(SessionInk.text2).monospacedDigit()
        }
        .overviewCard()
        .accessibilityElement(children: .combine)
    }
}

/// The session's spend as a big number, each turn's cost as a small bar (the running one in the accent), then tokens in and
/// out and the time it worked.
private struct CostTile: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]
    @Environment(\.coreAccent) private var accent

    var body: some View {
        var costs = model.turnCosts(session.id).map { (cost: $0.cost, now: false) }
        if let c = session.turnCostMicros { costs.append((c, true)) }
        // A turn whose cost the harness did not report still gets its bar (the approved tile always has them).
        let turnCount = TurnStrip.turns(entries, running: false).count
        if costs.isEmpty { costs = Array(repeating: (cost: Int64(1), now: false), count: max(turnCount, 1)) }
        let shown = Array(costs.suffix(12))
        let top = Double(max(shown.map(\.cost).max() ?? 1, 1))
        let secs = TurnStrip.turns(entries, running: false).map(\.seconds).reduce(0, +)
        // The approved tile (panel v7): the spend, then each turn as a bar across the tile; tokens and time in the tooltip.
        return VStack(alignment: .leading, spacing: Space.s1) {
            Text("Cost").coreFont(size: 11.5, weight: .semibold).foregroundStyle(SessionInk.text2)
            Text(AgentWords.cost(session.usage?.costMicros) ?? "$0.00").coreFont(size: 20, weight: .semibold)
                .monospacedDigit().contentTransition(.numericText())
            HStack(alignment: .bottom, spacing: Space.s1) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, c in
                    coreShape(3).fill(c.now ? GlassInk.accent(accent) : SessionInk.text2.opacity(0.45))
                        .frame(maxWidth: Space.s8 + Space.s2).frame(height: max(4, 24 * Double(c.cost) / top))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 24, alignment: .bottom).padding(.top, Space.s1)
            .accessibilityLabel("Cost per turn")
        }
        .overviewCard()
        .help(
            "\(AgentWords.tokens(session.usage?.input ?? 0)) in · \(AgentWords.tokens(session.usage?.output ?? 0)) out"
                + (secs > 0 ? " · " + ConversationWords.took(secs) : ""))
    }
}

extension View {
    /// The Overview's card: the Look's well, 12 pt corners, 12 pt inside.
    fileprivate func overviewCard() -> some View {
        padding(Space.s3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(SessionInk.card, in: coreShape(Radius.cardMac))
    }
}

extension String {
    fileprivate var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
