import CoreUI
import SwiftUI

enum ProjectHeader {
    /// A steady colour per project name, from the shared hues (amber stays for Needs You). `accent` is the pane's own
    /// (the caller reads `\.coreAccent`), so an app with its own Look keeps its accent here too.
    static func tint(_ name: String, accent: Color) -> Color {
        let hues = [accent, GlassInk.green, GlassInk.slate, Color(red: 0.55, green: 0.42, blue: 0.85)]
        return hues[Int(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ UInt32($1.value)) & 0xFFFF } % UInt32(hues.count))]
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
