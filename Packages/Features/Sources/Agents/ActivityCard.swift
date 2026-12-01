import CoreUI
import SwiftUI

/// What the tools did: calls, failures and tool time, then calls by kind with failures in red. With more than one
/// turn, a switch shows one turn at a time ("Turn 3") or all of them.
struct ActivityCard: View {
    let entries: [TranscriptEntry]
    /// The turn shown, from 1; nil is every turn.
    @State private var turn: Int?

    var body: some View {
        let turns = Self.turns(entries)
        let shown = turn.flatMap { $0 <= turns.count ? turns[$0 - 1] : nil } ?? entries
        let steps = shown.compactMap(ToolStep.init)
        let failed = steps.filter { $0.ok == false }.count
        let secs = Double(steps.compactMap(\.ms).reduce(0, +)) / 1000
        let kinds = ToolStep.Kind.allCases.map { k in (k, steps.filter { $0.kind == k }) }.filter { !$0.1.isEmpty }
        let top = max(kinds.map(\.1.count).max() ?? 1, 1)
        // The approved layout (panel v7): the label above the card with the totals at its right, then a bar per kind with
        // its failures in red at the end.
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack {
                Text("Activity").coreFont(size: 11.5, weight: .semibold)
                Spacer()
                Text("\(steps.count) \(steps.count == 1 ? "call" : "calls") · \(failed) failed · \(coreDecimal(secs, 1)) s")
                    .coreFont(size: 11.5).monospacedDigit()
            }
            .foregroundStyle(SessionInk.text2).padding(.horizontal, Space.s1).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Space.s2) {
                if turns.count > 1 {
                    CoreSelect(nil, selection: $turn, options: options(turns))
                        .help("Show the tools of one turn, or of all of them")
                }
                ForEach(kinds, id: \.0) { k, list in
                    let bad = list.filter { $0.ok == false }.count
                    HStack(spacing: Space.s3) {
                        Text(Self.name(k)).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                            .frame(width: 64, alignment: .leading)
                        GeometryReader { g in
                            HStack(spacing: 0) {
                                coreShape(Space.s1 / 2).fill(SessionInk.text2.opacity(0.55))
                                    .frame(width: g.size.width * CGFloat(list.count - bad) / CGFloat(top))
                                if bad > 0 {
                                    coreShape(Space.s1 / 2).fill(SessionInk.bad)
                                        .frame(width: g.size.width * CGFloat(bad) / CGFloat(top))
                                }
                            }
                        }
                        .frame(height: 4)
                        Text("\(list.count)").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                            .monospacedDigit().frame(width: 20, alignment: .trailing)
                    }
                    .help(bad > 0 ? "\(list.count) \(Self.name(k).lowercased()), \(bad) failed" : "")
                }
            }
            .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
            .background(SessionInk.card, in: coreShape(Radius.cardMac))
        }
    }

    private func options(_ turns: [[TranscriptEntry]]) -> [CoreSelectOption<Int?>] {
        let running = turns.last.map { !$0.contains(where: Self.ends) } ?? false
        return [CoreSelectOption(nil, "All turns")]
            + turns.indices.map { i in
                CoreSelectOption(i + 1, "Turn \(i + 1)" + (running && i == turns.count - 1 ? " · running" : ""))
            }
    }

    nonisolated static func ends(_ e: TranscriptEntry) -> Bool {
        if case .turnEnded = e.kind { true } else { false }
    }

    /// The transcript cut into turns, each ending at its "turn ended" entry. A running turn (tools after the last
    /// end) is the last one; an empty tail is not a turn.
    nonisolated static func turns(_ entries: [TranscriptEntry]) -> [[TranscriptEntry]] {
        var out: [[TranscriptEntry]] = []
        var now: [TranscriptEntry] = []
        for e in entries {
            now.append(e)
            if ends(e) {
                out.append(now)
                now = []
            }
        }
        if now.contains(where: { ToolStep($0) != nil }) { out.append(now) }
        return out
    }

    /// A finished turn's tokens (in and out), from the usage that closes it; nil while it runs.
    nonisolated static func tokens(_ turn: [TranscriptEntry]) -> Int64? {
        for e in turn.reversed() { if case .turnEnded(_, let t) = e.kind { return t } }
        return nil
    }

    static func name(_ k: ToolStep.Kind) -> String {
        switch k {
        case .read: "Read"
        case .search: "Search"
        case .edit: "Edit"
        case .command: "Commands"
        case .web: "Web"
        case .other: "Other"
        }
    }
}

extension Array {
    fileprivate subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
