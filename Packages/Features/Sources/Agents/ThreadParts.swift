import CoreUI
import SwiftUI

/// Sizes of the conversation (v6): 15 pt prose and your messages, 13 pt UI lines, 12 pt meta and mono.
enum ThreadText {
    static let prose = MacTextSize.title
    static let ui = MacTextSize.body
    static let meta: CGFloat = 12
    static let mono: CGFloat = 12
}

/// Washes behind a state: amber for "needs you", red for failure, green and red for diff lines.
enum ThreadWash {
    static let amber = ThreadInk.amber.opacity(0.12)
    static let bad = ThreadInk.bad.opacity(0.10)
    static let add = ThreadInk.add.opacity(0.10)
    static let del = ThreadInk.del.opacity(0.10)
    static let hit = ThreadInk.amber.opacity(0.22)
}

extension View {
    /// The 720 pt reading column, centred (the composer keeps its own, a little wider).
    func threadColumn() -> some View {
        frame(maxWidth: ThreadMetrics.column).frame(maxWidth: .infinity)
    }

    /// A card of the conversation: raised one tone step, rounded 14, no line.
    func threadCard(_ fill: Color = ThreadInk.raise, radius: CGFloat = 14, padding: CGFloat = 12) -> some View {
        self.padding(.horizontal, padding + 2).padding(.vertical, padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: coreShape(radius))
    }
}

/// A centred quiet line with an icon: "Woke up on Azure", "Switched to Opus", "You stopped it mid-turn".
struct SystemLine: View {
    let symbol: String
    let text: String
    var help: String?

    var body: some View {
        HStack(spacing: Space.s2) {
            Image(systemName: symbol).coreFont(size: ThreadText.meta)
            Text(text).coreFont(size: ThreadText.meta).lineLimit(2).multilineTextAlignment(.center)
        }
        .foregroundStyle(ThreadInk.ink3)
        .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, Space.s1)
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }
}

enum ThreadTone { case plain, warn, bad }

/// A notice in the column: an icon, a bold lead and the line, actions at the right. Plain, warn (amber) or bad (red).
struct ThreadNotice<Actions: View>: View {
    let symbol: String
    let tone: ThreadTone
    let title: String
    let text: String
    let actions: Actions

    init(symbol: String, tone: ThreadTone = .plain, title: String, text: String = "", @ViewBuilder actions: () -> Actions) {
        (self.symbol, self.tone, self.title, self.text) = (symbol, tone, title, text)
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: Space.s3) {
            Image(systemName: symbol).coreFont(size: ThreadText.ui)
                .foregroundStyle(tone == .warn ? ThreadInk.amber : tone == .bad ? ThreadInk.bad : ThreadInk.ink2)
            (Text(title).fontWeight(.semibold).foregroundStyle(ThreadInk.ink)
                + Text(text.isEmpty ? "" : " " + text).foregroundStyle(tone == .plain ? ThreadInk.ink2 : ThreadInk.ink))
                .coreFont(size: ThreadText.ui).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.s2)
            HStack(spacing: Space.s2) { actions }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone == .warn ? ThreadWash.amber : tone == .bad ? ThreadWash.bad : ThreadInk.raise, in: coreShape(12))
        .accessibilityElement(children: .contain)
    }
}

extension ThreadNotice where Actions == EmptyView {
    init(symbol: String, tone: ThreadTone = .plain, title: String, text: String = "") {
        self.init(symbol: symbol, tone: tone, title: title, text: text) { EmptyView() }
    }
}

/// One tool step as a single quiet line: icon, verb (ink 3), target (mono), and the time or result at the right.
/// A step that has detail is a button that opens it.
struct StepLine<Trailing: View>: View {
    let symbol: String
    let verb: String
    let target: String
    var failed = false
    var mono = true
    var open: Bool?
    var toggle: (() -> Void)?
    var help: String?
    let trailing: Trailing

    init(
        symbol: String, verb: String, target: String, failed: Bool = false, mono: Bool = true,
        toggle: (() -> Void)? = nil, open: Bool? = nil, help: String? = nil, @ViewBuilder trailing: () -> Trailing
    ) {
        (self.symbol, self.verb, self.target, self.failed, self.mono) = (symbol, verb, target, failed, mono)
        (self.open, self.toggle, self.help) = (open, toggle, help)
        self.trailing = trailing()
    }

    var body: some View {
        if let toggle {
            Button(action: toggle) { line }
                .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
                .help(help ?? target)
                .accessibilityValue(open == true ? "Open" : "Folded")
        } else {
            line.help(help ?? target)
        }
    }

    private var line: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).coreFont(size: ThreadText.ui)
                .foregroundStyle(failed ? ThreadInk.bad : ThreadInk.ink2).frame(width: 16)
            if !verb.isEmpty {
                Text(verb).coreFont(size: ThreadText.ui).foregroundStyle(failed ? ThreadInk.bad : ThreadInk.ink3)
                    .lineLimit(1).fixedSize()
            }
            Text(target)
                .coreFont(size: mono ? ThreadText.mono : ThreadText.ui, design: mono ? .monospaced : .default)
                .foregroundStyle(ThreadInk.ink).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: Space.s2)
            trailing.coreFont(size: ThreadText.meta).foregroundStyle(failed ? ThreadInk.bad : ThreadInk.ink3)
                .monospacedDigit().lineLimit(1).fixedSize()
        }
        .padding(.horizontal, Space.s2).frame(minHeight: 28)
        .contentShape(Rectangle())
    }
}

/// The detail under an opened step: a recessed code well, indented under the icon.
struct StepWell<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        content.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 24)
    }
}

extension View {
    /// Text in a code well (the step's command or output).
    func codeWell() -> some View {
        padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(ThreadInk.code, in: coreShape(9))
    }
}

/// The folded line of a turn's tool work or a thought: "› Worked for 31 s · Read 3 files · edited 3 · ran the tests".
/// The lead is ink 2, the rest ink 3, a failure red. The chevron turns when it opens.
struct FoldLine: View {
    let open: Bool
    let lead: String
    var rest = ""
    var bad = ""
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                    .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: open)
                (Text(lead).fontWeight(.medium).foregroundStyle(ThreadInk.ink2)
                    + Text(rest.isEmpty ? "" : "  ·  " + rest).foregroundStyle(ThreadInk.ink3)
                    + Text(bad.isEmpty ? "" : "  ·  " + bad).foregroundStyle(ThreadInk.bad))
                    .monospacedDigit().lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink3)
            .padding(.horizontal, Space.s2).frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .accessibilityValue(open ? "Open" : "Folded")
    }
}
