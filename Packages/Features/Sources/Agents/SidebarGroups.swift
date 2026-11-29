import Foundation

/// How the conversation's sidebar groups the AI sessions: by the Core project each belongs to, or by what needs you.
enum SidebarGrouping: String, CaseIterable, Sendable {
    case project, status

    var title: String { self == .project ? "By Project" : "By Status" }
}

/// One project's sessions in the sidebar, with the most urgent one (needs you beats running) for the group's status square.
struct ProjectGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let rows: [AgentSessionInfo]
    /// The session that is most urgent: waiting on an approval, else running. Nil when none is.
    let urgent: AgentSessionInfo?
    var count: Int { rows.count }
}

/// The By Project grouping and the fold state, pure so they are tested without a Core.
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
