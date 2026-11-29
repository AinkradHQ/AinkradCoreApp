import CoreUI
import SwiftUI

/// New AI session (advanced, ai-sessions-2026-11-12 new-advanced): tool, runner, model, where it works (fresh folder, an
/// existing folder, or a repo and branch) and the order of accounts. No first message is needed: the session opens live and waits, like the CLI. The Core refuses a runner that
/// cannot run it, and the refusal shows here in place.
struct NewSessionSheet: View {
    @Bindable var model: AgentsModel
    @State private var harness = AgentPrefs.shared.harness
    @State private var mode = AgentPrefs.shared.mode
    @State private var runnerID: String?
    @State private var llm = ""
    @State private var place = Place.fresh
    @State private var folder = ""
    @State private var repo = ""
    @State private var branch = ""
    @State private var base = ""
    @State private var chainID: Int64?
    @State private var notice: InlineNotice?
    @State private var busy = false
    @State private var folderTouched = false
    @State private var repoTouched = false
    @Environment(\.corePalette) private var palette

    enum Place: String, CaseIterable, Sendable { case fresh, folder, repo }

    private var runner: RunnerInfo? { model.runners.first { $0.id == (runnerID ?? "") } }
    private var chain: ChainOption? { model.chains.first { $0.id == chainID } ?? model.defaultChain }
    private var placeOK: Bool {
        switch place {
        case .fresh: true
        case .folder: !folder.trimmingCharacters(in: .whitespaces).isEmpty
        case .repo: !repo.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }
    /// With hardware (E15) the Core picks where a session runs: there is no runner to choose.
    private var coreChooses: Bool { model.shell.hardwareDeck.on }
    private var ready: Bool { (runner != nil || coreChooses) && placeOK && !busy }

    /// The tools the sheet offers (approved mockup): Claude Code, Codex, OpenCode, plus Antigravity (agy), the Gemini harness.
    static let tools = ["claude", "codex", "opencode", "agy"]

    /// The sub-line under each tool. The app knows no installed versions, so it says whose CLI it is instead.
    static func toolLine(_ tool: String) -> String {
        switch tool {
        case "claude": "Anthropic's CLI"
        case "codex": "OpenAI's CLI"
        case "agy": "Google's CLI"
        default: "Open source CLI"
        }
    }

    /// Why no tool can start: the runner said what it runs and AI sessions are not in it.
    private var toolReason: String? {
        guard let r = runner, !coreChooses, !r.drivers.isEmpty, !r.runsAgents else { return nil }
        return "\(r.name) does not run AI sessions"
    }

    /// The claude models a new session can start with; "" is the account's choice.
    private var modelChoice: Binding<String> {
        Binding(get: { llm.isEmpty ? "default" : llm }, set: { llm = $0 == "default" ? "" : $0 })
    }

    var body: some View {
        CoreDialogPanel("", width: Space.s8 * 22) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text("New AI Session").coreFont(size: MacTextSize.large, weight: .semibold)
                    .accessibilityAddTraits(.isHeader)
                Text("Everything here has a good default. Change only what you need.")
                    .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s4) {
                    if let notice { NoticeBanner(notice: notice) }
                    field("Tool") {
                        HStack(spacing: Space.s2) {
                            ForEach(Self.tools, id: \.self) { t in
                                ToolTile(
                                    name: AgentWords.toolName(t), line: Self.toolLine(t),
                                    symbol: AgentsModel.harnessSymbol(t), selected: harness == t,
                                    unavailable: toolReason
                                ) { harness = t }
                            }
                        }
                    }
                    field(coreChooses ? "Model" : "Runner and Model") {
                        HStack(alignment: .top, spacing: Space.s3) {
                            if !coreChooses {
                                VStack(alignment: .leading, spacing: Space.s1) {
                                    CoreSelect(
                                        nil, selection: Binding(get: { runnerID ?? "" }, set: { runnerID = $0 }),
                                        options: model.runners.map {
                                            CoreSelectOption(
                                                $0.id, $0.name, note: $0.online ? nil : "offline, can't start here",
                                                enabled: $0.online)
                                        })
                                    hint(runnerLine)
                                }
                            }
                            VStack(alignment: .leading, spacing: Space.s1) {
                                if harness == "claude" {
                                    CoreSelect(
                                        nil, selection: modelChoice,
                                        options: ComposerView.claudeModels.map {
                                            CoreSelectOption($0.id, $0.title, note: $0.note)
                                        })
                                } else {
                                    CoreTextField(
                                        "", placeholder: "Default for \(AgentWords.toolName(harness))", text: $llm,
                                        mono: true)
                                }
                                hint("You can change it later with /model")
                            }
                        }
                    }
                    field("Where it works") {
                        CoreSegmented(
                            "Where it works",
                            segments: [
                                CoreSegment(Place.fresh, "Fresh Folder"), CoreSegment(Place.folder, "Existing Folder"),
                                CoreSegment(Place.repo, "Repo and Branch"),
                            ], selection: $place
                        )
                        .fixedSize()
                        switch place {
                        case .fresh: EmptyView()
                        case .folder:
                            HStack(alignment: .top, spacing: Space.s3) {
                                CoreTextField(
                                    "Folder", placeholder: "/path/on/the/runner", text: $folder,
                                    error: folderTouched && folder.trimmingCharacters(in: .whitespaces).isEmpty
                                        ? "Choose the folder to work in" : nil, mono: true
                                )
                                .onChange(of: folder) { _, _ in folderTouched = true }
                                CoreTextField("Start from", placeholder: "main", text: $base, mono: true)
                            }
                            hint("The folder must be a git repo. The session works in its own copy of it.")
                        case .repo:
                            HStack(alignment: .top, spacing: Space.s3) {
                                CoreTextField(
                                    "Repository", placeholder: "AinkradCore", text: $repo,
                                    error: repoTouched && repo.trimmingCharacters(in: .whitespaces).isEmpty
                                        ? "Name the repository to work in" : nil, mono: true
                                )
                                .onChange(of: repo) { _, _ in repoTouched = true }
                                CoreTextField("Branch", placeholder: "feat/my-branch", text: $branch, mono: true)
                            }
                            hint("Works in its own copy of the repo on the runner, so your branch stays as it is.")
                        }
                    }
                    if !model.chains.isEmpty { order }
                    field("Permission") {
                        VStack(spacing: Space.s1) {
                            ForEach(NewPermission.all, id: \.id) { p in
                                PermissionRow(title: p.title, line: p.line, selected: mode == p.id) { mode = p.id }
                            }
                        }
                    }
                    field("Budget") {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                            CoreTextField("", placeholder: "No limit", text: .constant("")).disabled(true)
                            hint("Needs the Core's budget route (coming). Until then a budget is set on the account.")
                        }
                    }
                }
                .padding(.bottom, Space.s1)
            }
            .frame(maxHeight: Space.s8 * 20)
            .fixedSize(horizontal: false, vertical: true)
            CoreDialogFooter(
                cancel: CoreAction("Cancel", key: .cancel) { model.shell.closeDialog() },
                primary: CoreAction(
                    busy ? "Starting…" : notice == nil ? "Start AI Session" : "Try Again", key: .command
                ) {
                    if ready { start() }
                },
                alternate: CoreAction("Save as Default") { saveDefault() }, busy: busy, enabled: ready || busy)
        }
        .onAppear {
            pickRunner()
            if !Self.tools.contains(harness) { harness = Self.tools[0] }
            if let p = model.newSessionPlace {
                place = .repo
                repo = p.project
                branch = p.branch ?? ""
            }
        }
        .onChange(of: model.runners) { _, _ in pickRunner() }
    }

    /// What ⌘N starts with from now on: the tool, the model and the permission chosen here.
    private func saveDefault() {
        AgentPrefs.shared.harness = harness
        AgentPrefs.shared.model = llm
        AgentPrefs.shared.mode = mode
        model.shell.showToast("Saved as the default", actionTitle: "")
    }

    /// The account order the session draws from, step by step. The order itself is edited in Settings, Account orders.
    private var order: some View {
        field("Accounts") {
            if model.chains.count > 1 {
                CoreSelect(
                    nil, selection: Binding(get: { chain?.id ?? 0 }, set: { chainID = $0 }),
                    options: model.chains.map { CoreSelectOption($0.id, $0.name, note: $0.isDefault ? "default" : nil) }
                )
            }
            if let chain {
                VStack(spacing: 2) {
                    ForEach(Array(chain.steps.enumerated()), id: \.offset) { i, step in
                        HStack(spacing: Space.s3) {
                            Text("\(i + 1)").foregroundStyle(palette.text2).monospacedDigit().frame(width: Space.s4)
                            Text(step).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: Space.s2)
                            Text(i == 0 ? "Tried first" : "Used when \(i) hits its limit")
                                .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).lineLimit(1)
                        }
                        .padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg)
                        .coreWell(radius: Radius.control)
                    }
                }
                HStack(spacing: Space.s2) {
                    hint("Keys stay on the runner.")
                    Spacer(minLength: 0)
                    Button("Edit Order in Settings") { model.openAccounts() }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small))
                        .help("Add, remove or reorder accounts in Settings, Account orders")
                }
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var runnerLine: String {
        guard let r = runner else { return "Choose a runner." }
        return r.online
            ? "Online, \(r.load) AI session\(r.load == 1 ? "" : "s") running"
            : "Offline. Pick another, or bring it back online."
    }

    /// A label at the left, its controls at the right, as in the mockup: the sheet stays short enough not to scroll.
    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: Space.s3) {
            Text(label).coreFont(size: MacTextSize.body).foregroundStyle(palette.text2)
                .frame(width: Space.s8 * 4, alignment: .leading)
                .padding(.top, Space.s2)
            VStack(alignment: .leading, spacing: Space.s1) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func pickRunner() {
        if runner == nil {
            // Asked for one runner (the runner page's start button): wait for the list if it is not loaded yet.
            if let want = model.newSessionRunner, !model.runners.contains(where: { $0.id == want }) { return }
            runnerID =
                model.newSessionRunner
                ?? (model.runners.first { $0.online && $0.runsAgents } ?? model.runners.first { $0.online })?.id
        }
    }

    /// "Start from" is only on screen for an existing folder; a repo works from its branch and a fresh folder has none.
    static func base(_ place: Place, _ text: String) -> String? {
        place == .folder ? text.trimmingCharacters(in: .whitespaces) : nil
    }

    private func start() {
        guard runner != nil || coreChooses else { return }
        busy = true
        notice = nil
        let project: String? =
            switch place {
            case .fresh: nil
            case .folder: folder.trimmingCharacters(in: .whitespaces)
            case .repo: repo.trimmingCharacters(in: .whitespaces)
            }
        let new = NewAgentSession(
            runner: coreChooses ? model.newSessionRunner : runner?.id, harness: harness, model: llm.isEmpty ? nil : llm,
            prompt: "", mode: mode,
            chain: chain?.id, project: project, branch: place == .repo && !branch.isEmpty ? branch : nil,
            base: Self.base(place, base))
        Task {
            let n = await model.create(new)
            busy = false
            if let n { notice = n } else { model.shell.closeDialog() }
        }
    }
}

/// The Core takes a prompt up to 64 KiB.
enum PromptSize {
    static let limit = 64 * 1024
    static func bytes(_ s: String) -> Int { s.utf8.count }
    static func over(_ s: String) -> Bool { bytes(s) > limit }
    /// Nil until the prompt nears the limit.
    static func words(_ s: String) -> String? { AgentWords.promptSizeWords(bytes: bytes(s), limit: limit) }
}

/// Where a new session's account comes from. The API takes a harness (plain), a chain's id, or an agent id; it takes no pool
/// of its own, so a pool is reached through the chain that lists it.
enum SessionSource: String, CaseIterable, Sendable {
    case harness, chain, agent
    var title: String {
        switch self {
        case .harness: "Harness"
        case .chain: "Chain"
        case .agent: "AI session"
        }
    }
    static let idRule = "Use 1 to 64 letters, digits, dots, dashes, colons or underscores."
    /// The Core's rule for an agent id: 1 to 64 of `[A-Za-z0-9._:-]`.
    static func validAgent(_ s: String) -> Bool {
        guard (1...64).contains(s.count) else { return false }
        return s.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0)
                || "._:-".unicodeScalars.contains($0)
        }
    }
}
