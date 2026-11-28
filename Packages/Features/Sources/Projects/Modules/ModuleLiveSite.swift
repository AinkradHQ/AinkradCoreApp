import AppKit
import CoreUI
import SwiftUI

/// The Live site focused page (details v2): the Overview's stage full size (its browser frame, widths and state covers), and an
/// inspector island on the right with the link, the public switch and the idle stop.
struct ModuleLiveSite: View {
    let model: ProjectsModel
    let project: ProjectItem
    @State private var stageKind: ProjectKind? = .web

    private var running: Bool { project.tag == .running }

    var body: some View {
        // The approved details v2 page: the Overview's stage, full height (browser frame, widths, covers), and the inspector.
        HStack(alignment: .top, spacing: Space.s4) {
            OverviewStage(model: model, project: project, kind: $stageKind)
            inspector.frame(width: 340)
        }
        .accessibilityIdentifier("project-page-Live site")
    }

    // MARK: inspector

    private var inspector: some View {
        ModulePage(title: "Live site", module: .live, tools: { EmptyView() }) {
            VStack(alignment: .leading, spacing: 0) {
                PgBlock("Link") {
                    HStack(spacing: Space.s2) {
                        runsMono(project.link)
                        Spacer(minLength: 0)
                        CoreIconButton(symbol: "doc.on.doc", label: "Copy the link") { model.copyLink(project) }
                            .disabled(!project.expose).help(
                                project.expose ? "Copy the link" : "Turn the public link on to copy it")
                    }
                    GlassToggleTile(
                        "Public",
                        sub: project.expose
                            ? "Anyone with the link can open it while it runs" : "Off: only your devices can open it",
                        symbol: "globe",
                        isOn: Binding(
                            get: { project.expose }, set: { on in Task { await model.setExpose(project, on) } }),
                        fill: true
                    )
                    .disabled(model.readOnly || model.exposing.contains(project.id))
                }
                PgBlock("Stops by itself") { idle }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s5).frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private var idle: some View {
        let l = project.limits
        if l.idleNever {
            PgQuiet("Never. It runs until you stop it.")
        } else if running, let i = BuildWords.idle(project.live?.idle) {
            PgQuiet("After \(l.idleMinutes) idle minutes · idle \(i.now) min now")
            CoreMeter(Double(i.now) / Double(max(i.of, 1)), label: "Idle time until it stops")
        } else {
            PgQuiet("After \(l.idleMinutes) idle minutes with no visits.")
        }
    }
}

/// Words shared by the pages of details v2.
enum ProjectSpaceCopy {
    static let cannot = "Not available while this device cannot change projects or the Core is unreachable"
}
