import AppKit
import CoreUI
import SwiftTerm
import SwiftUI

/// The SwiftTerm view for one terminal, and the only place that touches it. Bytes arrive already decoded and in frames of at
/// most 32 KiB (the runner coalesces), one frame per main-actor turn; the emulator draws into AppKit views while it parses, so
/// it has to run on the main actor (SwiftTerm's note that `feed` may run elsewhere does not hold: it crashed on a cursor view).
@MainActor
final class TerminalSurface: NSObject, TerminalViewDelegate {
    /// What the pane lays out.
    let container = SurfaceContainer()
    private let term: TerminalView
    /// Instant typing: the engine decides, the overlay (above the terminal, never part of it) draws.
    private var instant = InstantTyping()
    private let overlay = PredictionOverlay()
    private var instantCheck: DispatchWorkItem?
    /// Typed or pasted bytes.
    var onInput: ((Data) -> Void)?
    /// The window now fits this many columns and rows (only while the surface fills its pane).
    var onFit: ((_ cols: Int, _ rows: Int) -> Void)?
    var onBell: (() -> Void)?

    override init() {
        term = TerminalView(frame: .init(x: 0, y: 0, width: 640, height: 400))
        super.init()
        term.terminalDelegate = self
        term.optionAsMetaKey = true
        applyPrefs()
        // Settings, Terminal: every open terminal follows a change at once.
        NotificationCenter.default.addObserver(forName: TerminalPrefs.changed, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.applyPrefs() }
        }
        // Settings, Appearance: a terminal that follows it changes with it.
        NotificationCenter.default.addObserver(forName: LookPrefs.changed, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.applyPrefs() }
        }
        NotificationCenter.default.addObserver(forName: AppLookPrefs.changed, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.applyPrefs() }
        }
        container.addSubview(term)
        container.addSubview(overlay)
        overlay.caretFrame = { [weak term] in term?.caretFrame ?? .zero }
        container.overlay = overlay
        container.term = term
        container.surface = self
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true
    }

    /// A terminal inside a narrow panel (the AI session's Terminal tab) caps the font, so a 20 pt choice made for the
    /// Terminals app doesn't wrap every prompt line there (Ahmed's screenshot, 2026-11-29).
    var maxFontSize: CGFloat? { didSet { applyPrefs() } }

    private var font: NSFont {
        let f = TerminalPrefs.shared.font
        guard let cap = maxFontSize, f.pointSize > cap else { return f }
        return NSFont(descriptor: f.fontDescriptor, size: cap) ?? f
    }

    /// Font, theme, cursor and background from Settings, Terminal. Reduce Motion: the cursor does not blink.
    func applyPrefs() {
        let p = TerminalPrefs.shared
        let t = p.theme
        term.font = font
        term.nativeBackgroundColor = p.screenColor
        // SwiftTerm paints its own layer opaque when it is made (and again on every resize); keep it clear so only the
        // themed background, at the chosen transparency, is drawn (SurfaceContainer.layout re-applies after a resize).
        term.layer?.backgroundColor = NSColor.clear.cgColor
        term.nativeForegroundColor = t.foreground
        term.caretColor = t.caret
        term.installColors(
            t.ansi.map { c in
                let rgb = c.usingColorSpace(.sRGB) ?? c
                return SwiftTerm.Color(
                    red: UInt16(rgb.redComponent * 65535), green: UInt16(rgb.greenComponent * 65535),
                    blue: UInt16(rgb.blueComponent * 65535))
            })
        term.getTerminal().setCursorStyle(
            p.cursorStyle(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
        instant.mode = p.instantTyping
        if instant.mode == .off {
            instant.reset()
            showPredictions()
        }
        overlay.font = font
        overlay.ink = t.foreground
        overlay.paper = t.background
        overlay.caretColor = t.caret
        overlay.caretShape = p.cursor
        container.needsLayout = true
    }

    // MARK: instant typing

    private func predictionScreen() -> PredictionScreen {
        let t = term.getTerminal()
        let (x, y) = t.getCursorLocation()
        return PredictionScreen(
            x: x, y: y, cols: t.cols, alternate: t.isCurrentBufferAlternate,
            atBottom: !term.canScroll || term.scrollPosition >= 0.999,
            nextBlank: InstantTyping.same(t.getCharacter(col: x, row: y) ?? " ", " "),
            cell: { t.getCharacter(col: $0, row: y) ?? " " })
    }

    private func showPredictions() {
        let c = instant.cells
        overlay.set(row: c.row, cells: c.cells, real: instant.baseX, caret: instant.cursorX)
        // Our predicted caret stands in for the emulator's own while predictions show; it comes back with the real output.
        for v in term.subviews where String(describing: type(of: v)) == "CaretView" {
            v.alphaValue = c.cells.isEmpty ? 1 : 0
        }
    }

    /// Typed bytes are predicted (display only), then sent unchanged.
    private func typed(_ bytes: Data) {
        instant.typed(bytes, predictionScreen())
        showPredictions()
        if instant.hasPending {
            // Nothing echoed (no echo, or a dropped link): the prediction goes, however quiet the output is.
            instantCheck?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.instant.output(self.predictionScreen(), now: Date())
                self.showPredictions()
            }
            instantCheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + InstantTyping.timeout + 0.05, execute: work)
        }
        onInput?(bytes)
    }

    #if DEBUG
    /// Debug only (the terminals walk): types `train` and `text` as a person would, with each echo coming `delay` after the
    /// key, as on a slow link. `train` is echoed one key at a time so the line is proven; `text` is held, unechoed, for
    /// `hold` so a screenshot shows the predictions, and then echoed.
    func debugSlowEcho(train: String, text: String, delay: Duration, hold: Duration) async {
        for ch in train {
            typed(Data(String(ch).utf8))
            try? await Task.sleep(for: delay)
            feed(Data(String(ch).utf8))
        }
        for ch in text { typed(Data(String(ch).utf8)) }
        try? await Task.sleep(for: hold)
        feed(Data(text.utf8))
    }
    #endif

    // MARK: output

    /// True while history is drawn: the emulator's answers to old questions in it (a device-attributes or keyboard-mode
    /// query `claude` sent long ago) are dropped, or they land in the shell as typed text ("0u65;4;1;2;6;…c").
    private var replaying = false

    /// Draws `data`; `repaint` clears the screen first (a snapshot); `replay` is history, whose answers are not sent.
    func feed(_ data: Data, repaint: Bool = false, replay: Bool = false) {
        replaying = replay
        defer { replaying = false }
        if repaint {
            term.feed(text: "\u{1b}c")
            instant.reset()
            showPredictions()
        }
        term.feed(byteArray: [UInt8](data)[...])
        if instant.hasPending {
            instant.output(predictionScreen())
            showPredictions()
        }
    }

    /// The last of what is on screen and in the scrollback, as text: for VoiceOver and the live test.
    func visibleText(limit: Int = 4096) -> String {
        let data = term.getTerminal().getBufferAsData()
        return String(decoding: data.suffix(limit), as: UTF8.self)
    }

    // MARK: size

    /// The pane has been given a real size (the emulator then follows it).
    var isLaidOut: Bool { container.bounds.width > 0 && container.bounds.height > 0 }

    var size: (cols: Int, rows: Int) { (term.getTerminal().cols, term.getTerminal().rows) }

    /// Fill the pane (this window sizes the terminal) or show the terminal at `cols`×`rows` inside it, letterboxed.
    func layoutMode(_ mode: SurfaceContainer.Mode) {
        if case .letterbox(let c, let r) = mode, size != (c, r) { term.resize(cols: c, rows: r) }
        container.mode = mode
        container.needsLayout = true
    }

    func focus() { container.window?.makeFirstResponder(term) }

    // MARK: TerminalViewDelegate (called on the main thread)

    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated { if container.mode == .fill { onFit?(newCols, newRows) } }
    }
    nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Data(data)
        MainActor.assumeIsolated { if !replaying { typed(bytes) } }
    }
    nonisolated func scrolled(source: TerminalView, position: Double) {
        MainActor.assumeIsolated { container.showThumb() }
    }
    nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) {
            NSWorkspace.shared.open(url)
        }
    }
    nonisolated func bell(source: TerminalView) { MainActor.assumeIsolated { onBell?() } }
    nonisolated func clipboardCopy(source: TerminalView, content: Data) {
        MainActor.assumeIsolated {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(content, forType: .string)
        }
    }
    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

/// Lays the terminal out: filling, or at the terminal's own size in the corner. Flipped, so the top-left is the origin.
final class SurfaceContainer: NSView {
    enum Mode: Equatable {
        case fill
        case letterbox(cols: Int, rows: Int)
    }
    var mode: Mode = .fill
    weak var term: TerminalView?
    weak var overlay: PredictionOverlay?
    weak var surface: TerminalSurface?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    /// The terminal's own grey scroller is hidden and its reserved strip pushed past the right edge, so the screen has
    /// the same margin on every side; a thin glass thumb stands in for it, fading in while the output scrolls
    /// (Ahmed, 2026-11-05).
    private let thumb = CALayer()
    private var fade: DispatchWorkItem?

    override func layout() {
        super.layout()
        guard let term else { return }
        let strip = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        for case let s as NSScroller in term.subviews { s.isHidden = true }
        switch mode {
        case .fill:
            layer?.backgroundColor = nil
            term.frame = CGRect(x: 0, y: 0, width: bounds.width + strip, height: bounds.height)
        case .letterbox:
            layer?.backgroundColor = NSColor(red: 2 / 255, green: 6 / 255, blue: 12 / 255, alpha: 0.92).cgColor
            let want = term.getOptimalFrameSize().size
            term.frame = CGRect(
                x: 0, y: 0, width: min(want.width, bounds.width + strip), height: min(want.height, bounds.height))
        }
        term.layer?.backgroundColor = NSColor.clear.cgColor
        overlay?.frame = term.frame
        placeThumb()
    }

    private func placeThumb() {
        guard let term, let layer else { return }
        if thumb.superlayer == nil {
            thumb.backgroundColor = NSColor.white.withAlphaComponent(0.42).cgColor
            thumb.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
            thumb.borderWidth = 0.5
            thumb.cornerRadius = 2.5
            thumb.opacity = 0
            layer.addSublayer(thumb)
        }
        let size = max(0.05, min(1, term.scrollThumbsize))
        let height = max(28, bounds.height * size)
        let y = (bounds.height - height) * CGFloat(term.scrollPosition)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        thumb.frame = CGRect(x: bounds.width - 8, y: y, width: 5, height: height)
        CATransaction.commit()
        thumb.isHidden = !term.canScroll
    }

    func showThumb() {
        placeThumb()
        thumb.opacity = 1
        fade?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.thumb.opacity = 0 }
        fade = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityLabel() -> String? { "Terminal screen" }
    override func accessibilityIdentifier() -> String { "Terminal screen" }
    override func accessibilityValue() -> Any? {
        let text: String? = MainActor.assumeIsolated { surface?.visibleText() }
        return text
    }
}

/// The pane's terminal area: the surface's container, dimmed when it shows an old or finished screen.
struct TerminalScreen: NSViewRepresentable {
    let surface: TerminalSurface
    func makeNSView(context: Context) -> SurfaceContainer { surface.container }
    func updateNSView(_ nsView: SurfaceContainer, context: Context) {}
}
