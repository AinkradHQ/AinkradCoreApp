import Foundation

/// One project's sessions in the sidebar, with the most urgent one (needs you beats running) for the group's status square.
struct ProjectGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let rows: [AgentSessionInfo]
    /// The session that is most urgent: waiting on an approval, else running. Nil when none is.
    let urgent: AgentSessionInfo?
    var count: Int { rows.count }
}

/// The By Project grouping, the Needs You list, the Active filter and the fold state: pure, so tested without a Core.
enum SidebarGroups {
    static let noProject = "No Project"
    static let noProjectID = "none"

    /// A group per Core project (`projectID`), the sessions with none under "No Project", last. The groups with something urgent
    /// come first (needs you, then running), then the most recently active; inside a group the same order.
    static func byProject(_ rows: [AgentSessionInfo], names: [Int64: String], needsYou: Set<String>)
        -> [ProjectGroup]
    {
        func rank(_ s: AgentSessionInfo) -> Int { needsYou.contains(s.id) ? 2 : (s.live && !s.idle ? 1 : 0) }
        func order(_ a: AgentSessionInfo, _ b: AgentSessionInfo) -> Bool {
            rank(a) != rank(b) ? rank(a) > rank(b) : a.updatedAt > b.updatedAt
        }
        var by: [String: [AgentSessionInfo]] = [:]
        var firstSeen: [String] = []
        for s in rows {
            let key = s.projectID.map { "p:\($0)" } ?? noProjectID
            if by[key] == nil { firstSeen.append(key) }
            by[key, default: []].append(s)
        }
        let groups = firstSeen.map { key -> ProjectGroup in
            let sorted = by[key, default: []].sorted(by: order)
            let name: String =
                key == noProjectID
                ? noProject : (sorted[0].projectID.flatMap { names[$0] } ?? sorted[0].project ?? "Unnamed Project")
            let top = sorted.first.flatMap { rank($0) > 0 ? $0 : nil }
            return ProjectGroup(id: key, name: name, rows: sorted, urgent: top)
        }
        return groups.sorted {
            if ($0.id == noProjectID) != ($1.id == noProjectID) { return $1.id == noProjectID }
            let (a, b) = ($0.urgent.map(rank) ?? 0, $1.urgent.map(rank) ?? 0)
            if a != b { return a > b }
            return ($0.rows.first?.updatedAt ?? .distantPast) > ($1.rows.first?.updatedAt ?? .distantPast)
        }
    }

    // MARK: fold state, kept as one comma-separated string of the folded group ids (AppStorage)

    static func isFolded(_ raw: String, _ id: String) -> Bool { raw.split(separator: ",").contains { $0 == id } }

    static func toggled(_ raw: String, _ id: String) -> String {
        var ids = raw.split(separator: ",").map(String.init)
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
        return ids.joined(separator: ",")
    }
}

// MARK: Needs You, Active, lines

/// The state square's look: the mockup's `sq` classes.
enum SidebarKind: Equatable { case run, needs, turn, done, fail, hollow }

/// One flat line of the sidebar list (a lazy column does not redraw a list nested in its rows).
enum SidebarLine: Identifiable, Equatable {
    case project(ProjectGroup)
    case session(AgentSessionInfo)
    case more(group: String, count: Int)

    var id: String {
        switch self {
        case .project(let g): "g:\(g.id)"
        case .session(let s): s.id
        case .more(let g, _): "m:\(g)"
        }
    }
}

extension SidebarGroups {
    /// Sessions shown under a project before "Show N More".
    static let cap = 12
    /// A project is Active while it has a live session or one touched within this many days.
    static let recentDays = 7

    /// The sessions waiting on an approval, newest first.
    static func needsYouRows(_ rows: [AgentSessionInfo], needsYou: Set<String>) -> [AgentSessionInfo] {
        rows.filter { needsYou.contains($0.id) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func isRecent(_ s: AgentSessionInfo, now: Date) -> Bool {
        s.live || now.timeIntervalSince(s.updatedAt) < Double(recentDays) * 86400
    }

    /// The list under "Projects": a header per project, its rows unless folded (rows waiting on you live in Needs You), and
    /// "Show N More" past `cap`. `activeOnly` drops projects with nothing live or recent, and hides a shown project's old rows.
    static func lines(
        _ groups: [ProjectGroup], needsYou: Set<String>, folded: String, activeOnly: Bool, expanded: Set<String>,
        now: Date = Date()
    ) -> [SidebarLine] {
        var out: [SidebarLine] = []
        for g in groups {
            if activeOnly && !g.rows.contains(where: { isRecent($0, now: now) }) { continue }
            out.append(.project(g))
            if isFolded(folded, g.id) { continue }
            let rows = g.rows.filter { !needsYou.contains($0.id) && (!activeOnly || isRecent($0, now: now)) }
            let shown = expanded.contains(g.id) ? rows : Array(rows.prefix(cap))
            out += shown.map { .session($0) }
            if rows.count > shown.count { out.append(.more(group: g.id, count: rows.count - shown.count)) }
        }
        return out
    }

    /// The state word and square, in the mockup's words.
    static func stateWord(_ s: AgentSessionInfo, waiting: Bool) -> (word: String, kind: SidebarKind) {
        if waiting { return ("Needs You", .needs) }
        switch s.state {
        case .starting: return ("Starting", .hollow)
        case .running: return ("Running", .run)
        case .waiting: return ("Your Turn", .turn)
        case .interrupted: return ("Resuming", .hollow)
        case .lost: return ("Lost", .fail)
        case .ended, .unknown:
            if s.stoppedByBudget { return ("Budget Reached", .hollow) }
            switch s.outcome {
            case .failed?: return ("Failed", .fail)
            case .lost?: return ("Lost", .fail)
            case .stalled?: return ("Stalled", .needs)
            case .tokenCap?: return ("Token Cap", .hollow)
            case .cancelled?: return ("Stopped", .hollow)
            default: return ("Done", .done)
            }
        }
    }

    /// "now", "3 min", "1 h", "2 d", then the date ("Nov 12").
    static func shortAge(_ date: Date, now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(date))
        if s < 45 { return "Now" }
        if s < 3600 { return "\(max(1, s / 60)) min" }
        if s < 86400 { return "\(s / 3600) h" }
        if s < 7 * 86400 { return "\(s / 86400) d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
