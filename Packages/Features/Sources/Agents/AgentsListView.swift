import CoreUI
import SwiftUI

/// The AI Sessions list, variant B (N42): a sidebar of what needs you, when and projects, and a flat dense list. Built
/// for hundreds of sessions: lazy rows, pages loaded from the Core as you scroll, ended ones archived after 14 days.
struct AgentsListView: View {
    @Bindable var model: AgentsModel
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    @FocusState private var listFocus: Bool
    @FocusState private var searchFocus: Bool
    @State private var collapsed: Set<SessionSection> = [.earlier]

    var body: some View {
        let index = model.makeIndex()
        let groups = index.groups(scope: model.scope, filters: model.filters)
        let rows = groups.filter { !collapsed.contains($0.section) || !model.filters.search.isEmpty }.flatMap(\.rows)
        GeometryReader { geo in
            let compact = geo.size.width < 960  // below this the fixed columns leave the title too little room
            VStack(alignment: .leading, spacing: 0) {
                header(index)
                if model.shouldAskAboutNotifications {
                    NotificationAsk(model: model).padding([.horizontal, .bottom], Space.s3)
                }
                if model.link == .reconnecting {
                    NoticeBanner(
                        notice: InlineNotice(
                            title: "Reconnecting", detail: "Resuming from where you were. Nothing is lost.",
                            symbol: "arrow.triangle.2.circlepath")
                    ).padding([.horizontal, .bottom], Space.s3)
                }
                if case .ended(let why) = model.link {
                    NoticeBanner(notice: InlineNotice(title: "Live updates stopped", detail: why, tone: .fail))
                        .padding([.horizontal, .bottom], Space.s3)
                }
                filterBar(index, compact: compact)
                HStack(alignment: .top, spacing: Space.s2) {
                    if !compact { SessionSidebar(model: model, index: index).frame(width: 210) }
                    content(groups, rows, compact: compact, waiting: index.needsYou)
                }
                .padding(.horizontal, Space.s5)
            }
        }
        .foregroundStyle(palette.text)
        // The same light backing by day as the conversation screen, over the Look.
        .background(SessionInk.backing)
        .paneLook(AgentPrefs.shared.look)
        .appLookTheme(AgentPrefs.shared.appLook)
        .clipShape(coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
        .background {
            Button("") { searchFocus = true }.keyboardShortcut("f", modifiers: .command).opacity(0)
                .accessibilityHidden(true)
        }
    }

    // MARK: header and filters

    private func header(_ index: SessionIndex) -> some View {
        let active = index.counts[.active] ?? 0
        return HStack(spacing: Space.s3) {
            // The same title line as the conversation screen: body size, semibold (review 2026-11-16).
            Text("AI Sessions").coreFont(size: MacTextSize.body, weight: .semibold).accessibilityAddTraits(.isHeader)
            Text(
                [
                    "\(active) active",
                    AgentWords.cost(model.sessions.totalCostMicros).map {
                        model.sessions.hasMore ? "\($0) in the loaded sessions" : "\($0) in total"
                    },
                ].compactMap { $0 }.joined(separator: " · ")
            )
            .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
            Spacer(minLength: Space.s3)
            // Graphite, the one filled button colour of the AI session screens.
            Button(action: { model.openNewSession() }) { Label("New AI Session", systemImage: "plus") }
                .buttonStyle(CoreButtonStyle(.prominent)).environment(\.coreKeycap, "⌘N")
                .help("Open a new AI session with the defaults (⌘N)")
        }
        .padding(.horizontal, Space.s5).padding(.vertical, Space.s3)
    }

    private func filterBar(_ index: SessionIndex, compact: Bool) -> some View {
        HStack(spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.text2).accessibilityHidden(true)
                TextField("Search sessions", text: $model.filters.search)
                    .help("Searches the title, the first message, the folder and the project")
                    .textFieldStyle(.plain).focused($searchFocus)
                    .onKeyPress(.escape) {
                        model.filters.search = ""
                        searchFocus = false
                        listFocus = true
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        searchFocus = false
                        listFocus = true
                        return .handled
                    }
                    .accessibilityLabel("Search AI sessions")
                Text("⌘F").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).accessibilityHidden(true)
            }
            .coreFont(size: MacTextSize.body).padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg)
            .coreFieldSurface(focused: searchFocus)
            if compact { scopeMenu }
            filter(
                $model.filters.tool, all: "Any tool",
                NewSessionSheet.tools.map { CoreSelectOption(Optional($0), AgentWords.toolName($0)) })
            if !compact {
                filter(
                    $model.filters.runner, all: "Any runner",
                    index.runners.map { CoreSelectOption(Optional($0.id), model.runnerName($0.id)) })
                filter(
                    $model.filters.project, all: "Any project",
                    index.projects.map { CoreSelectOption(Optional($0.name), $0.name) })
            }
        }
        .padding(.horizontal, Space.s5).padding(.bottom, Space.s2)
    }

    /// One filter: a quiet chevron select (CoreSelect) whose first choice clears it.
    private func filter<V: Hashable>(_ value: Binding<V?>, all: String, _ options: [CoreSelectOption<V?>]) -> some View
    {
        CoreSelect(nil, selection: value, options: [CoreSelectOption(nil, all)] + options)
            .frame(width: Space.s8 * 5)
    }

    /// Narrow panes drop the sidebar: its entries become one select.
    private var scopeMenu: some View {
        let all: [(String, SessionScope)] = [
            ("Active", .active), ("Needs you", .needsYou), ("Running", .running), ("Pinned", .pinned),
            ("Ended", .ended), ("Today", .today), ("Yesterday", .yesterday), ("This week", .thisWeek),
            ("Earlier", .earlier), ("Archive", .archive),
        ]
        return CoreSelect(nil, selection: $model.scope, options: all.map { CoreSelectOption($0.1, $0.0) })
            .frame(width: Space.s8 * 5)
    }

    // MARK: rows

    @ViewBuilder
    private func content(
        _ groups: [SessionGroup], _ rows: [AgentSessionInfo], compact: Bool, waiting waitingIDs: Set<String>
    ) -> some View {
        switch model.sessions.load {
        case .idle, .loading:
            VStack(spacing: Space.s2) {
                ForEach(0..<9, id: \.self) { _ in CoreSkeleton(coreShape(Radius.control)).frame(height: 36) }
            }
            .padding(.vertical, Space.s2).frame(maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .ignore).accessibilityLabel("Loading AI sessions")
        case .failed(let why):
            CoreStateCard(
                symbol: "exclamationmark.triangle", title: "Could not load AI sessions", line: why,
                primary: CoreAction("Try Again", key: .primary) { model.retryList() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            if model.sessions.items.isEmpty {
                CoreStateCard(
                    symbol: "text.cursor", title: "No AI sessions yet",
                    line:
                        "Open one and it runs on a runner of the Home Core, like typing claude in a terminal. You can close this Mac; it keeps going.",
                    primary: CoreAction("New AI Session", key: .primary) { model.openNewSession() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if groups.isEmpty && !model.sessions.hasMore {
                CoreStateCard(
                    symbol: "line.3.horizontal.decrease", title: "Nothing here",
                    line: model.filters.isEmpty ? "No AI sessions in this group." : "No AI sessions match the filters.",
                    primary: model.filters.isEmpty
                        ? nil : CoreAction("Clear Filters", key: .primary) { model.filters = SessionFilters() }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list(groups, rows, compact: compact, waiting: waitingIDs)
            }
        }
    }

    private func columnHeads(compact: Bool, showActivity: Bool) -> some View {
        HStack(spacing: Space.s3) {
            Text("Title").frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, MacSize.controlSm + Space.s3)
            if !compact { Text("Runner").frame(width: SessionColumns.runner, alignment: .leading) }
            Text("State").frame(width: SessionColumns.state, alignment: .leading)
            if !compact && showActivity {
                Text("Last activity").frame(width: SessionColumns.activity, alignment: .leading)
            }
            Text("Cost").frame(width: SessionColumns.cost, alignment: .trailing)
        }
        .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).padding(.horizontal, Space.s3)
        .frame(height: Space.s6)
    }

    /// Keyboard: the list holds focus, ↑↓ move the cursor, ⏎ opens, P pins, E ends, A archives.
    private func list(
        _ groups: [SessionGroup], _ rows: [AgentSessionInfo], compact: Bool, waiting waitingIDs: Set<String>
    ) -> some View {
        let now = Date()
        // The column only earns its place when the visible rows differ in last activity.
        // Always shown, so the columns never jump (review 2026-11-16).
        let showActivity = true
        return VStack(alignment: .leading, spacing: 0) {
            columnHeads(compact: compact, showActivity: showActivity)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2, pinnedViews: []) {
                        // One flat list of headers and rows: rows nested in a ForEach per group did not redraw in the lazy
                        // stack when a session changed state or group (a live run showed Running under Needs you). A row's id
                        // is its session's, which scrolling uses.
                        ForEach(
                            ListItem.flatten(groups, open: { !collapsed.contains($0) || !model.filters.search.isEmpty })
                        ) {
                            item in
                            if let s = item.row {
                                SessionRow(
                                    session: s, title: model.title(s), runner: model.runnerName(s.runner),
                                    waiting: waitingIDs.contains(s.id), pinned: model.pinned.contains(s.id),
                                    selected: model.selected == s.id, compact: compact, showActivity: showActivity,
                                    now: now,
                                    onPin: { model.togglePin(s.id) }, onEnd: { model.confirmEnd(s.id) }
                                )
                                .onTapGesture(count: 2) { model.openSession(s.id) }
                                .onTapGesture {
                                    model.selected = s.id
                                    listFocus = true
                                }
                                .accessibilityAddTraits(
                                    model.selected == s.id ? [.isSelected, .isButton] : .isButton
                                )
                                .accessibilityAction { model.openSession(s.id) }
                                .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -4)))
                                .onAppear { model.loadTitle(s.id) }
                                // Every row a person can act on has the same actions on right-click (HIG).
                                .contextMenu {
                                    Button("Open") { model.openSession(s.id) }
                                    Button(model.pinned.contains(s.id) ? "Unpin" : "Pin") { model.togglePin(s.id) }
                                    if s.live { Button("End Session…") { model.confirmEnd(s.id) } }
                                    Button(model.archived.contains(s.id) ? "Unarchive" : "Archive") {
                                        model.toggleArchive(s.id)
                                    }
                                    Button("Copy Title") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(model.title(s), forType: .string)
                                    }
                                }
                            } else {
                                SectionHeader(group: item.group, collapsed: collapsed.contains(item.group.section)) {
                                    // The rows fade (and rise 4 pt) as a section opens or closes.
                                    withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) {
                                        if collapsed.contains(item.group.section) {
                                            collapsed.remove(item.group.section)
                                        } else {
                                            collapsed.insert(item.group.section)
                                        }
                                    }
                                }
                            }
                        }
                        if model.sessions.loadMoreFailed || model.sessions.reloadFailed {
                            // A read that failed says so and offers the retry (F-18, F-19).
                            let older = model.sessions.loadMoreFailed
                            VStack(alignment: .leading, spacing: Space.s2) {
                                CoreNotice(
                                    symbol: "exclamationmark.triangle",
                                    title: older ? "Older AI sessions did not load." : "This list may be out of date.",
                                    text: "Check the connection and try again.", tone: .warn)
                                Button("Try Again") { if older { model.loadMore() } else { model.retryList() } }
                                    .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                            }
                            .padding(Space.s3)
                        } else if model.sessions.hasMore {
                            // The next page loads when this scrolls into view: only what is on screen costs anything.
                            Text("Older AI sessions load as you scroll").coreFont(size: MacTextSize.meta)
                                .foregroundStyle(palette.text2).frame(maxWidth: .infinity).padding(Space.s3)
                                .onAppear { model.loadMore() }
                        }
                    }
                    .padding(.bottom, Space.s2)
                    // A session that changes group (Running → Needs you) glides to its new place (review 2026-11-16).
                    .animation(Motion.calm(Motion.out(0.28), reduce), value: rows.map(\.id))
                }
                .scrollIndicators(.never)
                .focusable()
                .focused($listFocus)
                .focusEffectDisabled()
                .onAppear {
                    listFocus = true
                    if model.selected == nil || !rows.contains(where: { $0.id == model.selected }) {
                        model.selected = rows.first?.id
                    }
                }
                .onKeyPress(.downArrow) { move(rows, 1, proxy) }
                .onKeyPress(.upArrow) { move(rows, -1, proxy) }
                .onKeyPress(.home) { move(rows, -rows.count, proxy) }
                .onKeyPress(.end) { move(rows, rows.count, proxy) }
                .onKeyPress(.return) { open(rows) }
                .onKeyPress(.space) { open(rows) }
                .onKeyPress(characters: .letters) { press in
                    guard let key = PaneKeys.shortcut(press.characters, typing: searchFocus),
                        let id = model.selected ?? rows.first?.id
                    else { return .ignored }
                    switch key {
                    case "p": model.togglePin(id)
                    case "e":
                        if rows.first(where: { $0.id == id })?.live == true {
                            model.confirmEnd(id)
                        } else {
                            return .ignored
                        }
                    case "a": model.toggleArchive(id)
                    default: return .ignored
                    }
                    return .handled
                }
                .accessibilityLabel("AI sessions")
            }
        }
    }

    private func open(_ rows: [AgentSessionInfo]) -> KeyPress.Result {
        guard let id = model.selected ?? rows.first?.id else { return .ignored }
        model.openSession(id)
        return .handled
    }

    private func move(_ rows: [AgentSessionInfo], _ step: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let i = rows.firstIndex { $0.id == model.selected } ?? (step > 0 ? -1 : rows.count)
        let next = rows[min(max(i + step, 0), rows.count - 1)].id
        model.selected = next
        proxy.scrollTo(next)
        return .handled
    }
}

/// The one question about macOS notifications, in the app's own words, before macOS is asked.
struct NotificationAsk: View {
    @Bindable var model: AgentsModel
    @Environment(\.corePalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Label("Get told when an AI session needs you", systemImage: "bell").coreFont(
                size: MacTextSize.headline, weight: .semibold)
            Text("Ainkrad can show a macOS banner for each new approval. macOS will ask you to allow it once.")
                .foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s2) {
                Spacer(minLength: 0)
                Button("Not Now") { model.declineNotificationsForNow() }
                    .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                Button("Turn On") { Task { await model.turnOnNotifications() } }
                    .buttonStyle(CoreButtonStyle(.prominent, size: .small))
            }
        }
        .padding(Space.s3)
        .coreWell(radius: Radius.row)
        .accessibilityElement(children: .contain)
    }
}

/// A header or a row of the session list, in one flat sequence for the lazy stack.
struct ListItem: Identifiable {
    let group: SessionGroup
    let row: AgentSessionInfo?
    var id: String { row?.id ?? "section:\(group.section)" }

    static func flatten(_ groups: [SessionGroup], open: (SessionSection) -> Bool) -> [ListItem] {
        groups.flatMap { g in
            [ListItem(group: g, row: nil)] + (open(g.section) ? g.rows.map { ListItem(group: g, row: $0) } : [])
        }
    }
}
