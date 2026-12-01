import CoreUI
import SwiftUI

/// The quiet line after a finished turn: "31 s · $0.46 · 12K tokens" in 12 pt ink 3. Copy Turn and Branch From Here show on
/// hover only, with their room kept so nothing jumps (v6). Branch From Here waits for the Core's git routes and says so.
struct TurnFooterLine: View {
    let words: String
    let help: String
    let copy: (() -> Void)?
    /// Asks for the answer again (the latest turn only) and quotes the answer into the composer.
    var retry: (() -> Void)?
    var quote: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Space.s1) {
            Text(words).coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3).monospacedDigit()
                .lineLimit(1).truncationMode(.tail).help(help).padding(.trailing, Space.s2)
            HStack(spacing: Space.s1) {
                if let copy {
                    CoreIconButton(symbol: "doc.on.doc", label: "Copy Turn", action: copy)
                        .help("Copy this turn as Markdown: your message, the answer and the steps. Tool output is left out.")
                }
                if let retry {
                    CoreIconButton(symbol: "arrow.clockwise", label: "Retry", action: retry).help("Ask for this answer again")
                }
                if let quote {
                    CoreIconButton(symbol: "text.quote", label: "Quote", action: quote).help("Quote the answer in your reply")
                }
                CoreIconButton(symbol: "arrow.triangle.branch", label: "Branch From Here") {}
                    .disabled(true)
                    .help("Start a new AI session with this conversation up to here. \(GitRoutes.why)")
            }
            .opacity(hovering ? 1 : 0).allowsHitTesting(hovering).accessibilityHidden(!hovering)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2).padding(.horizontal, Space.s2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.out(Motion.hover), value: hovering)
        .contextMenu {
            if let copy { Button("Copy Turn", action: copy) }
            if let retry { Button("Retry", action: retry) }
            if let quote { Button("Quote", action: quote) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words)
    }
}
