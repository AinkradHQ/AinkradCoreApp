import CoreUI
import Shell
import SwiftUI

/// The top of a conversation, one line (AI Sessions v5): the title, a state square and word, the project chip, "Tool · Model",
/// the runner and the cost; at the right Show Panel (⌘\) and More (⌥⌘M). The row of bare keycaps is gone: a key is never a
/// label. The details strip (runner, account, order, tokens) opens from More and shows under the line.
struct SessionHero: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    /// The panel is open beside the conversation (so no strip).
    var panel = false
    /// A narrow pane: the chips give way before the title does.
    var compact = false
    /// The pane has room for the session panel; without it, Show Panel is disabled and says why.
    var panelRoom = false
    /// Opens the find bar (⌘F).
    var find: (@MainActor () -> Void)?
    var togglePanel: () -> Void = {}
    @AppStorage("agents.detailsStrip") private var showDetails = false
    @State private var renaming = false
    @State private var draft = ""
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.corePalette) private var palette
    @Environment(\.sessionUI) private var ui

    var body: some View {
        let st = AgentWords.status(session, waiting: model.waiting(session.id))
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .center, spacing: Space.s3) {
                titleLine
                Spacer(minLength: Space.s3)
                HStack(spacing: Space.s2) {
                    panelButton
                    SessionMore(
                        model: model, session: session, find: find, rename: startRename, showDetails: $showDetails,
                        panel: panel)
                }
                .fixedSize()
            }
            .frame(minHeight: MacSize.controlLg)
            if showDetails && !panel {
                strip(tone: st.tone).transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s2)))
            }
            if let stop = model.stopping[session.id], session.live {
                StoppingLine(model: model, id: session.id, kind: stop)
            }
        }
        .foregroundStyle(palette.text)
        // The header spans the pane, as in the mockup: the title never squeezes into the reading column.
        .padding(.horizontal, Space.s4).padding(.top, Space.s3).padding(.bottom, Space.s2)
        .task(id: session.id) { await model.followLedger(session.id) }
        .task(id: session.id) { await model.followRoute(session.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.title(session))
    }

    /// Show Panel ⌘\ / Hide Panel ⌘\: disabled, with the reason, when the window is too narrow to hold it.
    private var panelButton: some View {
        Button(panel ? "Hide Panel" : "Show Panel", action: togglePanel)
            .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, SessionShortcut.panel.label)
            .disabled(!panelRoom)
            .help(
                panelRoom
                    ? (panel ? "Hide the session panel (⌘\\)" : "Show changes, files, terminal and plan beside the conversation (⌘\\)")
                    : "The panel needs a wider window (at least \(Int(PanelRules.width + PanelRules.minConversation)) pt beside the sidebar)."
            )
            .accessibilityIdentifier("session-panel-toggle")
    }

    private func startRename() {
        draft = model.title(session)
        renaming = true
    }

    private func commitRename() {
        model.rename(session.id, to: draft)
        renaming = false
    }

    /// One line: the title (it truncates first), the state in a word with its square, then chips that drop at narrow widths:
    /// the project, "Tool · Model" (opens the model menu), the runner and the cost.
    private var titleLine: some View {
        let st = AgentWords.status(session, waiting: model.waiting(session.id))
        let cost = model.ledgers[session.id]?.isPlan == true ? nil : AgentWords.cost(session.usage?.costMicros)
        return HStack(alignment: .center, spacing: Space.s2) {
            if renaming {
                CoreTextField(
                    "", placeholder: "Name this AI session", text: $draft, autofocus: true, onSubmit: commitRename
                )
                .frame(minWidth: Space.s8 * 4, maxWidth: Space.s8 * 8)
                .onKeyPress(.escape) {
                    renaming = false
                    return .handled
                }
                Button("Save", action: commitRename).buttonStyle(CoreButtonStyle(.prominent, size: .small))
                    .environment(\.coreKeycap, "⏎")
            } else {
                Text(model.title(session)).coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(1)
                    .truncationMode(.tail).frame(minWidth: Space.s8 * 3, alignment: .leading).layoutPriority(3)
            }
            HStack(spacing: Space.s1 + 2) {
                coreShape(Space.s1 / 2).fill(palette.tone(st.tone).ink).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(st.label).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).lineLimit(1)
            }
            .fixedSize().layoutPriority(2)
            ViewThatFits(in: .horizontal) {
                chips(cost: cost, runner: true, tool: true)
                chips(cost: cost, runner: false, tool: true)
                chips(cost: nil, runner: false, tool: false)
                Color.clear.frame(width: 0, height: 0)
            }
            .layoutPriority(1)
        }
        .help(model.title(session) + "\n" + subtitle)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    private func chips(cost: String?, runner: Bool, tool: Bool) -> some View {
        HStack(spacing: Space.s2) {
            if let project = model.projectName(session), !project.isEmpty { projectChip(PathWords.short(project)) }
            if tool { toolChip }
            if runner {
                // Where it ran when that was not the Core (E15): an overflowed or pinned session, or one with heavy jobs.
                RanOnChip(
                    model.shell.hardwareDeck.place(
                        session: session.id, runner: session.runner, placeReason: session.placeReason,
                        placedOn: session.placedOn))
                CoreChip(model.runnerName(session.runner), symbol: "server.rack", minWidth: 0)
                    .help("The machine it runs on")
            }
            if let cost { CoreChip(cost, minWidth: 0).help("What it cost so far") }
        }
        .fixedSize()
    }

    /// The project's initial on a small rounded tile, then its name, in the chip well.
    private func projectChip(_ name: String) -> some View {
        HStack(spacing: Space.s1 + 2) {
            Text(name.prefix(1).uppercased()).coreFont(size: MacTextSize.floor, weight: .semibold)
                .foregroundStyle(palette.text2).frame(width: Space.s4, height: Space.s4)
                .background(palette.uDim, in: coreShape(Space.s1)).accessibilityHidden(true)
            Text(name).coreFont(size: MacTextSize.meta, weight: .medium).lineLimit(1)
        }
        .padding(.horizontal, Space.s2).frame(minHeight: MacSize.chip)
        .background(GlassInk.well, in: coreShape(Radius.chip))
        .help("The project this AI session works in")
        .accessibilityElement(children: .combine)
    }

    /// "Claude Code · Sonnet": for Claude Code a menu that switches the model; other tools show it as a label.
    @ViewBuilder private var toolChip: some View {
        let label = AgentWords.toolName(session.harness) + " · " + (session.model.map(AgentWords.modelName) ?? "default model")
        if session.harness == "claude", model.canWrite(session) {
            CoreDropdown(
                items: ComposerView.claudeModels.map { m in
                    CoreDropdownItem(
                        m.title, checked: (session.model ?? "").lowercased().contains(m.id), note: m.note
                    ) { Task { await model.say(session.id, "/model \(m.id)") } }
                }
            ) {
                CoreChip(label, minWidth: 0)
            }
            .help("Switch the model for the rest of this session (\(SessionShortcut.model.label))")
            .fixedSize()
        } else {
            CoreChip(label, minWidth: 0).help(label)
        }
    }

    private func strip(tone: Tone) -> some View {
        let route = session.route
        var facts: [(String, String)] = [("Runner", model.runnerName(session.runner))]
        if let a = route?.account { facts.append(("Account", model.accountNames[a] ?? "an account")) }
        if let r = route, let c = SessionCues.chain(r, name: model.chainName(r)) { facts.append(("Order", c)) }
        if let m = session.model { facts.append(("Model", m)) }
        facts.append(
            (
                "Tokens",
                "\(session.usage.map { AgentWords.tokens($0.input) } ?? "0") in · \(session.usage.map { AgentWords.tokens($0.output) } ?? "0") out"
            ))
        if let c = AgentWords.cost(session.usage?.costMicros), model.ledgers[session.id]?.isPlan != true {
            facts.append(("Cost", c))
        }
        if let w = session.resumes, w > 0 { facts.append(("Woke up", w == 1 ? "1 time" : "\(w) times")) }
        let burn = model.sessions.burn[session.id] ?? []
        return VStack(alignment: .leading, spacing: Space.s2) {
            FlowRow(spacing: Space.s5) {
                ForEach(Array(facts.enumerated()), id: \.offset) { _, f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.0).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                        Text(f.1).coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(1)
                            .truncationMode(.middle).monospacedDigit().help(f.1)
                    }
                }
            }
            if burn.count >= 2 {
                CoreSpark(burn, tone: tone == .fail ? .fail : .done).frame(width: Space.s8 * 4, height: Space.s8)
                    .help("Tokens used, as this Mac saw them change")
            }
            if let l = model.ledgers[session.id] { SessionSpendStrip(session: session, ledger: l).transition(.opacity) }
        }
        .padding(Space.s3)
        .coreWell()
    }

    /// What happened, in words: why it ended, or what it is doing.
    private var subtitle: String {
        let r = model.runnerName(session.runner)
        if model.waiting(session.id) { return "Waiting for your approval below." }
        switch session.state {
        case .starting:
            return
                "Waiting for \(r) to launch \(AgentWords.toolName(session.harness)). This usually takes a few seconds."
        case .waiting: return "It finished its turn. Type your next message."
        case .interrupted: return "\(r) restarted. It resumes by itself."
        case .lost: return "\(r) dropped it and could not resume it. The transcript up to that point is kept."
        case .ended:
            if session.stoppedByBudget {
                return "A budget ran out, so Core stopped it. Raise the budget or use another account, then resume."
            }
            if let why = session.outcomeReason, !why.isEmpty { return AgentWords.reasonWords(why) }
            switch session.outcome {
            case .succeeded?: return "It finished what it was asked."
            case .failed?: return "It stopped with an error. The last output is below."
            case .cancelled?: return "It was cancelled. What it did stays in the transcript."
            case .tokenCap?: return "It used the tokens it was allowed and stopped."
            case .stalled?: return "It stopped making progress."
            default: return "The Core did not say how it ended."
            }
        default: return "Working on \(r)."
        }
    }
}

/// "Cancelling…" under the header. K kills at once; after about 10 s of waiting the way out is a button too (U-2).
private struct StoppingLine: View {
    @Bindable var model: AgentsModel
    let id: String
    let kind: StopKind
    @State private var late = false

    var body: some View {
        HStack(spacing: Space.s2) {
            Label(
                kind == .killing
                    ? "Killing: stopping it on the runner now."
                    : late
                        ? "Still cancelling. It has not stopped yet."
                        : "Cancelling: it finishes the tool call in flight, then ends. K kills at once.",
                systemImage: "hourglass"
            )
            .coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(GlassInk.amberInk)
            .accessibilityIdentifier("session-stopping")
            if late && kind == .cancelling {
                Button("Kill…") { model.confirmKill(id) }
                    .buttonStyle(CoreButtonStyle(.quietDanger, size: .small)).environment(\.coreKeycap, "K")
                    .help("Stop it at once on its runner (K). It can leave files half-written.")
                    .transition(.opacity)
            }
        }
        .animation(Motion.out(Motion.ui), value: late)
        .task(id: kind) {
            late = false
            try? await Task.sleep(for: .seconds(10))
            late = true
        }
    }
}
