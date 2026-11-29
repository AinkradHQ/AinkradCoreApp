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

    private func card(_ state: ApprovalCardState) -> some View {
        var waiting = false
        if case .waiting = state { waiting = true }
        let busy = model.deciding.contains(request.key)
        return VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                IconTile(ask.symbol, hue: waiting ? GlassInk.amber : GlassInk.slate, size: MacSize.controlMd)
                    .accessibilityHidden(true)
                Text("\(who) wants to \(ask.verb)").coreFont(size: MacTextSize.body, weight: .semibold)
                Spacer(minLength: Space.s2)
                chip(state)
            }
            if let code = request.codeMode {
                CodeModeAskView(ask: code, compact: true)
            } else if !request.input.isEmpty {
                Text(PathWords.short(request.input)).coreFont(size: MacTextSize.meta, design: .monospaced)
                    .lineLimit(1)
                    .truncationMode(.tail).textSelection(.enabled)
                    .padding(.horizontal, Space.s2).padding(.vertical, Space.s1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassInk.well, in: coreShape(Radius.control))
                    .help(request.input).agentCopyMenu(request.input)
            }
            if waiting {
                if let n = model.approvalNotices[request.key] { NoticeBanner(notice: n) }
                HStack(spacing: Space.s2) {
                    button(approve: true, busy: busy)
                    button(approve: false, busy: busy)
                    if busy {
                        Text("Waiting for your Core…").coreFont(size: MacTextSize.meta)
                            .foregroundStyle(SessionInk.text2)
                    }
                    Spacer(minLength: 0)
                    if case .waiting(let left?) = state {
                        Text("Asks again in \(AgentWords.clock(left))").coreFont(size: MacTextSize.meta)
                            .foregroundStyle(SessionInk.text2).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                    }
                }
            }
        }
        .padding(Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Needs-you is shown by the amber tile and the badge, not by a tinted card.
        .background {
            coreShape(Radius.cardMac).fill(floating ? SessionInk.float : SessionInk.card)
                .shadow(color: floating ? SessionInk.floatShadow : .clear, radius: 16, y: 12)
        }
        .animation(reduce ? nil : Motion.out(Motion.ui), value: state)
    }

    @ViewBuilder private func chip(_ state: ApprovalCardState) -> some View {
        if let text = state.result {
            let ok = { if case .allowed = state { return true } else { return false } }()
            StateBadge(text, tone: ok ? .run : .fail, symbol: ok ? "checkmark" : "xmark")
        } else {
            StateBadge("Needs you", tone: .warn, symbol: "hand.raised")
        }
    }

    private func button(approve: Bool, busy: Bool) -> some View {
        let first = model.cards(for: request.session).first?.id == request.id
        let live =
            first && model.shell.activePane == AgentsModel.paneID(request.session) && !model.shell.coverOpen
        let base = Button(action: { Task { await model.decide(request, approved: approve) } }) {
            if approve {
                Label(elevated ? "Approve" : "Approve with Touch ID", systemImage: elevated ? "checkmark" : "touchid")
            } else {
                Text("Deny")
            }
        }
        // Approve is the graphite button; Deny the quiet one beside it.
        let tile = Group {
            if approve {
                base.buttonStyle(CoreButtonStyle(.prominent))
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
