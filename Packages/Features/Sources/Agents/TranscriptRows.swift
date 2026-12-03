import CoreUI
import Shell
import SwiftUI

/// One entry (v6 Thread): the AI's words unboxed on the pane, you in the one filled bubble at the right, each tool call as one
/// quiet line that opens to its detail, events as small centred lines with an icon. Equatable, so SwiftUI skips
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
            // The words in the bubble (the one filled shape of the conversation); attached images and files under it.
            let parts = MessageFiles.split(text)
            VStack(alignment: .trailing, spacing: Space.s2) {
                if !parts.words.isEmpty {
                    HStack {
                        Spacer(minLength: 0)
                        Text(parts.words).coreFont(size: ThreadText.prose).foregroundStyle(ThreadInk.ink).lineSpacing(4)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(ThreadInk.well, in: coreShape(14))
                            .frame(maxWidth: ThreadMetrics.column * 0.8, alignment: .trailing)
                            .textSelection(.enabled)
                            .messageActions(text: parts.words, user: true, latest: latest, actions)
                    }
                }
                if !parts.files.isEmpty { MessageFilesView(paths: parts.files) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("You: \(text)")
        case .assistant(let text):
            // Printed on the pane, no bubble; a ```plan block in it is drawn as the plan card.
            if let f = PlanDraft.fenced(text) {
                VStack(alignment: .leading, spacing: Space.s3) {
                    if !f.before.isEmpty { MarkdownText(f.before).frame(maxWidth: .infinity, alignment: .leading) }
                    PlanCard(draft: f.plan, seq: entry.seq)
                    if !f.after.isEmpty { MarkdownText(f.after).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .messageActions(text: NextLine.strip(text), user: false, latest: latest, actions)
            } else {
                MarkdownText(text, streaming: streaming).frame(maxWidth: .infinity, alignment: .leading)
                    .messageActions(text: NextLine.strip(text), user: false, latest: latest, actions)
            }
        case .thinking(let text): ThinkingBlock(text: text, seconds: thought, harness: harness)
        case .toolUse(_, let name, _) where TurnSpecial.isQuestion(name):
            EmptyView()  // the question itself is asked in the composer
        case .toolDone(_, let name, _, let ok, _, let output, _) where TurnSpecial.isQuestion(name):
            AnsweredQuestionsCard(output: output, ok: ok, at: entry.at)
        case .toolResult(_, let name?, let ok, _, let output, _) where TurnSpecial.isQuestion(name):
            AnsweredQuestionsCard(output: output, ok: ok, at: entry.at)
        case .toolUse(_, let name, let summary) where TurnSpecial.isMonitor(name):
            BackgroundCard(name: name, summary: summary, output: "")
        case .toolDone(_, let name, let summary, _, _, let output, _) where TurnSpecial.isBackground(name, output: output):
            BackgroundCard(name: name, summary: summary, output: output)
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
                output: output, openConnections: openConnections)
        case .toolResult(_, let name?, let ok, _, let output, _) where ConnCue.kind(name) != nil:
            ConnCue(
                tool: name, summary: "", ok: ok, why: output.split(separator: "\n").first.map(String.init) ?? "",
                output: output, openConnections: openConnections)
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
                copy: actions.map { a in { a.copyTurn(entry.seq) } },
                retry: actions.flatMap { a in latest && a.canSend ? { a.send("Please try that again.") } : nil },
                quote: actions.flatMap { a in a.canSend ? { a.quoteTurn(entry.seq) } : nil })
        case .approvalRequest, .approvalDecided: EmptyView()  // drawn as one line by the transcript
        case .ended(_, let reason):
            SystemLine(
                symbol: "stop", text: ConversationWords.event(entry.kind, runner: runner) ?? "",
                help: reason.flatMap { $0.isEmpty ? nil : AgentWords.reasonWords($0) })
        case .started(_, false):
            // The first line of the conversation: when it began, and nothing else.
            Text(LiveWords.start(at: entry.at, runner: "", folder: nil))
                .coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityElement(children: .combine)
        case .started(_, true):
            SystemLine(
                symbol: "arrow.clockwise",
                text: "Woke up on \(runner) · \(entry.at.formatted(date: .omitted, time: .shortened)) · the conversation carried on")
        case .interrupted(let reason):
            SystemLine(symbol: "pause", text: NoteWords.interrupted(reason))
        case .gap: SystemLine(symbol: "ellipsis", text: ConversationWords.event(entry.kind, runner: runner) ?? "")
        case .note(let type, let detail): NoteLine(type: type, detail: detail, at: entry.at)
        case .hidden: EmptyView()
        }
    }

    private func facts(_ code: Int?, _ ms: Int?) -> String {
        [code.map { "exit \($0)" }, ms.map { ToolStep.duration(ms: $0) }].compactMap { $0 }.joined(separator: " · ")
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
