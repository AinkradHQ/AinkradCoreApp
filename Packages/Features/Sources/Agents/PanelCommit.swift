import CoreUI
import SwiftUI

/// "feat/x · 3 files changed": the branch the AI session works on, and how many files it changed. Whether they are committed is
/// the Core's git routes to say (coming), so the line does not claim it.
struct BranchLine: View {
    let session: AgentSessionInfo
    let count: Int
    @Environment(\.corePalette) private var palette

    var body: some View {
        HStack(spacing: Space.s2) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(palette.text2).accessibilityHidden(true)
            Text(session.branch ?? "No branch").coreFont(size: MacTextSize.body, weight: .semibold, design: .monospaced)
                .lineLimit(1).truncationMode(.middle)
            Text(count == 1 ? "1 file changed" : "\(count) files changed").coreFont(size: MacTextSize.meta)
                .foregroundStyle(palette.text2).fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.s1)
        .help(session.branch ?? "This AI session works in a fresh folder, not on a branch.")
    }
}

/// This Turn / All Changes / Uncommitted, then "N of M reviewed" with Revert All… and Accept All ⇧A. A scope with no data is
/// off and says why in its tooltip.
struct ScopeBar: View {
    @Binding var scope: ChangeScope
    let reviewed: Int
    let total: Int
    let acceptAll: () -> Void
    let revertAll: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s1) {
                ForEach(ChangeScope.allCases, id: \.self) { s in
                    let why = s.unavailable
                    Button { scope = s } label: {
                        Text(s.title).coreFont(size: MacTextSize.meta, weight: .semibold).lineLimit(1).fixedSize()
                            .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlSm)
                            .foregroundStyle(scope == s ? palette.text : palette.text2)
                            .background(scope == s ? SessionInk.selected : GlassInk.well, in: coreShape(Radius.control))
                    }
                    .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.98, hoverFill: true))
                    .disabled(why != nil)
                    .help(why ?? s.title)
                    .accessibilityAddTraits(scope == s ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.s2) {
                Text("\(reviewed) of \(total) reviewed").coreFont(size: MacTextSize.meta).monospacedDigit()
                    .foregroundStyle(palette.text2)
                Spacer(minLength: 0)
                Button("Revert All…", action: revertAll).buttonStyle(CoreButtonStyle(.quietDanger, size: .small))
                    .fixedSize().disabled(total == 0).help(total == 0 ? "No files to put back" : "Put every listed file back")
                Button("Accept All", action: acceptAll).buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    .environment(\.coreKeycap, "⇧A").fixedSize().disabled(total == 0)
                    .help(total == 0 ? "No files to accept" : "Mark every listed file as reviewed (⇧A)")
            }
        }
    }
}

/// The commit box at the foot of Changes: a message, the three steps, and the buttons. All wait for the Core's git routes, and
/// the box says so in its own line, not only in tooltips.
struct CommitBox: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @State private var message = ""
    @Environment(\.corePalette) private var palette

    var body: some View {
        let target = session.branch.map { _ in "Open PR into development" } ?? "Open PR"
        VStack(alignment: .leading, spacing: Space.s2) {
            CoreTextField("", placeholder: model.title(session), text: $message).disabled(true)
            HStack(spacing: Space.s1 + 2) {
                step("Commit", "checkmark")
                chevron
                step("Push", "arrow.up")
                chevron
                step(target, "arrow.triangle.pull")
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.s2) {
                Button("Commit") {}.buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    .environment(\.coreKeycap, "⌘↩")
                Button("Push") {}.buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    .environment(\.coreKeycap, "⌥⌘P")
                Spacer(minLength: 0)
                Button("Commit and Open PR") {}.buttonStyle(CoreButtonStyle(.prominent, size: .small))
                    .environment(\.coreKeycap, "⇧⌘↩")
            }
            .disabled(true).help(GitRoutes.why)
            Text(GitRoutes.why).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
        }
        .padding(Space.s2)
        .coreWell(radius: Radius.row)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").coreFont(size: MacTextSize.floor, weight: .semibold)
            .foregroundStyle(palette.text2).accessibilityHidden(true)
    }

    private func step(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: Space.s1) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title).lineLimit(1)
        }
        .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).fixedSize()
    }
}
