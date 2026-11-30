import CoreUI
import SwiftUI

/// The session screen's colours, kept as one name. Where CoreUI has the same role (text, quiet text, the wells, red) the
/// value points at it; the page, chrome, code, float and graphite stay local until CoreUI has an equivalent.
/// (direction A, approved 2026-11-16, `Designs/core/session-v2/a.css`). The page itself follows
/// the Appearance setting (Look: transparency and blur, Ahmed 2026-11-16); the fills on it are tints, no lines.
enum SessionInk {
    private static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(
            red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255,
            opacity: a)
    }
    private static func ink(_ a: Double) -> Color { hex(0x1F1E1B, a) }
    private static func light(_ a: Double) -> Color { .white.opacity(a) }

    static let page = GlassInk.adaptive(hex(0x262624), day: hex(0xFAF9F5))
    /// The sidebar and the side panel, floating over the page.
    static let chrome = GlassInk.adaptive(hex(0x1F1F1D, 0.86), day: hex(0xF1EFE8, 0.82))
    static let text = GlassInk.primary
    static let text2 = GlassInk.secondary
    static let hover = GlassInk.well
    static let selected = GlassInk.wellHover
    static let field = GlassInk.well
    static let fieldOn = GlassInk.wellHover
    static let row = GlassInk.well
    static let rowHover = hover
    // Tints, not solid colours, so they sit on whatever the Appearance setting (Look) shows behind them.
    static let bubble = GlassInk.wellHover
    static let card = GlassInk.well
    static let code = GlassInk.adaptive(.black.opacity(0.22), day: ink(0.045))
    /// The floating stack at the bottom (approval and composer).
    static let float = GlassInk.adaptive(hex(0x32322F, 0.92), day: light(0.9))
    static let floatShadow = GlassInk.adaptive(.black.opacity(0.35), day: hex(0x3C321E, 0.10))
    /// Graphite: the one filled button colour (send, stop, approve).
    static let ink = GlassInk.adaptive(hex(0xECEAE3), day: hex(0x2A2925))
    static let onInk = GlassInk.adaptive(hex(0x1F1E1B), day: hex(0xFAF9F5))
    static let bad = GlassInk.redInk
    /// Behind the conversation by day: a little paper over the Look, so words never sit on bare wallpaper (review
    /// 2026-11-16: secondary text read at about 2:1); none by night, where the dark Look already carries it.
    static let backing = GlassInk.adaptive(.clear, day: hex(0xFAF9F5, 0.55))
    /// Kept for the old call sites: no lift.
    static let lift = Color.clear
}

extension View {
    /// A content card of the session screen (tasks, plans, approvals, code): a fill, no line, no shadow.
    func sessionSurface(_ fill: Color = SessionInk.card, radius: CGFloat = Radius.cardMac) -> some View {
        background(fill, in: coreShape(radius))
    }

    /// The floating bottom stack (approval, composer): above the page, with a soft two-layer shadow.
    func sessionFloat(radius: CGFloat = 12) -> some View {
        // The shadow from the shape only, never from the text inside (a content shadow redraws every glyph).
        background {
            coreShape(radius).fill(SessionInk.float)
                .shadow(color: SessionInk.floatShadow.opacity(0.5), radius: 1, y: 1)
                .shadow(color: SessionInk.floatShadow, radius: 16, y: 12)
        }
    }
}

/// Messages typed during a turn, inside the box above the field (mockup `queue.png`): "2 queued · sent when this turn ends",
/// numbered rows in wells with Send Now · Edit · Remove. They go out together when the turn ends. A new one rises out of the
/// field; a sent or removed one fades.
struct QueuedStack: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let list = model.queued[session.id] ?? []
        VStack(alignment: .leading, spacing: 4) {
            if !list.isEmpty {
                Text("\(list.count) queued \u{00B7} sent when this turn ends")
                    .coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3)
                    .padding(.horizontal, 4).padding(.bottom, 2)
                    .transition(.opacity)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                QueuedRow(model: model, session: session, message: m, number: i + 1)
                    .transition(
                        .asymmetric(
                            insertion: reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s3)),
                            // Sent at the turn's end, it lifts toward the conversation as it fades.
                            removal: reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s4))))
            }
        }
        .padding(.horizontal, 8).padding(.top, list.isEmpty ? 0 : 8).padding(.bottom, list.isEmpty ? 0 : 2)
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: list)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Queued messages")
    }
}

private struct QueuedRow: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let message: QueuedMessage
    let number: Int
    @State private var hover = false

    var body: some View {
        let m = message
        HStack(alignment: .center, spacing: 10) {
            Text("\(number)").coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3).accessibilityHidden(true)
            Text(m.text.isEmpty ? m.files.map(\.lastPathComponent).joined(separator: ", ") : m.text)
                .coreFont(size: MacTextSize.body - 1).foregroundStyle(ThreadInk.ink).lineLimit(2).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(m.text)
            HStack(spacing: 6) {
                action("Send Now", "The tool reads it at its next step, without waiting for the turn to end") {
                    model.sendQueuedNow(session.id, m.id)
                }
                Text("\u{00B7}")
                action("Edit", "Back to the field to change it (↑)") { model.editQueued(session.id, m.id) }
                Text("\u{00B7}")
                action("Remove", "Take it out of the queue") { model.removeQueued(session.id, m.id) }
            }
            .coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(hover ? ThreadInk.well2 : ThreadInk.well, in: coreShape(9))
        .onHover { hover = $0 }
        .animation(Motion.out(Motion.hover), value: hover)
        .accessibilityElement(children: .contain)
    }

    private func action(_ title: String, _ help: String, run: @escaping () -> Void) -> some View {
        Button(title, action: run)
            .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("\(title): \(help)")
    }
}
