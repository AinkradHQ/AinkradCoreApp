import CoreUI
import Foundation
import SwiftUI

/// Where a changed file stands in the review. Accept is a mark kept on this Mac (it survives a relaunch); Revert is the Core's.
enum ReviewState: String, Equatable {
    case toReview, accepted, revertAsked, reverted

    var label: String {
        switch self {
        case .toReview: "To review"
        case .accepted: "Accepted"
        case .revertAsked: "Revert asked"
        case .reverted: "Reverted"
        }
    }
    var tone: Tone {
        switch self {
        case .toReview: .queue
        case .accepted: .done
        case .revertAsked: .warn
        case .reverted: .queue
        }
    }
    var symbol: String {
        switch self {
        case .toReview: "circle.dashed"
        case .accepted: "checkmark"
        case .revertAsked, .reverted: "arrow.uturn.backward"
        }
    }
}

/// Review marks per session, kept in UserDefaults so an Accept survives a relaunch.
@MainActor @Observable
final class ReviewStore {
    static let shared = ReviewStore()
    /// Read from `state` while a view draws, so loading what is saved must not notify: only `set` does, through `changes`.
    @ObservationIgnored private var marks: [String: [String: ReviewState]] = [:]
    private var changes = 0

    private func key(_ session: String) -> String { "agents.review." + session }

    func state(_ session: String, _ path: String) -> ReviewState {
        _ = changes
        if marks[session] == nil {
            let saved = UserDefaults.standard.dictionary(forKey: key(session)) as? [String: String] ?? [:]
            marks[session] = saved.compactMapValues(ReviewState.init(rawValue:))
        }
        return marks[session]?[path] ?? .toReview
    }

    func set(_ session: String, _ path: String, _ s: ReviewState) {
        _ = state(session, path)
        marks[session, default: [:]][path] = s
        UserDefaults.standard.set(marks[session]?.mapValues(\.rawValue), forKey: key(session))
        changes += 1
    }
}

/// The Changes tab (AI Sessions v5): the branch line, the scope switch, one diff card per file with Revert and Accept, and the
/// commit box. Accept marks a file reviewed; Revert goes to the Core, which restores the file from this session's recorded
/// edits. ↑ ↓ move between cards, A accepts the one in focus, ⇧A accepts all, ⌘⌫ reverts it.
struct ChangesTab: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]

    @State private var scope = ChangeScope.thisTurn
    @State private var selected: String?
    @State private var folded: Set<String> = []
    @State private var commenting: String?
    @State private var comment = ""
    @State private var confirmRevertAll = false
    @FocusState private var focused: Bool
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    private let store = ReviewStore.shared

    /// A repo's heading among a project session's changes: its folder, how many files, the lines, and where its git stands
    /// (uncommitted, unpushed), as the runner read it.
    private func repoHeading(_ repo: String, _ g: RepoGroups.Group, _ git: RepoGitState?) -> some View {
        HStack(spacing: Space.s2) {
            Image(systemName: "shippingbox").foregroundStyle(palette.text2).accessibilityHidden(true)
            Text(repo).coreFont(size: MacTextSize.body, weight: .semibold)
            if !g.files.isEmpty {
                Text(g.files.count == 1 ? "1 file" : "\(g.files.count) files").foregroundStyle(palette.text2)
                Text("+\(g.added)").foregroundStyle(ThreadInk.add)
                Text("−\(g.removed)").foregroundStyle(ThreadInk.del)
            }
            Spacer(minLength: 0)
            if let git {
                Text(git.words).foregroundStyle(git.hasWork ? ThreadInk.amber : palette.text2).lineLimit(1).help(
                    git.where)
            }
        }
        .coreFont(size: MacTextSize.meta).monospacedDigit()
        .padding(.horizontal, Space.s1).padding(.top, Space.s2)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        let slice = scope == .thisTurn ? PanelRules.turnSlice(entries) : entries[...]
        let files = scope == .thisTurn ? PanelRules.touches(slice) : model.filesTouched(session.id)
        let current = files.first { $0.path == selected } ?? files.first
        let reviewed = files.filter { store.state(session.id, $0.path) != .toReview }.count
        let denied = scope == .thisTurn ? [] : Self.denied(entries)
        let git = model.repoStates[session.id] ?? [:]
        let quiet = scope == .thisTurn ? [] : RepoGroups.quietWork(git, touched: files, repos: session.repos)
        VStack(alignment: .leading, spacing: Space.s2) {
            ScopeBar(scope: $scope, reviewed: reviewed, total: files.count) {
                for f in files { store.set(session.id, f.path, .accepted) }
            } revertAll: {
                confirmRevertAll = true
            }
            if !files.isEmpty { ChangeSummary(files: files) }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s2) {
                    if files.isEmpty && denied.isEmpty && quiet.isEmpty {
                        Text(scope == .thisTurn ? "This turn changed no files." : "Nothing changed yet.")
                            .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).padding(Space.s2)
                    }
                    // A project's session: the changes under each repo's own heading (2026-12-01).
                    ForEach(RepoGroups.split(files, repos: session.repos)) { g in
                        if let repo = g.repo { repoHeading(repo, g, git[repo]) }
                        ForEach(g.files) { f in
                            card(f, slice: slice, on: f.path == current?.path)
                        }
                    }
                    // Repos with git work the conversation did not record (a shell command's edits, a commit not pushed).
                    ForEach(quiet, id: \.dir) { r in
                        repoHeading(r.dir, RepoGroups.Group(repo: r.dir, files: []), r)
                    }
                    ForEach(denied, id: \.self) { path in
                        HStack(spacing: Space.s2) {
                            Image(systemName: "xmark").foregroundStyle(palette.text2).frame(width: Space.s4)
                            Text((path as NSString).lastPathComponent).coreFont(size: 12, design: .monospaced)
                                .foregroundStyle(palette.text2).lineLimit(1)
                            Spacer()
                            Text("Edit denied").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                        }
                        .frame(minHeight: 28).help(path)
                    }
                }
            }
            .scrollIndicators(.never)
            // Nothing to commit until the session has changed a file.
            if !model.filesTouched(session.id).isEmpty { CommitBox(model: model, session: session) }
        }
        .foregroundStyle(palette.text)
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        // Where each repo stands: read on open, and again when a turn ends or the files touched change.
        .task(id: "\(session.id) \(session.state) \(model.filesTouched(session.id).count)") {
            if !session.repos.isEmpty { await model.loadRepoStates(session.id) }
        }
        .onKeyPress(.upArrow) { move(-1, files, current?.path) }
        .onKeyPress(.downArrow) { move(1, files, current?.path) }
        .onKeyPress(phases: .down) { press in
            guard commenting == nil, let f = current else { return .ignored }
            if press.characters.lowercased() == "a", press.modifiers.isEmpty {
                store.set(session.id, f.path, .accepted)
                return .handled
            }
            if press.characters.lowercased() == "a", press.modifiers == .shift {
                for x in files { store.set(session.id, x.path, .accepted) }
                return .handled
            }
            if press.key == .delete, press.modifiers == .command, model.canWrite(session) {
                Task { await model.revert(session.id, paths: [f.path]) }
                return .handled
            }
            return .ignored
        }
        .alert("Revert \(files.count) Files?", isPresented: $confirmRevertAll) {
            Button("Cancel", role: .cancel) {}
            Button("Revert All", role: .destructive) {
                let id = session.id
                let paths = files.map(\.path)
                Task { await model.revert(id, paths: paths) }
            }
        } message: {
            Text("Every file goes back as it was before this AI session's edits.")
        }
    }

    private func move(_ d: Int, _ files: [FileTouch], _ now: String?) -> KeyPress.Result {
        guard commenting == nil, let i = files.firstIndex(where: { $0.path == now }) else { return .ignored }
        selected = files[min(max(i + d, 0), files.count - 1)].path
        return .handled
    }

    /// One file: its path, +/−, a New tag, Revert and Accept; the diff under it while open.
    private func card(_ f: FileTouch, slice: ArraySlice<TranscriptEntry>, on: Bool) -> some View {
        let id = session.id
        let state = store.state(id, f.path)
        let open = !folded.contains(f.path)
        let writable = model.canWrite(session)
        return VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                Button {
                    selected = f.path
                    withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) {
                        if open { folded.insert(f.path) } else { folded.remove(f.path) }
                    }
                } label: {
                    HStack(spacing: Space.s2) {
                        Image(systemName: "chevron.down").coreFont(size: MacTextSize.meta, weight: .semibold)
                            .foregroundStyle(palette.text2).rotationEffect(.degrees(open ? 0 : -90)).frame(
                                width: Space.s3)
                        Text(f.path).coreFont(size: 12, design: .monospaced).lineLimit(1).truncationMode(.middle)
                        if f.created { Text("New").foregroundStyle(palette.text2).fixedSize() }
                        Text("+\(f.added)").foregroundStyle(palette.tone(.run).ink).fixedSize()
                        Text("−\(f.removed)").foregroundStyle(palette.tone(.fail).ink).fixedSize()
                        Spacer(minLength: 0)
                    }
                    .coreFont(size: MacTextSize.meta).monospacedDigit().contentShape(Rectangle())
                }
                .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 1, hoverFill: true))
                .help(f.path + "\nShow or hide its diff")
                actions(f, state: state, writable: writable)
            }
            if open {
                DiffBlock(lines: PanelRules.diff(slice, path: f.path)).id(f.path + scope.rawValue)
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s1)))
                commentRow(f, writable: writable)
            }
        }
        .padding(Space.s3)
        .background(on ? GlassInk.wellHover : SessionInk.card, in: coreShape(Radius.cardMac))
        .contentShape(Rectangle())
        .onTapGesture { selected = f.path }
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: open)
    }

    @ViewBuilder private func actions(_ f: FileTouch, state: ReviewState, writable: Bool) -> some View {
        let id = session.id
        if state == .accepted {
            Text("Accepted").coreFont(size: MacTextSize.meta).foregroundStyle(GlassInk.green).fixedSize()
            Button("Undo") { store.set(id, f.path, .toReview) }.buttonStyle(CoreButtonStyle(.plain, size: .small))
                .help("Take the Accepted mark off this file")
        } else {
            if state != .toReview { StateBadge(state.label, tone: state.tone, symbol: state.symbol) }
            Button("Revert") { Task { await model.revert(id, paths: [f.path]) } }
                .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "⌘⌫")
                .disabled(!writable)
                .help(
                    writable
                        ? "Put this file back as it was before this session's edits (⌘⌫)"
                        : "This AI session can't change files now, so nothing can be put back.")
            Button("Accept") { store.set(id, f.path, .accepted) }
                .buttonStyle(CoreButtonStyle(.secondary, size: .small)).environment(\.coreKeycap, "A")
                .help("Mark this file as reviewed (A)")
        }
    }

    /// A note on the file, sent to the AI session as a message.
    @ViewBuilder private func commentRow(_ f: FileTouch, writable: Bool) -> some View {
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        if commenting == f.path {
            CoreTextArea(
                nil, placeholder: "Comment on this file", text: $comment, minHeight: Space.s8, maxHeight: Space.s8 * 3)
            HStack(spacing: Space.s2) {
                Button("Cancel") {
                    commenting = nil
                    comment = ""
                    focused = true
                }
                .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "esc")
                Button("Send Comment") {
                    comment = ""
                    commenting = nil
                    focused = true
                    Task { await model.say(session.id, "About `\(f.path)`: \(text)") }
                }
                .buttonStyle(CoreButtonStyle(.secondary, size: .small)).environment(\.coreKeycap, "⌘↩")
                .disabled(!writable || text.isEmpty)
                .help(
                    !writable
                        ? "This AI session takes no messages now."
                        : text.isEmpty ? "Write a comment first" : "Send this comment in the conversation")
            }
        } else {
            Button("Comment") { commenting = f.path }
                .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "C")
                .disabled(!writable)
                .help(writable ? "Write a note on this file (C)" : "This AI session takes no messages now.")
        }
    }

    /// Paths of edits the session tried that were refused (an approval denied, or the edit failed).
    static func denied(_ entries: [TranscriptEntry]) -> [String] {
        var out: [String] = []
        for e in entries {
            if case .toolEdit(_, _, let path, _, _, false, _) = e.kind, !out.contains(path) { out.append(path) }
        }
        return out
    }
}
