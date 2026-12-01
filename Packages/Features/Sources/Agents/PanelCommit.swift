import CoreUI
import SwiftUI

/// "feat/x · 3 files changed": the branch the AI session works on, and how many files it changed. Whether they are committed is
/// the Core's git routes to say (coming), so the line does not claim it.
struct BranchLine: View {
    let session: AgentSessionInfo
    let count: Int
    @Environment(\.corePalette) private var palette

    var body: some View {
        HStack(spacing: Space.s2) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(palette.text2).accessibilityHidden(true)
            Text(session.branch.map(BranchWords.friendly) ?? "No branch").coreFont(size: MacTextSize.body, weight: .semibold)
                .lineLimit(1).truncationMode(.middle)
            Text(count == 1 ? "1 file changed" : "\(count) files changed").coreFont(size: MacTextSize.meta)
                .foregroundStyle(palette.text2).fixedSize()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.s1)
        .help(session.branch ?? "This AI session works in a fresh folder, not on a branch.")
    }
}

/// This Turn / All Changes / Uncommitted, then "N of M reviewed" with Revert All… and Accept All ⇧A. A scope with no data is
/// off and says why in its tooltip.
struct ScopeBar: View {
    @Binding var scope: ChangeScope
    let reviewed: Int
    let total: Int
    let acceptAll: () -> Void
    let revertAll: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        // One row, as the mockup: the scope, then the count and the bulk actions only when there is something to review.
        HStack(spacing: Space.s2) {
            CoreSegmented(
                "Changes",
                segments: ChangeScope.shown.filter { $0.unavailable == nil }.map { CoreSegment($0, $0.title) },
                selection: $scope, compact: true
            )
            .fixedSize()
            Spacer(minLength: 0)
            if total > 0 {
                Text("\(reviewed) of \(total) reviewed").coreFont(size: MacTextSize.meta).monospacedDigit()
                    .foregroundStyle(palette.text2).fixedSize()
                Button("Revert All…", action: revertAll).buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .fixedSize().help("Put every listed file back")
                Button("Accept All", action: acceptAll).buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    .environment(\.coreKeycap, "⇧A").fixedSize().help("Mark every listed file as reviewed (⇧A)")
            }
        }
    }
}

/// The commit box at the foot of Changes: a message, Commit, Push and Commit and Open PR. Until the Core can commit by itself
/// (its git routes), each is sent to the AI as a request, and the box says so.
struct CommitBox: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @State private var message = ""

    var body: some View {
        let words = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = words.isEmpty ? model.title(session) : words
        let can = model.canWrite(session)
        VStack(alignment: .leading, spacing: Space.s2) {
            CoreTextField("", placeholder: model.title(session), text: $message)
            HStack(spacing: Space.s2) {
                Button("Commit") { ask("Commit the changes with the message \"\(title)\".") }
                    .buttonStyle(CoreButtonStyle(.secondary, size: .small)).help(
                        "Ask the AI to commit with this message")
                Button("Push") { ask("Push the branch.") }.buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help("Ask the AI to push the branch")
                Spacer(minLength: 0)
                Button("Commit and Open PR") {
                    ask("Commit the changes with the message \"\(title)\", push the branch and open a pull request.")
                }
                .buttonStyle(CoreButtonStyle(.prominent, size: .small)).help("Ask the AI to commit, push and open a PR")
            }
            .disabled(!can)
            Text(
                can
                    ? "Asked of \(AgentWords.toolName(session.harness)) until the Core can commit by itself."
                    : "This AI session takes no messages now."
            )
            .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
        }
        .padding(Space.s3).background(SessionInk.card, in: coreShape(Radius.cardMac))
    }

    private func ask(_ text: String) {
        message = ""
        Task { await model.say(session.id, text) }
    }
}

/// "3 files +61 −3" over one bar: each file a segment as wide as its lines changed, added in green, removed in red.
struct ChangeSummary: View {
    let files: [FileTouch]

    var body: some View {
        let added = files.map(\.added).reduce(0, +)
        let removed = files.map(\.removed).reduce(0, +)
        let total = CGFloat(max(added + removed, 1))
        VStack(alignment: .leading, spacing: Space.s1 + 2) {
            HStack(spacing: Space.s2) {
                Text(files.count == 1 ? "1 file" : "\(files.count) files").foregroundStyle(SessionInk.text2)
                Text("+\(added)").foregroundStyle(ThreadInk.add)
                Text("−\(removed)").foregroundStyle(ThreadInk.del)
            }
            .coreFont(size: MacTextSize.meta).monospacedDigit()
            GeometryReader { g in
                let free = max(g.size.width - CGFloat(files.count * 2) * 2, 0)
                HStack(spacing: 2) {
                    ForEach(files) { f in
                        if f.added > 0 {
                            coreShape(2).fill(ThreadInk.add.opacity(0.8)).frame(width: free * CGFloat(f.added) / total)
                                .help("\(f.path) +\(f.added)")
                        }
                        if f.removed > 0 {
                            coreShape(2).fill(ThreadInk.del.opacity(0.8))
                                .frame(width: free * CGFloat(f.removed) / total).help("\(f.path) −\(f.removed)")
                        }
                    }
                }
            }
            .frame(height: 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(files.count) files, \(added) lines added, \(removed) removed")
        }
        .padding(.horizontal, Space.s1)
    }
}

/// A project's session works in several repos side by side, one folder each (`AgentSessionInfo.repos`): its changes,
/// filed under the repo whose folder holds them, in the repos' order. A path under no repo folder goes last, with no repo.
enum RepoGroups {
    struct Group: Identifiable {
        let repo: String?
        var files: [FileTouch]
        var id: String { repo ?? "" }
        var added: Int { files.map(\.added).reduce(0, +) }
        var removed: Int { files.map(\.removed).reduce(0, +) }
    }

    static func split(_ files: [FileTouch], repos: [String]) -> [Group] {
        guard !repos.isEmpty else { return [Group(repo: nil, files: files)] }
        var by: [String?: [FileTouch]] = [:]
        for f in files { by[repo(of: f.path, in: repos), default: []].append(f) }
        return (repos.map(Optional.some) + [nil]).compactMap { r in by[r].map { Group(repo: r, files: $0) } }
    }

    /// The repos with uncommitted or unpushed git work and no file among `touched`, in the project's order.
    static func quietWork(_ git: [String: RepoGitState], touched: [FileTouch], repos: [String]) -> [RepoGitState] {
        let seen = Set(touched.compactMap { repo(of: $0.path, in: repos) })
        return repos.compactMap { git[$0] }.filter { !seen.contains($0.dir) && $0.hasWork }
    }

    /// The repo whose folder is a component of `path` ("api/src/a.rs", "/…/0/api/src/a.rs").
    static func repo(of path: String, in repos: [String]) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        return parts.dropLast().first { repos.contains($0) }
    }
}
