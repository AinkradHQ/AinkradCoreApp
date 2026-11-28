import CoreUI
import SwiftUI

/// What covers the stage when the project is not running: over a blurred, dimmed stage, the words of the state and what to do.
/// Starting shows progress and the step words; stopped one start button; failed the real reason and a typed fix per cause.
struct StageCover: View {
    let model: ProjectsModel
    let project: ProjectItem
    let kind: ProjectKind
    @State private var run: RunPageModel?

    private var can: Bool { model.canControl(project) && project.startBlock == nil }
    private var steps: [StartStep] { project.live?.steps ?? [] }
    private var app: Bool { kind == .app }

    @Environment(\.coreAccent) private var paneAccent
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The Terminals veil: deep blue at half strength over a thin material, the same in night and day.
        ZStack {
            coreShape(Radius.cardMac).fill(Color(red: 6 / 255, green: 12 / 255, blue: 24 / 255).opacity(0.5))
            // The veil is dark in both themes; the card on it keeps the theme's own ink (a day card is a day card).
            content.environment(\.colorScheme, scheme).padding(Space.s5).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.ultraThinMaterial, in: coreShape(Radius.cardMac))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var content: some View {
        switch project.setup {
        case .noRepos: noRepos
        case .copying, .checking, .copyFailed: card { SettingUp(project: project) }
        case .needsSetup: NeedsSetup(model: model, project: project)
        case .ready(let draft): card { ReadyToStart(model: model, project: project, draft: draft) }
        case .ran:
            switch project.run?.state ?? .stopped {
            case .running: if project.crash != nil, !project.stale { failed } else { EmptyView() }
            case .starting: card { starting }
            case .stopped: stopped
            case .failed: failed
            }
        }
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().multilineTextAlignment(.center).padding(Space.s5)
            .corePanel(radius: Radius.pane + Space.s1, padding: 0)
    }

    private var hue: Color { GlassInk.accent(paneAccent) }

    private func title(_ s: String) -> some View {
        Text(s).coreFont(size: MacTextSize.title + 2, weight: .semibold).accessibilityAddTraits(.isHeader)
    }

    private func line(_ s: String) -> some View {
        Text(s).foregroundStyle(GlassInk.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Space.s8 * 20)
    }

    private var noRepos: some View {
        ModalCard(
            title: "Add a repo to \(project.name)",
            message: "Pick repos from GitHub. The Core keeps a copy and drafts how to run them.",
            symbol: "shippingbox", hue: hue,
            choices: [(ConfirmChoice("Add Repos…", symbol: "plus") { NewProjectDialogs.openAddRepos(model, project) }, true)]
        )
        .disabled(model.readOnly)
        .accessibilityIdentifier("project-add-repos-button")
    }

    private var starting: some View {
        VStack(spacing: Space.s3) {
            title(app ? "Building \(project.name)" : "Starting \(project.name)")
            line(startLine)
            if let p = project.live?.progress {
                CoreMeter(p, label: "Starting \(project.name)").frame(width: 280)
            } else {
                CoreWorkingBar(width: 280)
            }
            if !steps.isEmpty { StartStepsList(steps: steps) }
        }
    }

    private var startLine: String {
        if let i = steps.firstIndex(where: { $0.state == .active }) {
            return "\(steps[i].title) · step \(i + 1) of \(steps.count)"
        }
        return project.live?.progressLine ?? "Starting…"
    }

    private var stopped: some View {
        let n = project.draft?.services.count ?? 0
        let where_ = project.live?.runner ?? model.coreName
        let head =
            app
            ? (project.run?.lastRun.map { "Last build \(project.run?.state == .failed ? "failed" : "passed") \($0)" }
                ?? "Ready to build") : kind == .infra ? "The stack is stopped" : "\(project.name) is stopped"
        // One sentence about why it stopped (and when it was last visited), then what Start does.
        let seen = project.live?.lastActivity.map { "Last visited \(runsAgo($0, now: model.now()))." }
        let said = [project.live?.stopWords, seen].compactMap { $0 }.joined(separator: " ")
        let does =
            app
            ? "Build and run it on \(where_)."
            : kind == .infra
                ? "Start the stack to bring \(n > 0 ? "all \(n) services" : "its services") up on \(where_)."
                : project.live?.stopWords == nil
                    ? "Start it to see the live site here. \(ProjectRules.idleSentence(minutes: project.idleMinutes, never: project.idleNever))"
                    : "Start it to see the live site here."
        return ModalCard(
            title: head, message: said.isEmpty ? does : "\(said) \(does)", symbol: "play.circle", hue: hue,
            choices: [(startChoice, true)]
        )
        .disabled(!can)
        .help(can ? "\(project.mainAction(view: kind).title) \(project.name)" : project.startBlock ?? ProjectHeader.cannot)
    }

    private var failed: some View {
        let step = steps.first { $0.state == .failed }
        let why =
            step.map { "The build failed at “\($0.title)”" }
            ?? project.crash.map { $0.restarts > 0 ? "\($0.service) kept crashing and was stopped" : $0.words }
            ?? project.live?.failure ?? "The last start failed."
        let detail = step?.detail ?? project.live?.failureFix ?? ""
        // Not a ModalCard: its tiles share a fixed 416 pt, which wraps "Show Log" and a secret's name. Same parts, wider row.
        return VStack(spacing: Space.s3) {
            IconTile("exclamationmark.triangle", hue: GlassInk.red, size: 56)
            Text(app ? "The build failed" : "It did not start").coreFont(size: MacTextSize.large + 2, weight: .bold)
                .accessibilityAddTraits(.isHeader)
            Text(why).foregroundStyle(GlassInk.secondary).fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty {
                Text(detail).coreFont(size: MacTextSize.meta).foregroundStyle(GlassInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s2) {
                Button {
                    model.go(.logs, in: project.id)
                } label: {
                    Label("Show Log", systemImage: "text.alignleft")
                }
                .buttonStyle(CoreButtonStyle(.secondary)).help("Open the log of the last run")
                if let secret = project.failedSecret {
                    Button {
                        setSecret(secret)
                    } label: {
                        Label("Set \(secret)…", systemImage: "key")
                    }
                    .buttonStyle(CoreButtonStyle(.secondary)).disabled(model.readOnly)
                    .help("Set the secret the setup is missing")
                } else if model.canStartSession(project) {
                    Button {
                        model.newSession(
                            in: project,
                            prompt: ProjectsModel.fixPrompt(
                                project: project.name, what: "The last start", details: [why, detail]))
                    } label: {
                        Label("Ask AI to Fix", systemImage: "sparkles")
                    }
                    .buttonStyle(CoreButtonStyle(.secondary, busy: model.startingSession.contains(project.id)))
                    .help("Start an AI session that begins with this failure")
                }
                Button {
                    model.control(.start, project)
                } label: {
                    Label(
                        project.mainAction(view: kind).title,
                        systemImage: project.tag == .failed ? "arrow.clockwise" : "play")
                }
                .buttonStyle(CoreButtonStyle(.prominent)).disabled(!can)
                .help(can ? "\(project.mainAction(view: kind).title) \(project.name)" : project.startBlock ?? ProjectHeader.cannot)
            }
            .padding(.top, Space.s1)
        }
        .multilineTextAlignment(.center).foregroundStyle(GlassInk.primary)
        .padding(Space.s5).frame(maxWidth: Space.s8 * 18)
        .corePanel(radius: Radius.pane + Space.s1, padding: 0)
        .accessibilityElement(children: .contain)
    }

    private var startChoice: ConfirmChoice {
        ConfirmChoice(
            project.mainAction(view: kind).title, symbol: project.tag == .failed ? "arrow.clockwise" : "play"
        ) { model.control(.start, project) }
    }

    private func setSecret(_ name: String) {
        let r = run ?? RunPageModel(model: model, projectID: project.id)
        run = r
        Task {
            await r.load()
            RunDialogs.openSecret(r, project: project, name: name, replacing: false)
        }
    }
}
