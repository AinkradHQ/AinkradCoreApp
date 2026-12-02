import CoreUI
import SwiftUI

/// The sidebar pane (AI Sessions v6): New Session, a filter, Needs You, then the sessions by date (Today, Yesterday, This
/// week, Earlier). Empty sessions (nothing ever said) and old ones stay out of the list and are counted in the foot. Shown or
/// hidden with ⌃⌘S, remembered on this Mac.
struct SessionSwitcher: View {
    @Bindable var model: AgentsModel
    let current: String
    /// The All AI Sessions page is the one shown: no conversation is highlighted.
    var listOpen = false
    var inboxOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.sessionUI) private var ui

    @State private var query = ""
    @State private var showOlder = false
    @State private var showEmpty = false
    @State private var cursor: String?
    @FocusState private var filterFocus: Bool
    @FocusState private var listFocus: Bool

    var body: some View {
        let now = Date()
        let waiting = Set(model.pending.map(\.session))
        let all = model.sessions.items.filter { !model.archived.contains($0.id) }
        let empties = all.filter { emptySession($0) }
        let emptyIDs = Set(empties.map(\.id))
        let rows = all.filter { !emptyIDs.contains($0.id) }
        let q = query.trimmingCharacters(in: .whitespaces)
        let hits = q.isEmpty ? [] : rows.filter { matches($0, q) }
        let days = SidebarGroups.byDay(rows, now: now, showOlder: showOlder)
        let order = q.isEmpty ? days.groups.flatMap(\.rows).map(\.id) : hits.map(\.id)
        VStack(alignment: .leading, spacing: 0) {
            newRow
            filterField(order: order).padding(.top, 2).padding(.bottom, 4)
            SidebarPlace(
                symbol: "list.bullet", name: "All AI Sessions", help: "Back to the list of every AI session",
                on: listOpen, action: { model.openList(stay: true) }, trailing: { EmptyView() })
            SidebarPlace(
                symbol: "tray", name: "Needs You",
                help: "Open Needs You: approvals and plans waiting on you (\(SessionShortcut.inbox.label))",
                on: inboxOpen, action: { model.openInbox() },
                trailing: {
                    if model.waitingOnYou > 0 {
                        Text("\(model.waitingOnYou)").coreFont(size: 11.5, weight: .semibold)
                            .foregroundStyle(ThreadInk.amber).accessibilityLabel("\(model.waitingOnYou) waiting on you")
                    }
                })
            content(
                rows: rows, groups: days.groups, empties: empties, hits: hits, q: q, waiting: waiting, now: now,
                order: order)
            foot(older: days.older, empties: empties.count)
        }
        .padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(ThreadInk.ink)
        .threadPane()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AI Sessions")
    }

    // MARK: top

    private var newRow: some View {
        SidebarPlace(
            symbol: "plus", name: "New Session", help: "Start a new AI session (⌘N)", on: false,
            action: { model.openNewSession() }, trailing: { SidebarKey("⌘N") }
        )
    }

    /// "Filter ⌥⌘F": narrows the list below as you type; Return opens the first match, Esc clears it.
    private func filterField(order: [String]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(ThreadInk.ink3).accessibilityHidden(true)
            TextField("Filter", text: $query).textFieldStyle(.plain)
                .focused($filterFocus)
                .onSubmit { if let id = order.first { open(id) } }
                .onKeyPress(.escape) {
                    guard !query.isEmpty || filterFocus else { return .ignored }
                    query = ""
                    filterFocus = false
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard !order.isEmpty else { return .ignored }
                    cursor = order.first
                    listFocus = true
                    return .handled
                }
            SidebarKey(query.isEmpty ? "⌥⌘F" : "esc")
        }
        .coreFont(size: MacTextSize.body)
        .padding(.horizontal, 10).frame(height: 32)
        .coreFieldSurface(focused: filterFocus)
        .background {
            Button("Filter") { filterFocus = true }
                .keyboardShortcut("f", modifiers: [.command, .option]).opacity(0).frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .help("Filter AI sessions by title or project (⌥⌘F)")
    }

    // MARK: list

    @ViewBuilder
    private func content(
        rows: [AgentSessionInfo], groups: [DayGroup], empties: [AgentSessionInfo], hits: [AgentSessionInfo], q: String,
        waiting: Set<String>, now: Date, order: [String]
    ) -> some View {
        switch model.sessions.load {
        case .idle where rows.isEmpty, .loading where rows.isEmpty:
            SidebarSkeleton().frame(maxHeight: .infinity, alignment: .top)
        case .failed where rows.isEmpty:
            SidebarNotice(
                title: "Unable to load AI sessions", line: "The Core didn't answer. Your sessions are safe on the Core.",
                action: "Try Again", key: "⌘R"
            ) { Task { await model.reloadAll() } }
            .keyboardShortcut("r", modifiers: .command).frame(maxHeight: .infinity, alignment: .top)
        default:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if q.isEmpty {
                        ForEach(groups) { g in
                            groupTitle(g.day.title)
                            ForEach(g.rows) { s in row(s, waiting: waiting, now: now, key: order.firstIndex(of: s.id)) }
                        }
                        if showEmpty && !empties.isEmpty {
                            HStack {
                                groupTitle("Empty sessions · \(empties.count)", pad: false)
                                Spacer(minLength: 0)
                                Button("Hide") { showEmpty = false }.buttonStyle(CoreButtonStyle(.plain, size: .small))
                                    .coreFont(size: 11.5).foregroundStyle(ThreadInk.ink3)
                            }
                            .padding(.horizontal, 10).padding(.top, 16).padding(.bottom, 6)
                            ForEach(empties) { s in row(s, waiting: waiting, now: now, nothingSaid: true) }
                        }
                    } else {
                        groupTitle(hits.isEmpty ? "No sessions match" : "\(hits.count) session\(hits.count == 1 ? "" : "s") match")
                        ForEach(hits) { s in row(s, waiting: waiting, now: now, key: order.firstIndex(of: s.id)) }
                        SidebarPlace(
                            symbol: "magnifyingglass", name: "Search “\(q)” in conversations",
                            help: "Search inside the conversations (\(SessionShortcut.palette.label))",
                            action: { ui?.palette = true },
                            trailing: { SidebarKey(SessionShortcut.palette.label) }
                        )
                        .padding(.top, 8)
                    }
                }
                // No list-wide animation: re-laying out every row on each change stuttered the scroll (2026-11-30).
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
            .focusable().focused($listFocus).focusEffectDisabled()
            .onKeyPress(.downArrow) { move(order, 1) }
            .onKeyPress(.upArrow) { move(order, -1) }
            .onKeyPress(.return) {
                guard let id = cursor else { return .ignored }
                open(id)
                return .handled
            }
        }
    }

    private func groupTitle(_ text: String, pad: Bool = true) -> some View {
        Text(text).coreFont(size: 11.5, weight: .semibold).foregroundStyle(ThreadInk.ink3)
            .padding(.horizontal, pad ? 10 : 0).padding(.top, pad ? 16 : 0).padding(.bottom, pad ? 6 : 0)
            .accessibilityAddTraits(.isHeader)
    }

    /// `key` is the row's place in what is listed: the first nine switch with ⌘1–⌘9, as in Terminals and Projects.
    private func row(_ s: AgentSessionInfo, waiting: Set<String>, now: Date, key: Int? = nil, nothingSaid: Bool = false)
        -> some View
    {
        let n = key.flatMap { $0 < 9 ? $0 + 1 : nil }
        return SidebarRow(
            model: model, session: s, selected: s.id == current, cursor: s.id == cursor && listFocus,
            waiting: waiting.contains(s.id), now: now, open: { open(s.id) }, nothingSaid: nothingSaid,
            key: n.map { "⌘\($0)" }
        )
        .keyboardShortcut(n.map { KeyboardShortcut(KeyEquivalent(Character("\($0)")), modifiers: .command) })
    }

    /// The foot: older and empty sessions counted, then how many runners answer.
    private func foot(older: Int, empties: Int) -> some View {
        let failed = model.sessions.load.isFailed && model.sessions.items.isEmpty
        let online = model.runners.filter(\.online).count
        return VStack(alignment: .leading, spacing: 6) {
            if older > 0 || showOlder {
                footButton(showOlder ? "Hide older sessions" : "\(older) older session\(older == 1 ? "" : "s")") {
                    showOlder.toggle()
                }
            }
            if empties > 0 && !showEmpty {
                HStack(spacing: 4) {
                    Text("\(empties) empty session\(empties == 1 ? "" : "s") hidden ·")
                    footButton("Show") { showEmpty = true }
                }
            }
            HStack(spacing: 8) {
                coreShape(2).fill(failed ? ThreadInk.bad : online > 0 ? ThreadInk.add : ThreadInk.ink3)
                    .frame(width: 8, height: 8).accessibilityHidden(true)
                Text(failed ? "The Core is not answering" : online == 0 ? "No runners online" : "\(online) runner\(online == 1 ? "" : "s") online")
            }
        }
        .coreFont(size: 12).foregroundStyle(ThreadInk.ink3)
        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
    }

    private func footButton(_ text: String, _ run: @escaping () -> Void) -> some View {
        Button(text, action: run).buttonStyle(CoreButtonStyle(.plain, size: .small)).help(text)
    }

    // MARK: actions

    /// Nothing was ever said in it, and it is not the one open (a new session starts empty).
    private func emptySession(_ s: AgentSessionInfo) -> Bool {
        s.id != current
            && SidebarGroups.nothingSaid(
                s, titled: model.title(s) != AgentWords.fallbackTitle(s), looked: model.titleChecked.contains(s.id))
    }

    private func open(_ id: String) {
        // The AI Sessions pane shows it in place of the list, Needs You or the session open now.
        model.switchSession(from: current, to: id)
    }

    /// ↑↓ move the highlighted row through what is listed.
    private func move(_ order: [String], _ step: Int) -> KeyPress.Result {
        guard !order.isEmpty else { return .ignored }
        let i = cursor.flatMap { order.firstIndex(of: $0) }
        cursor = order[max(0, min(order.count - 1, (i ?? (step > 0 ? -1 : order.count)) + step))]
        return .handled
    }

    private func matches(_ s: AgentSessionInfo, _ q: String) -> Bool {
        model.title(s).localizedCaseInsensitiveContains(q) || (model.projectName(s) ?? "").localizedCaseInsensitiveContains(q)
    }
}

extension AgentsLoad {
    var isFailed: Bool { if case .failed = self { true } else { false } }
}
