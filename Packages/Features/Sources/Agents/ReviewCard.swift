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

/// What one turn changed, worked out from its own steps (a finished turn never changes, so the transcript caches it).
enum TurnChanges {
    @MainActor static func touched(_ segment: [TranscriptEntry]) -> [FileTouch] {
        var order: [String] = []
        var by: [String: FileTouch] = [:]
        func add(_ path: String, _ name: String, _ added: Int, _ removed: Int) {
            guard !path.isEmpty else { return }
            var t = by[path] ?? FileTouch(path: path, added: 0, removed: 0, created: name.lowercased() == "write")
            t.added += added
            t.removed += removed
            if by[path] == nil { order.append(path) }
            by[path] = t
        }
        for e in segment {
            switch e.kind {
            case .toolEdit(_, let name, let path, let old, let new, let ok, _) where ok != false:
                let d = DiffLines.make(old: old, new: new)
                add(path, name, d.filter { $0.kind == .added }.count, d.filter { $0.kind == .removed }.count)
            case .toolDone(_, let name, let summary, true, _, let output, _) where AgentsModel.isEdit(name):
                let n = AgentsModel.lineCounts(output)
                add(summary, name, n.added, n.removed)
            default: break
            }
        }
        return order.compactMap { by[$0] }
    }

    /// The files each finished turn changed, by the seq of its end. `cache` keeps what was worked out before.
    @MainActor static func byTurnEnd(_ entries: [TranscriptEntry], cache: TurnChangeCache) -> [Int64: [FileTouch]] {
        var out: [Int64: [FileTouch]] = [:]
        var segment: [TranscriptEntry] = []
        for e in entries {
            if case .turnEnded = e.kind {
                let files = cache.by[e.seq] ?? touched(segment)
                cache.by[e.seq] = files
                if !files.isEmpty { out[e.seq] = files }
                segment = []
            } else {
                segment.append(e)
            }
        }
        return out
    }
}

@MainActor final class TurnChangeCache {
    var by: [Int64: [FileTouch]] = [:]
}

/// The changes card at the end of a turn that changed files (v6): "3 files changed +61 −3", Undo and Review ⇧⌘R, and a mono row
/// per file with its lines. Undo shows only when the Core can put files back.
struct ReviewCard: View {
    let files: [FileTouch]
    let branch: String?
    /// Puts the turn's files back; nil when the Core has no revert route for this session.
    var undo: (() -> Void)?
    let review: () -> Void
    static let shown = 8

    private var added: Int { files.reduce(0) { $0 + $1.added } }
    private var removed: Int { files.reduce(0) { $0 + $1.removed } }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text("\(files.count) \(files.count == 1 ? "file" : "files") changed").coreFont(size: ThreadText.ui, weight: .semibold)
                Text("+\(added)").foregroundStyle(ThreadInk.add).monospacedDigit()
                Text("−\(removed)").foregroundStyle(ThreadInk.del).monospacedDigit()
                Spacer(minLength: Space.s2)
                if let undo {
                    Button("Undo", action: undo).buttonStyle(CoreButtonStyle(.plain, size: .small))
                        .help("Put the files this turn changed back as they were")
                }
                Button("Review", action: review).buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    .environment(\.coreKeycap, SessionShortcut.review.label)
                    .help("Open the changes in the panel (\(SessionShortcut.review.label))")
            }
            .coreFont(size: ThreadText.ui)
            ForEach(files.prefix(Self.shown)) { row($0) }
            if files.count > Self.shown {
                Text("and \(files.count - Self.shown) more in the panel").coreFont(size: ThreadText.meta)
                    .foregroundStyle(ThreadInk.ink3).padding(.leading, Space.s2)
            }
        }
        .threadCard()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(files.count) files changed, \(added) added, \(removed) removed")
    }

    private func row(_ f: FileTouch) -> some View {
        Button(action: review) {
            HStack(spacing: Space.s2) {
                Text(PathWords.short(f.path)).coreFont(size: ThreadText.mono, design: .monospaced)
                    .foregroundStyle(ThreadInk.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Space.s2)
                Text("+\(f.added)").foregroundStyle(ThreadInk.add)
                Text("−\(f.removed)").foregroundStyle(ThreadInk.del)
            }
            .coreFont(size: ThreadText.mono, design: .monospaced).monospacedDigit()
            .padding(.horizontal, Space.s2).frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .help("Review \(f.path)")
    }
}
