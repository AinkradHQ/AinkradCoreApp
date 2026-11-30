import CoreUI
import SwiftUI

/// Command output folded after a dozen lines, with the rest one click away.
struct FoldedOutput: View {
    let text: String
    static let fold = 12
    @State private var all = false

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let more = lines.count - Self.fold
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(all || more <= 0 ? text : lines.prefix(Self.fold).joined(separator: "\n"))
                .coreFont(size: ThreadText.mono, design: .monospaced).foregroundStyle(ThreadInk.ink2)
                .lineSpacing(3)
            if more > 0 {
                Button(all ? "Show Less" : "Show \(more) More Lines") { all.toggle() }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
            }
        }
    }
}

/// The CLI's todo list as the Plan card (v6 `todos.png`): "3 of 5 done" with a bar, and a checkbox row for each step: a rounded
/// square, filled when done, accent-outlined for the one in progress.
struct TodoCard: View {
    let items: [TodoItem]
    @Environment(\.coreAccent) private var paneAccent

    var body: some View {
        let done = items.filter { $0.status == .completed }.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s2) {
                Text("Plan").coreFont(size: ThreadText.ui, weight: .semibold)
                Text("\(done) of \(items.count) done").coreFont(size: ThreadText.ui)
                    .foregroundStyle(ThreadInk.ink3).monospacedDigit()
                Spacer(minLength: 0)
            }
            progress(Double(done) / Double(max(items.count, 1))).padding(.vertical, 8)
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                HStack(spacing: 10) {
                    box(t.status)
                    Text(t.text).strikethrough(t.status == .completed, color: ThreadInk.ink3)
                        .foregroundStyle(t.status == .completed ? ThreadInk.ink3 : ThreadInk.ink)
                    Spacer(minLength: 0)
                }
                .coreFont(size: ThreadText.ui).frame(minHeight: 28)
            }
        }
        .threadCard()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Plan, \(done) of \(items.count) done")
    }

    private func progress(_ v: Double) -> some View {
        GeometryReader { g in
            coreShape(2).fill(ThreadInk.well2)
                .overlay(alignment: .leading) { coreShape(2).fill(ThreadInk.ink2).frame(width: g.size.width * v) }
        }
        .frame(height: 3).accessibilityHidden(true)
    }

    /// A rounded square: an outline when open, filled with a tick when done, the accent's outline while in progress.
    private func box(_ s: TodoItem.Status) -> some View {
        ZStack {
            if s == .completed {
                coreShape(4).fill(ThreadInk.ink2)
                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(ThreadInk.pane)
            } else {
                coreShape(4).stroke(s == .inProgress ? GlassInk.accent(paneAccent) : ThreadInk.ink3, lineWidth: 1.5)
            }
        }
        .frame(width: 15, height: 15).accessibilityHidden(true)
    }
}
