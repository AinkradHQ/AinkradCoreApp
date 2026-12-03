import CoreUI
import Shell
import SwiftUI

/// The slim header (AI Sessions v6, 50 pt): the title, a dim context line "repo · branch · runner" (the runner's reason in its
/// tooltip) and two icon buttons at the right: Panel (⌘\\) and More (⌥⌘M). The details strip (More, Show Details) shows under it.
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
            HStack(alignment: .center, spacing: 10) {
                titleLine.padding(.leading, 20)
                Spacer(minLength: Space.s3)
                HStack(spacing: 2) {
                    panelButton
                    SessionMore(
                        model: model, session: session, find: find, rename: startRename, showDetails: $showDetails,
                        panel: panel)
                }
                .fixedSize()
            }
            .frame(height: ThreadMetrics.header)
            if showDetails && !panel {
                strip(tone: st.tone).padding(.horizontal, 20).padding(.bottom, Space.s2)
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s2)))
            }
            if let stop = model.stopping[session.id], session.live {
                StoppingLine(model: model, id: session.id, kind: stop).padding(.horizontal, 20)
            }
        }
        .foregroundStyle(ThreadInk.ink)
        .padding(.leading, 0).padding(.trailing, 14)
        // Rename… from the sidebar's right-click menu opens the field here.
        .onChange(of: model.renameRequest, initial: true) { _, id in
            guard id == session.id else { return }
            model.renameRequest = nil
            startRename()
        }
        .task(id: session.id) { await model.followLedger(session.id) }
        .task(id: session.id) { await model.followRoute(session.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.title(session))
    }

    /// Panel ⌘\: disabled, with the reason, when the window is too narrow to hold it.
    private var panelButton: some View {
        Button(action: togglePanel) {
            Image(systemName: "sidebar.right").font(.system(size: 15))
                .foregroundStyle(panel ? ThreadInk.ink : ThreadInk.ink2)
                .frame(width: 30, height: 30)
                .background(panel ? ThreadInk.hover : .clear, in: coreShape(8)).contentShape(Rectangle())
        }
        .buttonStyle(ThreadHoverStyle())
        .disabled(!panelRoom)
        .help(
            panelRoom
                ? (panel ? "Hide the panel (⌘\\)" : "Show changes, files, terminal and plan beside the conversation (⌘\\)")
                : "The panel needs a wider window (at least \(Int(PanelRules.width + PanelRules.minConversation)) pt beside the sidebar)."
        )
        .accessibilityLabel(panel ? "Hide panel" : "Show panel")
        .accessibilityIdentifier("session-panel-toggle")
    }

    /// A session nobody has written in yet is a "New Session", not a tool and a time.
    private var headTitle: String {
        let said = model.transcripts[session.id]?.entries.contains { if case .user = $0.kind { true } else { false } } ?? true
        return !said && model.canWrite(session) && session.title == nil ? String(localized: "New Session", bundle: .module) : model.title(session)
    }

    private func startRename() {
        draft = model.title(session)
        renaming = true
    }

    private func commitRename() {
        model.rename(session.id, to: draft)
        renaming = false
    }

    /// The title (semibold 13.5) and the dim context line; the title truncates first.
    private var titleLine: some View {
        // Centred while renaming: on the text baseline the field and Save sat at different heights (2026-12-02).
        HStack(alignment: renaming ? .center : .firstTextBaseline, spacing: 10) {
            if renaming {
                CoreTextField(
                    "", placeholder: "Name this AI session", text: $draft, autofocus: true, compact: true,
                    onSubmit: commitRename
                )
                // Centre on the field's box, not on the box plus CoreTextField's empty label line above it.
                .alignmentGuide(VerticalAlignment.center) { d in d[.bottom] - MacSize.controlMd / 2 }
                .frame(minWidth: Space.s8 * 4, maxWidth: Space.s8 * 8)
                .onKeyPress(.escape) {
                    renaming = false
                    return .handled
                }
                Button("Save", action: commitRename).buttonStyle(CoreButtonStyle(.prominent, size: .small))
                    .environment(\.coreKeycap, "⏎")
            } else {
                Text(headTitle).coreFont(size: 13.5, weight: .semibold).lineLimit(1)
                    .truncationMode(.tail).layoutPriority(0)
                Text(contextLine).coreFont(size: 12.5).foregroundStyle(ThreadInk.ink3).lineLimit(1)
                    .truncationMode(.tail).layoutPriority(1).help(contextHelp)
            }
        }
        .help(model.title(session) + "\n" + subtitle)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    /// "repo · branch · runner".
    private var contextLine: String {
        let parts = [
            model.projectName(session).map(PathWords.short), session.branch.map(BranchWords.friendly),
            model.runnerName(session.runner),
        ]
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Why it runs where it does: the runner's reason, else the machine's name.
    private var contextHelp: String {
        model.shell.hardwareDeck.place(
            session: session.id, runner: session.runner, placeReason: session.placeReason, placedOn: session.placedOn)?.why
            ?? "Runs on \(model.runnerName(session.runner))"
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
