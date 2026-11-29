import CoreUI
import SwiftUI

/// The Settings focused page (details v2): two columns of blocks inside one island. Name and look, What it is (several types on
/// a Core with API 112), Running (runner, CPU, memory and idle stop save together), Link, and Archive or delete.
struct ModuleSettings: View {
    let model: ProjectsModel
    let project: ProjectItem
    @State private var name: String
    @State private var description: String
    @State private var slug: String
    @State private var limitsDraft: ProjectLimits?
    @State private var runnerDraft: String?
    @State private var insights: ProjectInsightsModel
    /// The section the person worked in last: its Save is the Return key's, so only one is ever the default action.
    @State private var touched = SettingsSave.name
    /// A refusal under the section's own field, not in whichever block comes first.
    @State private var errors: [SettingsSave: String] = [:]
    /// A type was tapped here: only then is the model's write error this block's to show (the others keep their own).
    @State private var kindTapped = false
    @Environment(\.coreAccent) private var accent
    private var hue: Color { GlassInk.accent(accent) }

    init(model: ProjectsModel, project: ProjectItem) {
        self.model = model
        self.project = project
        _insights = State(initialValue: ProjectInsightsModel(model: model, project: project))
        _name = State(initialValue: project.name)
        _description = State(initialValue: project.description)
        _slug = State(initialValue: project.slug)
        #if DEBUG
        _limitsDraft = State(initialValue: model.demoLimitsDraft)
        #endif
    }

    private var changed: Bool { name.trimmingCharacters(in: .whitespaces) != project.name || description != project.description }
    /// The Core's reason when the link name cannot change now (`slug_locked`); a running project is locked even on an older Core.
    private var linkLock: String? {
        SettingsSave.linkLock(project.slugLocked, running: project.tag == .running || project.tag == .starting)
    }
    private var linkLocked: Bool { linkLock != nil }
    private var defaultSection: SettingsSave {
        SettingsSave.defaultAction(
            touched: touched, showing: [
                .name: changed, .running: !runningPatch.isEmpty, .link: slug != project.slug,
            ])
    }
    private var nameProblem: String? { ProjectRules.nameProblem(name) }
    private var slugProblem: String? { slug == project.slug ? nil : ProjectRules.slugProblem(slug) }
    private var limitsNow: ProjectLimits { limitsDraft ?? project.limits }
    private var runnerNow: String { runnerDraft ?? project.runner }
    private var runningPatch: ProjectPatch { ProjectsModel.runningPatch(from: project, runner: runnerNow, limits: limitsNow) }
    private var kinds: [ProjectKind] { project.allKinds }

    var body: some View {
        ModulePage(title: "Settings", module: .settings, tools: { EmptyView() }) {
            GlassScroll {
                HStack(alignment: .top, spacing: Space.s4) {
                    VStack(alignment: .leading, spacing: Space.s4) {
                        nameAndLook
                        if kinds.contains(where: \.runs) { running }
                        ArchiveDeleteBlock(model: model, project: project, index: 4)
                    }
                    VStack(alignment: .leading, spacing: Space.s4) {
                        whatItIs
                        if insights.supported { fetching }
                        link
                    }
                }
                .padding(.horizontal, Space.s5).padding(.bottom, Space.s4)
            }
        }
        .task(id: project.id) { await insights.loadTuning() }
        .task { await model.loadRunners() }
        // Leaving the space (Esc, Back) asks first while there is something unsaved here.
        .onChange(of: changed || slug != project.slug || limitsDraft != nil || runnerDraft != nil, initial: true) { _, dirty in
            model.setDraft(project.id, dirty: dirty)
        }
        .onDisappear { model.setDraft(project.id, dirty: false) }
        .onChange(of: project.name) { old, new in if name == old { name = new } }
        .onChange(of: project.description) { old, new in if description == old { description = new } }
        .onChange(of: project.slug) { old, new in if slug == old { slug = new } }
        .onChange(of: name) { _, _ in touched = .name }
        .onChange(of: description) { _, _ in touched = .name }
        .onChange(of: slug) { _, _ in touched = .link }
        .onChange(of: limitsDraft) { _, _ in touched = .running }
        .onChange(of: runnerDraft) { _, _ in touched = .running }
        .onChange(of: project.limits) { _, new in if limitsDraft == new { limitsDraft = nil } }
        .onChange(of: project.runner) { _, new in if runnerDraft == new { runnerDraft = nil } }
        .accessibilityIdentifier("project-page-Settings")
    }

    // MARK: Name and look

    private var nameAndLook: some View {
        GlassSection("Name and look", sub: "What it is called, and its colour.", symbol: "pencil", hue: hue, index: 0) {
            VStack(alignment: .leading, spacing: Space.s3) {
                CoreTextField(
                    "Name", placeholder: "Project name", text: $name, error: changed ? nameProblem : nil,
                    onSubmit: saveName)
                CoreTextField("Description", placeholder: "What it is, in a line", text: $description, onSubmit: saveName)
                VStack(alignment: .leading, spacing: Space.s2) {
                    CoreFieldLabel("Colour")
                    AccentPicker(
                        selection: Binding(get: { model.colour(project) }, set: { model.setColour($0, for: project) }))
                }
                if let e = errors[.name] { CoreFieldError(e) }
                saveBar(.name, show: changed, disabled: nameProblem != nil) {
                    name = project.name
                    description = project.description
                    errors[.name] = nil
                } save: { saveName() }
            }
        }
        .onChange(of: name) { _, _ in errors[.name] = nil }
    }

    private func saveName() {
        guard changed, nameProblem == nil, !model.busy else { return }
        Task {
            model.clearWriteError()
            if await model.saveGeneral(project, name: name, description: description) { errors[.name] = nil } else {
                errors[.name] = model.writeError
                model.clearWriteError()
            }
        }
    }

    private func saveLink() {
        guard slug != project.slug, slugProblem == nil, !linkLocked, !model.busy else { return }
        Task {
            model.clearWriteError()
            if await model.saveGeneral(project, name: project.name, description: project.description, slug: slug) {
                errors[.link] = nil
            } else {
                errors[.link] = model.writeError
                model.clearWriteError()
            }
        }
    }

    private func saveBar(
        _ section: SettingsSave, show: Bool, disabled: Bool, revert: @escaping () -> Void, save: @escaping () -> Void
    ) -> some View {
        HStack(spacing: Space.s2) {
            if show {
                Button("Revert", action: revert).buttonStyle(CoreButtonStyle(.secondary, size: .small))
                Button("Save", action: save).buttonStyle(CoreButtonStyle(.prominent, size: .small, busy: model.busy))
                    .disabled(disabled || model.busy || model.readOnly)
                    .keyboardShortcut(defaultSection == section ? .defaultAction : nil)
                    .help("Saves the changes above with one Touch ID")
            }
        }
        .frame(minHeight: show ? MacSize.controlMd : 0)
        .animation(Motion.out(Motion.ui), value: show)
    }

    // MARK: What it is

    private var whatItIs: some View {
        GlassSection(
            "What it is",
            sub: model.core112
                ? "Pick every type that fits. The pages follow what each needs."
                : "One type only on this Core. Update the Core to pick several.",
            symbol: "square.grid.2x2", hue: hue, index: 1
        ) {
            VStack(alignment: .leading, spacing: Space.s2) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s2), GridItem(.flexible())], spacing: Space.s2) {
                    ForEach(ProjectKind.allCases) { k in
                        GlassToggleTile(
                            SettingsKindWords.name(k), sub: SettingsKindWords.adds(k), symbol: k.symbol,
                            isOn: Binding(
                                get: { kinds.contains(k) },
                                set: { _ in
                                    kindTapped = true
                                    model.tapKind(k, for: project)
                                }),
                            fill: true
                        )
                        // The chosen tile keeps its look when nothing can change: it reads as selected, not as disabled.
                        .disabled((model.readOnly || model.busy) && !kinds.contains(k))
                    }
                }
                if kindTapped, let e = model.writeError { CoreFieldError(e) }
            }
        }
    }

    // MARK: Fetching

    /// How often the Core fetches the repos by itself (the Core's own setting, per project).
    private var fetching: some View {
        GlassSection(
            "Fetch interval", sub: "How often the Core copies the repos.", symbol: "arrow.triangle.2.circlepath",
            hue: hue, index: 2
        ) {
            VStack(alignment: .leading, spacing: Space.s2) {
                SettingRow("Every", symbol: "clock") {
                    CoreSelect(
                        nil,
                        selection: Binding(
                            get: { insights.tuning.fetchInterval },
                            set: { v in Task { await insights.set(fetchInterval: v) } }),
                        options: FetchInterval.options.map { CoreSelectOption($0.minutes, $0.title) }
                    )
                    .disabled(model.readOnly || !insights.tuningLoaded).frame(width: Space.s8 * 6)
                }
                PgQuiet("The Core copies each repo by itself. Fetch Now on the Code page does it at once.")
            }
        }
    }

    // MARK: Running

    private var running: some View {
        GlassSection(
            "Running", sub: "Where it runs and how much it may use.", symbol: "play.circle", hue: hue, index: 3
        ) {
            VStack(alignment: .leading, spacing: Space.s3) {
                SettingRow("Runs on", symbol: "server.rack", labelWidth: 128) { runnerChoice }
                SettingRow("CPU", symbol: "cpu", labelWidth: 128) {
                    pick(
                        ProjectsOptions.coreChoice(limitsNow),
                        ProjectsOptions.cores.map { CoreSelectOption($0, $0 == 1 ? "1 core" : "\($0) cores") }
                    ) { n in
                        var l = limitsNow
                        l.cpus = Double(n)
                        return l
                    }
                }
                SettingRow("Memory", symbol: "memorychip", labelWidth: 128) {
                    pick(
                        ProjectsOptions.memoryChoice(limitsNow),
                        ProjectsOptions.memoryGB.map { CoreSelectOption($0, "\($0) GB") }
                    ) { g in
                        var l = limitsNow
                        l.memoryMb = Int64(g) * 1024
                        return l
                    }
                }
                SettingRow("Idle stop", symbol: "moon.zzz", labelWidth: 128) {
                    pick(
                        ProjectsOptions.idleChoice(limitsNow),
                        ProjectsOptions.idleChoices.map { CoreSelectOption($0.minutes, $0.title) }
                    ) { m in ProjectsOptions.setIdle(limitsNow, minutes: m) }
                }
                if insights.supported, !insights.environments.isEmpty {
                    SettingRow("Environment", symbol: "leaf", labelWidth: 128) {
                        CoreSelect(
                            nil,
                            selection: Binding(
                                get: { insights.tuning.defaultEnvironment ?? insights.environments[0] },
                                set: { v in Task { await insights.set(defaultEnvironment: v) } }),
                            options: insights.environments.map { CoreSelectOption($0, $0) }
                        )
                        .disabled(model.readOnly).frame(width: Space.s8 * 5)
                    }
                }
                saveBar(.running, show: !runningPatch.isEmpty, disabled: false) {
                    limitsDraft = nil
                    runnerDraft = nil
                } save: {
                    let (l, r) = (limitsNow, runnerNow)
                    Task {
                        if await model.saveRunning(project, runner: r, limits: l) {
                            limitsDraft = nil
                            runnerDraft = nil
                        }
                    }
                }
            }
        }
    }

    private func pick(_ current: Int, _ options: [CoreSelectOption<Int>], _ make: @escaping (Int) -> ProjectLimits) -> some View {
        CoreSelect(nil, selection: Binding(get: { current }, set: { limitsDraft = make($0) }), options: options)
            .disabled(model.readOnly || model.busy).frame(width: Space.s8 * 5)
    }

    @ViewBuilder private var runnerChoice: some View {
        if model.runnerSupported {
            CoreSelect(
                nil,
                selection: Binding(
                    get: { WizardRunner(rawValue: runnerNow) ?? .auto }, set: { runnerDraft = $0.rawValue }),
                options: WizardRunner.allCases.map { CoreSelectOption($0, $0.title) }
            )
            .disabled(model.readOnly || model.busy).frame(width: Space.s8 * 5)
            .help((WizardRunner(rawValue: runnerNow) ?? .auto).line(model.runners))
        } else {
            Text(model.coreName).help("This Core keeps one place for now. Update it to choose where projects run.")
        }
    }

    // MARK: Link

    private var link: some View {
        GlassSection("Link", sub: "Its address, and who can open it.", symbol: "link", hue: hue, index: 5) {
            VStack(alignment: .leading, spacing: Space.s3) {
                if kinds.contains(.web) {
                    GlassToggleTile(
                        "Public link", sub: "Anyone with it can see the site, not your code", symbol: "lock",
                        onSymbol: "globe",
                        isOn: Binding(get: { project.expose }, set: { on in Task { await model.setExpose(project, on) } }),
                        fill: true
                    )
                    .disabled(model.readOnly || model.exposing.contains(project.id))
                }
                VStack(alignment: .leading, spacing: Space.s1) {
                    CoreTextField(
                        "Link name", placeholder: "atlas-notes", text: $slug, error: slugProblem ?? errors[.link],
                        onSubmit: saveLink
                    )
                    .disabled(model.readOnly || linkLocked)
                    .help(linkLock ?? "")
                    PgQuiet(linkLock ?? "\(ProjectRules.host(slug)). It can change while the project is stopped.")
                }
                saveBar(.link, show: slug != project.slug, disabled: slugProblem != nil || linkLocked) {
                    slug = project.slug
                    errors[.link] = nil
                } save: { saveLink() }
            }
        }
    }
}
