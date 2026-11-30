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

    static let ground = pair(0x0C0D0F, 0xDFE2E7)
    static let pane = pair(0x15161A, 0xF7F8FA)
    static let raise = pair(0x1D1E23, 0xFFFFFF)
    static let well = pair(0x25262C, 0xEEF0F3)
    static let well2 = pair(0x2E2F36, 0xE4E6EB)
    static let code = pair(0x111215, 0xF1F2F5)
    static let ink = pair(0xECECEF, 0x15171C)
    static let ink2 = pair(0xA4A6AE, 0x5A5E68)
    static let ink3 = pair(0x6E7079, 0x9296A0)
    static let amber = pair(0xE8B04A, 0xB97A0C)
    static let add = pair(0x62C98F, 0x1B8A4E)
    static let del = pair(0xEE7B7B, 0xC63A3A)
    static let bad = pair(0xEF6B6B, 0xCC3A3A)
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
    func threadPane() -> some View {
        background(ThreadInk.pane, in: coreShape(ThreadMetrics.paneRadius))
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

/// The mockup's button (`.btn`): 28 pt, radius 8, 12.5 pt. Primary is the accent, secondary the well2 tone, quiet is bare.
struct ThreadAction: View {
    enum Kind { case primary, secondary, quiet }
    let title: String
    var key: String?
    var kind: Kind = .secondary
    var enabled = true
    let action: () -> Void
    @Environment(\.coreAccent) private var accent
    @State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if let key { Text(key).font(.system(size: 11, weight: .medium)).opacity(0.55) }
            }
            .coreFont(size: 12.5, weight: .medium)
            .foregroundStyle(kind == .primary ? Color.white : kind == .quiet ? ThreadInk.ink2 : ThreadInk.ink)
            .padding(.horizontal, 11).frame(height: 28)
            .background(fill, in: coreShape(8)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private var fill: Color {
        switch kind {
        case .primary: ThreadInk.accent(accent).opacity(over ? 0.88 : 1)
        case .secondary: over ? ThreadInk.well : ThreadInk.well2
        case .quiet: over ? ThreadInk.hover : .clear
        }
    }
}
