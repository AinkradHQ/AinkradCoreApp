import CoreUI
import SwiftUI

/// The conversation's right column (AI Sessions v5): a slide-in pane with four tabs, Changes ⌥⌘1, Files ⌥⌘2, Terminal ⌥⌘3 and
/// Plan ⌥⌘4, and Close ⌘\. Changes holds the diffs and the commit box, Files a tree with a preview, Terminal a real shell, and
/// Plan the checklist, then the Session, Activity, Approvals and Usage cards, each folding on its own.
struct SessionSidePanel: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    var find: (() -> Void)?
    let close: () -> Void

    static let width = PanelRules.width

    @AppStorage("agents.panel.tab") private var tabName = PanelTab.changes.rawValue

    private var tab: PanelTab { PanelTab(rawValue: tabName) ?? .changes }

    var body: some View {
        let entries = model.transcripts[session.id]?.entries ?? []
        let changed = model.filesTouched(session.id).count
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s1) {
                ForEach(PanelTab.allCases, id: \.self) { t in
                    tabButton(t, badge: t == .changes && changed > 0 ? changed : nil)
                }
                Spacer(minLength: Space.s1)
                Button("Close", action: close).buttonStyle(CoreButtonStyle(.plain, size: .small)).fixedSize()
                    .environment(\.coreKeycap, SessionShortcut.panel.label).help("Close the panel (⌘\\)")
            }
            .padding(.horizontal, Space.s2).padding(.top, Space.s2)
            Group {
                switch tab {
                case .changes: ChangesTab(model: model, session: session, entries: entries)
                case .files: FilesTab(model: model, session: session)
                case .terminal: TerminalTab(model: model, session: session)
                case .plan:
                    ScrollView {
                        VStack(alignment: .leading, spacing: Space.s2) {
                            PlanTab(
                                model: model, session: session, entries: entries,
                                again: model.canWrite(session) ? { runAgain($0) } : nil)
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
        .coreWell(radius: Radius.cardMac)
        .animation(Motion.out(Motion.hover), value: tab)
        // The route is followed by SessionHero alone (F-31: one poll per session, not two).
    }

    /// One tab: its name and its key. The chosen one is a filled well, with no outline.
    private func tabButton(_ t: PanelTab, badge: Int?) -> some View {
        Button {
            tabName = t.rawValue
        } label: {
            HStack(spacing: Space.s1 + 1) {
                Text(t.title).coreFont(size: MacTextSize.meta, weight: .semibold).lineLimit(1)
                if let badge {
                    Text("\(badge)").coreFont(size: MacTextSize.floor, weight: .semibold).monospacedDigit()
                        .padding(.horizontal, Space.s1).background(GlassInk.wellHover, in: coreShape(Space.s1))
                }
                Text(t.key).coreFont(size: MacTextSize.floor, design: .rounded).foregroundStyle(SessionInk.text2)
            }
            .fixedSize().padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlSm)
            .foregroundStyle(tab == t ? SessionInk.text : SessionInk.text2)
            .background(tab == t ? SessionInk.selected : .clear, in: coreShape(Radius.control))
            .contentShape(coreShape(Radius.control))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.98, hoverFill: true))
        .help("\(t.title) (\(t.key))")
        .accessibilityAddTraits(tab == t ? .isSelected : [])
    }

    /// A failed helper's brief, in the message field: sending it is the user's call.
    func runAgain(_ a: SubAgentInfo) {
        model.drafts[session.id] =
            "Run the \(SubAgentInfo.kind(a.type).lowercased()) helper again, with this brief:\n\n\(a.prompt)"
    }
}
