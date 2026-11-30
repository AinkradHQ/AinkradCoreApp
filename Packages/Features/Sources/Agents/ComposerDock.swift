import CoreUI
import SwiftUI

/// The dock under the conversation (v6 mockup): 760 pt wide, centred, 16 pt from the bottom. The pieces above the box.
enum ComposerDock {
    static let width: CGFloat = 760
    static let bottom: CGFloat = 16
    static let gap: CGFloat = 8
    /// The context warning shows from here.
    static let warnFrom = 0.85
}

extension View {
    /// A floating pop-up over the box (/ and @ menus): the app's own pop-up frame (the ⌘J palette's), following Appearance.
    func dockPopup(width: CGFloat? = nil) -> some View {
        padding(6).frame(width: width, alignment: .leading)
            .coreFrame(radius: Radius.cardMac + Space.s1, rim: Space.s1, part: .dropdowns)
    }
}

/// "feat/login-rate-limit +61 −3": the branch and what this session changed on it; only with a branch and changes.
struct DockBranchLine: View {
    let branch: String
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: Space.s3) {
            Image(systemName: "arrow.triangle.branch").coreFont(size: MacTextSize.meta + 1).accessibilityHidden(true)
            Text(branch).foregroundStyle(ThreadInk.ink2).lineLimit(1).truncationMode(.middle)
            Text("+\(added)").foregroundStyle(ThreadInk.add).monospacedDigit()
            Text("\u{2212}\(removed)").foregroundStyle(ThreadInk.del).monospacedDigit()
            Spacer(minLength: 0)
        }
        .coreFont(size: MacTextSize.meta + 1).foregroundStyle(ThreadInk.ink3)
        .padding(.horizontal, Space.s2)
        .help("The branch this AI session works on, and the lines it has added and removed")
        .accessibilityElement(children: .combine)
    }
}

/// The AI session's own steps as one line: "<current step> · 4 of 5" and a thin bar.
struct DockTodo: View {
    let items: [TodoItem]

    var body: some View {
        let done = items.filter { $0.status == .completed }.count
        let now = items.first { $0.status == .inProgress } ?? items.first { $0.status == .pending }
        HStack(spacing: Space.s3) {
            Image(systemName: "checklist").coreFont(size: MacTextSize.meta + 1).accessibilityHidden(true)
            Text(now?.text ?? "All steps done").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Space.s2)
            Text("\(done) of \(items.count)").monospacedDigit().foregroundStyle(ThreadInk.ink3)
            coreShape(2).fill(ThreadInk.well2).frame(width: 120, height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        coreShape(2).fill(ThreadInk.ink2).frame(width: g.size.width * CGFloat(done) / CGFloat(max(items.count, 1)))
                    }
                }
        }
        .coreFont(size: MacTextSize.body).foregroundStyle(ThreadInk.ink2)
        .padding(.horizontal, Space.s3).frame(height: 36)
        .background(ThreadInk.raise, in: coreShape(10))
        .help("The AI session's steps: \(done) of \(items.count) done")
        .accessibilityElement(children: .combine)
    }
}

/// "Context 92% full · It compacts by itself at 95% · Compact Now ⇧⌘K", an amber well from 85%.
struct DockContextWarning: View {
    let fill: Double
    let enabled: Bool
    let compact: () -> Void

    var body: some View {
        HStack(spacing: Space.s2) {
            Text("Context \(Int(fill * 100))% full").foregroundStyle(ThreadInk.ink)
            Text("\u{00B7} It compacts by itself at 95% \u{00B7}").foregroundStyle(ThreadInk.ink2)
            Button(action: compact) {
                HStack(spacing: Space.s1) {
                    Text("Compact Now")
                    CoreKeycap("\u{21E7}\u{2318}K")
                }
            }
            .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(!enabled)
            .help(enabled ? "Summarise the conversation to free context (⇧⌘K)" : "Compact: this AI session can't take messages now")
            Spacer(minLength: Space.s3)
            coreShape(2).fill(ThreadInk.well2).frame(width: 140, height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { g in coreShape(2).fill(ThreadInk.amber).frame(width: g.size.width * min(fill, 1)) }
                }
        }
        .coreFont(size: MacTextSize.meta + 1)
        .padding(.horizontal, Space.s3).frame(height: 36)
        .background(ThreadInk.amber.opacity(0.12), in: coreShape(10))
        .accessibilityElement(children: .contain)
    }
}

struct DockMenuHeader: View {
    let text: String
    var body: some View {
        Text(text).coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(ThreadInk.ink3)
            .padding(.horizontal, Space.s2 + 2).padding(.top, 6).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}
