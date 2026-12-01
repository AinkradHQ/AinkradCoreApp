import AppKit
import CoreUI
import SwiftUI

/// Where a new session works, chosen before its first message (Ahmed, 2026-12-01): a narrower tray tucked under the New
/// Session field, with the project, the folder or repo, the branch and the runner as quiet menus, and Options… at its end.
/// Each menu offers what was used lately; "…" items type a new one in the tray itself. Nothing reaches the Core until Send.
struct DraftTray: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @State private var editing: Field?
    @State private var text = ""
    @FocusState private var focus: Bool

    enum Field { case repo, branch }

    var body: some View {
        Group {
            if let editing { editor(editing) } else { chips }
        }
        .padding(.horizontal, Space.s2).frame(minHeight: 38)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            UnevenRoundedRectangle(bottomLeadingRadius: Radius.cardMac, bottomTrailingRadius: Radius.cardMac)
                .fill(ThreadInk.code)
        )
        .padding(.horizontal, Space.s4)
    }

    // MARK: chips

    private var chips: some View {
        HStack(spacing: Space.s1) {
            // Each menu as wide as its value: they sit together at the left, Options… at the right.
            if !model.projectNames.isEmpty { project.fixedSize() }
            if session.projectID == nil { repo.fixedSize() }
            if session.projectID != nil || session.repo != nil { branch.fixedSize() }
            runner.fixedSize()
            Spacer(minLength: Space.s2)
            Button("Options…") { model.openNewSession(advanced: true) }
                .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "⌥↩")
                .keyboardShortcut(.return, modifiers: .option)
                .help("Choose the tool, model, account order and budget too (⌥↩)")
        }
    }

    private var project: some View {
        let names = model.projectNames.sorted {
            $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending
        }
        let items =
            [
                CoreDropdownItem("No Project", checked: session.projectID == nil) {
                    model.editDraft { $0.projectID = nil }
                }
            ]
            + names.map { id, name in
                CoreDropdownItem(name, checked: session.projectID == id) {
                    model.editDraft {
                        $0.projectID = id
                        $0.project = nil
                        $0.repo = nil
                        $0.branch = nil
                    }
                }
            }
        return CoreDropdown(items: items) {
            TrayChip(
                symbol: "square.grid.2x2", title: session.projectID.flatMap { model.projectNames[$0] } ?? "No Project",
                quiet: session.projectID == nil)
        }
        .help("A Core project: the Core builds the session's workspace from its repos")
    }

    /// The repo the session works in. The Core clones it on the runner, so it takes an https or ssh URL, never a local
    /// path (2026-12-01: a short name sent from here was refused as "workspace or policy does not have its shape").
    private var repo: some View {
        let items =
            [
                CoreDropdownItem("Fresh Folder", symbol: "sparkles", checked: session.repo == nil) { setRepo(nil) }
            ]
            + recentRepos.map { url in
                CoreDropdownItem(
                    LiveAgentsAPI.projectName(url), symbol: "clock", checked: session.repo == url,
                    note: RepoRules.host(url)
                ) { setRepo(url) }
            }
            + [CoreDropdownItem("Other Repo…", symbol: "link") { edit(.repo) }]
        return CoreDropdown(items: items) {
            TrayChip(
                symbol: session.repo == nil ? "folder" : "shippingbox", title: session.project ?? "Fresh Folder",
                quiet: session.repo == nil)
        }
        .help(session.repo ?? "Works in a new, empty folder on the runner")
    }

    private func setRepo(_ url: String?) {
        model.editDraft {
            $0.repo = url
            $0.project = url.map(LiveAgentsAPI.projectName)
            $0.branch = nil
        }
    }

    private var branch: some View {
        let items =
            [
                CoreDropdownItem("New Worktree", symbol: "plus.square.on.square", checked: session.branch == nil) {
                    model.editDraft { $0.branch = nil }
                }
            ]
            + recentBranches.map { b in
                CoreDropdownItem(b, symbol: "clock", checked: session.branch == b) { model.editDraft { $0.branch = b } }
            }
            + [CoreDropdownItem("Name a Branch…", symbol: "arrow.triangle.branch") { edit(.branch) }]
        return CoreDropdown(items: items) {
            TrayChip(
                symbol: "arrow.triangle.branch", title: session.branch ?? "New Worktree", quiet: session.branch == nil)
        }
        .help("Works in its own copy of the repo, so your checkout stays as it is")
    }

    private var runner: some View {
        let items = model.runners.map { r in
            CoreDropdownItem(
                r.name, symbol: "server.rack", enabled: r.online && !r.full, checked: session.runner == r.id,
                note: !r.online
                    ? "offline" : r.full ? "full" : r.capacity.map { "\(r.load) of \($0) busy" }
            ) { model.editDraft { $0.runner = r.id } }
        }
        return CoreDropdown(items: items) {
            TrayChip(symbol: "server.rack", title: model.runnerName(session.runner), quiet: false)
        }
        .help("The runner the session works on")
    }

    // MARK: typing a new one

    private func editor(_ field: Field) -> some View {
        let why = problem(field)
        return HStack(spacing: Space.s2) {
            Image(systemName: field == .repo ? "link" : "arrow.triangle.branch").foregroundStyle(ThreadInk.ink2)
                .accessibilityHidden(true)
            TextField(
                field == .repo ? "https://github.com/org/repo or git@host:org/repo" : "feat/my-branch", text: $text
            )
            .textFieldStyle(.plain).coreFont(size: MacTextSize.body, design: .monospaced).focused($focus)
            .onSubmit { use(field) }
            .onKeyPress(.escape) {
                editing = nil
                return .handled
            }
            if let why, !text.isEmpty {
                Text(why).coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.bad).lineLimit(1).fixedSize()
            }
            Button("Use") { use(field) }.buttonStyle(CoreButtonStyle(.secondary, size: .small))
                .environment(\.coreKeycap, "⏎").disabled(why != nil)
            Button("Cancel") { editing = nil }.buttonStyle(CoreButtonStyle(.plain, size: .small))
                .environment(\.coreKeycap, "esc")
        }
        .onAppear { focus = true }
    }

    private func problem(_ field: Field) -> String? {
        let v = text.trimmingCharacters(in: .whitespaces)
        return field == .repo ? RepoRules.urlProblem(v) : RepoRules.branchProblem(v)
    }

    private func edit(_ field: Field) {
        text = (field == .repo ? session.repo : session.branch) ?? ""
        editing = field
    }

    private func use(_ field: Field) {
        guard problem(field) == nil else { return }
        let v = text.trimmingCharacters(in: .whitespaces)
        if field == .repo { setRepo(v) } else { model.editDraft { $0.branch = v } }
        editing = nil
    }

    // MARK: recents

    /// Repos the latest sessions worked in, newest first (their URLs, as the Core has them).
    private var recentRepos: [String] {
        var seen = Set<String>()
        return model.sessions.items.sorted { $0.updatedAt > $1.updatedAt }.compactMap(\.repo)
            .filter { RepoRules.urlProblem($0) == nil && seen.insert($0).inserted }.prefix(6).map { $0 }
    }

    /// Branches used in the chosen repo or project lately.
    private var recentBranches: [String] {
        var seen = Set<String>()
        return model.sessions.items
            .filter { session.projectID != nil ? $0.projectID == session.projectID : $0.repo == session.repo }
            .sorted { $0.updatedAt > $1.updatedAt }.compactMap(\.branch)
            .filter { RepoRules.branchProblem($0) == nil && seen.insert($0).inserted }.prefix(6).map { $0 }
    }
}

/// The Core's rules for a session's repo and branch (`ainkrad_proto::runner::workspace`), checked here so a bad one is
/// said where it is typed instead of coming back as "workspace or policy does not have its shape".
enum RepoRules {
    static func urlProblem(_ url: String) -> String? {
        if url.isEmpty { return "Type the repo's URL" }
        if url.hasPrefix("-") || url.count > 2048 || url.contains(where: { $0.isWhitespace || "?#'".contains($0) }) {
            return "Not a repo URL"
        }
        let lower = url.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("ssh://") {
            let authority = url.components(separatedBy: "://")[1].split(separator: "/").first.map(String.init) ?? ""
            let host = authority.split(separator: "@").last.map(String.init) ?? ""
            if host.isEmpty { return "The URL has no host" }
            if lower.hasPrefix("https://") && authority.contains("@") { return "No credentials in the URL" }
            return nil
        }
        // scp form: user@host:path
        let parts = url.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[0].contains("@"), !parts[0].contains("/"), !parts[1].isEmpty,
            parts[0].split(separator: "@", omittingEmptySubsequences: false).allSatisfy({ s in
                !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
            })
        {
            return nil
        }
        return "Use an https or ssh URL; local folders can't be used"
    }

    static func branchProblem(_ name: String) -> String? {
        let ok =
            !name.isEmpty && name.count <= 256 && !name.hasPrefix("-") && !name.hasPrefix("/") && !name.contains("..")
            && !name.contains("//") && !name.contains("@{") && !name.hasSuffix("/") && !name.hasSuffix(".")
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._/-".contains($0)) }
        return ok ? nil : "Letters, digits and . _ / - only"
    }

    /// "github.com", the quiet note beside a repo in the menu.
    static func host(_ url: String) -> String? {
        if let r = url.range(of: "://") {
            return url[r.upperBound...].split(separator: "/").first.map { String($0.split(separator: "@").last ?? $0) }
        }
        return url.split(separator: ":").first.map { String($0.split(separator: "@").last ?? $0) }
    }
}

/// One choice in the tray: its icon, its value and a small chevron; a default value is quiet.
private struct TrayChip: View {
    let symbol: String
    let title: String
    let quiet: Bool
    @State private var over = false

    var body: some View {
        HStack(spacing: Space.s1 + 2) {
            Image(systemName: symbol).coreFont(size: 11.5).accessibilityHidden(true)
            Text(title).coreFont(size: 12.5, weight: .medium).lineLimit(1).truncationMode(.middle)
            Image(systemName: "chevron.down").coreFont(size: 8.5, weight: .bold).opacity(0.6).accessibilityHidden(true)
        }
        .foregroundStyle(quiet ? ThreadInk.ink2 : ThreadInk.ink)
        .padding(.horizontal, Space.s2).frame(height: 26).frame(maxWidth: 220)
        .background(over ? GlassInk.well : .clear, in: coreShape(Radius.control))
        .contentShape(Rectangle())
        .onHover { over = $0 }
    }
}

/// The first message as it will stand in the conversation, and under it the session starting: shown from Send until the
/// Core answers, so the screen moves the moment you send.
struct DraftSending: View {
    let words: String
    let place: String
    let tool: String
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            HStack {
                Spacer(minLength: 0)
                Text(words.isEmpty ? "Files attached" : words).coreFont(size: ThreadText.prose).foregroundStyle(
                    ThreadInk.ink
                )
                .lineSpacing(4).padding(.horizontal, 14).padding(.vertical, 10)
                .background(ThreadInk.well, in: coreShape(14))
                .frame(maxWidth: ThreadMetrics.column * 0.8, alignment: .trailing)
            }
            HStack(spacing: Space.s2) {
                CoreWorkingBar(width: Space.s8)
                Text("Starting \(tool) on \(place)…").coreFont(size: MacTextSize.body).foregroundStyle(ThreadInk.ink2)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .padding(.top, Space.s8).readingColumn().padding(.horizontal, Space.s4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(shown || reduce ? 1 : 0).offset(y: shown || reduce ? 0 : Space.s2)
        .onAppear { withAnimation(Motion.out(Motion.ui)) { shown = true } }
    }
}

/// Where a running session works, on a strip joined to the top of its message field: the project, the branch (or worktree)
/// with what it changed, and the runner. The place is fixed once a session starts, so these are facts, not menus; the
/// branch opens the changes.
struct SessionPlaceStrip: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let changes: (added: Int, removed: Int)
    /// Runs a session command: Review the changes, the Files tab.
    let command: (SessionShortcut) -> Void
    @State private var over = false

    var body: some View {
        HStack(spacing: Space.s3) {
            fact(
                session.projectID != nil ? "square.grid.2x2" : session.repo != nil ? "shippingbox" : "folder",
                model.projectName(session).map(PathWords.short) ?? "Fresh Folder",
                help: session.repo ?? session.folder ?? "A new, empty folder on the runner")
            if let b = session.branch {
                // Lazy worktrees (2026-12-01): a project's repos start on their base branch and each moves onto the
                // session's branch when it first changes; the chip counts the ones that have.
                let git = model.repoStates[session.id] ?? [:]
                let worktrees = git.values.filter { $0.branch == b }.count
                let none = session.projectID != nil && !git.isEmpty && worktrees == 0
                CoreDropdown(items: worktreeItems(b)) {
                    HStack(spacing: Space.s1 + 2) {
                        Image(systemName: "arrow.triangle.branch").coreFont(size: 11.5).accessibilityHidden(true)
                        Text(none ? "No worktree yet" : BranchWords.friendly(b)).coreFont(size: 12, weight: .medium)
                            .lineLimit(1).truncationMode(.middle)
                        if worktrees > 1 {
                            Text("· \(worktrees) worktrees").foregroundStyle(ThreadInk.ink3)
                        }
                        if changes.added + changes.removed > 0 {
                            Text("+\(changes.added)").foregroundStyle(ThreadInk.add)
                            Text("−\(changes.removed)").foregroundStyle(ThreadInk.del)
                        }
                        Image(systemName: "chevron.down").coreFont(size: 8.5, weight: .bold).opacity(0.6)
                            .accessibilityHidden(true)
                    }
                    .coreFont(size: 12).monospacedDigit().foregroundStyle(ThreadInk.ink2)
                    .padding(.horizontal, Space.s2).frame(height: 24)
                    .background(over ? GlassInk.well : .clear, in: coreShape(Radius.chip))
                    .contentShape(Rectangle()).onHover { over = $0 }
                }
                .help(
                    none
                        ? "Each repo starts on its base branch; the session's work moves to \(b) when it changes one"
                        : "The session's worktree, branch \(b)")
            }
            Spacer(minLength: Space.s2)
            fact("server.rack", model.runnerName(session.runner), help: "Runs on \(model.runnerName(session.runner))")
        }
        .padding(.horizontal, Space.s2).frame(minHeight: 32)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: Radius.cardMac, topTrailingRadius: Radius.cardMac)
                .fill(ThreadInk.code)
        )
        .padding(.horizontal, Space.s4)
        .accessibilityElement(children: .contain)
        // Where each repo stands, for the menu and the Changes tab: read on open and when a turn ends.
        .task(id: "\(session.id) \(session.state) \(changes.added + changes.removed)") {
            if !session.repos.isEmpty { await model.loadRepoStates(session.id) }
        }
    }

    /// The worktree menu: each repo and where its git stands, then the session's changes, files and a terminal.
    private func worktreeItems(_ branch: String) -> [CoreDropdownItem] {
        let git = model.repoStates[session.id] ?? [:]
        var items = session.repos.map { r in
            let g = git[r]
            let note = g.map { ($0.branch == branch ? "worktree · " : "") + $0.words }
            let symbol = g?.branch == branch ? "arrow.triangle.branch" : "shippingbox"
            return CoreDropdownItem(r, symbol: symbol, note: note) { command(.tabFiles) }
        }
        let changed = changes.added + changes.removed > 0 || git.values.contains(where: \.hasWork)
        items += [
            CoreDropdownItem("Review the Changes", symbol: "plusminus", enabled: changed) { command(.review) },
            CoreDropdownItem("Show the Files", symbol: "folder") { command(.tabFiles) },
            CoreDropdownItem("Open a Terminal Here", symbol: "terminal") { command(.tabTerminal) },
            CoreDropdownItem("Copy the Branch Name", symbol: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(branch, forType: .string)
            },
        ]
        return items
    }

    private func fact(_ symbol: String, _ text: String, help: String) -> some View {
        HStack(spacing: Space.s1 + 2) {
            Image(systemName: symbol).coreFont(size: 11.5).accessibilityHidden(true)
            Text(text).coreFont(size: 12, weight: .medium).lineLimit(1).truncationMode(.middle)
        }
        .foregroundStyle(ThreadInk.ink2).padding(.horizontal, Space.s2).frame(height: 24)
        .help(help)
    }
}

/// A session branch in words: `ainkrad/fix-the-login-redirect-x7k2` is "fix the login redirect"; a branch named at random
/// (`ainkrad/39b3g2fpkq`) is "Session worktree"; any other branch is itself.
enum BranchWords {
    static func friendly(_ branch: String) -> String {
        guard branch.hasPrefix("ainkrad/") else { return branch }
        var words = branch.dropFirst(8).split(separator: "-").map(String.init)
        if words.count > 1, words.last?.count == 4 { words.removeLast() }
        if words.count <= 1 { return "Session worktree" }
        return words.joined(separator: " ")
    }
}
