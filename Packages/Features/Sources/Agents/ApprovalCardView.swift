import AppKit
import CoreUI
import Shell
import SwiftUI

/// An agent's request, in words (Ahmed, 2026-11-05: plain words, visual, keyboard driven): what it wants to do as a sentence,
/// the exact command or file in a well, where and when, a live countdown with a bar, then Deny on the left and Approve on the
/// right. ⌘Return approves and ⌘⌫ denies while `keys` is on. Decided ones fold to a sentence; expired ones dim.
struct ApprovalCardView: View {
    @Environment(\.coreAccent) private var paneAccent
    @Bindable var model: AgentsModel
    let request: ApprovalRequest
    var keys = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let over = model.sessions.session(request.session)?.over ?? false
            let status = request.status(now: ctx.date, sessionOver: over)
            Group {
                switch status {
                case .pending: card(now: ctx.date)
                case .approved, .denied: line(status)
                case .expired: expired
                }
            }
            .animation(.smooth(duration: 0.35), value: status)
        }
        .accessibilityElement(children: .contain)
    }

    private var elevated: Bool { model.shell.elevatedUntil.map { $0 > Date() } ?? false }
    private var who: String {
        model.sessions.session(request.session).map { AgentWords.harnessName($0.harness) } ?? "An AI session"
    }
    private var ask: ApprovalWords.Ask { ApprovalWords.ask(request.tool) }

    private func card(now: Date) -> some View {
        let busy = model.deciding.contains(request.key)
        let left = request.remaining(now: now)
        let ratio = left.map { $0 / Double(max(request.timeoutSecs ?? 1, 1)) } ?? 1
        let session = model.sessions.session(request.session)
        return VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .center, spacing: Space.s3) {
                CueTile(symbol: ask.symbol, tone: .warn, size: MacSize.controlMd).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ask.question).coreFont(size: MacTextSize.body, weight: .semibold)
                        .help("\(who) wants to \(ask.verb)")
                    Text(
                        "\(who) · \(request.codeModeOp == nil ? "" : session?.project.map { "in \($0) · " } ?? "")On \(session.map { model.runnerName($0.runner) } ?? "a runner") · asked \(AgentWords.ago(request.requestedAt, now: now))"
                    )
                    .coreFont(size: MacTextSize.meta).foregroundStyle(GlassInk.secondary)
                    .help("This AI session is waiting for your answer.")
                }
                Spacer(minLength: Space.s3)
                if let left {
                    VStack(alignment: .trailing, spacing: Space.s1) {
                        Text("Asks again in \(AgentWords.clock(left))").coreFont(size: MacTextSize.meta).fixedSize()
                            .foregroundStyle(GlassInk.secondary).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                        if request.timeoutSecs != nil {
                            CoreMeter(ratio, low: left <= 60, label: "Time left to answer").frame(width: 96)
                        }
                    }
                }
            }
            if let code = request.codeMode {
                CodeModeAskView(ask: code)
            } else if !request.input.isEmpty {
                HStack(alignment: .top, spacing: Space.s2) {
                    Image(systemName: ask.wellSymbol).foregroundStyle(GlassInk.secondary)
                    Text(request.input).coreFont(size: MacTextSize.body, design: .monospaced).lineLimit(5)
                        .textSelection(.enabled).agentCopyMenu(request.input)
                    Spacer(minLength: 0)
                    CoreIconButton(symbol: "doc.on.doc", label: "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(request.input, forType: .string)
                    }
                }
                .padding(Space.s3)
                .background(GlassInk.well, in: coreShape(Radius.control))
            }
            if let n = model.approvalNotices[request.key] { NoticeBanner(notice: n) }
            HStack(spacing: Space.s2) {
                answer(approve: false, busy: busy)
                if busy {
                    Text("Waiting for your Core…").coreFont(size: MacTextSize.meta).foregroundStyle(
                        GlassInk.secondary)
                }
                Spacer(minLength: 0)
                if model.sessionTools, request.codeModeOp == nil {
                    Button("Always for This Project") { Task { await model.approveAlways(request) } }
                        .buttonStyle(CoreButtonStyle(.secondary, size: .small)).disabled(busy)
                        .help("Approve this and every request like it in this project from now on. Safe requests only.")
                }
                answer(approve: true, busy: busy)
            }
        }
        .foregroundStyle(GlassInk.primary)
        .padding(Space.s4)
        .coreWell()
        .transition(.opacity.combined(with: .offset(y: coreMove(reduce, Space.s2))))
    }

    private func answer(approve: Bool, busy: Bool) -> some View {
        let tile = Button(action: { Task { await model.decide(request, approved: approve) } }) {
            if approve {
                Label(elevated ? "Approve" : "Approve with Touch ID", systemImage: elevated ? "checkmark" : "touchid")
            } else {
                Label("Deny", systemImage: "xmark")
            }
        }
        .buttonStyle(CoreButtonStyle(approve ? .prominent : .secondary, size: .small))
        .environment(\.coreKeycap, approve ? "⌘⏎" : "⌘⌫")
        .disabled(busy)
        .help(
            approve
                ? "Let \(who) \(ask.verb) (⌘Return). Asks for Touch ID when this Mac is locked."
                : "Tell \(who) no (⌘Delete). It carries on without it."
        )
        .accessibilityLabel(approve ? "Approve \(request.tool)" : "Deny \(request.tool)")
        return Group {
            if keys {
                if approve {
                    tile.keyboardShortcut(.return, modifiers: .command)
                } else {
                    tile.keyboardShortcut(.delete, modifiers: .command)
                }
            } else {
                tile
            }
        }
    }

    private func line(_ status: ApprovalRequest.Status) -> some View {
        ApprovalHistoryLine(request: request, who: who, status: status)
    }

    private var expired: some View { ApprovalHistoryLine(request: request, who: who, status: .expired) }
}

/// An answered or lapsed request, kept in the conversation as one quiet line (v6): "✓ You allowed  git push -u origin feat/x",
/// "✕ You denied  git push --force · Claude Code was told not to", "Nobody answered in time".
struct ApprovalHistoryLine: View {
    let request: ApprovalRequest
    let who: String
    let status: ApprovalRequest.Status

    var body: some View {
        let ask = ApprovalWords.ask(request.tool)
        // The AI's own words for a command read as a sentence; the command itself stays as hover help (2026-12-03: raw
        // commands in a row of monospaced lines read as a terminal log).
        let words = StepText.words(request.shownInput)
        let target = StepText.target(request.shownInput)
        StepLine(
            symbol: status == .approved ? "checkmark" : status == .denied ? "xmark" : "clock",
            verb: status == .approved ? "You allowed" : status == .denied ? "You denied" : "Nobody answered",
            target: words ?? PathWords.short(target.isEmpty ? ask.verb : target),
            mono: words == nil && !target.isEmpty,
            help: "\(who) wanted to \(ask.verb): \(target)"
        ) {
            switch status {
            case .approved: Text(request.decidedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "")
            case .denied: Text("\(who) was told not to")
            default: Text("\(who) carried on without it")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A tool request as a sentence: `Bash` is "run a command", `Edit` is "change a file". The tool's own name stays as hover help.
enum ApprovalWords {
    struct Ask {
        let verb: String
        let symbol: String
        let wellSymbol: String
        /// The card's title, as a question: "Run this command?"
        var question: String {
            switch verb {
            case "run a command": "Run this command?"
            case "change a file": "Change this file?"
            case "read files": "Read these files?"
            case "reach the internet": "Reach the internet?"
            case "use a secret": "Use a secret?"
            default: verb.prefix(1).uppercased() + verb.dropFirst() + "?"
            }
        }
    }

    static func ask(_ tool: String) -> Ask {
        if tool.hasPrefix("ainkrad.") {
            let op = CodeModeWords.op(String(tool.dropFirst("ainkrad.".count)))
            return Ask(verb: op.will, symbol: "lock.shield.fill", wellSymbol: op.symbol)
        }
        return switch tool.lowercased() {
        case "bash", "shell", "exec", "command":
            Ask(verb: "run a command", symbol: "terminal.fill", wellSymbol: "chevron.right")
        case "edit", "write", "multiedit", "notebookedit", "apply_patch":
            Ask(verb: "change a file", symbol: "pencil", wellSymbol: "doc.text")
        case "read", "glob", "grep", "ls":
            Ask(verb: "read files", symbol: "doc.text.magnifyingglass", wellSymbol: "doc.text")
        case "webfetch", "websearch", "fetch": Ask(verb: "reach the internet", symbol: "globe", wellSymbol: "link")
        case "secrets", "secret": Ask(verb: "use a secret", symbol: "key.fill", wellSymbol: "key")
        default:
            Ask(
                verb: tool.lowercased().hasPrefix("mcp__") ? "use a connected tool" : "use \(tool)",
                symbol: "lock.shield.fill", wellSymbol: "chevron.right")
        }
    }
}
