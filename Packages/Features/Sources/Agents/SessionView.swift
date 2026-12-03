import AppKit
import CoreUI
import SwiftUI

/// One AI session's conversation (N42): a compact header, one column of messages and tool rows, the composer. Adaptive: at
/// 1300 pt and wider the side panel shows beside it; at medium widths the Details strip toggles under the header; narrow
/// windows keep one column and tighten the header.
struct SessionView: View {
    @Bindable var model: AgentsModel
    let sessionID: String
    @Environment(\.corePalette) var palette
    @Environment(\.accessibilityReduceMotion) var reduce
    @FocusState var paneFocus: Bool
    @FocusState var composing: Bool
    @State var jump = 0
    // Find in the conversation (⌘F) and turn jumps (⌥↑ ⌥↓).
    @State var finding = false
    @State var findQuery = ""
    @State var findIndex = 0
    @State var focusSeq: Int64?
    /// What the screen has open (Open in…, the model menu, Review, the shortcut list), shared so a key opens what a click does.
    @State var ui = SessionUI()
    @AppStorage("agents.detailsStrip") var showDetails = false
    @AppStorage(SessionView.sidebarKey) var showSidebar = true
    /// What the screen shows, kept in its own state so a toggle always animates (a settings write can skip the
    /// animation); the choice is still saved to `showSidebar` / `showPanel`.
    @State var sidebarOn = UserDefaults.standard.object(forKey: SessionView.sidebarKey) as? Bool ?? true
    // The panel opens on demand (the mockup's): closed until you open it, then it remembers.
    @State var panelOn = UserDefaults.standard.object(forKey: "agents.sessionPanel") as? Bool ?? false
    /// The toggles slide the sidebar and the panel from their edge while the conversation glides over (Ahmed,
    /// 2026-11-16: "add transition motion to the toggle"), with Reduce Motion too: he asked for this movement.
    static let toggleMotion = Motion.out(0.28)
    /// The title line's layout (panel shown, compact) switches when a slide has finished, not at its first frame: the
    /// review found the old and new title overlapping mid-slide (2026-11-16).
    @State private var heroLayout: HeroLayout?
    struct HeroLayout: Equatable {
        var panel: Bool
        var compact: Bool
    }
    /// The session panel at the right, shown or hidden with its toggle at the end of the title line (⌥⌘I).
    @AppStorage("agents.sessionPanel") var showPanel = false
    /// The pane has room for the panel beside the conversation; under it, ⌥⌘I shows the details strip instead.
    @State var panelRoom = false
    static let sidebarKey = "agents.sessionSidebar"
    /// The other sessions show at the left only when the pane has room for them beside a readable conversation.
    static let sidebarRoom: CGFloat = 900
    static let sidebarWidth: CGFloat = ThreadMetrics.sidebar
    @State private var clickMonitor: Any?
    /// The conversation fades in and rises 8 pt when a session opens or the sidebar switches to it.
    @State private var shown = false
    @Namespace private var composerSpace
    var handedOver: Bool { model.startedWithWords[sessionID] != nil }
    enum StartPhase { case fresh, sending, talk }
    /// The New Session → conversation hand-over: moves with Reduce Motion too, like the toggles (he asked for motion).
    static let startMotion = Motion.out(Motion.move)
    func phase(_ s: AgentSessionInfo) -> StartPhase {
        (s.id == AgentsModel.draftID ? model.draftSending : waitingFirst(s)) != nil
            ? .sending : isFresh(s) ? .fresh : .talk
    }

    static let narrow: CGFloat = 720
    /// Under this width (and no side panel) the header's actions show as icons, so they never squeeze the title.
    static let compact: CGFloat = 1100

    var body: some View {
        if let s = model.sessions.session(sessionID) {
            GeometryReader { geo in
                let room = geo.size.width >= Self.sidebarRoom
                let side = sidebarOn && room && !ScrollBench.off.contains("sidebar")
                let rest = geo.size.width - (side ? Self.sidebarWidth + ThreadMetrics.paneGap : 0)
                let wide = PanelRules.fits(rest) && panelOn
                HStack(alignment: .top, spacing: ThreadMetrics.paneGap) {
                    if side {
                        SessionSwitcher(model: model, current: sessionID).frame(width: Self.sidebarWidth)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }
                    let target = HeroLayout(panel: wide, compact: rest < Self.compact)
                    conversation(s, hero: heroLayout ?? target, panelRoom: PanelRules.fits(rest))
                        .onChange(of: target, initial: true) { old, new in
                            guard heroLayout != nil, old != new else {
                                heroLayout = new
                                return
                            }
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(290))
                                // A short fade, not a hard swap, once the slide has finished.
                                withAnimation(Motion.calm(Motion.out(Motion.hover), reduce)) { heroLayout = new }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity).threadPane()
                    if wide && !ScrollBench.off.contains("panel") {
                        SessionSidePanel(model: model, session: s, find: openFind, close: togglePanel)
                            .frame(width: PanelRules.width)
                            .transition(reduce ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(ThreadMetrics.paneGap)
                .onChange(of: PanelRules.fits(rest), initial: true) { _, now in panelRoom = now }
                // Another pane (or a scene) changed the saved choice: follow it.
                .onChange(of: showPanel) { _, on in
                    if on != panelOn { withAnimation(Self.toggleMotion) { panelOn = on } }
                }
            }
            // The pane holds focus when you are not writing. A live session opens with the cursor in the composer.
            .focusable()
            .focused($paneFocus)
            .focusEffectDisabled()
            .onAppear {
                focusStart(s)
                // A palette hit in another session: bring its line into view once the transcript is in.
                if let seq = model.pendingJump.removeValue(forKey: sessionID) {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        focusSeq = seq
                    }
                }
                let ui = ui
                let shell = model.shell
                let pane = AgentsModel.paneID(sessionID)
                // Wherever you click in the conversation, the cursor goes back to the message field (Ahmed, 2026-11-16):
                // after the click lands, unless it put the cursor in another text field or selected words to copy.
                let model = model
                let id = sessionID
                clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { e in
                    MainActor.assumeIsolated {
                        ComposerFocus.clicks += 1
                        guard shell.activePane == pane, let s = model.sessions.session(id), model.canWrite(s),
                            let window = e.window ?? ui.field?.window
                        else { return }
                        ComposerFocus.handled += 1
                        // After SwiftUI has settled its own focus for the click.
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(40))
                            // The find bar or the shortcut list holds the keyboard: leave it (the live test found Find
                            // losing its cursor to the message field, 2026-11-16).
                            guard !ui.finding, !ui.shortcuts, ComposerFocus.shouldReturn(window.firstResponder) else {
                                return
                            }
                            ui.focusField()
                        }
                    }
                    return e
                }
            }
            .onDisappear {
                if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
                clickMonitor = nil
            }
            .retakeFocus(after: model.shell, pane: AgentsModel.paneID(sessionID)) { focusStart(s) }
            // The pane's keys step aside while a text field has the keyboard: SwiftUI hands them to the pane before the
            // field, so Return, "/" and the arrows never reached the composer (2026-11-15, found by the composer self-test).
            .onKeyPress(.return) { typing ? .ignored : write(s) }
            .onKeyPress(characters: CharacterSet(charactersIn: "/")) { _ in typing ? .ignored : write(s) }
            .onKeyPress(.downArrow) { typing ? .ignored : latest() }
            .onKeyPress(.end) { typing ? .ignored : latest() }
            // The session's shortcuts (⌘F, ⌘⏎, ⇧⌘R…), wherever the keyboard is in the pane; the message field hands over the
            // same ones itself (ComposerKeys.command). ⌥↑ ⌥↓ jump between your messages.
            .onKeyPress(phases: .down) { press in
                guard let key = SessionShortcut.match(press.key.character, press.modifiers) else { return .ignored }
                return run(key, s) ? .handled : .ignored
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard press.modifiers.contains(.option), !typing else { return .ignored }
                turnStep(press.key == .upArrow ? -1 : 1)
                return .handled
            }
            .onKeyPress(characters: .letters) { press in
                // Letters belong to the field while you write: no shortcut fires from typing.
                guard let key = PaneKeys.shortcut(press.characters, typing: composing || typing) else {
                    return .ignored
                }
                switch key {
                case "r" where s.state == .lost: model.resume(s.id)
                case "r" where s.over: model.startAgain(s.id)
                case "w" where s.outcome == .succeeded: model.wake(s.id)
                case "k" where model.stopping[s.id] == .cancelling && s.live: model.confirmKill(s.id)
                default: return .ignored
                }
                return .handled
            }
            .overlay(alignment: .top) {
                if ui.shortcuts {
                    ShortcutSheet { ui.shortcuts = false }.padding(.top, Space.s8 * 2).padding(.horizontal, Space.s4)
                        .transition(.opacity)
                }
            }
            .animation(Motion.out(Motion.ui), value: ui.shortcuts)
            .overlay {
                if ui.palette {
                    CommandPaletteView(model: model, choose: { paletteChoose($0, s) }, close: { closePalette(s) })
                        .transition(.opacity)
                }
            }
            .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: ui.palette)
            #if DEBUG
            .onChange(of: model.debugPaletteQuery) { _, q in ui.palette = q != nil }
            #endif
            .environment(\.sessionUI, ui)
            .environment(\.sessionOver, s.over)
            .onChange(of: ui.jumpTo) { _, seq in if let seq { focusSeq = seq } }
            .onChange(of: model.findRequest, initial: true) { _, id in
                guard id == sessionID else { return }
                model.findRequest = nil
                openFind()
            }
            .onChange(of: ui.focusComposer) { _, _ in
                ui.focusField()
                composing = true
            }
            // The day backing fills the whole pane, under the sidebar, the corner toggles and the panel: never a strip
            // of bare wallpaper beside the conversation (Ahmed, 2026-11-16).
            // The panes draw the Look themselves; the shell draws no surface behind them.
            .paneLook(nil, own: true)
            .foregroundStyle(ThreadInk.ink)
            .appLookTheme(AgentPrefs.shared.appLook)
            .clipShape(coreShape(Radius.cardMac))
            .accessibilityElement(children: .contain)
        } else {
            CoreStateCard(
                symbol: "bubble.left", title: "This AI Session Is Gone",
                line: "It is not in your list anymore. It may have been removed on another Mac.",
                primary: CoreAction("All AI Sessions", key: .primary) { model.openList(stay: true) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    func conversation(_ s: AgentSessionInfo, hero: HeroLayout, panelRoom: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SessionHero(
                model: model, session: s, panel: hero.panel, compact: hero.compact, panelRoom: panelRoom,
                find: openFind,
                togglePanel: togglePanel)
            if finding {
                ConversationFindBar(
                    query: $findQuery, count: hits.count, index: min(findIndex, max(hits.count - 1, 0)),
                    step: { findStep($0) },
                    close: {
                        finding = false
                        ui.finding = false
                        focusSeq = nil
                    }
                )
                .readingColumn()
                .padding(.horizontal, Space.s4).padding(.bottom, Space.s2)
                .transition(.opacity)
                .onChange(of: findQuery) { _, _ in
                    findIndex = 0
                    focusSeq = hits.first
                }
            }
            // One notice at a time, most urgent first (a cue card); a lost session speaks at the foot of the conversation.
            SessionNotices(model: model, session: s)
                .readingColumn()
                .padding(.horizontal, Space.s4).padding(.bottom, Space.s2)
            let words = s.id == AgentsModel.draftID ? model.draftSending : waitingFirst(s)
            let step = phase(s)
            // New Session → starting → conversation is one motion (Ahmed, 2026-12-02: "flashing and glitching"): the hero
            // lifts away while its field glides down into the message box, the sent words rise in, and the transcript
            // fades in over them. The message box keeps one identity from "starting" on, so it never blinks.
            switch step {
            case .sending:
                // Sent from New Session: the message shows at once while the Core starts the session.
                DraftSending(
                    words: words ?? "", place: model.runnerName(s.runner), tool: AgentWords.toolName(s.harness)
                )
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 16)), removal: .opacity))
            case .fresh:
                // Nothing said yet: the hero holds the one field.
                NewSessionHero(model: model, session: s, focused: $composing, space: composerSpace) { run($0, s) }
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .offset(y: -24))))
            case .talk:
                VStack(spacing: 0) {
                    TranscriptView(
                        model: model, store: model.transcripts[sessionID], session: s, jump: jump, focus: focusSeq
                    )
                    .frame(maxWidth: .infinity)
                    FollowUpBar(chips: followUps(s)) { fill($0, s) }.padding(.horizontal, 24)
                }
                .transition(.opacity)
            }
            if step != .fresh {
                // The message box stays where it will be (2026-12-01: it vanished for seconds while the session came up);
                // it takes words once the session is on its runner.
                ComposerView(model: model, session: s, focused: $composing) { run($0, s) }
                    .matchedGeometryEffect(id: "composer", in: composerSpace)
                    .frame(maxWidth: .infinity)
                    .disabled(s.id == AgentsModel.draftID)
            }
        }
        .animation(Self.startMotion, value: phase(s))
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: finding)
        // A session just started from New Session takes over the draft's pane as it is: no second fade from blank.
        .opacity(shown || handedOver ? 1 : 0)
        .offset(y: shown || reduce || handedOver ? 0 : 8)
        .onAppear { withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { shown = true } }
        // A plan card's Go ahead approves the tool's pending plan request, or tells the agent to build; Change it starts a
        // message.
        .environment(\.planActions, model.canReply(s) ? planActions(s) : nil)
        .environment(\.planTodos, latestTodos)
        .environment(\.screen, screen(s))
        .environment(
            \.applyCode,
            model.canWrite(s)
                ? ApplyCode(
                    files: model.filesTouched(s.id).map(\.path),
                    write: { path, code in Task { await model.writeFile(s.id, path: path, content: code) } }) : nil
        )
        .task { await model.refreshSessionTools() }
        // The conversation's own text size and typeface (Settings, AI Sessions, Text).
        .environment(\.coreTextScale, AgentPrefs.shared.textScale)
        .environment(\.coreFontDesign, AgentPrefs.shared.fontDesign)
    }

    func toggleSidebar() {
        withAnimation(Self.toggleMotion) { sidebarOn.toggle() }
        showSidebar = sidebarOn
    }

    func togglePanel() {
        withAnimation(Self.toggleMotion) { panelOn.toggle() }
        showPanel = panelOn
    }
}
