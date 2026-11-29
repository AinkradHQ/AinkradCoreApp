import CoreUI
import SwiftUI

/// The conversation's left sidebar (Ahmed, 2026-11-16; redesigned v5): New AI Session and a filter on top, Inbox, All AI
/// Sessions and Jump To, a Needs You well, then the projects with their AI sessions. Shown or hidden with the header's
/// sidebar button or ⌃⌘S, remembered on this Mac.
struct SessionSwitcher: View {
    @Bindable var model: AgentsModel
    let current: String
    /// The All AI Sessions page is the one shown: its entry is highlighted and no conversation is.
    var listOpen = false
    var inboxOpen = false
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.sessionUI) private var ui

    /// Which project groups are folded, kept on this Mac; and Active or All projects.
    @AppStorage("agents.sidebar.folded") private var folded = ""
    @AppStorage("agents.sidebar.activeOnly") private var activeOnly = true
    @State private var query = ""
    @State private var expanded: Set<String> = []
    @State private var cursor: String?
    @FocusState private var filterFocus: Bool
    @FocusState private var listFocus: Bool

    private enum Scope: Hashable { case active, all }

    var body: some View {
        let now = Date()
        let waiting = Set(model.pending.map(\.session))
        let rows = model.sessions.items.filter { !model.archived.contains($0.id) }
        let q = query.trimmingCharacters(in: .whitespaces)
        let hits = q.isEmpty ? [] : rows.filter { matches($0, q) }
        let needs = SidebarGroups.needsYouRows(rows, needsYou: waiting)
        let lines =
            q.isEmpty
            ? SidebarGroups.lines(
                SidebarGroups.byProject(rows, names: model.projectNames, needsYou: waiting), needsYou: waiting,
                folded: folded, activeOnly: activeOnly, expanded: expanded, now: now) : []
        let order = q.isEmpty ? needs.map(\.id) + lines.compactMap(\.sessionID) : hits.map(\.id)
        VStack(alignment: .leading, spacing: Space.s2) {
            // Room at the left for the fixed sidebar toggle (SessionView), as in the mockup.
            Text("AI Sessions").coreFont(size: MacTextSize.body, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, Space.s8).padding(.trailing, Space.s2).frame(minHeight: MacSize.controlMd)
            newRow
            filterField(order: order)
            VStack(spacing: 1) {
                SidebarPlace(
                    symbol: "tray", name: "Inbox",
                    help: "Open the Inbox: approvals and plans waiting on you (\(SessionShortcut.inbox.label))",
                    on: inboxOpen,
                    action: { model.openInbox() },
                    trailing: {
                        CountBadge(model.waitingOnYou, tone: .needsYou, label: "waiting on you")
                        CoreKeycap(SessionShortcut.inbox.label)
                    })
                SidebarPlace(
                    symbol: "list.bullet", name: "All AI Sessions",
                    help: "Open the full list: search, filters and the archive", on: listOpen, action: { model.openList() },
                    trailing: { CountBadge(rows.count, tone: .quiet, showsZero: true, label: "AI sessions") })
                SidebarPlace(
                    symbol: "magnifyingglass", name: "Jump To…",
                    help: "Search AI sessions and conversations, or run an action (\(SessionShortcut.palette.label))",
                    disabledWhy: ui == nil ? "Open an AI session to use the palette" : nil,
                    action: { ui?.palette = true },
                    trailing: { CoreKeycap(SessionShortcut.palette.label) })
            }
            content(rows: rows, needs: needs, lines: lines, hits: hits, q: q, waiting: waiting, now: now, order: order)
            footer
        }
        .padding(Space.s2)
        .frame(maxHeight: .infinity, alignment: .top)
        .coreWell(radius: 12)  // follows the Appearance setting (Look)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AI Sessions")
    }

    // MARK: top

    private var newRow: some View {
        Button {
            model.openNewSession()
        } label: {
            HStack(spacing: Space.s2) {
                Image(systemName: "plus").accessibilityHidden(true)
                Text("New AI Session")
                Spacer(minLength: 0)
                CoreKeycap("⌘N")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CoreButtonStyle(.secondary, size: .medium))
        .help("Start a new AI session (⌘N)").keyHint("⌘N")
    }

    /// "Filter AI Sessions ⌥⌘F": narrows the list below as you type; Return opens the first match, Esc clears it.
    private func filterField(order: [String]) -> some View {
        HStack(spacing: Space.s2) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.text2).accessibilityHidden(true)
            TextField("Filter AI Sessions", text: $query).textFieldStyle(.plain)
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
            if query.isEmpty {
                CoreKeycap("⌥⌘F")
            } else {
                CoreIconButton(symbol: "xmark", label: "Clear the filter") { query = "" }.help("Clear the filter (esc)")
            }
        }
        .coreFont(size: MacTextSize.body)
        .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlMd)
        .background(GlassInk.well, in: coreShape(Radius.control))
        .background {
            Button("Filter AI Sessions") { filterFocus = true }
                .keyboardShortcut("f", modifiers: [.command, .option]).opacity(0).frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .help("Filter AI sessions by title or project (⌥⌘F)")
    }

    // MARK: list

    @ViewBuilder
    private func content(
        rows: [AgentSessionInfo], needs: [AgentSessionInfo], lines: [SidebarLine], hits: [AgentSessionInfo],
        q: String, waiting: Set<String>, now: Date, order: [String]
    ) -> some View {
        switch model.sessions.load {
        case .idle where rows.isEmpty, .loading where rows.isEmpty:
            SidebarSkeleton().frame(maxHeight: .infinity, alignment: .top)
        case .failed where rows.isEmpty:
            SidebarNotice(
                symbol: "exclamationmark.triangle", title: "Unable to Load AI Sessions",
                line: "Core didn't answer. Your AI sessions are safe on Core.", action: "Try Again", key: "⌘R"
            ) { Task { await model.reloadAll() } }
            .keyboardShortcut("r", modifiers: .command).frame(maxHeight: .infinity, alignment: .top)
        default:
            if rows.isEmpty {
                SidebarNotice(
                    symbol: "sparkles", title: "No AI Sessions Yet",
                    line: "Start one and it shows up here, grouped by project.", action: "Start One", key: "⌘N"
                ) { model.openNewSession() }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if q.isEmpty {
                            needsWell(needs, now: now, order: order)
                            projectsHeader
                            ForEach(lines) { line in lineView(line, waiting: waiting, now: now) }
                            if lines.isEmpty {
                                Text(activeOnly ? "Nothing live or recent. Show All to see older AI sessions." : "")
                                    .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                                    .padding(Space.s2)
                            }
                        } else {
                            Text(hits.isEmpty ? "No AI Sessions Match" : "\(hits.count) AI Sessions Match")
                                .coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(palette.text2)
                                .padding(.horizontal, Space.s2).padding(.vertical, Space.s1)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(hits, id: \.id) { s in
                                sessionRow(
                                    s, waiting: waiting.contains(s.id), project: model.projectName(s) ?? "No Project",
                                    now: now)
                            }
                            SidebarPlace(
                                symbol: "magnifyingglass", name: "Search “\(q)” in Conversations",
                                help: "Search inside the conversations (\(SessionShortcut.palette.label))",
                                action: { ui?.palette = true },
                                trailing: { CoreKeycap(SessionShortcut.palette.label) }
                            )
                            .padding(.top, Space.s1)
                        }
                    }
                    .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: lines.map(\.id))
                }
                .scrollIndicators(.never)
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
    }

    private var projectsHeader: some View {
        HStack(spacing: Space.s2) {
            Text("Projects").coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(palette.text2)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            CoreSegmented(
                "Projects shown",
                segments: [CoreSegment(Scope.active, "Active"), CoreSegment(Scope.all, "All")],
                selection: Binding(
                    get: { activeOnly ? .active : .all },
                    set: { activeOnly = $0 == .active }))
        }
        .padding(.horizontal, Space.s2).padding(.top, Space.s3)
        .help("Active hides projects with nothing live or recent")
    }

    /// Sessions waiting on an approval, in a soft amber well. Nothing is drawn when none is waiting.
    @ViewBuilder
    private func needsWell(_ needs: [AgentSessionInfo], now: Date, order: [String]) -> some View {
        if !needs.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text("Needs You").coreFont(size: MacTextSize.meta, weight: .semibold)
                        .foregroundStyle(GlassInk.amberInk).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    CountBadge(needs.count, tone: .needsYou, label: "need you")
                }
                .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlSm + 2)
                ForEach(needs, id: \.id) { s in
                    sessionRow(s, waiting: true, project: model.projectName(s) ?? "No Project", now: now)
                }
            }
            .padding(Space.s1)
            .background(GlassInk.amber.opacity(0.09), in: coreShape(Radius.cardMac))
            .padding(.top, Space.s1)
        }
    }

    @ViewBuilder
    private func lineView(_ line: SidebarLine, waiting: Set<String>, now: Date) -> some View {
        switch line {
        case .project(let g):
            ProjectHeader(group: g, folded: SidebarGroups.isFolded(folded, g.id), waiting: waiting) {
                withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { folded = SidebarGroups.toggled(folded, g.id) }
            }
        case .session(let s):
            sessionRow(s, waiting: waiting.contains(s.id), project: nil, now: now)
                .transition(reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        case .more(let g, let n):
            SidebarMore(count: n) {
                withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { _ = expanded.insert(g) }
            }
        }
    }

    private func sessionRow(_ s: AgentSessionInfo, waiting: Bool, project: String?, now: Date) -> some View {
        SidebarRow(
            model: model, session: s, selected: s.id == current, cursor: s.id == cursor && listFocus, waiting: waiting,
            project: project, now: now, open: { open(s.id) })
    }

    private var footer: some View {
        let failed = model.sessions.load.isFailed && model.sessions.items.isEmpty
        let online = model.runners.filter(\.online).count
        return HStack(spacing: Space.s2) {
            coreShape(2).fill(failed ? GlassInk.red : online > 0 ? GlassInk.green : palette.text2.opacity(0.4))
                .frame(width: 7, height: 7).accessibilityHidden(true)
            Text(failed ? "Core Is Not Answering" : online == 0 ? "No Runners Online" : "\(online) Runner\(online == 1 ? "" : "s") Online")
                .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
        }
        .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlMd)
    }

    // MARK: actions

    private func open(_ id: String) {
        // From the list there is no conversation pane to switch: open it like a double-click does.
        if listOpen { model.openSession(id) } else { model.switchSession(from: current, to: id) }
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

extension SidebarLine {
    var sessionID: String? { if case .session(let s) = self { s.id } else { nil } }
}

extension AgentsLoad {
    var isFailed: Bool { if case .failed = self { true } else { false } }
}
