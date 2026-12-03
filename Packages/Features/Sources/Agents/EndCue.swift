import CoreUI
import SwiftUI

/// What an ended AI session says at the bottom of its conversation (AI Sessions v5): one card per end reason, a plain sentence
/// and one clear next action. Pure, so every reason is tested without a window. An action that has no Core route yet carries
/// the reason it is off (`why`).
struct EndCue: Equatable {
    enum Act: Equatable {
        case startAgain, recover, raiseBudget, openAccounts, compact, openTerminal, showChanges, move, askWhy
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
    /// The last output of a failed run, in a code well under the line.
    var excerpt: String?

    static let noMoveRoute = "Needs the Core's move route (coming)"

    /// The card for a session that is over, or nil for one that is not (an idle end continues with the next message).
    static func of(
        _ s: AgentSessionInfo, runner: String, files: Int = 0, seconds: Int? = nil, canCompact: Bool = false,
        excerpt: String? = nil
    ) -> EndCue? {
        guard s.over else { return nil }
        // An idle end loses nothing: no buttons, you just type to continue.
        if s.idleEnded {
            return EndCue(
                symbol: "moon", tone: .queue, title: "Ended while idle",
                text: "Nothing was lost. Just type below to continue the same conversation.", actions: [])
        }
        let again = Action(act: .startAgain, label: "Start Again", key: "R")
        func facts(_ extra: [String?]) -> String { extra.compactMap { $0 }.joined(separator: " · ") }
        let reason = s.outcomeReason.flatMap { $0.isEmpty ? nil : AgentWords.reasonWords($0) }
        let terminal = Action(act: .openTerminal, label: "Open Terminal", key: SessionShortcut.terminal.label)
        if s.state == .lost || s.outcome == .lost {
            let recover = Action(act: .recover, label: "Recover on \(runner)", key: "R", primary: true)
            return EndCue(
                symbol: "wifi.exclamationmark", tone: .fail, title: "Lost contact with \(runner)",
                text: "\(runner) dropped this AI session. The work up to the last step is saved.",
                actions: [recover, Action(act: .move, label: "Move to Another Runner…", why: noMoveRoute)])
        }
        if s.stoppedByBudget {
            return EndCue(
                symbol: "gauge.with.dots.needle.100percent", tone: .queue, title: "Reached the budget",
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
                symbol: "checkmark", tone: .run, title: "Done",
                text: did.isEmpty ? "It finished what it was asked." : did,
                actions: files > 0 ? [review, start] : [start])
        case .failed?:
            // Try Again continues this AI session where it stopped (Ahmed, 2026-12-03: it opened a new one).
            let start = Action(act: .recover, label: "Try Again", key: "R", primary: true)
            let why = Action(act: .askWhy, label: "Ask Why It Failed")
            return EndCue(
                symbol: "exclamationmark.triangle", tone: .fail, title: "Stopped with an error",
                text: reason ?? "It stopped with an error. The last output is below.",
                actions: [start, why, terminal], excerpt: excerpt)
        case .cancelled?:
            var start = again
            start.primary = true
            return EndCue(
                symbol: "xmark", tone: .queue, title: "Stopped by you",
                text: reason
                    ?? "What it did stays in the conversation. Start Again opens a new AI session with the same first message.",
                actions: [start])
        case .tokenCap?:
            // A cap stopped it, not a full conversation (2026-12-03): Continue picks the same AI session up again.
            let resume = Action(act: .recover, label: "Continue", key: "C", primary: true)
            return EndCue(
                symbol: "gauge.with.dots.needle.100percent", tone: .queue, title: "Reached its token limit",
                text: reason ?? "It stopped at the tokens it was allowed. Continue picks up where it left off.",
                actions: [resume, again])
        case .stalled?:
            var open = terminal
            open.primary = true
            return EndCue(
                symbol: "pause", tone: .queue, title: "No output for a while",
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

/// A cue (v6): a rounded tile, a title, one plain line and the actions under it. Used by every system state in the column and by
/// the route cues.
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
        HStack(alignment: .top, spacing: 12) {
            CueTile(symbol: symbol, tone: tone, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).coreFont(size: ThreadText.ui + 1, weight: .semibold)
                if !text.isEmpty {
                    Text(text).coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                extra
                HStack(spacing: 6) { actions }.padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .threadCard()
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

/// The cue's tile: a rounded square one tone step up; red for a failure, green for done, otherwise plain ink (never a circle,
/// and amber stays for "needs you").
struct CueTile: View {
    let symbol: String
    let tone: Tone
    var size: CGFloat = MacSize.controlMd

    var body: some View {
        let ink: Color =
            switch tone {
            case .fail: ThreadInk.bad
            case .warn: ThreadInk.amber
            case .run, .done: ThreadInk.add
            case .queue: ThreadInk.ink
            }
        Image(systemName: symbol).coreFont(size: size * 0.45).foregroundStyle(ink)
            .frame(width: size, height: size)
            .background(
                tone == .fail ? ThreadWash.bad : tone == .warn ? ThreadWash.amber : ThreadInk.well, in: coreShape(9)
            )
            .accessibilityHidden(true)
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
        SessionCueCard(symbol: cue.symbol, tone: cue.tone, title: cue.title, text: cue.text) {
            ForEach(cue.actions) { a in button(a) }
        } extra: {
            if let x = cue.excerpt, !x.isEmpty {
                Text(x).coreFont(size: ThreadText.mono, design: .monospaced).foregroundStyle(ThreadInk.ink2)
                    .lineSpacing(3)
                    .codeWell().padding(.top, 6).textSelection(.enabled)
            }
        }
        .accessibilityIdentifier("session-end-cue")
    }

    private func button(_ a: EndCue.Action) -> some View {
        Button(a.label) { run(a.act) }
            .buttonStyle(CoreButtonStyle(a.primary ? .prominent : .secondary, size: .small))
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
        case .askWhy:
            // Fills the field and puts the cursor in it: you see the question before it goes.
            model.drafts[session.id] =
                "Why did that fail? Read the last output, explain what went wrong and suggest a fix."
            ui?.focusComposer += 1
        }
    }
}
