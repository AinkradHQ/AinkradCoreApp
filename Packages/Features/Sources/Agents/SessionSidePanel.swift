import CoreUI
import SwiftUI

/// The conversation's side pane (AI Sessions v6): it opens beside the conversation only on request, with five quiet text tabs,
/// Review ⌥⌘1, Files ⌥⌘2, Terminal ⌥⌘3, Plan ⌥⌘4 and Tasks ⌥⌘5, and Close ⌘\. Context and cost (/context, /cost) is a sixth
/// view with no tab. Review holds the diffs and the commit box, Files a tree with a preview, Terminal a real shell, Plan the
/// checklist and helpers, Tasks what runs in the session.
struct SessionSidePanel: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    var find: (() -> Void)?
    let close: () -> Void

    static let width = PanelRules.width

    @AppStorage("agents.panel.tab") private var tabName = PanelTab.review.rawValue

    private var tab: PanelTab { PanelTab(rawValue: tabName) ?? .review }

    var body: some View {
        let entries = model.transcripts[session.id]?.entries ?? []
        let changed = model.filesTouched(session.id).count
        let running = SessionTask.all(entries).filter { $0.running(over: session.over) }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s1) {
                // The app's own tabs (one look across apps); a count follows the name where there is one.
                CoreTabs(
                    "Panel",
                    tabs: PanelTab.allCases.map { t in
                        let n = t == .review ? changed : t == .tasks ? running : 0
                        return CoreTab(t, n > 0 ? "\(t.title) \(n)" : t.title)
                    },
                    selection: Binding(get: { tab }, set: { tabName = $0.rawValue })
                )
                .fixedSize()
                Spacer(minLength: Space.s1)
                Button { tabName = PanelTab.context.rawValue } label: { Image(systemName: "gauge.with.dots.needle.33percent") }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("Context and cost")
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("Close the panel (⌘\\)")
            }
            .padding(.horizontal, Space.s3).frame(height: 50)
            Group {
                switch tab {
                case .review: ChangesTab(model: model, session: session, entries: entries)
                case .files: FilesTab(model: model, session: session)
                case .terminal: TerminalTab(model: model, session: session)
                case .tasks: TasksTab(model: model, session: session, entries: entries)
                case .context: ContextCostPane(model: model, session: session, entries: entries)
                case .plan:
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.s3) {
                            PlanTab(model: model, session: session, entries: entries)
                            SessionCard(model: model, session: session, entries: entries)
                            ActivityCard(entries: entries)
                            ApprovalsCard(model: model, session: session, entries: entries)
                            UsageCard(model: model, session: session)
                        }
                        .padding(.bottom, Space.s4)
                    }
                    .scrollIndicators(.never).softScrollEdges()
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
        // ⌥⌘5 (Tasks) has no entry in SessionKeys; it works here while the pane is open.
        .background {
            Button("Tasks") { tabName = PanelTab.tasks.rawValue }.keyboardShortcut("5", modifiers: [.command, .option])
                .opacity(0).accessibilityHidden(true)
        }
        // The route is followed by SessionHero alone (F-31: one poll per session, not two).
    }

}

enum ThreadPane { static let radius: CGFloat = 14 }
