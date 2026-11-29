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
                .coreFont(size: MacTextSize.meta + 1, design: .monospaced).foregroundStyle(SessionInk.text2)
            if more > 0 {
                Button(all ? "Show less" : "Show \(more) more lines") { all.toggle() }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
            }
        }
    }
}

/// A file edit as a collapsible row that opens to a real diff (N42).
struct EditCard: View {
    let name: String
    let path: String
    let ok: Bool?
    let ms: Int?
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.corePalette) private var palette
    @Environment(\.sessionOver) private var over
    /// Worked out once when the row is made, not on every redraw (a 5,000-line Write froze the scroll).
    private let lines: [DiffLine]
    private let add: Int
    private let del: Int

    init(name: String, path: String, old: String, new: String, ok: Bool?, ms: Int?, expanded: Binding<Bool>) {
        self.name = name
        self.path = path
        self.ok = ok
        self.ms = ms
        _expanded = expanded
        let lines = DiffLines.make(old: old, new: new)
        self.lines = lines
        add = lines.filter { $0.kind == .added }.count
        del = lines.filter { $0.kind == .removed }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { expanded.toggle() }
            } label: {
                // The same quiet line as every tool step: icon, verb, file, +/−, time and its mark.
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Image(systemName: "pencil").coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2)
                        .frame(width: Space.s4)
                    Text(name.lowercased() == "write" ? "Wrote" : "Edited").coreFont(size: MacTextSize.body)
                        .foregroundStyle(SessionInk.text2)
                    Text(PathWords.short(path)).coreFont(size: 12, design: .monospaced).foregroundStyle(SessionInk.text)
                        .lineLimit(1).truncationMode(.middle)
                    Text("+\(add)").foregroundStyle(palette.tone(.run).ink).monospacedDigit()
                    Text("−\(del)").foregroundStyle(palette.tone(.fail).ink).monospacedDigit()
                    Spacer(minLength: Space.s2)
                    if let ms {
                        Text(coreUnit(coreDecimal(Double(ms) / 1000, 1), "s")).foregroundStyle(SessionInk.text2)
                            .monospacedDigit()
                    }
                    switch ok {
                    case true?:
                        Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(palette.primary)
                            .accessibilityLabel("Done")
                    case false?:
                        Image(systemName: "xmark").fontWeight(.semibold).foregroundStyle(palette.tone(.fail).ink)
                            .accessibilityLabel("Failed")
                    case nil where over:
                        Text("stopped").foregroundStyle(SessionInk.text2)
                    case nil: CoreWorkingBar(width: Space.s8)
                    }
                }
                .coreFont(size: MacTextSize.meta).padding(.horizontal, Space.s2).frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true)).help(path)
            if expanded {
                DiffBlock(lines: lines).padding([.horizontal, .bottom], Space.s2)
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s1)))
            }
        }
        .foregroundStyle(palette.text)
        .accessibilityElement(children: expanded ? .contain : .combine)
        .accessibilityLabel(expanded ? "" : "Edited \(path), \(add) added, \(del) removed")
    }
}

/// The CLI's todo list as the Plan card (AI Sessions v5): "2 of 5 done" with a bar, and a checkbox row for each step: a rounded
/// square, filled when done, with a breathing mark on the one in progress.
struct TodoCard: View {
    let items: [TodoItem]
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var beat = false

    var body: some View {
        let done = items.filter { $0.status == .completed }.count
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(spacing: Space.s2) {
                Image(systemName: "list.bullet").coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2)
                    .frame(width: Space.s4)
                Text("Plan").coreFont(size: MacTextSize.body, weight: .semibold)
                Text("\(done) of \(items.count) done").coreFont(size: MacTextSize.meta)
                    .foregroundStyle(SessionInk.text2).monospacedDigit()
                Spacer(minLength: Space.s2)
                CoreMeter(Double(done) / Double(max(items.count, 1)), label: "Plan progress").frame(width: 120)
            }
            .padding(.bottom, Space.s1)
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                HStack(spacing: Space.s3) {
                    box(t.status)
                    Text(t.text).strikethrough(t.status == .completed, color: SessionInk.text2)
                        .foregroundStyle(t.status == .completed ? SessionInk.text2 : SessionInk.text)
                        .fontWeight(t.status == .inProgress ? .semibold : .regular)
                    Spacer(minLength: 0)
                }
                .coreFont(size: MacTextSize.body).frame(minHeight: 26)
            }
        }
        .padding(.horizontal, Space.s3).padding(.vertical, Space.s3).frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        .onAppear { beat = true }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Plan, \(done) of \(items.count) done")
    }

    /// A rounded square: an outline when open, filled with a tick when done, a breathing dot while in progress.
    private func box(_ s: TodoItem.Status) -> some View {
        ZStack {
            coreShape(4).fill(s == .completed ? SessionInk.text2 : .clear).frame(width: 14, height: 14)
            if s != .completed { coreShape(4).stroke(SessionInk.text2, lineWidth: 1.5).frame(width: 14, height: 14) }
            if s == .completed {
                Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(SessionInk.onInk)
            } else if s == .inProgress {
                coreShape(2).fill(SessionInk.text).frame(width: 6, height: 6)
                    .opacity(reduce ? (beat ? 1 : 0.4) : 1)
                    .scaleEffect(reduce ? 1 : (beat ? 1 : 0.7))
                    .animation(.easeInOut(duration: Motion.tick).repeatForever(autoreverses: true), value: beat)
            }
        }
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}
