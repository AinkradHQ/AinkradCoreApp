import CoreUI
import SwiftUI

/// The three blocks of Settings that each have their own Save, and which one Return belongs to.
enum SettingsSave: Hashable, Sendable {
    case name, running, link

    /// The section whose Save is the default action: the one worked in last while it has changes, else the first with some.
    static func defaultAction(touched: SettingsSave, showing: [SettingsSave: Bool]) -> SettingsSave {
        if showing[touched] == true { return touched }
        return [SettingsSave.name, .link, .running].first { showing[$0] == true } ?? touched
    }

    /// The words for a locked link name, from the Core's `slug_locked` (`running` or `has_secrets`); nil when it can change.
    static func linkLock(_ locked: String?, running: Bool) -> String? {
        switch locked {
        case "running": "Stop the project to change its link name."
        case "has_secrets": "The link name is part of this project’s secrets, so it cannot change. Delete the secrets first."
        default: running ? "Stop the project to change its link name." : nil
        }
    }
}

/// The words of a type tile in "What it is".
enum SettingsKindWords {
    static func name(_ k: ProjectKind) -> String {
        switch k {
        case .web: "Web"
        case .app: "App"
        case .infra: "Infra"
        case .other: "Docs"
        }
    }

    static func adds(_ k: ProjectKind) -> String {
        switch k {
        case .web: "Live site, link"
        case .app: "Builds, devices"
        case .infra: "Services, health"
        case .other: "Docs and notes"
        }
    }
}

/// Archive or delete, each with its words; Delete asks for the project's name first.
struct ArchiveDeleteBlock: View {
    let model: ProjectsModel
    let project: ProjectItem
    var index = 0
    @State private var confirming = false
    @State private var typed = ""
    @Environment(\.coreAccent) private var accent

    private var matches: Bool { typed.trimmingCharacters(in: .whitespaces) == project.name }

    var body: some View {
        GlassSection(
            "Archive or delete", sub: "Take it out of the way, or remove it for good.", symbol: "archivebox",
            hue: GlassInk.accent(accent), index: index
        ) {
            line(
                "Archive",
                model.insightsService == nil
                    ? "Stops it and hides it. Repos, secrets and the Brain room stay. This Core cannot bring it back from here."
                    : "Stops it and hides it. Repos, secrets and the Brain room stay. Undo for a few seconds.",
                button: model.insightsService == nil ? "Archive…" : "Archive", symbol: "archivebox", danger: false
            ) {
                if model.insightsService == nil {
                    model.confirmArchive(project)
                } else {
                    Task { await model.archive(project) }
                }
            }
            if model.core112 {
                line(
                    "Delete permanently",
                    "Removes the project, its copies and runs. Your repos stay on GitHub and the Brain room stays.",
                    button: "Delete…", symbol: "trash", danger: true,
                    block: model.isRunningOrStarting(project) ? "Stop it first." : nil
                ) { withAnimation(Motion.out(Motion.ui)) { confirming = true } }
                if confirming { confirm }
            }
        }
    }

    private func line(
        _ title: String, _ sub: String, button: String, symbol: String, danger: Bool, block: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).coreFont(size: MacTextSize.body, weight: .semibold)
                Text(sub).foregroundStyle(GlassInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: Space.s1) {
                SectionAction(button, symbol: symbol, danger: danger, action: action)
                    .disabled(model.readOnly || model.busy || block != nil)
                    .help(model.readOnly ? "This device can look at projects but not change them." : block ?? sub)
                if let block { Text(block).coreFont(size: MacTextSize.meta).foregroundStyle(GlassInk.secondary) }
            }
        }
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            CoreTextField(
                "Type “\(project.name)” to delete it for good", placeholder: project.name, text: $typed,
                error: typed.isEmpty || matches ? nil : "That is not the project’s name.")
            HStack(spacing: Space.s2) {
                Spacer(minLength: 0)
                Button("Cancel") {
                    withAnimation(Motion.out(Motion.ui)) {
                        confirming = false
                        typed = ""
                    }
                }
                .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                Button("Delete Permanently") { Task { await model.deleteForever(project) } }
                    .buttonStyle(CoreButtonStyle(.danger, size: .small, busy: model.busy))
                    .disabled(!matches || model.busy)
                    .help(matches ? "Delete \(project.name) for good" : "Type the project’s name first")
            }
        }
        .transition(.opacity)
    }
}
