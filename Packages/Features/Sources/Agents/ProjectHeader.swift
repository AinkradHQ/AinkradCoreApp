import CoreUI
import SwiftUI

/// A project's header in the sidebar: chevron, its letter on a tile in the project's colour, its name, then an amber square
/// and how many of its sessions need you, or the plain count. Click folds it.
struct ProjectHeader: View {
    let group: ProjectGroup
    let folded: Bool
    let waiting: Set<String>
    let toggle: () -> Void
    @Environment(\.corePalette) private var palette

    /// A steady colour per project name, from the shared hues (amber stays for Needs You).
    static func tint(_ name: String) -> Color {
        let hues = [GlassInk.blue, GlassInk.green, GlassInk.slate, Color(red: 0.55, green: 0.42, blue: 0.85)]
        return hues[Int(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ UInt32($1.value)) & 0xFFFF } % UInt32(hues.count))]
    }

    var body: some View {
        let needs = group.rows.reduce(0) { $0 + (waiting.contains($1.id) ? 1 : 0) }
        Button(action: toggle) {
            HStack(spacing: Space.s2) {
                Image(systemName: "chevron.down").coreFont(size: MacTextSize.meta, weight: .semibold)
                    .rotationEffect(.degrees(folded ? -90 : 0)).frame(width: Space.s3)
                    .foregroundStyle(palette.text2)
                Text(group.id == SidebarGroups.noProjectID ? "–" : group.name.prefix(1).uppercased())
                    .coreFont(size: MacTextSize.meta, weight: .bold).foregroundStyle(.white)
                    .frame(width: Space.s4 + 2, height: Space.s4 + 2)
                    .background(
                        group.id == SidebarGroups.noProjectID ? GlassInk.slate : Self.tint(group.name),
                        in: coreShape(Space.s1 + 1)
                    )
                    .accessibilityHidden(true)
                Text(group.name).coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Space.s2)
                if needs > 0 { StateSquare(kind: .needs) }
                Text("\(needs > 0 ? needs : group.count)").coreFont(size: MacTextSize.meta)
                    .foregroundStyle(needs > 0 ? GlassInk.amberInk : palette.text2).monospacedDigit()
            }
            .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlMd + 2).contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .help(folded ? "Show the AI sessions of \(group.name)" : "Fold the AI sessions of \(group.name)")
        .accessibilityLabel("\(group.name), \(group.count) AI sessions" + (needs > 0 ? ", \(needs) need you" : ""))
        .accessibilityValue(folded ? "folded" : "open")
    }
}

/// The small state square: the state's colour, breathing while it runs (still under Reduce Motion).
struct StateSquare: View {
    let kind: SidebarKind
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var beat = false

    private var fill: Color {
        switch kind {
        case .run: GlassInk.green
        case .needs: GlassInk.amber
        case .turn: palette.text
        case .fail: GlassInk.red
        case .done: palette.text2.opacity(0.6)
        case .hollow: palette.text2.opacity(0.35)
        }
    }

    var body: some View {
        coreShape(2).fill(fill).frame(width: 7, height: 7)
            .opacity(kind == .run && !reduce && beat ? 0.45 : 1)
            .animation(
                kind == .run && !reduce ? .easeInOut(duration: Motion.tick).repeatForever(autoreverses: true) : nil,
                value: beat
            )
            .onAppear { beat = true }
            .accessibilityHidden(true)
    }
}
