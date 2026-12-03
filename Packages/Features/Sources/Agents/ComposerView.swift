import AppKit
import CoreUI
import SwiftUI
import UniformTypeIdentifiers

/// The commands the CLI takes in its streaming mode; picking one fills the field, and Return sends it like any message.
enum SlashCommands {
    static let all: [(name: String, help: String)] = [
        ("/compact", "Summarise the conversation to free context"),
        ("/clear", "Start the conversation over in this folder"),
        ("/context", "Show how much context is used"),
        ("/cost", "Show what this session has cost"),
        ("/model", "Switch the model"),
        ("/init", "Write a CLAUDE.md for this folder"),
        ("/review", "Review the changes in this folder"),
    ]

    /// The commands a draft like `/co` offers; none once there is a space or it does not start with a slash.
    static func matches(_ draft: String) -> [(name: String, help: String)] {
        guard draft.hasPrefix("/"), !draft.contains(" "), !draft.contains("\n") else { return [] }
        let q = draft.lowercased()
        return all.filter { $0.name.hasPrefix(q) }
    }
}

/// What Return does in the field: ⇧Return a new line; with the command list open and a different command highlighted, fill it in;
/// otherwise send.
enum ComposerReturn: Equatable {
    case newline, send
    case fill(String)

    static func action(shift: Bool, text: String, commands: [(name: String, help: String)], pick: Int) -> Self {
        if shift { return .newline }
        if !commands.isEmpty {
            let name = commands[min(pick, commands.count - 1)].name
            if name != text { return .fill(name) }
        }
        return .send
    }
}

/// The message field under a conversation. Always open while the session is live: Return sends (⇧Return a new line), the
/// message queues while a turn runs, ↑ on an empty field edits the last message, Esc stops the turn, "/" opens the commands
/// (↑ ↓ pick, Return or Tab take one). The keys come from `ComposerTextView`, so they work whatever SwiftUI thinks has focus.
struct ComposerView: View {
    @Environment(\.coreAccent) private var paneAccent
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    /// The start screen's field: two lines tall before anything is typed, so the task has room.
    var roomy = false
    var focused: FocusState<Bool>.Binding
    /// A session shortcut pressed while typing (`SessionShortcut`): true when the session took it.
    var command: (SessionShortcut) -> Bool = { _ in false }
    @Environment(\.sessionUI) private var ui
    @Environment(\.corePalette) private var palette
    @State private var pick = 0
    @State private var dropping = false
    @State var voice = Dictation()
    @State private var modeMenu = false
    /// The waiting question's step and picks, held by the model so its card in the conversation shares them.
    var question: QuestionState {
        get { model.questionStates[session.id] ?? QuestionState() }
        nonmutating set { model.questionStates[session.id] = newValue }
    }
    @Environment(\.accessibilityReduceMotion) private var reduce
    var files: [URL] { model.attachments[session.id] ?? [] }

    var draft: Binding<String> {
        Binding(get: { model.drafts[session.id] ?? "" }, set: { model.drafts[session.id] = $0 })
    }
    var text: String { model.drafts[session.id] ?? "" }
    var bytes: Int { text.utf8.count }
    var over: Bool { bytes > AgentsModel.messageLimit }
    var enabled: Bool { model.canWrite(session) }
    var commands: [(name: String, help: String)] { enabled ? SlashCommands.matches(text) : [] }

    /// The `@name` being typed, with the files it can mean (the Core's folder listing, one directory at a time).
    var mention: MentionToken? {
        model.sessionTools && enabled && commands.isEmpty ? MentionToken.at(end: text) : nil
    }
    var mentionEntries: [FolderEntry] {
        guard let m = mention else { return [] }
        return Array(model.mentionMatches(session.id, dir: m.dir, prefix: m.prefix).prefix(8))
    }

    /// Puts the picked name in place of what was typed: a folder keeps the picker open one level down.
    func take(_ e: FolderEntry) {
        guard let m = mention else { return }
        let keep = String(text.dropLast(m.length))
        let base = m.dir.isEmpty ? e.name : m.dir + "/" + e.name
        draft.wrappedValue = keep + "@" + base + (e.dir ? "/" : " ")
    }

    var running: Bool { model.canStopTurn(session) }
    /// What waits on you now (the first pending request) and, when it is a question, the questions.
    var asking: ApprovalRequest? { enabled ? model.pendingApprovals(session).first : nil }
    var questions: [AgentQuestion]? { asking.flatMap(AgentQuestion.parse) }
    var placeholder: String {
        guard enabled else { return ConversationWords.placeholder(session) }
        if asking != nil {
            return questions == nil ? "Answer above, or type to queue a message" : "Or type your own answer"
        }
        if running { return "Add to the queue, or steer…" }
        // Nothing said yet: the start screen's field asks for the task itself.
        let said =
            model.transcripts[session.id]?.entries.contains { if case .user = $0.kind { true } else { false } }
            ?? (session.id != AgentsModel.draftID)
        return said ? "Reply… @ for files, / for commands" : "Describe the task…   @ for files, / for commands"
    }
    var typing: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        if !enabled && session.state == .ended {
            // An ended session takes no message: one quiet line where the composer was (Start again is in the header).
            // What went wrong with Start Again shows above it (F-10).
            VStack(alignment: .leading, spacing: Space.s2) {
                if let n = model.notices[session.id] {
                    CoreNotice(symbol: n.symbol, title: n.title, text: n.detail, tone: n.tone)
                }
                Label(placeholder, systemImage: "lock")
                    .coreFont(size: MacTextSize.body).foregroundStyle(palette.text2)
                    .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
                    .background(GlassInk.well, in: coreShape(16))
            }
            .frame(maxWidth: ComposerDock.width).frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.bottom, ComposerDock.bottom)
        } else {
            composer
        }
    }

    var changes: (added: Int, removed: Int) {
        model.filesTouched(session.id).reduce((0, 0)) { ($0.0 + $1.added, $0.1 + $1.removed) }
    }

    var composer: some View {
        let on = focused.wrappedValue
        let ctx = model.contextTokens(session.id).map {
            ConversationWords.context(used: $0, window: ContextWindow.tokens(model: session.model)).fill
        }
        return VStack(alignment: .leading, spacing: ComposerDock.gap) {
            // The AI session's own steps, one line above the box.
            if let todos = TodoStrip.items(model.transcripts[session.id]?.entries ?? []) { DockTodo(items: todos) }
            if let ctx, ctx >= ComposerDock.warnFrom {
                DockContextWarning(fill: ctx, enabled: enabled) { _ = command(.compact) }
            }
            // What went wrong with the last send (or resume, wake...), right where you typed it.
            if let n = model.notices[session.id] {
                CoreNotice(symbol: n.symbol, title: n.title, text: n.detail, tone: n.tone)
            }
            // Where the session works, on a narrower strip joined to the top of the box (Ahmed, 2026-12-01); the start
            // screen has its own tray under the field instead.
            VStack(spacing: 0) {
                if !roomy && session.id != AgentsModel.draftID {
                    SessionPlaceStrip(model: model, session: session, changes: changes) { _ = command($0) }
                }
                box(on)
            }
        }
        .frame(maxWidth: ComposerDock.width).frame(maxWidth: .infinity)
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, roomy ? 0 : ComposerDock.bottom)
        .task(id: mention?.dir) {
            if let m = mention { await model.listFolder(session.id, dir: m.dir) }
        }
        .onChange(of: text) { _, _ in pick = 0 }
        .onChange(of: asking?.key) { _, _ in model.questionStates[session.id] = nil }
        .onAppear {
            // A draft kept from last time comes back into an empty field.
            if text.isEmpty { draft.wrappedValue = DraftStore.load(session.id) }
        }
        .onChange(of: ui?.attach) { _, _ in if enabled { attach() } }
    }

    /// The box: raise, radius 16, 4 pt padding. Top to bottom: what waits on you, the queue, attachments, the field, the tools.
    func box(_ on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if asking != nil {
                // A question is asked in the conversation, where the AI asked it; only approvals are pinned here.
                PinnedApprovals(model: model, session: session)
            }
            QueuedStack(model: model, session: session)
            if !files.isEmpty { attachmentsRow.padding(.horizontal, 10).padding(.top, 8) }
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).foregroundStyle(ThreadInk.ink3).allowsHitTesting(false).padding(.horizontal, 5)
                }
                ComposerTextView(
                    text: draft, focused: focused, enabled: enabled,
                    font: AgentPrefs.shared.nsFont(
                        size: MacTextSize.scaled(15, by: TextSizePrefs.shared.scale * AgentPrefs.shared.textScale)),
                    minHeight: roomy ? 52 : 28, maxHeight: Space.s8 * 5, keys: keys, onFiles: add)
            }
            .coreFont(size: 15)
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6).frame(
                minHeight: roomy ? 70 : 46, alignment: .topLeading)
            if over {
                CoreFieldError(
                    "Too long to send (\(coreDecimal(Double(bytes) / 1024, 1)) of 16 KB). Shorten it or attach it as a file."
                )
                .padding(.horizontal, 12)
            }
            HStack(spacing: 2) {
                attachButton
                micButton
                modeChip
                Spacer(minLength: Space.s2)
                if bytes > AgentsModel.messageLimit / 2 {
                    Text("\(coreDecimal(Double(bytes) / 1024, 1)) / 16 KB")
                        .coreFont(size: MacTextSize.meta).monospacedDigit()
                        .foregroundStyle(over ? ThreadInk.bad : ThreadInk.ink3).padding(.trailing, Space.s2)
                }
                modelChip
                actions
            }
            .padding(.horizontal, 6).padding(.top, 2).padding(.bottom, 6)
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .coreFieldSurface(focused: on, radius: 16)
        .animation(Motion.out(Motion.hover), value: on)
        .contentShape(coreShape(16))
        .onTapGesture { if enabled { focused.wrappedValue = true } }
        // Files dropped anywhere on the composer attach, like a chat app.
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            guard enabled else { return false }
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in add([url]) }
                }
            }
            return true
        }
        .overlay {
            if dropping {
                coreShape(16).fill(GlassInk.accent(paneAccent).opacity(0.14)).allowsHitTesting(false)
            }
        }
        .coreDimWhenDisabled(enabled || session.over)
        .overlay(alignment: .top) { popups }
    }

    var modelMenuOpen: Bool { enabled && (ui?.modelMenu ?? false) && hasModelMenu }

    /// The mode chip and its menu: the app's own dropdown, drawn in the window's menu layer so it is never clipped.
    @ViewBuilder var modeChip: some View {
        if let mode = SessionMode.of(session) {
            CoreDropdown(items: modeItems(mode), isPresented: $modeMenu) {
                ComposerChipLabel(symbol: "shield", text: mode.title.capitalized, on: modeMenu)
            }
            .disabled(!enabled)
            .help(mode.help + " (⇧⇥ switches)")
            .accessibilityLabel("Mode: \(mode.title)")
        }
    }

    func modeItems(_ mode: SessionMode) -> [CoreDropdownItem] {
        SessionMode.allCases.filter { $0 != .plan || session.harness == "claude" }.map { m in
            let locked = m == .sandboxed && mode != .sandboxed
            return CoreDropdownItem(
                m.title, symbol: m.symbol, enabled: !locked, checked: m == mode,
                note: locked ? "chosen when it starts" : nil
            ) {
                guard m != mode else { return }
                Task { await model.setMode(session.id, to: m) }
            }
        }
    }

    func modelItems() -> [CoreDropdownItem] {
        // The approved menu (session-v6 `model`): a Model group and an Effort group under headings, the current one
        // checked, effort levels with their bars, and how to switch at the foot.
        var items: [CoreDropdownItem] = []
        if session.harness == "claude" {
            let current = (session.model ?? "").lowercased()
            items.append(.header("Model"))
            items += ComposerView.claudeModels.map { m in
                let on = m.id == "default" ? current.isEmpty || current == "default" : current.contains(m.id)
                return CoreDropdownItem(m.title, checked: on, note: m.note) {
                    Task { await model.say(session.id, "/model \(m.id)") }
                }
            }
        }
        if session.canSetEffort {
            items.append(.header("Effort"))
            items += Effort.all.map { e in
                var row = CoreDropdownItem(e.title, checked: session.effort == e.id) {
                    Task { await model.setEffort(session.id, e.id) }
                }
                row.trailingSymbol = "chart.bar.fill"
                return row
            }
        }
        if !items.isEmpty { items.append(.header("Switch with ⇧⌘M · effort sticks to this session")) }
        return items
    }

    /// The / and @ menus: above the box, as wide as the dock.
    @ViewBuilder var popups: some View {
        Group {
            if !commands.isEmpty {
                CommandList(list: commands, pick: pick) { draft.wrappedValue = $0 + " " }
            } else if !mentionEntries.isEmpty, let m = mention {
                MentionPicker(
                    entries: mentionEntries, pick: min(pick, mentionEntries.count - 1),
                    place: [
                        session.project.map { $0.split(separator: "/").last.map(String.init) ?? $0 },
                        m.dir.isEmpty ? nil : m.dir,
                    ]
                    .compactMap { $0 }.joined(separator: "/"),
                    changed: model.filesTouched(session.id).map(\.path), dir: m.dir, choose: take)
            }
        }
        .frame(maxWidth: .infinity)
        .alignmentGuide(.top) { $0[.bottom] + 6 }
    }

    func answerQuestion(_ r: ApprovalRequest, _ words: String) {
        voice.stop()
        model.answerQuestion(r, words)
    }

    var attachButton: some View {
        CoreIconButton(symbol: "paperclip", label: "Attach Files") { attach() }
            .disabled(!enabled)
            .help(enabled ? "Attach Files (⇧⌘A)" : "Attach Files: this AI session can't take messages now")
    }

    /// The right of the row follows what is happening (mockup `running.png`, `queue.png`): the accent send square; Stop with the
    /// live time and esc while a turn runs and the field is empty; Steer ⌥⏎ and the send square once you type during a turn.
    var actions: some View {
        let act = ComposerAction.of(
            running: running, hasText: typing || !files.isEmpty, canSend: model.canSend(session.id), over: over)
        return HStack(spacing: Space.s1) {
            switch act {
            case .stop:
                ComposerStopButton(
                    since: ConversationWords.turnStart(model.transcripts[session.id]?.entries ?? [])
                        ?? session.updatedAt
                ) { model.stopTurn(session.id) }
                .transition(.opacity)
            case .queue:
                if enabled, canSteer { steerButton.transition(.opacity) }
                goButton(act)
            default:
                goButton(act)
            }
        }
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: act)
    }

    /// The send square (30 pt, radius 8): accent when ready (Send, or Queue while a turn runs), well2 with the reason in its tooltip when not.
    func goButton(_ act: ComposerAction) -> some View {
        let ready = enabled && (act == .send || act == .queue)
        // The app's own prominent button (the accent tile); dimmed by CoreUI while there is nothing to send.
        return Button {
            submit()
        } label: {
            Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)).frame(width: 14)
        }
        .buttonStyle(CoreButtonStyle(.prominent, size: .small))
        .disabled(!ready)
        .help(enabled ? act.help : placeholder)
        .accessibilityLabel(act.name)
        .id(ready)
        .transition(reduce ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
    }

    var hasModelMenu: Bool { session.harness == "claude" || session.canSetEffort }

    /// The model and its effort as one quiet chip: ✦, the model, three rising bars. Its menu (above the chip) switches the model
    /// (Claude Code, with the tool's own `/model`) and sets the effort, for the tools that take each.
    @ViewBuilder var modelChip: some View {
        let name = session.model.map(AgentWords.modelName) ?? AgentWords.toolName(session.harness)
        let effort = session.canSetEffort
        let open = modelMenuOpen
        let label = ComposerChipLabel(symbol: "sparkles", text: name, on: open) {
            if effort { ComposerBars(on: Effort.level(session.effort), of: 3, rising: true) }
        }
        .fixedSize()
        if enabled, hasModelMenu {
            CoreDropdown(
                items: modelItems(), isPresented: Binding(get: { ui?.modelMenu ?? false }, set: { ui?.modelMenu = $0 })
            ) { label }
            .help("Model and Effort (⇧⌘M): \(name)\(effort ? ", " + Effort.title(session.effort) + " effort" : "")")
        } else {
            label.help(
                "\(name)"
                    + (enabled
                        ? ": this tool has no switch the app can send" : ": this AI session can't take messages now"))
        }
    }

    /// Dictation, on this Mac only. The first press asks for the microphone and speech recognition.
    var micButton: some View {
        let listening = voice.state == .listening
        let off = !enabled || !Dictation.available
        return CoreIconButton(
            symbol: listening ? "mic.fill" : "mic", label: listening ? "Stop Dictating" : "Dictate", selected: listening
        ) {
            let base = text
            Task {
                await voice.toggle { phrase in
                    draft.wrappedValue = base + (base.isEmpty || base.hasSuffix(" ") ? "" : " ") + phrase
                }
            }
        }
        .disabled(off)
        .help(
            !enabled
                ? "Dictate: this AI session can't take messages now"
                : !Dictation.available
                    ? "Dictate: speech recognition on this Mac isn't available for your language"
                    : listening ? "Stop Dictating" : "Dictate: speech is recognised on this Mac, nothing is sent out"
        )
        .onChange(of: voice.state) { _, now in
            if case .blocked(let why) = now {
                model.note(session.id, InlineNotice(title: "Dictation is off", detail: why, tone: .warn))
            }
        }
        .onDisappear { voice.stop() }
    }

    /// Steer needs the tool to take an interrupt (every tool the Core can stop a turn of).
    var canSteer: Bool { typing && model.canSend(session.id) }

    /// Redirect now: stop the running turn and send this message as the next one.
    var steerButton: some View {
        DockButton(title: "Steer", key: "⌥⏎", kind: .quiet) { Task { await model.steer(session.id) } }
            .keyboardShortcut(.return, modifiers: .option)
            .help("Steer Now (⌥↩): stop the turn and send this message instead; the queue waits")
            .accessibilityLabel("Steer Now")
    }

    static let claudeModels: [(id: String, title: String, note: String?)] = [
        ("default", "Default", "the account's choice"), ("opus", "Opus", "most capable"),
        ("sonnet", "Sonnet", "balanced"),
        ("haiku", "Haiku", "fastest"),
    ]

    /// Every key the field hands over (one place, read fresh on each update).
    var keys: ComposerKeys {
        ComposerKeys(
            submit: { shift in
                if !shift, let r = asking, let qs = questions, commands.isEmpty {
                    // A question waits: Return answers it (what you typed counts as the "Other" answer).
                    if typing {
                        answerQuestion(r, qs.count == 1 ? text : question.message(qs, typed: text))
                    } else if question.advance(qs, typed: text) {
                        answerQuestion(r, question.message(qs, typed: text))
                    }
                    return true
                }
                if !shift, !mentionEntries.isEmpty {
                    take(mentionEntries[min(pick, mentionEntries.count - 1)])
                    return true
                }
                switch ComposerReturn.action(shift: shift, text: text, commands: commands, pick: pick) {
                case .newline: return false
                case .fill(let name): draft.wrappedValue = name + " "
                case .send: submit()
                }
                return true
            },
            up: {
                if let qs = questions, text.isEmpty {
                    question.move(-1, qs)
                    return true
                }
                if !mentionEntries.isEmpty {
                    pick = max(0, pick - 1)
                    return true
                }
                if !commands.isEmpty {
                    pick = max(0, pick - 1)
                    return true
                }
                // ↑ on an empty field, as in the Claude CLI: the queued messages come back to the field to edit first;
                // with none queued, your last message does.
                if text.isEmpty, model.queued[session.id]?.isEmpty == false {
                    model.editAllQueued(session.id)
                    return true
                }
                guard text.isEmpty, let last = model.lastUserMessage(session.id) else { return false }
                draft.wrappedValue = last
                return true
            },
            down: {
                if let qs = questions, text.isEmpty {
                    question.move(1, qs)
                    return true
                }
                if !mentionEntries.isEmpty {
                    pick = min(mentionEntries.count - 1, pick + 1)
                    return true
                }
                guard !commands.isEmpty else { return false }
                pick = min(commands.count - 1, pick + 1)
                return true
            },
            tab: {
                if !mentionEntries.isEmpty {
                    take(mentionEntries[min(pick, mentionEntries.count - 1)])
                    return true
                }
                // Tab takes the highlighted command; otherwise the field moves focus on (KeyTextView).
                guard !commands.isEmpty else { return false }
                draft.wrappedValue = commands[min(pick, commands.count - 1)].name + " "
                return true
            },
            escape: {
                if modeMenu || modelMenuOpen {
                    modeMenu = false
                    ui?.modelMenu = false
                } else if !commands.isEmpty {
                    draft.wrappedValue = ""
                } else if model.canStopTurn(session) {
                    model.stopTurn(session.id)
                } else {
                    focused.wrappedValue = false
                }
                return true
            },
            command: { e in SessionShortcut.match(e).map(command) ?? false },
            backtab: {
                if questions != nil, question.back {
                    question.previous()
                    return true
                }
                guard let mode = SessionMode.of(session), let next = mode.next(harness: session.harness) else {
                    return false
                }
                Task { await model.setMode(session.id, to: next) }
                return true
            },
            char: { c in
                guard let r = asking, let qs = questions else { return false }
                let k = c.lowercased()
                if qs[question.step].yesNo, k == "y" || k == "n" {
                    question.pick(k == "y" ? 0 : 1, qs)
                    answerQuestion(r, question.message(qs, typed: ""))
                    return true
                }
                if let n = Int(k), n >= 1 {
                    question.pick(n - 1, qs)
                    return true
                }
                if k == " ", qs[question.step].multi {
                    question.pick(question.cursor, qs)
                    return true
                }
                return false
            })
    }

    /// Return or the button: while a turn runs the message waits in the queue; otherwise it goes now.
}
