import CoreUI
import SwiftUI

/// All AI Sessions (v5): the session sidebar at the left, then the title, a filter row and a flat table. Built for hundreds
/// of sessions: lazy rows, pages loaded from the Core as you scroll, ended ones archived after 14 days.
struct AgentsListView: View {
    @Bindable var model: AgentsModel
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage(SessionView.sidebarKey) private var sidebarOn = true
    @FocusState private var listFocus: Bool
    @FocusState private var searchFocus: Bool

    /// The filter chips for Tool and Runner need this much room; under it only Project and State show.
    static let wideFilters: CGFloat = 760

    var body: some View {
        let index = model.makeIndex()
        let rows = SessionTable.ordered(
            index.flat(scope: model.scope, filters: model.filters), needsYou: index.needsYou)
        GeometryReader { geo in
            let room = geo.size.width >= SessionView.sidebarRoom
            let side = sidebarOn && room
            let inner = geo.size.width - (side ? SessionView.sidebarWidth + Space.s3 : 0) - Space.s5 * 2
            HStack(alignment: .top, spacing: 0) {
                if side {
                    SessionSwitcher(model: model, current: "", listOpen: true).frame(width: SessionView.sidebarWidth)
                        .padding(.leading, Space.s3).padding(.vertical, Space.s2)
                        .transition(.opacity)
                }
                VStack(alignment: .leading, spacing: 0) {
                    header(index)
                    if model.shouldAskAboutNotifications {
                        NotificationAsk(model: model).padding(.bottom, Space.s3)
                    }
                    if model.link == .reconnecting {
                        NoticeBanner(
                            notice: InlineNotice(
                                title: "Reconnecting", detail: "Resuming from where you were. Nothing is lost.",
                                symbol: "arrow.triangle.2.circlepath")
                        ).padding(.bottom, Space.s3)
                    }
                    if case .ended(let why) = model.link {
                        NoticeBanner(notice: InlineNotice(title: "Live updates stopped", detail: why, tone: .fail))
                            .padding(.bottom, Space.s3)
                    }
                    filterBar(index, wide: inner >= Self.wideFilters)
                    content(rows, columns: SessionTable.visible(width: inner), waiting: index.needsYou)
                }
                .padding(.horizontal, Space.s5)
                // The sidebar's toggle keeps its corner while the sidebar is hidden: the column clears it.
                .padding(.leading, room && !side ? Space.s8 : 0)
            }
            .overlay(alignment: .topLeading) {
                if room {
                    CoreIconButton(symbol: "sidebar.left", label: "Your other sessions") {
                        withAnimation(Motion.calm(SessionView.toggleMotion, reduce)) { sidebarOn.toggle() }
                    }
                    .help(sidebarOn ? "Hide your other sessions (⌃⌘S)" : "Show your other sessions (⌃⌘S)")
                    .padding(.leading, Space.s3 + Space.s2).padding(.top, Space.s2 + Space.s2)
                }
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
        let n = model.sessions.items.count
        return HStack(spacing: Space.s3) {
            Text("All AI Sessions").coreFont(size: MacTextSize.large, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            Text("\(n)\(model.sessions.hasMore ? "+" : "") · \(index.counts[.active] ?? 0) active")
                .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
            Spacer(minLength: Space.s3)
            // Graphite, the one filled button colour of the AI session screens.
            Button(action: { model.openNewSession() }) { Label("New AI Session", systemImage: "plus") }
                .buttonStyle(CoreButtonStyle(.prominent)).environment(\.coreKeycap, "⌘N")
                .help("Open a new AI session with the defaults (⌘N)")
        }
        .padding(.top, Space.s8).padding(.bottom, Space.s3)
    }

    private static let states: [(value: SessionScope, title: String)] = [
        (.recent, "Active and recent"), (.active, "Active"), (.needsYou, "Needs You"), (.running, "Running"),
        (.pinned, "Pinned"), (.ended, "Ended"), (.archive, "Archive"),
    ]

    private func filterBar(_ index: SessionIndex, wide: Bool) -> some View {
        let f = model.filters
        return HStack(spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.text2).accessibilityHidden(true)
                TextField("Filter by title", text: $model.filters.search)
                    .help("Searches the title, the folder and the project (⌘F)")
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
                    .accessibilityLabel("Filter AI sessions by title")
                CoreKeycap("⌘F")
            }
            .coreFont(size: MacTextSize.body).padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg)
            .frame(minWidth: 140, idealWidth: 240, maxWidth: 240)
            .coreFieldSurface(focused: searchFocus)
            SessionFilterChip(
                name: "Project", value: f.project,
                options: [(nil, "All")] + index.projects.map { (Optional($0.name), $0.name) }
            ) { model.filters.project = $0 }
            SessionFilterChip(name: "State", value: model.scope, options: Self.states) { model.scope = $0 }
            if wide {
                SessionFilterChip(
                    name: "Tool", value: f.tool,
                    options: [(nil, "All")] + NewSessionSheet.tools.map { (Optional($0), AgentWords.toolName($0)) }
                ) { model.filters.tool = $0 }
                SessionFilterChip(
                    name: "Runner", value: f.runner,
                    options: [(nil, "All")] + index.runners.map { (Optional($0.id), model.runnerName($0.id)) }
                ) { model.filters.runner = $0 }
            }
            Spacer(minLength: Space.s2)
            let clean = f.isEmpty && model.scope == .recent
            Button("Clear Filters") {
                model.filters = SessionFilters()
                model.scope = .recent
            }
            .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(clean)
            .help(clean ? "No filters are set" : "Show every recent AI session again")
        }
        .padding(.bottom, Space.s2)
    }

    // MARK: rows

    @ViewBuilder
    private func content(_ rows: [AgentSessionInfo], columns: [SessionTable.Column], waiting: Set<String>)
        -> some View {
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
            } else if rows.isEmpty && !model.sessions.hasMore {
                let clean = model.filters.isEmpty && model.scope == .recent
                CoreStateCard(
                    symbol: "line.3.horizontal.decrease", title: "Nothing here",
                    line: clean ? "No recent AI sessions." : "No AI sessions match the filters.",
                    primary: clean
                        ? nil
                        : CoreAction("Clear Filters", key: .primary) {
                            model.filters = SessionFilters()
                            model.scope = .recent
                        }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                table(rows, columns: columns, waiting: waiting)
            }
        }
    }

    /// Keyboard: the list holds focus, ↑↓ move the cursor, ⏎ opens, P pins, E ends, A archives.
    private func table(_ rows: [AgentSessionInfo], columns: [SessionTable.Column], waiting: Set<String>)
        -> some View
    {
        let now = Date()
        return VStack(alignment: .leading, spacing: 0) {
            SessionTableHead(columns: columns)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(rows) { s in row(s, columns: columns, waiting: waiting.contains(s.id), now: now) }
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
                    // A session that moves (Running, then Needs You) glides to its new place (review 2026-11-16).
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
            SessionTableFooter(
                shown: rows.count, loaded: model.sessions.items.count, hasMore: model.sessions.hasMore,
                totals: SessionTable.totals(
                    all: model.sessions.items, shown: rows, hasMore: model.sessions.hasMore, now: now),
                showTools: columns.contains(.runner)
            )
            .padding(.vertical, Space.s2)
        }
    }

    private func row(_ s: AgentSessionInfo, columns: [SessionTable.Column], waiting: Bool, now: Date) -> some View {
        SessionTableRow(
            session: s, title: model.title(s), project: model.projectName(s), runner: model.runnerName(s.runner),
            waiting: waiting, pinned: model.pinned.contains(s.id), selected: model.selected == s.id,
            columns: columns, now: now, onPin: { model.togglePin(s.id) }, onEnd: { model.confirmEnd(s.id) }
        )
        .onTapGesture(count: 2) { model.openSession(s.id) }
        .onTapGesture {
            model.selected = s.id
            listFocus = true
        }
        .accessibilityAddTraits(model.selected == s.id ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { model.openSession(s.id) }
        .onAppear { model.loadTitle(s.id) }
        // Every row a person can act on has the same actions on right-click (HIG).
        .contextMenu {
            Button("Open") { model.openSession(s.id) }
            Button(model.pinned.contains(s.id) ? "Unpin" : "Pin") { model.togglePin(s.id) }
            if s.live { Button("End Session…") { model.confirmEnd(s.id) } }
            Button(model.archived.contains(s.id) ? "Unarchive" : "Archive") { model.toggleArchive(s.id) }
            Button("Copy Title") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.title(s), forType: .string)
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
