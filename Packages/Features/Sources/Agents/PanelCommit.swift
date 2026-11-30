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
                // The app's own segmented control (one look across apps).
                CoreSegmented(
                    "Changes", segments: ChangeScope.shown.filter { $0.unavailable == nil }.map { CoreSegment($0, $0.title) },
                    selection: $scope
                )
                .fixedSize()
                Menu {
                    Button("Uncommitted (\(GitRoutes.why))") {}.disabled(true)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("More ways to list changes")
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.s2) {
                Text("\(reviewed) of \(total) reviewed").coreFont(size: MacTextSize.meta).monospacedDigit()
                    .foregroundStyle(palette.text2)
                Spacer(minLength: 0)
                Button("Revert All…", action: revertAll).buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .fixedSize().disabled(total == 0).help(total == 0 ? "No files to put back" : "Put every listed file back")
                Button("Accept All", action: acceptAll).buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    .environment(\.coreKeycap, "⇧A").fixedSize().disabled(total == 0)
                    .help(total == 0 ? "No files to accept" : "Mark every listed file as reviewed (⇧A)")
            }
        }
    }
}

/// The commit box at the foot of Review: a message, Commit, Push and Commit and Open PR. All wait for the Core's git routes,
/// and the box says so in its own line, not only in tooltips.
struct CommitBox: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            CoreTextField("", placeholder: model.title(session), text: $message).disabled(true)
            HStack(spacing: Space.s2) {
                Button("Commit") {}.buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    .environment(\.coreKeycap, "⌘↩")
                Button("Push") {}.buttonStyle(CoreButtonStyle(.secondary, size: .small))
                Spacer(minLength: 0)
                Button("Commit and Open PR") {}.buttonStyle(CoreButtonStyle(.prominent, size: .small))
            }
            .disabled(true).help(GitRoutes.why)
            Text(GitRoutes.why).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
        }
    }
}
