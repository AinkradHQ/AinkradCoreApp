import CoreUI
import SwiftUI

/// What the transcript column draws: one entry, or a run of tool steps folded into one line (Ahmed, 2026-11-15: a run of
/// near-identical tool rows was the screen's loudest noise). A run keeps its first entry's seq, so a lone tool row that
/// gains a neighbour becomes a run without the column losing its place.
enum TranscriptItem: Identifiable, Equatable {
    case one(TranscriptEntry)
    case run([TranscriptEntry])
    /// The sub-AI sessions one turn started, side by side in one card.
    case subs([TranscriptEntry])

    var id: Int64 {
        switch self {
        case .one(let e): e.seq
        case .run(let es), .subs(let es): es[0].seq
        }
    }

    /// One turn's tool work is one run (v6: "Worked for 31 s · Read 3 files · edited 3"): every tool step between your message and
    /// the turn's end folds into one run standing where the first step was. Words and cards keep their order; helpers a turn
    /// started share one card.
    static func items(_ entries: [TranscriptEntry]) -> [TranscriptItem] {
        var out: [TranscriptItem] = []
        var seg: [TranscriptEntry] = []
        for e in entries {
            if case .user = e.kind {
                out += group(seg)
                seg = []
            }
            seg.append(e)
            if case .turnEnded = e.kind {
                out += group(seg)
                seg = []
            }
        }
        return out + group(seg)
    }

    private static func group(_ seg: [TranscriptEntry]) -> [TranscriptItem] {
        let steps = seg.filter { ToolStep($0) != nil }
        var out: [TranscriptItem] = []
        var placed = false
        for e in seg {
            if case .subAgent = e.kind {
                if case .subs(let list)? = out.last { out[out.count - 1] = .subs(list + [e]) } else { out.append(.subs([e])) }
            } else if ToolStep(e) != nil {
                if !placed { out.append(.run(steps)) }
                placed = true
            } else {
                out.append(.one(e))
            }
        }
        return out
    }
}

/// One tool step, as the run's summary counts it.
struct ToolStep {
    enum Kind: CaseIterable { case read, search, edit, command, web, other }
    let kind: Kind
    /// nil while it runs.
    let ok: Bool?
    let ms: Int?
    /// The command or path it acted on.
    var text = ""

    init?(_ e: TranscriptEntry) {
        if TurnSpecial.apart(e.kind) { return nil }
        switch e.kind {
        case .toolUse(_, let name, let summary):
            (kind, ok, ms, text) = (Self.kind(name), nil, nil, StepText.target(summary))
        case .toolDone(_, let name, let summary, let ok, _, _, let ms):
            (kind, self.ok, self.ms, text) = (Self.kind(name), ok, ms, StepText.target(summary))
        case .toolResult(_, let name, let ok, _, _, let ms):
            (kind, self.ok, self.ms) = (Self.kind(name ?? ""), ok, ms)
        case .toolEdit(_, _, let path, _, _, let ok, let ms):
            (kind, self.ok, self.ms, text) = (.edit, ok, ms, path)
        default: return nil
        }
    }

    static func kind(_ name: String) -> Kind {
        if CodeModeTool.of(name) == .run { return .command }
        if CodeModeTool.of(name) == .search { return .search }
        return switch name.lowercased() {
        case "read", "notebookread": .read
        case "glob", "grep", "ls": .search
        case "edit", "write", "multiedit", "notebookedit": .edit
        case "bash", "shell": .command
        case "webfetch", "websearch": .web
        default: .other
        }
    }

    /// "Read 3 files · edited 3 · ran the tests": the run's one line (v6).
    static func summary(_ steps: [ToolStep]) -> String {
        let parts: [String] = Kind.allCases.compactMap { k in
            let list = steps.filter { $0.kind == k }
            let n = list.count
            guard n > 0 else { return nil }
            return switch k {
            case .read: "read \(n) \(n == 1 ? "file" : "files")"
            case .search: "searched \(n) \(n == 1 ? "pattern" : "patterns")"
            case .edit: n == 1 ? "edited 1 file" : "edited \(n)"
            case .command:
                list.allSatisfy { $0.text.lowercased().contains("test") } ? "ran the tests" : "ran \(n) \(n == 1 ? "command" : "commands")"
            case .web: "looked up \(n) \(n == 1 ? "page" : "pages")"
            case .other: "used \(n) \(n == 1 ? "tool" : "tools")"
            }
        }
        let s = parts.joined(separator: " · ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// "Running 1 command": what is in flight on a run that has not finished.
    static func running(_ steps: [ToolStep]) -> String {
        let live = steps.filter { $0.ok == nil }
        let noun = live.allSatisfy { $0.kind == .command } ? "command" : "step"
        return "Running \(live.count) \(noun)\(live.count == 1 ? "" : "s")"
    }

    /// "1.2 s", "9 s", "1 min 50 s": the time a run of steps took.
    static func duration(ms: Int) -> String {
        ms < 10_000 ? (ms % 1000 == 0 ? "\(ms / 1000) s" : "\(coreDecimal(Double(ms) / 1000, 1)) s") : ConversationWords.took((ms + 500) / 1000)
    }

    /// The icon of a run's header: what it mostly did (changes first).
    static func symbol(_ steps: [ToolStep]) -> String {
        if steps.contains(where: { $0.kind == .edit }) { return "pencil" }
        if steps.contains(where: { $0.kind == .command }) { return "terminal" }
        if steps.contains(where: { $0.kind == .web }) { return "globe" }
        return "doc.text"
    }
}

/// One line of the transcript column, flat (a LazyVStack does not redraw a ForEach nested in its rows, 2026-11-15): an entry,
/// a run's header, or a step inside an open run. Headers take negative ids so they never meet an entry's seq.
struct ColumnRow: Identifiable {
    enum Kind {
        case entry(TranscriptEntry, inRun: Bool)
        case run([TranscriptEntry], open: Bool)
        case subs([TranscriptEntry])
    }
    let kind: Kind
    var id: Int64 {
        switch kind {
        case .entry(let e, _): e.seq
        case .run(let es, _), .subs(let es): -es[0].seq - 1
        }
    }

    /// The column's rows; `open` says whether a run (by its first seq) shows its steps.
    static func rows(_ items: [TranscriptItem], open: (Int64, [TranscriptEntry]) -> Bool) -> [ColumnRow] {
        var out: [ColumnRow] = []
        for item in items {
            switch item {
            case .one(let e): out.append(ColumnRow(kind: .entry(e, inRun: false)))
            case .run(let es):
                let o = open(es[0].seq, es)
                out.append(ColumnRow(kind: .run(es, open: o)))
                if o { out += es.map { ColumnRow(kind: .entry($0, inRun: true)) } }
            case .subs(let es): out.append(ColumnRow(kind: .subs(es)))
            }
        }
        return out
    }

    /// A run starts open while it works or when a step failed.
    static func openByDefault(_ es: [TranscriptEntry]) -> Bool {
        es.compactMap(ToolStep.init).contains { $0.ok != true }
    }
}

/// A turn's tool work as one folded line (v6): "› Worked for 31 s · Read 3 files · edited 3 · ran the tests"; while it works,
/// "› Working · 0:42 · Read 2 files · editing src/server/limits.ts". Open while it works or when a step failed; its steps follow
/// it in the column while it is open. ⌥⌘→ / ⌥⌘← open or fold every run at once.
struct ToolRunHeader: View {
    let entries: [TranscriptEntry]
    let open: Bool
    /// This run belongs to the turn in flight: it counts up and names the step now running.
    var live = false
    /// When the turn began, for the count-up.
    var since: Date?
    let toggle: () -> Void
    @Environment(\.sessionOver) private var over

    private var steps: [ToolStep] { entries.compactMap(ToolStep.init) }
    private var failed: Int { steps.filter { $0.ok == false }.count }
    private var working: Bool { !over && live }

    /// What the last unfinished step is doing: "editing src/server/limits.ts".
    private var current: String? {
        for e in entries.reversed() {
            switch e.kind {
            case .toolUse(_, let name, let summary):
                if let w = StepText.words(summary) { return w.prefix(1).lowercased() + w.dropFirst() }
                return [ToolCard.gerund(name), PathWords.short(summary)].filter { !$0.isEmpty }.joined(separator: " ")
            case .toolEdit(_, let name, let path, _, _, let ok, _) where ok == nil:
                return "\(ToolCard.gerund(name)) \(PathWords.short(path))"
            default: continue
            }
        }
        return nil
    }

    /// From the run's first step to its last one's end: "31 s".
    var worked: Int? {
        guard let first = entries.first else { return nil }
        let end = entries.map { $0.at.addingTimeInterval(Double(ToolStep($0)?.ms ?? 0) / 1000) }.max() ?? first.at
        return max(1, Int(end.timeIntervalSince(first.at).rounded()))
    }

    var body: some View {
        Group {
            if working {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let secs = Int(ctx.date.timeIntervalSince(since ?? entries.first?.at ?? ctx.date))
                    line(lead: "Working · \(coreClock(max(0, secs)))", rest: [ToolStep.summary(steps), current].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                }
            } else {
                line(
                    lead: worked.map { "Worked for \(ConversationWords.took($0))" } ?? "Worked", rest: ToolStep.summary(steps),
                    bad: failed > 0 ? "\(failed) failed" : "")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(open ? "Fold these steps (⌥⌘← folds them all)" : "Show each step (⌥⌘→ opens them all)")
        .accessibilityLabel(ToolStep.summary(steps))
    }

    private func line(lead: String, rest: String, bad: String = "") -> some View {
        FoldLine(open: open, lead: lead, rest: rest, bad: bad, toggle: toggle)
    }
}

/// The conversation's column: about 760 pt, centred, the same for the transcript and the composer.
enum ConversationColumn {
    static let width: CGFloat = 760
}

extension View {
    /// The conversation's reading column (Ahmed, 2026-11-15): prose stays a readable line long on a wide window, centred.
    func readingColumn() -> some View {
        frame(maxWidth: ConversationColumn.width).frame(maxWidth: .infinity)
    }
}
