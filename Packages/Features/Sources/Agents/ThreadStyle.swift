import CoreUI
import SwiftUI

/// The "Thread" look (AI Sessions v6): separate rounded panes on a darker ground, stepped by tone, never by lines. Values are
/// the mockup's `:root` (night) and `html[data-theme=day]`; `GlassInk.adaptive` switches them with the app's Day/Night.
enum ThreadInk {
    private static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(
            red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255,
            opacity: a)
    }
    private static func pair(_ night: UInt32, _ day: UInt32) -> Color { GlassInk.adaptive(hex(night), day: hex(day)) }

    static let pane = pair(0x15161A, 0xF7F8FA)
    // Cards and wells are the design system's translucent wells, not solid greys (Ahmed, 2026-12-01: "very dark, not our
    // design system"): raise = a card, well = a step up (selected, inner), well2 = a step more, code = a quiet inset.
    static let raise = GlassInk.well
    static let well = GlassInk.wellHover
    static let well2 = GlassInk.adaptive(.white.opacity(0.18), day: Color.black.opacity(0.09))
    static let code = GlassInk.adaptive(.black.opacity(0.18), day: Color.black.opacity(0.035))
    // Text and status follow the design system (Ahmed, 2026-12-01: "enhance the colours in every theme and wallpaper").
    // Fixed greys fell to about 2.5:1 on light glass and tinted wallpapers; these are the Look's own ink at three
    // strengths, so they move with Day/Night and whatever shows through the pane. The third level is the least that
    // still reads 4.5:1 over the panes (white 55 % at night, day ink 58 % by day).
    static let ink = GlassInk.primary
    static let ink2 = GlassInk.secondary
    static let ink3 = GlassInk.adaptive(.white.opacity(0.55), day: hex(0x0F172A, 0.58))
    static let amber = GlassInk.amberInk
    static let add = GlassInk.green
    static let del = GlassInk.redInk
    static let bad = GlassInk.redInk
    static let hover = GlassInk.adaptive(.white.opacity(0.05), day: .black.opacity(0.04))
    static let scrim = GlassInk.adaptive(.black.opacity(0.45), day: hex(0x141820, 0.18))
    /// The user's chosen Look accent (never hard-coded blue).
    static func accent(_ own: CoreAccent? = nil) -> Color { GlassInk.accent(own) }
}

enum ThreadMetrics {
    static let paneRadius: CGFloat = 14
    static let paneGap: CGFloat = 6
    static let column: CGFloat = 720
    static let sidebar: CGFloat = 268
    static let header: CGFloat = 50
}

extension View {
    /// One pane of the frame: the pane tone, radius 14, clipped.
    /// Filled with the Look in force (Settings, Appearance, or AI Sessions' own Look): its tint, transparency and blur, the
    /// same surface every other app's pane uses (Ahmed, 2026-11-30: the panes ignored Appearance). The gaps between panes
    /// show the desktop, as the separate panes of the mockup do.
    func threadPane() -> some View {
        background { ThreadPaneFill(radius: ThreadMetrics.paneRadius) }
            .clipShape(coreShape(ThreadMetrics.paneRadius))
    }
}

/// The mockup's state square: 8 pt, radius 2.5. Amber needs you, accent breathing while it runs, ink ready to review, red
/// failed, hollow done, ink3 otherwise. Breathes under Reduce Motion too (slower).
struct ThreadSquare: View {
    let kind: SidebarKind
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.coreAccent) private var accent
    @State private var beat = false

    var body: some View {
        ZStack {
            switch kind {
            case .done: coreShape(2.5).stroke(ThreadInk.ink3, lineWidth: 1.5).padding(0.75)
            default: coreShape(2.5).fill(fill)
            }
        }
        .frame(width: 8, height: 8)
        .opacity(kind == .run && beat ? 0.3 : 1)
        .animation(
            kind == .run ? .easeInOut(duration: reduce ? 2.4 : 1.6).repeatForever(autoreverses: true) : nil, value: beat
        )
        .onAppear { beat = true }
        .accessibilityHidden(true)
    }

    private var fill: Color {
        switch kind {
        case .run: ThreadInk.accent(accent)
        case .needs: ThreadInk.amber
        case .turn: ThreadInk.ink
        case .fail: ThreadInk.bad
        case .done, .hollow: ThreadInk.ink3
        }
    }
}

/// A quiet text button of the mockup: ink2 words, hover tint.
struct ThreadHoverStyle: ButtonStyle {
    var radius: CGFloat = 8
    func makeBody(configuration: Configuration) -> some View {
        Hover(configuration: configuration, radius: radius)
    }
    private struct Hover: View {
        let configuration: ButtonStyleConfiguration
        let radius: CGFloat
        @State private var over = false
        var body: some View {
            configuration.label
                .background((over || configuration.isPressed) ? ThreadInk.hover : .clear, in: coreShape(radius))
                .onHover { over = $0 }
        }
    }
}

/// A button of the AI Sessions screens: the app's own `CoreButtonStyle` (one look across apps), with its key as a keycap.
struct ThreadAction: View {
    enum Kind { case primary, secondary, quiet }
    let title: String
    var key: String?
    var kind: Kind = .secondary
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(
                CoreButtonStyle(kind == .primary ? .prominent : kind == .quiet ? .plain : .secondary, size: .small)
            )
            .environment(\.coreKeycap, key)
            .disabled(!enabled)
    }
}

/// The Look surface for one pane: AI Sessions' own Look when it has one, else Appearance's.
struct ThreadPaneFill: View {
    let radius: CGFloat
    @Environment(\.coreLook) private var inForce
    var body: some View { AppSurfaceFill(AgentPrefs.shared.look ?? inForce, radius: radius) }
}
