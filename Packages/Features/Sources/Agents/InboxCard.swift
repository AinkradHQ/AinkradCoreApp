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
        let verb = ask.verb.prefix(1).uppercased() + ask.verb.dropFirst()
        let title = session.map { model.title($0) } ?? "An AI session"
        let meta = [
            who, session.flatMap { model.projectName($0) }, session.map { model.runnerName($0.runner) },
            waiting ? nil : "Nobody answered in time",
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .center, spacing: Space.s3) {
                CueTile(
                    symbol: isPlan ? "list.bullet" : ask.symbol, tone: waiting ? .warn : .fail, size: MacSize.controlMd)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(isPlan ? "Review a plan" : verb) · \(title)")
                        .coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(1)
                    Text(meta.joined(separator: " · ")).coreFont(size: MacTextSize.meta)
                        .foregroundStyle(palette.text2).lineLimit(1)
                }
                Spacer(minLength: Space.s2)
                if waiting, let left = request.remaining(now: now) { expiry(left) }
            }
            if let code = request.codeMode {
                CodeModeAskView(ask: code, compact: true)
            } else if !request.input.isEmpty, !isPlan {
                Text(PathWords.short(request.input)).coreFont(size: 13, design: .monospaced)
                    .lineLimit(1).truncationMode(.tail).textSelection(.enabled)
                    .padding(.horizontal, Space.s3).padding(.vertical, Space.s2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassInk.well, in: coreShape(Radius.control))
                    .help(request.input).agentCopyMenu(request.input)
            }
            if waiting, let n = model.approvalNotices[request.key] { NoticeBanner(notice: n) }
            HStack(spacing: Space.s2) {
                openButton
                if busy {
                    Text("Waiting for your Core…").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                }
                Spacer(minLength: 0)
                if waiting {
                    answer(approve: false, busy: busy)
                    if model.sessionTools, request.codeModeOp == nil, !isPlan {
                        Button("Always Allow in This Project") { Task { await model.approveAlways(request) } }
                            .buttonStyle(CoreButtonStyle(.secondary, size: .medium)).disabled(busy)
                            .help("Approve this and every request like it in this project from now on. Safe requests only.")
                    }
                    answer(approve: true, busy: busy)
                }
            }
        }
        .padding(.horizontal, Space.s4).padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        // The selected card is a touch brighter; no ring.
        .background(selected ? palette.uDim : .clear, in: coreShape(Radius.cardMac))
        .animation(reduce ? nil : Motion.out(Motion.ui), value: selected)
    }

    /// "Asks again in 4:37" with a bar that runs down.
    private func expiry(_ left: TimeInterval) -> some View {
        VStack(alignment: .trailing, spacing: Space.s1) {
            Text("Asks again in \(AgentWords.clock(left))").coreFont(size: MacTextSize.meta).fixedSize()
                .foregroundStyle(palette.text2).monospacedDigit().contentTransition(.numericText(countsDown: true))
            if let total = request.timeoutSecs {
                CoreMeter(left / Double(max(total, 1)), low: left <= 60, label: "Time left to answer").frame(width: 96)
            }
        }
    }

    @ViewBuilder private var openButton: some View {
        let b = Button("Open AI Session") { model.openSession(request.session) }
            .buttonStyle(CoreButtonStyle(.plain, size: .medium))
            .help("Open this AI session\(selected ? " (⌘O)" : "")")
        if selected {
            b.environment(\.coreKeycap, "⌘O").keyboardShortcut("o", modifiers: .command).keyHint("⌘O")
        } else {
            b
        }
    }

    private func answer(approve: Bool, busy: Bool) -> some View {
        let key = approve ? "⌘⏎" : "⌘⌫"
        let tile = Button(action: { Task { await model.decide(request, approved: approve) } }) {
            if approve {
                if isPlan {
                    Text("Go Ahead")
                } else {
                    Label(elevated ? "Approve" : "Approve with Touch ID", systemImage: elevated ? "checkmark" : "touchid")
                }
            } else {
                Text(isPlan ? "Stop Here" : "Deny")
            }
        }
        .buttonStyle(CoreButtonStyle(approve ? .prominent : .secondary, size: .medium))
        .environment(\.coreKeycap, selected ? key : nil)
        .disabled(busy)
        .help(
            approve
                ? "Let \(who) \(ask.verb)\(selected ? " (⌘Return)" : ""). Asks for Touch ID when this Mac is locked."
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
