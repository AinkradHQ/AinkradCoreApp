import CoreUI
import SwiftUI

/// One Inbox card (AI Sessions v5): a glyph in a tile, "What it wants · AI session title", who and where, the time left with
/// its bar, the exact command in a well, then Open AI Session at the left and the answers at the right. Waiting requests
/// answer the keys while the card is selected; a request nobody answered in time keeps only Open AI Session.
struct InboxCard: View {
    @Bindable var model: AgentsModel
    let request: ApprovalRequest
    /// The card the keys act on: ⌘⏎ approves, ⌘⌫ denies, ⌘O opens the AI session.
    var selected = false
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var session: AgentSessionInfo? { model.sessions.session(request.session) }
    private var ask: ApprovalWords.Ask { ApprovalWords.ask(request.tool) }
    private var isPlan: Bool { InboxTab.isReview(request) }
    private var elevated: Bool { model.shell.elevatedUntil.map { $0 > Date() } ?? false }
    private var who: String { session.map { AgentWords.harnessName($0.harness) } ?? "An AI session" }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let over = session?.over ?? false
            card(request.status(now: ctx.date, sessionOver: over), now: ctx.date)
        }
        .accessibilityElement(children: .contain)
    }

    private func card(_ status: ApprovalRequest.Status, now: Date) -> some View {
        let waiting = status == .pending
        let busy = model.deciding.contains(request.key)
        let title = session.map { model.title($0) } ?? "An AI session"
        let meta = [
            title, session.flatMap { model.projectName($0) }.map(PathWords.short),
            session.map { model.runnerName($0.runner) }, waiting ? nil : "Nobody answered in time",
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                ThreadSquare(kind: waiting ? .needs : .fail)
                Text(isPlan ? "Review a plan" : ask.question).coreFont(size: MacTextSize.body, weight: .semibold)
                    .foregroundStyle(ThreadInk.ink).lineLimit(1).layoutPriority(1)
                Text(meta.joined(separator: " · ")).coreFont(size: 12).foregroundStyle(ThreadInk.ink3).lineLimit(1)
                Spacer(minLength: 8)
                if waiting, let left = request.remaining(now: now) { expiry(left) }
            }
            if let code = request.codeMode {
                CodeModeAskView(ask: code, compact: true)
            } else if !request.input.isEmpty, !isPlan {
                Text(PathWords.short(request.input)).coreFont(size: 12, design: .monospaced)
                    .foregroundStyle(ThreadInk.ink).lineLimit(1).truncationMode(.tail).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ThreadInk.code, in: coreShape(8))
                    .help(request.input).agentCopyMenu(request.input)
            }
            if waiting, let n = model.approvalNotices[request.key] { NoticeBanner(notice: n) }
            HStack(spacing: 8) {
                openButton
                if model.sessionTools, waiting, request.codeModeOp == nil, !isPlan {
                    ThreadAction(title: "Always for \(session.flatMap { model.projectName($0) }.map(PathWords.short) ?? "this project")", kind: .quiet, enabled: !busy) {
                        Task { await model.approveAlways(request) }
                    }
                    .help("Approve this and every request like it in this project from now on. Safe requests only.")
                }
                if busy {
                    Text("Waiting for your Core…").coreFont(size: 12).foregroundStyle(ThreadInk.ink3)
                }
                Spacer(minLength: 0)
                if waiting {
                    answer(approve: false, busy: busy)
                    answer(approve: true, busy: busy)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? ThreadInk.well : ThreadInk.raise, in: coreShape(14))
        .animation(reduce ? nil : Motion.out(Motion.ui), value: selected)
    }

    /// "Asks again in 4:37".
    private func expiry(_ left: TimeInterval) -> some View {
        Text("Asks again in \(AgentWords.clock(left))").coreFont(size: 12).fixedSize()
            .foregroundStyle(left <= 60 ? ThreadInk.amber : ThreadInk.ink3).monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
    }

    @ViewBuilder private var openButton: some View {
        let b = ThreadAction(title: "Open Session", key: selected ? "⌘O" : nil, kind: .quiet) {
            model.openSession(request.session)
        }
        .help("Open this AI session\(selected ? " (⌘O)" : "")")
        if selected { b.keyboardShortcut("o", modifiers: .command).keyHint("⌘O") } else { b }
    }

    private func answer(approve: Bool, busy: Bool) -> some View {
        let key = approve ? "⌘⏎" : "⌘⌫"
        let title = approve ? (isPlan ? "Go Ahead" : "Allow") : (isPlan ? "Change Plan…" : "Deny")
        let tile = ThreadAction(title: title, key: selected ? key : nil, kind: approve ? .primary : .secondary, enabled: !busy) {
            Task { await model.decide(request, approved: approve) }
        }
        .help(
            approve
                ? "Let \(who) \(ask.verb)\(selected ? " (⌘Return)" : ""). \(elevated ? "" : "Asks for Touch ID when this Mac is locked.")"
                : "Tell \(who) no\(selected ? " (⌘Delete)" : ""). It carries on without it."
        )
        .accessibilityLabel(approve ? "Approve \(request.tool)" : "Deny \(request.tool)")
        return Group {
            if selected {
                if approve {
                    tile.keyboardShortcut(.return, modifiers: .command).keyHint(key)
                } else {
                    tile.keyboardShortcut(.delete, modifiers: .command).keyHint(key)
                }
            } else {
                tile
            }
        }
    }
}
