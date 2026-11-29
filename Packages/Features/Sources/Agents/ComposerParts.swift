import CoreUI
import SwiftUI

/// What the composer's one button does now.
enum ComposerAction: Equatable {
    case stop, queue, send, idle, over

    static func of(running: Bool, hasText: Bool, canSend: Bool, over: Bool = false) -> Self {
        if over { return .over }
        if hasText && canSend { return running ? .queue : .send }
        if running { return .stop }
        return .idle
    }

    var name: String {
        switch self {
        case .stop: "Stop"
        case .queue: "Queue"
        case .send, .idle, .over: "Send"
        }
    }

    /// The tooltip, with its key; a disabled button says why.
    var help: String {
        switch self {
        case .stop: "Stop the current turn (esc or ⌘.). The AI session stays open."
        case .queue: "Queue it: it goes out when this turn ends (↩)"
        case .send: "Send the message (↩)"
        case .idle: "Type a message first"
        case .over: "Too long to send: the limit is 16 KB. Shorten it or attach it as a file."
        }
    }
}

/// The context meter's numbers (the mockup's): ten bars filled to the latest turn's share of the window; amber above 70%,
/// red above 90%; the percentage shows on hover and always above 70%.
enum ContextBar {
    static let bars = 10
    static func on(_ fill: Double) -> Int { min(bars, max(1, Int((fill * Double(bars)).rounded()))) }
    static func tone(_ fill: Double) -> Tone? { fill > 0.9 ? .fail : fill > 0.7 ? .warn : nil }
    static func alwaysShowsPercent(_ fill: Double) -> Bool { fill > 0.7 }
}

/// The key line under the composer while typing.
enum ComposerKeyLine {
    static func keys(running: Bool) -> [(key: String, name: String)] {
        running
            ? [("↩", "Queue"), ("⌥↩", "Steer Now"), ("esc", "Stop")]
            : [("↩", "Send"), ("⇧↩", "New Line"), ("@", "Files"), ("/", "Commands")]
    }

    /// "1:12" for the live turn time.
    static func clock(_ seconds: Int) -> String { "\(max(0, seconds) / 60):" + String(format: "%02d", max(0, seconds) % 60) }
}

/// Small rising or flat bars: the effort level (rising, 3) and the context meter (flat, 10).
struct ComposerBars: View {
    let on: Int
    let of: Int
    var rising = false
    var tone: Tone?
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var ink: Color {
        switch tone {
        case .fail: GlassInk.red
        case .warn: GlassInk.amber
        default: palette.text2
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: rising ? 2 : 1.5) {
            ForEach(0..<of, id: \.self) { i in
                coreShape(1).fill(i < on ? ink : palette.uDim)
                    .frame(width: rising ? 3 : 2.5, height: rising ? 5 + CGFloat(i) * 3.5 : 10)
            }
        }
        .frame(height: rising ? 12 : 10, alignment: .bottom)
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: on)
        .accessibilityHidden(true)
    }
}

/// The label of a quiet chip in the composer row: a small glyph and a word, lit on hover.
struct ComposerChipLabel<Extra: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder var extra: () -> Extra
    @Environment(\.corePalette) private var palette
    @State private var hover = false

    var body: some View {
        HStack(spacing: Space.s2 - 2) {
            Image(systemName: symbol).coreFont(size: MacTextSize.meta, weight: .medium)
            Text(text).coreFont(size: MacTextSize.meta + 1).lineLimit(1).truncationMode(.tail)
            extra()
        }
        .foregroundStyle(hover ? palette.text : palette.text2)
        .padding(.horizontal, Space.s2).frame(height: MacSize.controlMd)
        .background(hover ? palette.uDimHover : .clear, in: coreShape(Radius.control))
        .contentShape(coreShape(Radius.control))
        .onHover { hover = $0 }
        .animation(Motion.out(Motion.hover), value: hover)
    }
}

extension ComposerChipLabel where Extra == EmptyView {
    init(symbol: String, text: String) { self.init(symbol: symbol, text: text) { EmptyView() } }
}

/// Stop while a turn runs and the field is empty: a breathing square and the live turn time, one control (key: esc).
/// The square breathes through opacity; it scales too unless Reduce Motion is on.
struct ComposerStopButton: View {
    let since: Date
    let action: () -> Void
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var dim = false
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s2) {
                coreShape(3).fill(GlassInk.red).frame(width: 10, height: 10)
                    .opacity(dim ? 0.45 : 1).scaleEffect(reduce || !dim ? 1 : 0.85)
                TimelineView(.periodic(from: since, by: 1)) { ctx in
                    Text(ComposerKeyLine.clock(Int(ctx.date.timeIntervalSince(since))))
                        .coreFont(size: MacTextSize.meta + 1).monospacedDigit().foregroundStyle(palette.text)
                }
            }
            .padding(.horizontal, Space.s2 + 1).frame(height: MacSize.controlMd)
            .background(hover ? GlassInk.red.opacity(0.16) : GlassInk.well, in: coreShape(Radius.control))
            .contentShape(coreShape(Radius.control))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.97, hoverFill: false))
        .onHover { hover = $0 }
        .animation(Motion.out(Motion.hover), value: hover)
        .onAppear { withAnimation(.easeInOut(duration: Motion.tick).repeatForever(autoreverses: true)) { dim = true } }
        .help(ComposerAction.stop.help)
        .accessibilityLabel("Stop")
        .keyHint("esc")
    }
}

/// The faint key line under the composer while typing.
struct ComposerKeyLineView: View {
    let running: Bool
    @Environment(\.corePalette) private var palette

    var body: some View {
        HStack(spacing: Space.s3 + 2) {
            ForEach(ComposerKeyLine.keys(running: running), id: \.key) { k in
                HStack(spacing: Space.s1 + 1) {
                    CoreKeycap(k.key)
                    Text(k.name)
                }
            }
            Spacer(minLength: 0)
        }
        .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
        .padding(.horizontal, Space.s4).padding(.top, Space.s1)
        .transition(.opacity)
        .accessibilityHidden(true)
    }
}

/// One attached file: an image's thumbnail or a document glyph, its name, and ✕ to remove it.
struct AttachmentChip: View {
    let url: URL
    let remove: () -> Void
    private var isImage: Bool {
        ["png", "jpg", "jpeg", "gif", "heic", "webp", "tiff"].contains(url.pathExtension.lowercased())
    }

    private var glyph: some View {
        Image(systemName: "doc").coreFont(size: MacTextSize.body).foregroundStyle(GlassInk.secondary)
            .frame(width: 28, height: 28).background(GlassInk.well, in: coreShape(Radius.chip))
    }

    var body: some View {
        HStack(spacing: Space.s2) {
            if isImage {
                FileImage(url: url, maxPixel: 96) { glyph }
                    .frame(width: 28, height: 28).clipShape(coreShape(Radius.chip))
            } else {
                glyph
            }
            Text(url.lastPathComponent).coreFont(size: MacTextSize.meta).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: Space.s8 * 5, alignment: .leading)
            CoreIconButton(symbol: "xmark", label: "Remove \(url.lastPathComponent)", action: remove)
        }
        .padding(.leading, Space.s1).padding(.trailing, Space.s1).padding(.vertical, Space.s1)
        .background(GlassInk.wellHover, in: coreShape(Radius.control))
        .help(url.path)
    }
}

extension Effort {
    /// How many of the three rising bars the chip fills; the default (nil) reads as medium.
    static func level(_ id: String?) -> Int {
        switch id {
        case "low": 1
        case "high", "max": 3
        default: 2
        }
    }
}

/// The context meter: ten small bars; the percentage on hover and always above 70%. A click offers /compact.
struct ComposerContextMeter: View {
    let fill: Double
    let detail: String
    let action: () -> Void
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hover = false

    var body: some View {
        let pct = Int(fill * 100)
        let showPct = hover || ContextBar.alwaysShowsPercent(fill)
        Button(action: action) {
            HStack(spacing: Space.s2 - 2) {
                ComposerBars(on: ContextBar.on(fill), of: ContextBar.bars, tone: ContextBar.tone(fill))
                if showPct {
                    Text("\(pct)%").coreFont(size: MacTextSize.meta).monospacedDigit().foregroundStyle(palette.text2)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, Space.s2 - 2).frame(height: MacSize.controlMd)
            .background(hover ? palette.uDimHover : .clear, in: coreShape(Radius.control))
            .contentShape(coreShape(Radius.control))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.97, hoverFill: false))
        .onHover { hover = $0 }
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: showPct)
        .help("Context of the latest turn: \(detail)" + (fill > 0.7 ? ". Click to compact." : ""))
        .accessibilityLabel("Context used: \(pct) percent")
    }
}

extension AgentWords {
    /// A model id in words: "claude-sonnet-4-5" → "Sonnet 4.5", "opus" → "Opus"; anything else as the tool sent it.
    static func modelName(_ id: String) -> String {
        var parts = id.lowercased().split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        guard let family = parts.first, ["opus", "sonnet", "haiku"].contains(family) else { return id }
        let version = parts.dropFirst().prefix { $0.count <= 2 && Int($0) != nil }.joined(separator: ".")
        return family.capitalized + (version.isEmpty ? "" : " " + version)
    }
}

/// The "/" menu over the field, as in the mockup: a "Commands" header, one row per command (its glyph, the name, what it
/// does), the keys at the foot.
struct CommandList: View {
    let list: [(name: String, help: String)]
    let pick: Int
    let choose: (String) -> Void
    @Environment(\.corePalette) private var palette

    static func symbol(_ name: String) -> String {
        switch name {
        case "/compact": "rectangle.compress.vertical"
        case "/clear": "eraser"
        case "/context": "gauge.with.dots.needle.33percent"
        case "/cost": "dollarsign.square"
        case "/model": "sparkles"
        case "/init": "doc.badge.plus"
        case "/review": "checkmark.square"
        default: "chevron.forward.square"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Commands").coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(palette.text2)
                .padding(.horizontal, Space.s2).padding(.vertical, Space.s1).accessibilityAddTraits(.isHeader)
            ForEach(Array(list.enumerated()), id: \.offset) { i, c in
                Button { choose(c.name) } label: {
                    HStack(spacing: Space.s3) {
                        Image(systemName: Self.symbol(c.name)).frame(width: 28, height: 28)
                            .background(GlassInk.well, in: coreShape(Radius.chip)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(c.name).coreFont(size: MacTextSize.body, weight: .semibold)
                            Text(c.help).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.s2).padding(.vertical, Space.s1)
                    .background(
                        i == min(pick, list.count - 1) ? palette.uDimHover : .clear, in: coreShape(Radius.control)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
            }
            HStack(spacing: Space.s3) {
                hint(["↑", "↓"], "Move")
                hint(["↩"], "Pick")
                hint(["⇥"], "Fill In")
                Spacer(minLength: 0)
                hint(["esc"], "Close")
            }
            .padding(.horizontal, Space.s2).padding(.top, Space.s1)
        }
        .padding(Space.s2)
        // The app's pop-up frame, as the ⌘J palette: solid enough that the conversation never shows through.
        .coreFrame(radius: Radius.cardMac + Space.s1, rim: Space.s1, part: .dropdowns)
        .shadow(color: GlassInk.shade(0.3), radius: 24, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }

    private func hint(_ keys: [String], _ word: String) -> some View {
        HStack(spacing: Space.s1) {
            ForEach(keys, id: \.self) { CoreKeycap($0) }
            Text(word).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
        }
    }
}
