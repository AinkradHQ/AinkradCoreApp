import CoreUI
import SwiftUI

/// The quiet line after a finished turn: "Worked for 31 s · $0.46 · 12K tokens". Copy Turn shows on hover; its room is kept, so
/// nothing moves when the pointer arrives.
struct TurnFooterLine: View {
    let words: String
    let help: String
    let copy: (() -> Void)?
    @State private var hover = false

    var body: some View {
        HStack(spacing: Space.s3) {
            Text(words).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
                .lineLimit(1).truncationMode(.tail).help(help)
            if let copy {
                Button(action: copy) { Label("Copy Turn", systemImage: "doc.on.doc").lineLimit(1) }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help(
                        "Copy this turn as Markdown: your message, the answer and the steps. Tool output is left out."
                    )
                    .opacity(hover ? 1 : 0).allowsHitTesting(hover).accessibilityHidden(!hover)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.s1)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Motion.out(Motion.hover), value: hover)
        .contextMenu { if let copy { Button("Copy Turn", action: copy) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words)
    }
}
