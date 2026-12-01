import Foundation

/// One entry of a session's folder.
public struct FolderEntry: Equatable, Sendable, Identifiable {
    public var name: String
    public var dir: Bool
    public var size: Int64?
    public var id: String { name }
    public init(name: String, dir: Bool, size: Int64? = nil) {
        self.name = name
        self.dir = dir
        self.size = size
    }
}

/// One directory level of a session's folder (the Core lists a level at a time, capped).
public struct FolderListing: Equatable, Sendable {
    public var dir: String
    public var entries: [FolderEntry]
    public var truncated: Bool
    /// Why the folder could not be listed, in words; nil when it was.
    public var failure: String?
    public init(dir: String, entries: [FolderEntry], truncated: Bool = false, failure: String? = nil) {
        self.failure = failure
        self.dir = dir
        self.entries = entries
        self.truncated = truncated
    }
}

/// One git repo of a session's folder and where it stands, as its runner reads it (Core API 115).
public struct RepoGitState: Equatable, Sendable {
    /// The repo's folder inside the session's folder; empty when the folder itself is the repo.
    public var dir: String
    public var branch: String?
    public var upstream: String?
    public var ahead: Int?
    public var behind: Int?
    /// Tracked files changed, and files git does not track yet.
    public var changed: Int
    public var untracked: Int
    /// The runner would not read it safely.
    public var unreadable: Bool
    public init(
        dir: String, branch: String? = nil, upstream: String? = nil, ahead: Int? = nil, behind: Int? = nil,
        changed: Int = 0, untracked: Int = 0, unreadable: Bool = false
    ) {
        self.dir = dir
        self.branch = branch
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.changed = changed
        self.untracked = untracked
        self.unreadable = unreadable
    }

    /// Uncommitted work: changed or new files.
    public var uncommitted: Int { changed + untracked }
    /// Work not yet committed or not yet pushed.
    public var hasWork: Bool { uncommitted > 0 || (ahead ?? 0) > 0 }
    /// "Branch ainkrad/x, tracking origin/ainkrad/x": the heading's tooltip.
    public var `where`: String {
        guard let branch else { return "Detached HEAD" }
        return "Branch \(branch)" + (upstream.map { ", tracking \($0)" } ?? "")
    }

    /// "3 uncommitted · 2 unpushed", "Not pushed", "Clean", or "Can't read": what the repo heading says.
    public var words: String {
        if unreadable { return "Can't read" }
        var parts: [String] = []
        if uncommitted > 0 { parts.append("\(uncommitted) uncommitted") }
        if let ahead, ahead > 0 { parts.append("\(ahead) unpushed") }
        if upstream == nil && branch != nil { parts.append("Not pushed") }
        if let behind, behind > 0 { parts.append("\(behind) behind") }
        return parts.isEmpty ? "Clean" : parts.joined(separator: " · ")
    }
}
