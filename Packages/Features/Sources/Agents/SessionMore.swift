import CoreUI
import SwiftUI

/// The header's "More ⌥⌘M": every action the old row of icons held, in one menu. Find, terminal, files, Open In…, copy,
/// rename, the details strip and the ways out of a session. A disabled row says why in its note.
struct SessionMore: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    var find: (@MainActor () -> Void)?
    let rename: @MainActor () -> Void
    @Binding var showDetails: Bool
    let panel: Bool
    @Environment(\.sessionUI) private var ui
    @Environment(\.corePalette) private var palette

    var body: some View {
        CoreDropdown(items: items, isPresented: Binding(get: { ui?.more ?? false }, set: { ui?.more = $0 })) {
            HStack(spacing: Space.s2) {
                Text("More").coreFont(size: MacTextSize.meta, weight: .semibold)
                Text(SessionShortcut.more.label).coreFont(size: 10, weight: .medium, design: .rounded).fixedSize()
                    .padding(.horizontal, 5).frame(minHeight: 16)
                    .background(GlassInk.lift(0.16), in: coreShape(5)).accessibilityHidden(true)
            }
            .foregroundStyle(GlassInk.primary)
            .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlSm)
            .contentShape(coreShape(Radius.chip))
        }
        .help("More: find, terminal, files, copy, rename, end (\(SessionShortcut.more.label))")
        .accessibilityIdentifier("session-more")
    }

    private var items: [CoreDropdownItem] {
        let shortcuts: @MainActor () -> Void = { [ui] in ui?.shortcuts.toggle() }
        let flip: @MainActor () -> Void = { showDetails.toggle() }
        return SessionMoreItems.make(
            model, session, find: find, rename: rename, details: panel ? nil : showDetails, toggleDetails: flip,
            shortcuts: shortcuts)
    }
}

/// The More menu's rows, built from the session's facts. Separate from the view so a row can be checked without a window.
@MainActor enum SessionMoreItems {
    static func make(
        _ model: AgentsModel, _ s: AgentSessionInfo, find: (@MainActor () -> Void)?, rename: @escaping @MainActor () -> Void,
        details: Bool?, toggleDetails: @escaping @MainActor () -> Void, shortcuts: @escaping @MainActor () -> Void
    ) -> [CoreDropdownItem] {
        var out: [CoreDropdownItem] = []
        if let find {
            out.append(CoreDropdownItem("Find in Conversation", symbol: "magnifyingglass", note: SessionShortcut.find.label, run: find))
        }
        out.append(CoreDropdownItem("Rename…", symbol: "pencil", run: rename))
        if s.live || s.state != .lost {
            out.append(
                CoreDropdownItem("Terminal", symbol: "terminal", note: SessionShortcut.terminal.label) {
                    model.host?.openTerminal(on: s.runner, session: s.id)
                })
            out += SessionActions(model: model, session: s).openInItems
        }
        out.append(
            CoreDropdownItem("Copy Transcript", symbol: "doc.on.doc", note: SessionShortcut.copyTranscript.label) {
                model.copyTranscript(s.id)
            })
        if let shown = details {
            out.append(
                CoreDropdownItem(
                    shown ? "Hide Details" : "Show Details", symbol: "info.square",
                    note: SessionShortcut.details.label, run: toggleDetails))
        }
        out.append(
            CoreDropdownItem("Keyboard Shortcuts", symbol: "keyboard", note: SessionShortcut.shortcuts.label, run: shortcuts))
        if s.live {
            out.append(
                CoreDropdownItem(
                    "End Session…", symbol: "stop", destructive: true,
                    enabled: model.stopping[s.id] == nil,
                    note: model.stopping[s.id] == nil ? SessionShortcut.endSession.label : "Already stopping"
                ) { model.confirmEnd(s.id) })
        } else if s.state != .lost {
            if case .succeeded? = s.outcome {
                out.append(CoreDropdownItem("Wake", symbol: "alarm", note: "W") { model.wake(s.id) })
            }
            out.append(CoreDropdownItem("Start Again", symbol: "arrow.clockwise", note: "R") { model.startAgain(s.id) })
        }
        return out
    }
}
