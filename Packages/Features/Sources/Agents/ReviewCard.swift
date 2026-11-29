import CoreUI
import SwiftUI

/// What the transcript's cards can ask of the session screen (set by SessionView): open the panel on a tab, open the review,
/// compact the conversation.
struct SessionScreen {
    var openPanel: (PanelTab) -> Void = { _ in }
    var review: () -> Void = {}
    var compact: (() -> Void)?
}

extension EnvironmentValues {
    @Entry var screen = SessionScreen()
}

/// Why Commit, Commit and Open PR, Revert All and Branch From Here are off: the Core has no git routes for them yet.
enum GitRoutes {
    static let why = "Needs the Core's git routes (coming)"
}

/// The turn's review card (AI Sessions v5): how many files changed, where, and the ways on. Review opens the panel's Changes tab;
/// the rest wait for the Core's git routes and say so.
struct ReviewCard: View {
    let files: [FileTouch]
    let branch: String?
    let review: () -> Void
    @Environment(\.corePalette) private var palette

    private var added: Int { files.reduce(0) { $0 + $1.added } }
    private var removed: Int { files.reduce(0) { $0 + $1.removed } }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s3) {
                CueTile(symbol: "pencil", tone: .queue, size: MacSize.controlMd)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.s2) {
                        Text("\(files.count) \(files.count == 1 ? "file" : "files") changed")
                            .coreFont(size: MacTextSize.body, weight: .semibold)
                        Text("+\(added)").foregroundStyle(palette.tone(.run).ink).monospacedDigit()
                        Text("−\(removed)").foregroundStyle(palette.tone(.fail).ink).monospacedDigit()
                    }
                    .coreFont(size: MacTextSize.body)
                    Text(branch.map { "On \($0) · not committed yet" } ?? "Not committed yet")
                        .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s1).padding(.top, Space.s1)
            VStack(spacing: 1) { ForEach(files.prefix(8)) { row($0) } }
            if files.count > 8 {
                Text("and \(files.count - 8) more in the panel").coreFont(size: MacTextSize.meta)
                    .foregroundStyle(SessionInk.text2).padding(.leading, Space.s3)
            }
            HStack(spacing: Space.s2) {
                Button("Review", action: review).buttonStyle(CoreButtonStyle(.secondary, size: .medium))
                    .environment(\.coreKeycap, SessionShortcut.review.label)
                    .help("Open the changes in the panel (\(SessionShortcut.review.label))")
                off("Revert All…")
                Spacer(minLength: 0)
                off("Commit")
                off("Commit and Open PR")
            }
            .padding(.horizontal, Space.s1)
            Text(GitRoutes.why).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                .padding(.horizontal, Space.s1).padding(.bottom, Space.s1)
        }
        .padding(Space.s2).frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(files.count) files changed, \(added) added, \(removed) removed")
    }

    private func row(_ f: FileTouch) -> some View {
        Button(action: review) {
            HStack(spacing: Space.s2) {
                Image(systemName: f.created ? "plus.square" : "doc.text").coreFont(size: MacTextSize.body)
                    .foregroundStyle(SessionInk.text2).frame(width: Space.s4)
                Text(PathWords.short(f.path)).coreFont(size: 12.5, design: .monospaced).lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Space.s2)
                Text("+\(f.added)").foregroundStyle(palette.tone(.run).ink).monospacedDigit()
                Text("−\(f.removed)").foregroundStyle(palette.tone(.fail).ink).monospacedDigit()
            }
            .coreFont(size: 12).padding(.horizontal, Space.s2).frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .help("Review \(f.path)")
    }

    private func off(_ label: String) -> some View {
        Button(label) {}.buttonStyle(CoreButtonStyle(.secondary, size: .medium)).disabled(true).help(GitRoutes.why)
    }
}
