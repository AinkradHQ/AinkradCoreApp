import CoreUI
import SwiftUI

/// Copy, read, draft, room: where a new project stands. The Core copies the repos; drafting arrives with the run engine,
/// so while it is the step in progress the project stays here.
struct SettingUp: View {
    let project: ProjectItem
    private enum Step { case done, active, failed, waiting }

    /// Driven by what the Core says: copying, then reading the setup, then the drafted run and the Brain room.
    private var steps: [(String, Step)] {
        let failed = project.repos.contains { $0.fetchError != nil }
        let copied = project.repos.allSatisfy { $0.fetchedAt != nil }
        let copy: Step = failed ? .failed : copied ? .done : .active
        var reading: Step = .waiting
        if copy == .done { reading = project.setupChecked || project.draft != nil ? .done : .active }
        let drafted: Step = reading == .done ? (project.draft != nil ? .done : .active) : .waiting
        let room: Step = project.live?.roomID != nil || project.roomID != nil ? .done : .waiting
        return [
            ("Copy \(ProjectItem.count(project.repos.count, "repo")) to the Core", copy),
            ("Read the repos", reading),
            ("Draft the run from the repos", drafted),
            ("Create the Brain room “\(project.name)”", room),
        ]
    }

    @Environment(\.coreAccent) private var paneAccent

    var body: some View {
        ModalCard(
            title: "Setting up \(project.name)",
            message: project.repos.compactMap(\.fetchError).first ?? "The Core copies the repos, reads them and drafts how to run them.",
            symbol: "shippingbox", hue: GlassInk.accent(paneAccent), choices: [],
            extra: AnyView(
                VStack(spacing: Space.s1) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                        CoreRow(s.0, selected: s.1 == .active) { badge(s.1).coreBreathing(s.1 == .active) }
                    }
                }
                .frame(width: Space.s8 * 13)))
    }

    private func badge(_ s: Step) -> StateBadge {
        switch s {
        case .done: StateBadge("Done", tone: .done, symbol: "checkmark.circle")
        case .active: StateBadge("In progress", tone: .warn, symbol: "gearshape")
        case .failed: StateBadge("Failed", tone: .fail, symbol: "exclamationmark.triangle")
        case .waiting: StateBadge("Waiting", tone: .queue, symbol: "clock")
        }
    }
}

/// The copies are ready and the Core has no run setup: draft one from the repo, or write it by hand.
struct NeedsSetup: View {
    let model: ProjectsModel
    let project: ProjectItem
    @State private var run: RunPageModel

    init(model: ProjectsModel, project: ProjectItem) {
        self.model = model
        self.project = project
        _run = State(initialValue: RunPageModel(model: model, projectID: project.id))
    }

    @Environment(\.coreAccent) private var paneAccent

    var body: some View {
        ModalCard(
            title: "\(project.name) has no setup yet",
            message:
                "The Core can draft how to run it from a compose file, run.sh, Makefile or package.json in the primary repo. Nothing is run to do it.",
            symbol: "wand.and.stars", hue: GlassInk.accent(paneAccent),
            choices: [(ConfirmChoice("Set Up…", symbol: "wand.and.stars") { RunDialogs.openSetup(run, project: project) }, true)]
        )
        .disabled(model.readOnly)
        .task { await run.load() }
    }
}

/// "Ready to start": the setup the Core holds in one line (See Changes, Undo) and what is still missing. Start waits for the secrets.
struct ReadyToStart: View {
    let model: ProjectsModel
    let project: ProjectItem
    let draft: RunDraft
    @State private var run: RunPageModel

    init(model: ProjectsModel, project: ProjectItem, draft: RunDraft) {
        self.model = model
        self.project = project
        self.draft = draft
        _run = State(initialValue: RunPageModel(model: model, projectID: project.id))
    }

    @Environment(\.coreAccent) private var paneAccent

    var body: some View {
        var choices: [(choice: ConfirmChoice, primary: Bool)] = [
            (ConfirmChoice("See Changes", symbol: "doc.text.magnifyingglass") { RunDialogs.openChanges(run) }, false)
        ]
        if !draft.secrets.isEmpty {
            choices.append(
                (
                    ConfirmChoice(
                        draft.secrets.count > 1 ? "Set Secrets… (\(draft.secrets.count))" : "Set Secrets…", symbol: "key"
                    ) { RunDialogs.openSecret(run, project: project, name: draft.secrets.first, replacing: false) }, false
                ))
        }
        choices.append((ConfirmChoice("Start", symbol: "play") { model.control(.start, project) }, true))
        return ModalCard(
            title: "\(project.name) is ready to start",
            message: String(summary.characters) + (draft.secrets.isEmpty ? "" : " " + String(secretsLine.characters)),
            symbol: "play.circle", hue: GlassInk.accent(paneAccent), choices: choices, width: Space.s8 * 22
        )
        .disabled(model.readOnly)
        .task { await run.load() }
    }

    private var summary: AttributedString {
        var a = AttributedString(draft.manual ? "Run set up by hand: " : "Run drafted from ")
        if !draft.manual {
            var f = AttributedString(draft.source)
            f.font = .system(size: MacTextSize.body, design: .monospaced)
            a += f
            a += AttributedString(": ")
        }
        a += AttributedString(
            "\(ProjectItem.count(draft.services.count, "service")) (\(draft.services.joined(separator: ", "))).")
        return a
    }

    private var secretsLine: AttributedString {
        var a = AttributedString(
            "\(ProjectItem.count(draft.secrets.count, "secret")) still to set before the first start: ")
        for (i, s) in draft.secrets.enumerated() {
            var n = AttributedString(s)
            n.font = .system(size: MacTextSize.body, design: .monospaced)
            a += n
            a += AttributedString(i < draft.secrets.count - 1 ? ", " : ".")
        }
        return a
    }
}
