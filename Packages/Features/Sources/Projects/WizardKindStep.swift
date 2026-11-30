import CoreUI
import SwiftUI

/// "What are you making?": the four kinds, the chosen ones marked. A Core that keeps several kinds gets toggles (as in
/// Settings, "What it is"); an older one a single choice.
struct WizardKindTiles: View {
    let kinds: [ProjectKind]
    let several: Bool
    let pick: (ProjectKind) -> Void

    var body: some View {
        let all = ProjectKind.allCases
        return VStack(spacing: Space.s2) {
            if several {
                ForEach(Array(stride(from: 0, to: all.count, by: 2)), id: \.self) { i in
                    HStack(spacing: Space.s2) {
                        ForEach(all[i..<min(i + 2, all.count)]) { k in
                            GlassToggleTile(
                                k.tileTitle, sub: k.tagline, symbol: k.symbol,
                                isOn: Binding(get: { kinds.contains(k) }, set: { _ in pick(k) }), fill: true
                            )
                            .accessibilityIdentifier("project-new-kind-\(k.rawValue)")
                        }
                    }
                }
            } else {
                VStack(spacing: 2) {
                    ForEach(all) { k in
                        RadioRow(k.tileTitle, subtitle: k.tagline, symbol: k.symbol, selected: kinds.first == k) { pick(k) }
                            .accessibilityIdentifier("project-new-kind-\(k.rawValue)")
                    }
                }
            }
        }
    }
}

/// The Code step's one line when the repos corrected the kind: "Looks like an App: Swift, iOS · Change · Undo".
struct WizardCorrectionLine: View {
    let correction: KindCorrection
    let change: () -> Void
    let undo: () -> Void

    var body: some View {
        CoreNotice(symbol: correction.to.symbol, title: correction.line, tone: .done) {
            HStack(spacing: Space.s1) {
                Button("Change", action: change).buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help("Pick the kind yourself")
                Button("Undo", action: undo).buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help("Back to \(correction.from.tileTitle)")
            }
        }
    }
}

/// Review, Brain: a new place named after the project, or one the person already keeps notes in.
struct WizardBrainChoice: View {
    let model: ProjectsModel
    let name: String
    @Binding var place: BrainPlace?
    @Binding var existing: Bool
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if let places = model.places {
                VStack(spacing: Space.s1) {
                    RadioRow(
                        "New room · Best",
                        subtitle: "A room named “\(name.trimmingCharacters(in: .whitespaces))”, just for this project.",
                        symbol: "plus.square", selected: !existing
                    ) { existing = false }
                    RadioRow(
                        "Use an existing room",
                        subtitle: places.isEmpty
                            ? "Every room already belongs to a project." : "Link a room you already keep notes in.",
                        symbol: "square.stack", selected: existing
                    ) {
                        existing = true
                        if place == nil { place = places.first }
                    }
                    .disabled(places.isEmpty)
                    .help(places.isEmpty ? "Every room already belongs to a project." : "")
                }
                if existing, !places.isEmpty {
                    VStack(spacing: Space.s1) {
                        ForEach(places) { p in
                            CoreRow(p.name, symbol: "square.stack", selected: place == p) { place = p }
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: coreMove(reduce, -6))))
                }
            } else {
                Text("This Core has no Brain, so the project gets no room. You can turn the Brain on later.")
                    .foregroundStyle(palette.text2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(Motion.out(Motion.ui), value: existing)
        .task { await model.loadPlaces() }
    }
}

/// Review, runner: where it runs (an app: where it builds). A choice that cannot be made says why.
struct WizardRunnerChoice: View {
    let model: ProjectsModel
    let kind: ProjectKind
    let appleCode: Bool
    @Binding var runner: WizardRunner
    @Environment(\.corePalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            VStack(spacing: Space.s1) {
                ForEach(WizardRunner.allCases, id: \.self) { r in
                    let why = r.unavailable(
                        kind: kind, runners: model.runners, supported: model.runnerSupported, appleCode: appleCode)
                    RadioRow(
                        r == .auto ? "\(r.title) · Best" : r.title, subtitle: why ?? r.line(model.runners, kind: kind),
                        symbol: r.symbol, selected: runner == r
                    ) { runner = r }
                    .disabled(why != nil)
                    .help(why ?? "")
                }
            }
            if kind == .app {
                Text("Apple apps need a Mac to build. You can change this later.").foregroundStyle(palette.text2)
            }
        }
    }
}

/// Review, link: private to this Mac's Core, or a public link anyone can open.
struct WizardLinkChoice: View {
    let host: String
    @Binding var isPublic: Bool

    var body: some View {
        VStack(spacing: Space.s1) {
            RadioRow(
                "Private · Best", subtitle: "Only you can open the project page.", symbol: "lock", selected: !isPublic
            ) { isPublic = false }
            RadioRow(
                "Public link", subtitle: "Anyone with \(host) sees the page, not your code.", symbol: "link",
                selected: isPublic
            ) { isPublic = true }
        }
    }
}
