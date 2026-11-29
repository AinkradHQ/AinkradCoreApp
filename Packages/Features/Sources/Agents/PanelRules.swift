import CoreUI
import Foundation
import SwiftUI

/// The side panel's pure rules (AI Sessions v5): how wide it is, when it opens by itself, which edits belong to "This Turn".
@MainActor enum PanelRules {
    /// The panel's width, and the least the conversation keeps beside it.
    static let width: CGFloat = 520
    static let minConversation: CGFloat = 560

    /// The pane (beside the sidebar) has room for the panel without squeezing the conversation under `minConversation`.
    static func fits(_ rest: CGFloat) -> Bool { rest >= width + minConversation + Space.s3 }

    /// How many turns have finished in the transcript.
    static func finishedTurns(_ entries: [TranscriptEntry]) -> Int {
        entries.reduce(0) { n, e in if case .turnEnded = e.kind { n + 1 } else { n } }
    }

    /// The panel opens by itself when exactly one more turn finished just now with file changes, while it is closed and
    /// there is room. A transcript loading its history changes the count by more than one, or by an old turn: it never opens.
    static func shouldAutoOpen(
        finishedBefore: Int, finishedNow: Int, age: TimeInterval, changed: Int, panelOpen: Bool, room: Bool
    ) -> Bool {
        finishedNow == finishedBefore + 1 && age < 120 && changed > 0 && !panelOpen && room
    }

    /// The entries of the turn the Changes tab calls "This Turn": the running one when it has edited something, else the
    /// last finished one.
    static func turnSlice(_ entries: [TranscriptEntry]) -> ArraySlice<TranscriptEntry> {
        let ends = entries.indices.filter { if case .turnEnded = entries[$0].kind { true } else { false } }
        guard let last = ends.last else { return entries[...] }
        let tail = entries[(last + 1)...]
        if !edited(tail).isEmpty { return tail }
        let from = ends.count >= 2 ? ends[ends.count - 2] + 1 : 0
        return entries[from...last]
    }

    /// The paths edited in these entries, each once, in order (the same edits the model's files list counts).
    static func edited(_ entries: ArraySlice<TranscriptEntry>) -> [String] {
        touches(entries).map(\.path)
    }

    /// The files these entries touched, with the lines each added and removed.
    static func touches(_ entries: ArraySlice<TranscriptEntry>) -> [FileTouch] {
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
        for e in entries {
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

    /// One file's diff across these entries.
    static func diff(_ entries: ArraySlice<TranscriptEntry>, path: String) -> [DiffLine] {
        var out: [DiffLine] = []
        for e in entries {
            if case .toolEdit(_, _, let p, let old, let new, let ok, _) = e.kind, p == path, ok != false {
                out += DiffLines.make(old: old, new: new).map {
                    DiffLine(id: out.count + $0.id, kind: $0.kind, number: $0.number, text: $0.text)
                }
            }
        }
        return out
    }

    /// The tab a key opens: ⌥⌘1 to ⌥⌘4.
    static func tab(forDigit d: Int) -> PanelTab? { PanelTab.allCases.indices.contains(d - 1) ? PanelTab.allCases[d - 1] : nil }
}

/// What the Changes tab lists. Uncommitted needs the Core's git routes.
enum ChangeScope: String, CaseIterable, Sendable {
    case thisTurn, all, uncommitted

    var title: String {
        switch self {
        case .thisTurn: "This Turn"
        case .all: "All Changes"
        case .uncommitted: "Uncommitted"
        }
    }

    /// Why the scope is off, or nil when its data exists.
    var unavailable: String? { self == .uncommitted ? GitRoutes.why : nil }
}
