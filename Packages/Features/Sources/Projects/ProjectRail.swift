import CoreUI
import SwiftUI

/// The thin icon rail of the space (details v2): one icon per module the project's kinds give it, Settings at the foot. Each
/// shows what it is for on hover; ⌘1, ⌘2… open them in the order they are shown. A module that needs you wears a small square.
struct ProjectRail: View {
    let model: ProjectsModel
    let project: ProjectItem

    @Environment(\.spacePane) private var pane
    private var modules: [ProjectModule] { ProjectModule.rail(for: project.allKinds) }
    /// Only the space in front owns the ⌘ keys: two panes showing projects would both claim ⌘1.
    private var owns: Bool { model.host.shell.activePane.map { $0 == pane } ?? true }
    private var needsYou: Bool { project.live?.sessions.contains { $0.state == .needsYou } ?? false }

    var body: some View {
        let order = modules + [.settings]
        VStack(spacing: Space.s1) {
            ForEach(Array(modules.enumerated()), id: \.element) { i, m in tile(m, key: ProjectModule.key(at: i)) }
            Spacer(minLength: 0)
            tile(.settings, key: ProjectModule.key(at: order.count - 1))
        }
        .padding(Space.s2)
        // The approved details v2 rail: 56 pt wide, 40 pt tiles, 4 pt apart, 8 pt in from every edge.
        .frame(width: Space.s8 + Space.s6).frame(maxHeight: .infinity)
        .coreWell(radius: Radius.pane)
        .accessibilityElement(children: .contain)
    }

    private func tile(_ m: ProjectModule, key: Int?) -> some View {
        RailTile(
            module: m, key: key, ownsKeys: owns, selected: model.moduleOf(project.id) == m,
            marked: m == .ai && needsYou
        ) { model.go(m, in: project.id) }
    }
}

/// A rail tile at the approved 40 pt (CoreIconButton is 28 pt only: gap G7). Fills, hover and press are CoreUI's.
private struct RailTile: View {
    let module: ProjectModule
    let key: Int?
    let ownsKeys: Bool
    let selected: Bool
    let marked: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.corePalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: module.symbol).coreFont(size: MacTextSize.title, weight: .medium)
                .foregroundStyle(selected ? palette.navActiveInk : hovering ? palette.text : palette.text2)
                .coreEnterBounce(hovering)
                .frame(width: Space.s8 + Space.s2, height: Space.s8 + Space.s2)
                .background(
                    selected ? palette.navActive : hovering ? palette.uDimHover : .clear,
                    in: coreShape(Radius.control)
                )
                .overlay(alignment: .topTrailing) {
                    if marked {
                        CountBadge(1, tone: .needsYou, label: "needs you").offset(x: Space.s1, y: -Space.s1).transition(.opacity)
                    }
                }
                .contentShape(coreShape(Radius.control))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.95))
        .onHover { hovering = $0 }
        .animation(Motion.out(Motion.hover), value: hovering)
        .animation(Motion.out(Motion.ui), value: selected)
        .keyboardShortcut(
            ownsKeys ? key.map { KeyboardShortcut(KeyEquivalent(Character("\($0)")), modifiers: .command) } : nil
        )
        .help("\(module.title)\(key.map { "  ⌘\($0)" } ?? ""). \(module.help)\(marked ? ". A session needs you" : "")")
        .accessibilityLabel(module.title + (marked ? ", needs you" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("project-rail-\(module.title)")
    }
}
