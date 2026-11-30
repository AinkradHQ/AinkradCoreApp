import Foundation

/// The mockup's date groups of the sidebar.
enum SidebarDay: Int, CaseIterable {
    case today, yesterday, thisWeek, earlier

    var title: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .thisWeek: "This week"
        case .earlier: "Earlier"
        }
    }
}

struct DayGroup: Identifiable, Equatable {
    let day: SidebarDay
    let rows: [AgentSessionInfo]
    var id: Int { day.rawValue }
}

/// The state square's look: the mockup's `st` classes.
enum SidebarKind: Equatable { case run, needs, turn, done, fail, hollow }

/// The date grouping, the empty-session rule, the state words and ages of the sidebar: pure, so tested without a Core.
enum SidebarGroups {
    /// Sessions older than this many days sit behind "N older sessions" (a live one never does).
    static let olderDays = 14

    /// Today, Yesterday, This week (2 to 7 days), Earlier (8 to 14), newest first in each. Older ones are counted, and join
    /// Earlier when `showOlder` is on. A live session is never older.
    static func byDay(
        _ rows: [AgentSessionInfo], now: Date = Date(), calendar: Calendar = .current, showOlder: Bool = false
    ) -> (groups: [DayGroup], older: Int) {
        var by: [SidebarDay: [AgentSessionInfo]] = [:]
        var older = 0
        for s in rows {
            let days = calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: s.updatedAt), to: calendar.startOfDay(for: now)
            ).day ?? 0
            let day: SidebarDay
            switch days {
            case ...0: day = .today
            case 1: day = .yesterday
            case 2...7: day = .thisWeek
            default:
                if s.live || days <= olderDays || showOlder { day = .earlier } else { older += 1; continue }
            }
            by[day, default: []].append(s)
        }
        let groups = SidebarDay.allCases.compactMap { d in
            by[d].map { DayGroup(day: d, rows: $0.sorted { $0.updatedAt > $1.updatedAt }) }
        }
        return (groups, older)
    }

    /// An empty session: no message was ever said (no Core title, and no first message found) and it is over or waiting for
    /// one. `looked` says the first message was searched for.
    static func nothingSaid(_ s: AgentSessionInfo, titled: Bool, looked: Bool) -> Bool {
        !titled && looked && (s.over || s.idle)
    }

    /// Unread: it needs you, or it failed, and it is not the one open.
    static func unread(_ kind: SidebarKind, open: Bool) -> Bool { !open && (kind == .needs || kind == .fail) }

    /// The state word and square, in the mockup's words.
    static func stateWord(_ s: AgentSessionInfo, waiting: Bool) -> (word: String, kind: SidebarKind) {
        if waiting { return ("Needs you", .needs) }
        switch s.state {
        case .starting: return ("Starting", .hollow)
        case .running: return ("Working", .run)
        case .waiting: return ("Your turn", .turn)
        case .interrupted: return ("Resuming", .hollow)
        case .lost: return ("Lost", .fail)
        case .ended, .unknown:
            if s.stoppedByBudget { return ("Budget reached", .hollow) }
            switch s.outcome {
            case .failed?: return ("Failed", .fail)
            case .lost?: return ("Lost", .fail)
            case .stalled?: return ("Stalled", .needs)
            case .tokenCap?: return ("Token cap", .hollow)
            case .cancelled?: return ("Stopped", .hollow)
            default: return ("Done", .done)
            }
        }
    }

    /// "now", "2m", "3h", "Yesterday", "Mon", then the date ("Nov 12").
    static func shortAge(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 45 { return "now" }
        if s < 3600 { return "\(max(1, s / 60))m" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "\(s / 3600)h" }
        if days == 1 { return "Yesterday" }
        if days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
