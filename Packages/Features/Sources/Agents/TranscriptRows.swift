import CoreUI
import Shell
import SwiftUI

/// One entry (N42, one column, like the CLI): the AI's words printed on the glass, you in a flat blue message at the right,
/// each tool call as one compact row that opens to its output, events as quiet centred lines. Equatable, so SwiftUI skips
/// rows whose entry did not change.
struct EntryRow: View, Equatable {
    let entry: TranscriptEntry
    var harness = "claude"
    var runner = ""
    /// Where it works, for the start line.
    var folder: String?
    /// Where a heavy job of this step ran, when it was not the Core (E15): matched by time in `TranscriptView.row`.
    var ranOn: JobPlace?
    /// How long a thinking block took, in seconds ("Thought for 4 s").
    var thought: Int?
    var turn: ConversationWords.Turn?
    /// Your latest message or the latest answer: it carries the action row.
    var latest = false
    /// The answer is still being written: its text ends in a soft caret.
    var streaming = false
    /// Opens Connections from a refused connection call (CN5).
    var openConnections: (() -> Void)?
    /// Copy, Edit, Resend, Retry, Quote. Only `canSend` is compared.
    var actions: EntryActions?
    @State private var expanded = EntryRow.openAtStart

    /// Debug screenshots only: rows start open.
    nonisolated(unsafe) static var openAtStart = false

    nonisolated static func == (a: EntryRow, b: EntryRow) -> Bool {
        a.entry == b.entry && a.harness == b.harness && a.runner == b.runner && a.folder == b.folder
            && a.ranOn == b.ranOn && a.thought == b.thought && a.turn == b.turn
            && a.latest == b.latest
            && a.streaming == b.streaming
            && a.actions?.canSend == b.actions?.canSend
    }
    @Environment(\.corePalette) private var palette
    @Environment(\.sessionUI) private var ui

    var body: some View {
        content.onChange(of: ui?.steps.gen) { _, _ in if let ui { expanded = ui.steps.open } }
    }

    @ViewBuilder private var content: some View {
        switch entry.kind {
        case .user(let text):
            // The words in the bubble; attached images and files under it.
            let parts = MessageFiles.split(text)
            VStack(alignment: .trailing, spacing: Space.s2) {
                if !parts.words.isEmpty {
                    HStack {
                        Spacer(minLength: Space.s8 * 5)  // a bubble stays within about 80% of the column
                        // A neutral bubble, not a coloured one (direction A): your words, on the right.
                        Text(parts.words).coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text).lineSpacing(
                            4
                        )
                        .padding(.horizontal, Space.s4).padding(.vertical, 10)
                        .background(SessionInk.bubble, in: coreShape(Radius.cardMac))
                        .textSelection(.enabled)
                        .messageActions(text: parts.words, user: true, latest: latest, actions)
                    }
                }
                if !parts.files.isEmpty { MessageFilesView(paths: parts.files) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("You: \(text)")
        case .assistant(let text):
            // Printed on the glass, no bubble.
            MarkdownText(text, streaming: streaming).frame(maxWidth: .infinity, alignment: .leading)
                .messageActions(text: text, user: false, latest: latest, actions)
        case .thinking(let text): ThinkingBlock(text: text, seconds: thought)
        case .toolUse(_, let name, let summary) where CodeModeTool.of(name) != nil:
            CodeModeCard(
                tool: CodeModeTool.of(name)!, summary: summary, status: .running, output: "", durationMs: nil,
                expanded: $expanded)
        case .toolDone(_, let name, let summary, let ok, _, let output, let ms) where CodeModeTool.of(name) != nil:
            CodeModeCard(
                tool: CodeModeTool.of(name)!, summary: summary, status: ok ? .done : .failed, output: output,
                durationMs: ms, expanded: $expanded)
        case .toolUse(_, let name, let summary) where ConnCue.kind(name) != nil:
            ConnCue(tool: name, summary: summary, ok: nil, why: "")
        case .toolDone(_, let name, let summary, let ok, _, let output, _) where ConnCue.kind(name) != nil:
            ConnCue(
                tool: name, summary: summary, ok: ok, why: output.split(separator: "\n").first.map(String.init) ?? "",
                openConnections: openConnections)
        case .toolResult(_, let name?, let ok, _, let output, _) where ConnCue.kind(name) != nil:
            ConnCue(
                tool: name, summary: "", ok: ok, why: output.split(separator: "\n").first.map(String.init) ?? "",
                openConnections: openConnections)
        case .toolUse(_, let name, let summary):
            ToolCard(name: name, summary: summary, status: .running, output: "", ranOn: ranOn, expanded: $expanded)
        case .toolDone(_, let name, let summary, let ok, let code, let output, let ms):
            ToolCard(
                name: name, summary: summary, status: ok ? .ok(facts(nil, ms)) : .failed(facts(code, ms)),
                output: output, ranOn: ranOn, expanded: $expanded)
        case .toolResult(_, let name, let ok, let code, let output, let ms):
            ToolCard(
                name: name ?? "Result", summary: "", status: ok ? .ok(facts(nil, ms)) : .failed(facts(code, ms)),
                output: output, ranOn: ranOn, expanded: $expanded)
        case .toolEdit(_, let name, let path, let old, let new, let ok, let ms):
            EditCard(name: name, path: path, old: old, new: new, ok: ok, ms: ms, expanded: $expanded)
        case .toolTodos(_, let items): TodoCard(items: items)
        case .subAgent(let id, let type, let task, let prompt, let result, let ok, let ms):
            SubAgentLine(
                info: SubAgentInfo(id: id, type: type, task: task, prompt: prompt, result: result, ok: ok, ms: ms),
                since: entry.at)
        case .plan(_, let text): PlanCard(text: text, seq: entry.seq)
        case .turnEnded(let cost, let tokens):
            TurnFooterLine(
                words: TurnFooter.words(seconds: turn?.seconds, cost: cost, tokens: tokens),
                help: [entry.at.formatted(date: .omitted, time: .shortened), AgentWords.exactCost(cost)]
                    .compactMap { $0 }.joined(separator: " · "),
                copy: actions.map { a in { a.copyTurn(entry.seq) } })
        case .approvalRequest, .approvalDecided: EmptyView()  // drawn as one card by the transcript
        case .ended(_, let reason):
            line([ConversationWords.event(entry.kind, runner: runner) ?? ""])
                .help(reason.flatMap { $0.isEmpty ? nil : AgentWords.reasonWords($0) } ?? "")
        case .started(_, false):
            // The first line of the conversation: when, where and in which folder.
            Text(LiveWords.start(at: entry.at, runner: runner, folder: folder))
                .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, Space.s1)
                .accessibilityElement(children: .combine)
        case .started, .interrupted, .gap, .note:
            line([ConversationWords.event(entry.kind, runner: runner) ?? ""])
        case .hidden: EmptyView()
        }
    }

    private func facts(_ code: Int?, _ ms: Int?) -> String {
        [code.map { "exit \($0)" }, ms.map { "\(coreDecimal(Double($0) / 1000, 1)) s" }].compactMap { $0 }
            .joined(separator: " · ")
    }

    /// An event as one quiet centred line (N42): "Turn 1 done · 1.9K tokens · $0.04 · 10:38". No rules, no dashes.
    private func line(_ parts: [String], time: Bool = true) -> some View {
        Text((parts + (time ? [entry.at.formatted(date: .omitted, time: .shortened)] : [])).joined(separator: " · "))
            .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, Space.s1)
            .accessibilityElement(children: .combine)
    }
}

/// A tool call as one compact row in the agent's column (N33): chevron, tool icon, a short summary, the time it took and a
/// state mark. It opens to the full command and output, which animate in; a long command never shows in full by default.
struct ToolCard: View {
    enum Status {
        case running
        case ok(String)
        case failed(String)
    }
    let name: String
    let summary: String
    let status: Status
    let output: String
    var ranOn: JobPlace?
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.corePalette) private var palette
    @Environment(\.sessionOver) private var over

    /// What the tool did, as a verb: "Read", "Edited", "Ran".
    static func verb(_ name: String) -> String {
        switch name.lowercased() {
        case "read", "notebookread": "Read"
        case "glob", "grep", "ls": "Searched"
        case "edit", "multiedit", "notebookedit": "Edited"
        case "write": "Wrote"
        case "bash", "shell": "Ran"
        case "webfetch": "Fetched"
        case "websearch": "Searched the web for"
        default: name.lowercased().hasPrefix("mcp__") ? "Used" : name
        }
    }

    /// A connected tool's id (`mcp__github__get_issue`) as words ("github get issue"); other names as they are.
    static func plain(_ name: String) -> String {
        guard name.lowercased().hasPrefix("mcp__") else { return name }
        return name.dropFirst(5).replacingOccurrences(of: "__", with: " ").replacingOccurrences(of: "_", with: " ")
    }

    private var symbol: String {
        switch name.lowercased() {
        case "bash", "shell": "terminal"
        case "read": "doc.text"
        case "glob", "grep", "ls": "magnifyingglass"
        case "edit", "write", "multiedit": "pencil"
        case "webfetch", "websearch": "globe"
        default: "wrench.and.screwdriver"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { expanded.toggle() }
            } label: {
                // One quiet line, no box (direction A): icon, the verb, what it acted on, then the time and its mark.
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Image(systemName: symbol).coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2)
                        .frame(width: Space.s4)
                    Text(Self.verb(name)).coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2)
                    // The file, pattern or command in mono, the verb in grey (the mockup's step line).
                    Text(PathWords.short(summary.isEmpty ? Self.plain(name) : summary))
                        .coreFont(size: 12, weight: .medium, design: .monospaced).foregroundStyle(SessionInk.text)
                        .lineLimit(1).truncationMode(.middle)
                    RanOnChip(ranOn)
                    Spacer(minLength: Space.s2)
                    // The working bar gives way to ✓ or ✗ with a short crossfade when the step finishes.
                    trailing.animation(Motion.out(0.2), value: statusKey)
                }
                .padding(.horizontal, Space.s2).frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
            .help(summary.isEmpty ? Self.plain(name) : summary)
            if expanded {
                VStack(alignment: .leading, spacing: Space.s2) {
                    if !summary.isEmpty {
                        Text((["bash", "shell"].contains(name.lowercased()) ? "$ " : "") + summary).coreFont(
                            size: MacTextSize.meta, design: .monospaced
                        )
                        .foregroundStyle(palette.text)
                    }
                    if !output.isEmpty { FoldedOutput(text: output) }
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s3)
                .background(GlassInk.sunk(0.25), in: coreShape(Radius.control))
                .padding([.horizontal, .bottom], Space.s2)
                .agentCopyMenu(output.isEmpty ? summary : output)
                .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s1)))
            }
        }
        .foregroundStyle(palette.text)
        .frame(maxWidth: .infinity)
        // Folded: one element. Opened: its output reads on its own, and the header button keeps its own label.
        .accessibilityElement(children: expanded ? .contain : .combine)
        .accessibilityLabel(expanded ? "" : "Tool \(Self.plain(name)): \(summary)")
    }

    private var statusKey: Int {
        switch status {
        case .running: 0
        case .ok: 1
        case .failed: 2
        }
    }

    @ViewBuilder private var trailing: some View {
        switch status {
        case .running where over:
            Text("stopped").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
        case .running:
            HStack(spacing: Space.s2) {
                Text("running").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                CoreWorkingBar(width: Space.s8)
            }
        case .ok(let facts):
            HStack(spacing: Space.s2) {
                if !facts.isEmpty {
                    Text(facts).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
                }
                Image(systemName: "checkmark").coreFont(size: MacTextSize.meta, weight: .semibold)
                    .foregroundStyle(palette.primary).accessibilityLabel("Done")
            }
        case .failed(let facts):
            HStack(spacing: Space.s2) {
                if !facts.isEmpty {
                    Text(facts).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
                }
                Label("Failed", systemImage: "xmark").coreFont(size: MacTextSize.meta, weight: .semibold)
                    .foregroundStyle(SessionInk.bad)
            }
        }
    }
}

extension View {
    /// A short conversation starts at the top (no empty band above it); a long one still opens at its latest message.
    @ViewBuilder func shortStartsAtTop(follow: Bool) -> some View {
        if ScrollBench.off.contains("anchor") {
            self
        } else if #available(macOS 15, *) {
            defaultScrollAnchor(.top, for: .alignment).defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(follow ? .bottom : .top, for: .sizeChanges)
        } else {
            defaultScrollAnchor(.bottom)
        }
    }
}

extension View {
    /// The system's soft scroll edge where it exists (macOS 26), drawn on the GPU; earlier systems keep a hard edge rather
    /// than a mask that renders the scroll view offscreen every frame.
    @ViewBuilder func softScrollEdges() -> some View {
        if ScrollBench.off.contains("softedge") {
            self
        } else if #available(macOS 26, *) {
            scrollEdgeEffectStyle(.soft, for: .vertical)
        } else {
            self
        }
    }
}
