import Foundation

/// The All AI Sessions table: which columns fit, and the words and sums in it. Pure, so it is tested without a view.
enum SessionTable {
    enum Column: CaseIterable { case tool, runner, time, started }

    /// Widths shared by the head and every row so the columns line up.
    static let project: CGFloat = 150
    static let state: CGFloat = 132
    static let cost: CGFloat = 64
    static let gap: CGFloat = 12
    static let titleMin: CGFloat = 220

    static func width(_ c: Column) -> CGFloat {
        switch c {
        case .tool: 108
        case .runner: 100
        case .time: 72
        case .started: 84
        }
    }

    /// The optional columns that fit in `available` points. They drop from the right in a fixed order (Started, Time,
    /// Runner, Tool) so the title is never squeezed: one that does not fit takes every later one with it.
    static func visible(width available: CGFloat) -> [Column] {
        var used = titleMin + project + state + cost + gap * 3
        var out: [Column] = []
        for c in [Column.tool, .runner, .time, .started] {
            used += width(c) + gap
            guard used <= available else { break }
            out.append(c)
        }
        return out
    }

    /// Needs You (an approval waits) first, then the most recent activity.
    static func ordered(_ rows: [AgentSessionInfo], needsYou: Set<String>) -> [AgentSessionInfo] {
        rows.sorted {
            let (a, b) = (needsYou.contains($0.id), needsYou.contains($1.id))
            return a != b ? a : $0.updatedAt > $1.updatedAt
        }
    }

    /// "4m 12s", "12m", "41s", "1h 05m": from the start to the last activity (the end, or now while it runs).
    static func duration(_ s: AgentSessionInfo, now: Date) -> String {
        let end = s.endedAt ?? (s.live ? now : s.updatedAt)
        let t = max(0, Int(end.timeIntervalSince(s.createdAt)))
        if t >= 3600 { return "\(t / 3600)h " + String(format: "%02dm", t % 3600 / 60) }
        if t >= 60 { return t % 60 == 0 ? "\(t / 60)m" : "\(t / 60)m " + String(format: "%02ds", t % 60) }
        return "\(t)s"
    }

    /// "Now", "3 min", "2 h", "Yesterday", "Mon", "Nov 24".
    static func started(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 45 { return "Now" }
        if s < 3600 { return "\(max(1, s / 60)) min" }
        if s < 86400 { return "\(s / 3600) h" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now))
            .day ?? 0
        if days <= 1 { return "Yesterday" }
        if days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    struct Totals: Equatable {
        /// Spend of the AI sessions started today / this month; nil when the loaded sessions do not reach back that far.
        var today: Int64?
        var month: Int64?
        /// Spend per tool over the rows shown, biggest first.
        var perTool: [(tool: String, micros: Int64)]
        static func == (a: Totals, b: Totals) -> Bool {
            a.today == b.today && a.month == b.month && a.perTool.map(\.tool) == b.perTool.map(\.tool)
                && a.perTool.map(\.micros) == b.perTool.map(\.micros)
        }
    }

    /// Sums from what is loaded. A window is only reported when the loaded sessions cover it (all are loaded, or the oldest
    /// one is from before it), so a figure is never a silent undercount.
    static func totals(
        all: [AgentSessionInfo], shown: [AgentSessionInfo], hasMore: Bool, now: Date, calendar: Calendar = .current
    ) -> Totals {
        let cost: (AgentSessionInfo) -> Int64 = { $0.usage?.costMicros ?? 0 }
        let dayStart = calendar.startOfDay(for: now)
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? dayStart
        let oldest = all.map(\.createdAt).min()
        func covered(_ from: Date) -> Bool { !hasMore || (oldest.map { $0 < from } ?? false) }
        func sum(_ from: Date) -> Int64 { all.filter { $0.createdAt >= from }.reduce(0) { $0 + cost($1) } }
        var per: [String: Int64] = [:]
        for s in shown { per[AgentWords.toolName(s.harness), default: 0] += cost(s) }
        return Totals(
            today: covered(dayStart) ? sum(dayStart) : nil, month: covered(monthStart) ? sum(monthStart) : nil,
            perTool: per.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.micros > $1.micros })
    }
}
