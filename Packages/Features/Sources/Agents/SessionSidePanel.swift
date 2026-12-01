import CoreUI
import SwiftUI

/// The conversation's side pane (v7, Ahmed 2026-12-01: "minimal, visualized and smart"): four quiet tabs, Overview ⌥⌘1,
/// Changes ⌥⌘2, Files ⌥⌘3 and Terminal ⌥⌘4, and Close ⌘\. Overview gathers what the session is doing, what waits on you,
/// the plan, what runs, context, cost and activity; each part shows only when it has something. The whole Tasks
/// list opens from it as a view of its own.
struct SessionSidePanel: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    var find: (() -> Void)?
    let close: () -> Void

    static let width = PanelRules.width

    @AppStorage("agents.panel.tab") private var tabName = PanelTab.overview.rawValue

    private var tab: PanelTab { PanelTab(rawValue: tabName) ?? .overview }

    var body: some View {
        let entries = model.transcripts[session.id]?.entries ?? []
        let changed = model.filesTouched(session.id).count
        let waiting = model.pending.filter { $0.session == session.id }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s1) {
                CoreTabs(
                    "Panel",
                    tabs: PanelTab.allCases.map { t in
                        switch t {
                        case .overview: CoreTab(t, t.title, count: waiting > 0 ? "\(waiting)" : nil, attention: true)
                        case .review: CoreTab(t, t.title, count: changed > 0 ? "\(changed)" : nil)
                        default: CoreTab(t, t.title)
                        }
                    },
                    selection: Binding(get: { tab.shownAs }, set: { tabName = $0.rawValue }), quiet: true
                )
                .fixedSize()
                Spacer(minLength: Space.s1)
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("Close the panel (⌘\\)")
            }
            .padding(.leading, Space.s3).padding(.trailing, Space.s2).padding(.top, Space.s2 + 2).padding(
                .bottom, Space.s2)
            Group {
                switch tab {
                case .overview, .plan:
                    OverviewTab(model: model, session: session, entries: entries) { tabName = $0.rawValue }
                case .review: ChangesTab(model: model, session: session, entries: entries)
                case .files: FilesTab(model: model, session: session)
                case .terminal: TerminalTab(model: model, session: session)
                case .tasks: TasksTab(model: model, session: session, entries: entries)
                }
            }
            .padding(.horizontal, Space.s3).padding(.bottom, Space.s3)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .id(tab)
            .transition(.opacity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .threadPane()
        .animation(Motion.out(Motion.hover), value: tab)
        // The route is followed by SessionHero alone (F-31: one poll per session, not two).
    }
}

enum ThreadPane { static let radius: CGFloat = 14 }
