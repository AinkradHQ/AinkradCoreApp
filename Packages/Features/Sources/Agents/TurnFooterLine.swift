import CoreUI
import SwiftUI

/// The quiet line after a finished turn: "Worked for 31 s · $0.46 · 12K tokens", then Copy and Branch From Here (AI Sessions v5).
/// Branch From Here waits for the Core's git routes and says so.
struct TurnFooterLine: View {
    let words: String
    let help: String
    let copy: (() -> Void)?

    var body: some View {
        HStack(spacing: Space.s1) {
            Text(words).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
                .lineLimit(1).truncationMode(.tail).help(help).padding(.trailing, Space.s2)
            if let copy {
                Button(action: copy) { Label("Copy", systemImage: "doc.on.doc").lineLimit(1) }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help("Copy this turn as Markdown: your message, the answer and the steps. Tool output is left out.")
            }
            Button {
            } label: {
                Label("Branch From Here", systemImage: "arrow.triangle.branch").lineLimit(1)
            }
            .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(true)
            .help("Start a new AI session with this conversation up to here. \(GitRoutes.why)")
            Spacer(minLength: 0)
        }
        .padding(.vertical, Space.s1)
        .contextMenu { if let copy { Button("Copy Turn", action: copy) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words)
    }
}
