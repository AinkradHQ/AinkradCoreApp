import CoreUI
import SwiftUI

/// The first letter of a project on its colour (one of the design system's accents): the card's avatar and the top bar's.
struct ProjectMark: View {
    let name: String
    let colour: ProjectColour
    var size: CGFloat = MacSize.controlLg
    var body: some View {
        // IconTile's recipe (G2 has no letter tile yet): the letter in the colour's ink on a quiet well, same corners.
        Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
            .coreFont(size: size * 0.46, weight: .semibold)
            .foregroundStyle(GlassInk.ink(colour.fill))
            .frame(width: size, height: size)
            .background(GlassInk.well, in: coreShape(size > 40 ? Radius.cardMac : Radius.control))
            .accessibilityHidden(true)
    }
}

/// A project's state as the design system's badge: always the state word (the link lives in the space's stage header).
/// `starting` is a Start that was asked for and has not shown yet: the word says so before the Core does.
struct ProjectStateBadge: View {
    let project: ProjectItem
    var starting = false

    private var isStarting: Bool { starting || (project.tag == .starting && !project.archived) }

    var body: some View {
        let b = starting ? ("Starting…", Tone.warn, "gearshape") : project.badge
        StateBadge(b.0, tone: b.1, symbol: b.2)
            .coreBreathing(isStarting)
            .contentTransition(.opacity)
            .accessibilityLabel("State: \(b.0)")
    }
}

struct ProjectCard: View {
    /// The mockup's picture height: 226, so a card is 300 tall.
    static let thumbHeight: CGFloat = 226
    let model: ProjectsModel
    let project: ProjectItem
    let index: Int
    let settled: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var lit: Bool {
        #if DEBUG
        let forced = model.debugHover == project.id
        #else
        let forced = false
        #endif
        return hovering || model.cursor == project.id || forced
    }

    /// A Start was asked for and the project has not started yet.
    private var startPending: Bool { model.controlling.contains(project.id) && project.tag != .running }
    private var starting: Bool { startPending || project.tag == .starting }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            thumbnail
            info
        }
        .padding(Space.s2)
        .projectCardSurface(lit: lit)
        .contentShape(coreShape(Radius.pane))
        .onTapGesture { model.openProject(project.id) }
        .coreRise(settled, index)
        .transition(reduce ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
        .animation(Motion.out(Motion.hover), value: lit)
        .onHover { hovering = $0 }
        .contextMenu { CardMenu(model: model, project: project) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(project.name), \(project.subtitle)")
        .coreActivates { model.openProject(project.id) }
        .accessibilityIdentifier("project-card-\(project.slug)")
    }

    private var thumbnail: some View {
        ZStack(alignment: .bottom) {
            Color.clear.coreWell(radius: Radius.control)
            ProjectPicture(project: project, colour: model.colour(project))
            // A soft floor under the hover buttons so they read on a light page.
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                .frame(height: Space.s8 * 2).opacity(lit ? 1 : 0).allowsHitTesting(false)
            HStack(alignment: .bottom) {
                Spacer(minLength: Space.s2)
                if lit { hoverActions.transition(.opacity) }
            }
            .padding(Space.s2)
            if starting {
                StartingLine().padding(.horizontal, Space.s2).padding(.bottom, Space.s1).transition(.opacity)
            }
        }
        .frame(height: ProjectCard.thumbHeight)
        .clipShape(coreShape(Radius.control))
        .animation(Motion.out(Motion.ui), value: starting)
    }

    private var hoverActions: some View { CardHoverActions(model: model, project: project) }

    private var info: some View {
        HStack(spacing: Space.s3) {
            ProjectMark(name: project.name, colour: model.colour(project))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Space.s2) {
                    Text(project.name).coreFont(size: MacTextSize.title, weight: .semibold).lineLimit(1)
                    Spacer(minLength: 0)
                    ProjectStateBadge(project: project, starting: startPending && project.tag != .starting)
                }
                Text(project.subtitle).foregroundStyle(GlassInk.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, Space.s1).padding(.bottom, Space.s1)
        .help(project.kind == .web ? project.name : "\(project.name) · \(project.kind.title)")
    }
}

/// The line along the foot of a card's picture while the project starts: CoreUI's working bar at the card's width.
struct StartingLine: View {
    var body: some View {
        GeometryReader { g in CoreWorkingBar(width: g.size.width) }.frame(height: Space.s1)
    }
}

/// The last card of the gallery: start another.
struct NewProjectCard: View {
    let model: ProjectsModel
    let index: Int
    let settled: Bool
    @State private var hovering = false
    @Environment(\.coreAccent) private var paneAccent

    var body: some View {
        // The same bones as a project card, so the grid stays one height; the content is centred.
        Button {
            if !model.readOnly { model.newProject() }
        } label: {
            VStack(spacing: Space.s3) {
                Color.clear.frame(height: ProjectCard.thumbHeight)
                Color.clear.frame(height: MacSize.controlLg)
            }
            .padding(Space.s2)
            .overlay {
                VStack(spacing: Space.s2) {
                    IconTile("plus", hue: GlassInk.accent(paneAccent), size: 44, bounce: hovering)
                        .padding(.bottom, Space.s1)
                    Text("New Project").coreFont(size: MacTextSize.title, weight: .semibold)
                    Text("Name it, add repos from GitHub").foregroundStyle(GlassInk.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .projectCardSurface(lit: hovering)
            .contentShape(coreShape(Radius.pane))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.pane))
        .coreRise(settled, index)
        .transition(.opacity)
        .animation(Motion.out(Motion.hover), value: hovering)
        .onHover { hovering = $0 }
        .accessibilityLabel("New Project")
        .accessibilityIdentifier("project-card-new")
    }
}

/// A card on its way: soft wells in the card's shape.
struct ProjectCardSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            CoreSkeleton(coreShape(Radius.control)).frame(height: ProjectCard.thumbHeight)
            HStack(spacing: Space.s3) {
                CoreSkeleton(coreShape(Radius.control)).frame(width: MacSize.controlLg, height: MacSize.controlLg)
                VStack(alignment: .leading, spacing: Space.s1) {
                    CoreSkeleton(coreShape(Radius.chip)).frame(width: Space.s8 * 4, height: Space.s4)
                    CoreSkeleton(coreShape(Radius.chip)).frame(width: Space.s8 * 6, height: Space.s3)
                }
            }
            .padding(.horizontal, Space.s1).padding(.bottom, Space.s1)
        }
        .padding(Space.s2)
        .projectCardSurface()
        .accessibilityHidden(true)
    }
}
