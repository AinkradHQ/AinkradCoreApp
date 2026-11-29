import AppKit
import CoreUI
import SwiftUI

/// Every action on the session screen has a key (Ahmed, 2026-11-15). One table, read by the pane (SwiftUI keys) and by the
/// message field (AppKit key equivalents, which the pane never hears while the field has the cursor), and listed by ⌘/.
enum SessionShortcut: CaseIterable {
    case find, findNext, findPrevious
    case goAhead, changePlan, stopTurn, endSession
    case terminal, openIn, review, attach, model, compact, copyAnswer
    case expandSteps, collapseSteps, details, sidebar, shortcuts
    /// The v5 header's two buttons: Show Panel (⌘\) and More (⌥⌘M).
    case panel, more
    /// The panel's tabs: ⌥⌘1 Changes, ⌥⌘2 Files, ⌥⌘3 Terminal, ⌥⌘4 Plan.
    case tabChanges, tabFiles, tabTerminal, tabPlan
    /// ⌘K is the app's Launcher, so the palette takes ⌘J. The follow-up chips take ⌥1 to ⌥3 (⌃1 to ⌃9 switch workspaces).
    case palette, inbox, copyTranscript, followUp1, followUp2, followUp3

    /// The key (as AppKit and SwiftUI both spell it: "\r" for Return, the private-use arrows) and its modifiers.
    var chord: (key: Character, mods: EventModifiers) {
        switch self {
        case .find: ("f", .command)
        case .findNext: ("g", .command)
        case .findPrevious: ("g", [.command, .shift])
        case .goAhead: ("\r", .command)
        case .changePlan: ("\r", [.command, .shift])
        case .stopTurn: (".", .command)
        case .endSession: ("e", [.command, .shift])
        case .terminal: ("t", [.command, .shift])
        case .openIn: ("o", [.command, .shift])
        case .review: ("r", [.command, .shift])
        case .attach: ("a", [.command, .shift])
        case .model: ("m", [.command, .shift])
        case .compact: ("k", [.command, .shift])
        case .copyAnswer: ("c", [.command, .shift])
        case .expandSteps: ("\u{F703}", [.command, .option])
        case .collapseSteps: ("\u{F702}", [.command, .option])
        case .details: ("i", [.command, .option])
        case .sidebar: ("s", [.command, .control])
        case .shortcuts: ("/", .command)
        case .panel: ("\\", .command)
        case .more: ("m", [.command, .option])
        case .tabChanges: ("1", [.command, .option])
        case .tabFiles: ("2", [.command, .option])
        case .tabTerminal: ("3", [.command, .option])
        case .tabPlan: ("4", [.command, .option])
        case .palette: ("j", .command)
        case .inbox: ("i", .command)
        case .copyTranscript: ("c", [.command, .option])
        case .followUp1: ("1", .option)
        case .followUp2: ("2", .option)
        case .followUp3: ("3", .option)
        }
    }

    /// The chord as the menus print it: "⇧⌘R".
    var label: String {
        let (k, m) = chord
        let key: String =
            switch k {
            case "\r": "⏎"
            case "\u{F703}": "→"
            case "\u{F702}": "←"
            default: String(k).uppercased()
            }
        return (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "")
            + (m.contains(.command) ? "⌘" : "") + key
    }

    var title: String {
        switch self {
        case .find: "Find in the conversation"
        case .findNext: "Next match"
        case .findPrevious: "Previous match"
        case .goAhead: "Approve, or go ahead with the plan"
        case .changePlan: "Change the plan"
        case .stopTurn: "Stop the turn"
        case .endSession: "End the session…"
        case .terminal: "Terminal"
        case .openIn: "Open In…"
        case .review: "Review the changes"
        case .attach: "Attach a file…"
        case .model: "Switch the model"
        case .compact: "Compact the context"
        case .copyAnswer: "Copy the last answer"
        case .expandSteps: "Open all tool steps"
        case .collapseSteps: "Fold all tool steps"
        case .details: "Show or hide the details strip"
        case .sidebar: "Show or hide your other sessions"
        case .shortcuts: "Keyboard shortcuts"
        case .panel: "Show or hide the session panel"
        case .more: "More actions for this AI session"
        case .tabChanges: "Panel: Changes"
        case .tabFiles: "Panel: Files"
        case .tabTerminal: "Panel: Terminal"
        case .tabPlan: "Panel: Plan"
        case .palette: "Search or run an action"
        case .inbox: "Open the Inbox"
        case .copyTranscript: "Copy the transcript as Markdown"
        case .followUp1: "First follow-up"
        case .followUp2: "Second follow-up"
        case .followUp3: "Third follow-up"
        }
    }

    /// The shortcut a key press means, if any. Letters compare without case (⇧ turns "g" into "G").
    static func match(_ key: Character, _ mods: EventModifiers) -> SessionShortcut? {
        let k = Character(String(key).lowercased())
        let m = mods.intersection([.command, .shift, .option, .control])
        return allCases.first { $0.chord.key == k && $0.chord.mods == m }
    }

    /// The same, from an AppKit key event (the message field's key equivalents).
    static func match(_ event: NSEvent) -> SessionShortcut? {
        guard let k = event.charactersIgnoringModifiers?.first else { return nil }
        let f = event.modifierFlags
        var m: EventModifiers = []
        if f.contains(.command) { m.insert(.command) }
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.control) { m.insert(.control) }
        return match(k, m)
    }
}

/// What one session screen has open, shared by its parts so a key can open what a click opens.
@MainActor @Observable
final class SessionUI {
    var openIn = false
    /// The find bar is open: clicks leave the cursor where it is (in the find field), never back to the message field.
    var finding = false
    var modelMenu = false
    var reviewing = false
    var shortcuts = false
    /// The header's More menu is open (⌥⌘M).
    var more = false
    /// The ⌘J palette is open.
    var palette = false
    /// Bumped to ask the composer for its file picker.
    var attach = 0
    /// ⌘ is held: every button shows its key (Ahmed, 2026-11-15), as Safari shows its tab numbers.
    var showKeys = false
    @ObservationIgnored var keysTask: Task<Void, Never>?

    /// Follows the modifier keys: ⌘ held a moment shows the keys; letting go, or pressing a key, hides them.
    func track(_ e: NSEvent, active: Bool) {
        keysTask?.cancel()
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard active, e.type == .flagsChanged, f.contains(.command), f.isSubset(of: [.command, .shift, .option]) else {
            if showKeys { showKeys = false }
            return
        }
        keysTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.showKeys = true
            // The release can happen in another app (⇧⌘4 hands the keyboard to the screenshot tool) and never reach this
            // window: check the keys themselves until ⌘ is up (Ahmed's screenshot, 2026-11-29: the hints stuck on).
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                if !NSEvent.modifierFlags.contains(.command) || !NSApp.isActive {
                    self?.showKeys = false
                    return
                }
            }
        }
    }

    /// The message field itself, so the cursor can be handed to it directly (SwiftUI's focus state drifts).
    @ObservationIgnored weak var field: NSTextView?

    /// Puts the cursor in the message field.
    func focusField() {
        guard let f = field, let w = f.window, w.firstResponder !== f else { return }
        w.makeFirstResponder(f)
    }

    /// Bumped to put the cursor in the message field (Edit, Quote).
    var focusComposer = 0
    /// Open or fold every tool step: bumped with the wanted state.
    var steps = (gen: 0, open: false)
    /// An entry the side column asks the conversation to bring into view (a turn, a sub-agent).
    var jumpTo: Int64?
}

extension EnvironmentValues {
    @Entry var sessionUI: SessionUI? = nil
}

/// ⌘/: every key of the session screen, in a pop-up over the conversation. Esc or ⌘/ closes it.
struct ShortcutSheet: View {
    let close: () -> Void
    @Environment(\.corePalette) private var palette

    private typealias Row = (String, String)
    private static func keys(_ list: [SessionShortcut]) -> [Row] { list.map { ($0.label, $0.title) } }

    /// The keys in groups with headings (review 2026-11-16: one unlabelled list of 33 read as a wall).
    private static let left: [(String, [Row])] = [
        (
            "Message field",
            [
                ("⏎", "Send, or queue it while a turn runs"), ("⇧⏎", "A new line"),
                ("↑", "Edit queued messages, or your last one (empty field)"), ("/", "Commands"),
                ("⇧⇥", "Switch the mode: Asks first, Accepts edits, Plan"),
                ("esc", "Stop the turn, or leave the field"),
            ] + keys([.stopTurn, .attach, .model, .compact, .followUp1, .followUp2, .followUp3])
        ),
        (
            "Approvals and plans",
            keys([.goAhead, .changePlan]) + [("⌘⌫", "Deny a waiting request")]
        ),
    ]
    private static let right: [(String, [Row])] = [
        (
            "Conversation",
            keys([.find, .findNext, .findPrevious, .copyAnswer, .copyTranscript, .expandSteps, .collapseSteps])
        ),
        ("Session", keys([.terminal, .openIn, .review, .endSession])),
        ("Panels", keys([.palette, .inbox, .sidebar, .panel, .tabChanges, .tabFiles, .tabTerminal, .tabPlan, .more, .details, .shortcuts])),
        (
            "When not typing",
            [
                ("⌥↑ ⌥↓", "Your previous or next message"), ("↓", "Jump to the newest message"),
                ("R", "Resume or start again"), ("W", "Wake a finished session"),
            ]
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack {
                Text("Keyboard shortcuts").coreFont(size: MacTextSize.body, weight: .semibold)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                CoreIconButton(symbol: "xmark", label: "Close", action: close).help("Close (Esc)")
            }
            HStack(alignment: .top, spacing: Space.s6) {
                column(Self.left)
                column(Self.right)
            }
        }
        .padding(Space.s4)
        .frame(maxWidth: 640)
        // The pop-up frame of the menus (rim and the Look's background), so the conversation never shows through the words.
        .coreFrame(radius: Radius.cardMac + Space.s1, rim: Space.s1, part: .dropdowns)
        .shadow(color: GlassInk.shade(0.3), radius: 24, y: 8)
        .coreEscape {
            close()
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keyboard shortcuts")
    }

    private func column(_ groups: [(String, [Row])]) -> some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(g.0).coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(palette.text2)
                        .padding(.leading, Space.s8 + Space.s4 + Space.s3).accessibilityAddTraits(.isHeader)
                    ForEach(Array(g.1.enumerated()), id: \.offset) { _, r in
                        HStack(spacing: Space.s3) {
                            Text(r.0).coreFont(size: MacTextSize.meta, weight: .semibold).monospacedDigit()
                                .foregroundStyle(palette.text2).frame(width: Space.s8 + Space.s4, alignment: .trailing)
                            Text(r.1).coreFont(size: MacTextSize.body)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// A control's key while ⌘ is held (SessionUI.showKeys): it covers the control's own face, inside its bounds, so it never
/// overlaps a neighbour and nothing moves (Ahmed, 2026-11-15); letting go brings the name back. The key is always in the
/// control's tooltip too.
private struct KeyHint: ViewModifier {
    let label: String
    @Environment(\.sessionUI) private var ui
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        let on = ui?.showKeys == true && !label.isEmpty
        content.overlay {
            Text(label).coreFont(size: 11, weight: .semibold, design: .rounded).monospacedDigit()
                .fixedSize()
                .foregroundStyle(GlassInk.primary)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(GlassInk.adaptive(Color(white: 0.16), day: Color(white: 0.96)), in: coreShape(Radius.chip))
                .opacity(on ? 1 : 0)
                .animation(Motion.out(Motion.hover), value: on)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// Shows `label` ("⇧⌘T") on this control while ⌘ is held.
    func keyHint(_ label: String) -> some View { modifier(KeyHint(label: label)) }

    /// The same, from the shortcut table.
    func keyHint(_ key: SessionShortcut) -> some View { modifier(KeyHint(label: key.label)) }
}
