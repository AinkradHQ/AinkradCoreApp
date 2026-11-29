import CoreUI
import SwiftUI

/// One approval in the transcript (N33), one card in the agent's column: what the agent wants in a sentence, the short
/// command (full text on hover), and the result. While it waits it carries Approve and Deny (⌘⏎ and ⌘⌫ on the first one).
struct ApprovalEntryCard: View {
    @Bindable var model: AgentsModel
    let request: ApprovalRequest
    /// Pinned above the composer: it floats with it; in the transcript it is a plain card.
    var floating = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.corePalette) private var palette
    @Environment(\.screen) private var screen

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let over = model.sessions.session(request.session)?.over ?? false
            card(ApprovalCardState.of(request, now: ctx.date, sessionOver: over))
        }
        .accessibilityElement(children: .contain)
    }

    private var who: String {
        model.sessions.session(request.session).map { AgentWords.harnessName($0.harness) } ?? "An AI session"
    }
    private var ask: ApprovalWords.Ask { ApprovalWords.ask(request.tool) }
    private var elevated: Bool { model.shell.elevatedUntil.map { $0 > Date() } ?? false }

    /// The kinds that read differently: a plan to approve, a secret (Touch ID), anything else is a command or a file.
    private var isPlan: Bool { request.tool.lowercased() == "exitplanmode" }
    private var isSecret: Bool { ["secrets", "secret"].contains(request.tool.lowercased()) }

    private var title: String {
        isPlan ? "\(who) made a plan" : "\(who) wants to \(ask.verb)"
    }

    private func card(_ state: ApprovalCardState) -> some View {
        var waiting = false
        if case .waiting = state { waiting = true }
        let busy = model.deciding.contains(request.key)
        return VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .center, spacing: Space.s3) {
                CueTile(symbol: ask.symbol, tone: waiting ? .warn : .queue, size: MacSize.controlMd)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).coreFont(size: MacTextSize.body, weight: .semibold)
                    if waiting, isPlan {
                        Text("It starts once you say go. Nothing has changed yet.").coreFont(size: MacTextSize.meta)
                            .foregroundStyle(SessionInk.text2)
                    } else if waiting, isSecret {
                        Text("Shared once, for this command only.").coreFont(size: MacTextSize.meta)
                            .foregroundStyle(SessionInk.text2)
                    }
                }
                Spacer(minLength: Space.s2)
                chip(state)
                if case .waiting(let left?) = state { expiry(left) }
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
            if waiting {
                if let n = model.approvalNotices[request.key] { NoticeBanner(notice: n) }
                HStack(spacing: Space.s2) {
                    button(approve: false, busy: busy)
                    if busy {
                        Text("Waiting for your Core…").coreFont(size: MacTextSize.meta)
                            .foregroundStyle(SessionInk.text2)
                    }
                    Spacer(minLength: 0)
                    if isPlan {
                        Button("Open in Panel") { screen.openPanel(.plan) }
                            .buttonStyle(CoreButtonStyle(.plain, size: .medium))
                            .help("Read the plan in the panel")
                    } else if model.sessionTools, request.codeModeOp == nil {
                        Button("Always Allow in This Project") { Task { await model.approveAlways(request) } }
                            .buttonStyle(CoreButtonStyle(.secondary, size: .medium)).disabled(busy)
                            .help("Approve this and every request like it in this project from now on. Safe requests only.")
                    }
                    button(approve: true, busy: busy)
                }
            }
        }
        .padding(.horizontal, Space.s4).padding(.vertical, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Needs-you is shown by the amber tile, not by a tinted card.
        .background {
            coreShape(Radius.cardMac).fill(floating ? SessionInk.float : SessionInk.card)
                .shadow(color: floating ? SessionInk.floatShadow : .clear, radius: 16, y: 12)
        }
        .animation(reduce ? nil : Motion.out(Motion.ui), value: state)
    }

    /// "Asks again in 4:37" with a bar that runs down: when the request lapses and the AI session carries on without it.
    private func expiry(_ left: TimeInterval) -> some View {
        let ratio = left / Double(max(request.timeoutSecs ?? 1, 1))
        return VStack(alignment: .trailing, spacing: Space.s1) {
            Text("Asks again in \(AgentWords.clock(left))").coreFont(size: MacTextSize.meta).fixedSize()
                .foregroundStyle(SessionInk.text2).monospacedDigit().contentTransition(.numericText(countsDown: true))
            if request.timeoutSecs != nil {
                CoreMeter(ratio, low: left <= 60, label: "Time left to answer").frame(width: 96)
            }
        }
    }

    @ViewBuilder private func chip(_ state: ApprovalCardState) -> some View {
        if let text = state.result {
            let ok = { if case .allowed = state { return true } else { return false } }()
            StateBadge(text, tone: ok ? .run : .fail, symbol: ok ? "checkmark" : "xmark")
        } else {
            StateBadge("Needs You", tone: .warn, symbol: "hand.raised")
        }
    }

    private func button(approve: Bool, busy: Bool) -> some View {
        let first = model.cards(for: request.session).first?.id == request.id
        let live =
            first && model.shell.activePane == AgentsModel.paneID(request.session) && !model.shell.coverOpen
        let base = Button(action: { Task { await model.decide(request, approved: approve) } }) {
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
        // Approve is the graphite button; Deny the quiet one beside it.
        let tile = Group {
            if approve {
                base.buttonStyle(CoreButtonStyle(.prominent, size: .medium))
            } else {
                base.buttonStyle(CoreButtonStyle(.secondary, size: .medium))
            }
        }
        .environment(\.coreKeycap, approve ? "⌘⏎" : "⌘⌫")
        .disabled(busy)
        .help(
            approve
                ? "Let \(who) \(ask.verb) (⌘Return). Asks for Touch ID when this Mac is locked."
                : "Tell \(who) no (⌘Delete). It carries on without it."
        )
        .accessibilityLabel(approve ? "Approve \(request.tool)" : "Deny \(request.tool)")
        .keyHint(live ? (approve ? "⌘⏎" : "⌘⌫") : "")
        return Group {
            if live {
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
}
