import CoreUI
import SwiftUI

/// What an ended AI session says at the bottom of its conversation (AI Sessions v5): one card per end reason, a plain sentence
/// and one clear next action. Pure, so every reason is tested without a window. An action that has no Core route yet carries
/// the reason it is off (`why`).
struct EndCue: Equatable {
    enum Act: Equatable {
        case startAgain, recover, raiseBudget, openAccounts, compact, openTerminal, showChanges, move
    }
    struct Action: Equatable, Identifiable {
        let act: Act
        var label: String
        /// The key that really runs it (shown on the button); empty when it has none.
        var key = ""
        var primary = false
        /// Why it is off; nil when it works.
        var why: String?
        var id: Act { act }
    }
    let symbol: String
    let tone: Tone
    let title: String
    let text: String
    let actions: [Action]

    static let noMoveRoute = "Needs the Core's move route (coming)"

    /// The card for a session that is over, or nil for one that is not (an idle end continues with the next message).
    static func of(
        _ s: AgentSessionInfo, runner: String, files: Int = 0, seconds: Int? = nil, canCompact: Bool = false
    ) -> EndCue? {
        guard s.over, !s.idleEnded else { return nil }
        let again = Action(act: .startAgain, label: "Start Again", key: "R")
        func facts(_ extra: [String?]) -> String { extra.compactMap { $0 }.joined(separator: " · ") }
        let reason = s.outcomeReason.flatMap { $0.isEmpty ? nil : AgentWords.reasonWords($0) }
        let terminal = Action(act: .openTerminal, label: "Open Terminal", key: SessionShortcut.terminal.label)
        if s.state == .lost || s.outcome == .lost {
            let recover = Action(act: .recover, label: "Recover on \(runner)", key: "R", primary: true)
            return EndCue(
                symbol: "wifi.exclamationmark", tone: .fail, title: "Lost Contact With \(runner)",
                text: "\(runner) dropped this AI session. The work up to the last step is saved.",
                actions: [recover, Action(act: .move, label: "Move to Another Runner…", why: noMoveRoute)])
        }
        if s.stoppedByBudget {
            return EndCue(
                symbol: "gauge.with.dots.needle.100percent", tone: .warn, title: "Reached the Budget",
                text: "A budget ran out, so the Core stopped it. Raise the budget and it picks up where it stopped.",
                actions: [
                    Action(act: .raiseBudget, label: "Raise Budget…", primary: true),
                    Action(act: .openAccounts, label: "Open Accounts"),
                ])
        }
        switch s.outcome {
        case .succeeded?:
            let did = facts([
                seconds.map { "Worked for \(ConversationWords.took($0))" }, AgentWords.cost(s.usage?.costMicros),
                files > 0 ? "\(files) \(files == 1 ? "file" : "files") changed" : nil,
            ])
            let review = Action(
                act: .showChanges, label: "Review Changes", key: SessionShortcut.review.label, primary: true)
            var start = again
            start.primary = files == 0
            return EndCue(
                symbol: "checkmark.square", tone: .run, title: "Done",
                text: did.isEmpty ? "It finished what it was asked." : did,
                actions: files > 0 ? [review, start] : [start])
        case .failed?:
            var start = again
            start.label = "Try Again"
            start.primary = true
            return EndCue(
                symbol: "exclamationmark.triangle", tone: .fail, title: "Stopped With an Error",
                text: reason ?? "It stopped with an error. The last output is in the conversation.",
                actions: [start, terminal])
        case .cancelled?:
            var start = again
            start.primary = true
            return EndCue(
                symbol: "stop", tone: .queue, title: "Stopped by You",
                text: reason ?? "What it did stays in the conversation. Start Again opens a new AI session with the same first message.",
                actions: [start])
        case .tokenCap?:
            var compact = Action(
                act: .compact, label: "Compact and Continue", key: SessionShortcut.compact.label, primary: true)
            if !canCompact { compact.why = "Start Again first: an ended AI session cannot be compacted." }
            return EndCue(
                symbol: "square.stack", tone: .warn, title: "The Conversation Is Full",
                text: "It used all the tokens it was allowed, so the model cannot read any more.",
                actions: [compact, again])
        case .stalled?:
            var open = terminal
            open.primary = true
            return EndCue(
                symbol: "clock", tone: .warn, title: "No Output for a While",
                text: reason ?? "It may be waiting for input the AI session cannot see. Open a terminal to look.",
                actions: [open, again])
        default:
            var start = again
            start.primary = true
            return EndCue(
                symbol: "stop", tone: .queue, title: "Ended", text: reason ?? "The Core did not say how it ended.",
                actions: [start])
        }
    }
}

/// A cue: a rounded tile, a title, one plain sentence and the actions at the right (the mockup's `v5-cue`). Used by every
/// system state above the conversation and by the route cues.
struct SessionCueCard<Actions: View, Extra: View>: View {
    let symbol: String
    let tone: Tone
    let title: String
    let text: String
    let actions: Actions
    let extra: Extra

    init(
        symbol: String, tone: Tone, title: String, text: String, @ViewBuilder actions: () -> Actions,
        @ViewBuilder extra: () -> Extra
    ) {
        (self.symbol, self.tone, self.title, self.text) = (symbol, tone, title, text)
        (self.actions, self.extra) = (actions(), extra())
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.s3) {
            CueTile(symbol: symbol, tone: tone, size: MacSize.controlMd)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).coreFont(size: MacTextSize.body, weight: .semibold)
                Text(text).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                    .fixedSize(horizontal: false, vertical: true)
                extra
            }
            Spacer(minLength: Space.s2)
            HStack(spacing: Space.s2) { actions }
        }
        .padding(.horizontal, Space.s3).padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
        .transition(.opacity)
    }
}

extension SessionCueCard where Extra == EmptyView {
    init(
        symbol: String, tone: Tone, title: String, text: String, @ViewBuilder actions: () -> Actions
    ) {
        self.init(symbol: symbol, tone: tone, title: title, text: text, actions: actions, extra: { EmptyView() })
    }
}

/// The cue's tile: a rounded square in the tone's hue (never a circle).
struct CueTile: View {
    let symbol: String
    let tone: Tone
    var size: CGFloat = MacSize.controlMd

    var body: some View {
        let hue: Color =
            switch tone {
            case .fail: GlassInk.red
            case .warn: GlassInk.amber
            case .run, .done: GlassInk.green
            case .queue: GlassInk.slate
            }
        IconTile(symbol, hue: hue, size: size, bounce: symbol).accessibilityHidden(true)
    }
}

/// The end card at the foot of an ended conversation: the cue, with its actions wired to the model.
struct EndCueView: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let cue: EndCue
    /// Compact and Continue, when the screen can run it.
    var compact: (() -> Void)?
    var showChanges: () -> Void
    @Environment(\.sessionUI) private var ui

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .top, spacing: Space.s3) {
                CueTile(symbol: cue.symbol, tone: cue.tone, size: MacSize.controlLg)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cue.title).coreFont(size: MacTextSize.title, weight: .semibold)
                    Text(cue.text).coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: Space.s2) {
                ForEach(cue.actions) { a in button(a) }
            }
        }
        .padding(Space.s4).frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session-end-cue")
    }

    private func button(_ a: EndCue.Action) -> some View {
        Button(a.label) { run(a.act) }
            .buttonStyle(CoreButtonStyle(a.primary ? .prominent : .secondary, size: .medium))
            .environment(\.coreKeycap, a.key.isEmpty ? nil : a.key)
            .disabled(a.why != nil)
            .help(a.why ?? a.label)
            .accessibilityHint(a.why ?? "")
    }

    private func run(_ act: EndCue.Act) {
        switch act {
        case .startAgain: model.startAgain(session.id)
        case .recover: model.resume(session.id)
        case .raiseBudget: model.raiseBudget(session)
        case .openAccounts: model.openAccounts()
        case .compact: compact?()
        case .openTerminal: model.host?.openTerminal(on: session.runner, session: session.id)
        case .showChanges: showChanges()
        case .move: break
        }
    }
}
