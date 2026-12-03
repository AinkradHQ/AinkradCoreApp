import CoreUI
import SwiftUI

/// A plan the AI proposes, as a card of numbered steps (mockup `session-v7-visual`, 2026-12-02): each step's title, what it
/// does and the files it touches as chips. On the newest plan of a live session you can change or remove a step, add one, ask
/// about it, or Start. Once the AI works through it, the steps tick off from its task list. A plan with no steps the app
/// can read shows as Markdown.
struct PlanCard: View {
    @Environment(\.coreAccent) private var paneAccent
    @Environment(\.corePalette) private var palette
    /// The plan in Markdown (ExitPlanMode), read into steps when it has a numbered list.
    var text = ""
    /// The plan as steps already (a ```plan block in the answer).
    var draft: PlanDraft?
    /// This card's entry seq; its buttons show only on the newest plan.
    var seq: Int64?
    @Environment(\.planActions) private var env
    @Environment(\.planTodos) private var todos
    @Environment(\.accessibilityReduceMotion) private var reduce
    /// The step being changed (its index), or `steps.count` for a new step.
    @State private var editing: Int?
    @State private var note = ""

    private var newest: Bool { env.map { $0.latest == nil || $0.latest == seq } ?? false }
    private var actions: PlanActions? { newest ? env : nil }
    private var plan: PlanDraft? { draft ?? PlanDraft.markdown(text) }
    /// The AI is working now (only the newest plan can say so).
    private var working: Bool { newest ? env?.working ?? true : false }

    var body: some View {
        Group {
            if let plan { steps(plan) } else { markdown }
        }
        .threadCard()
        .agentCopyMenu(text.isEmpty ? (plan.map(Self.words) ?? "") : text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Plan")
    }

    private var markdown: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            Text("Plan").coreFont(size: ThreadText.ui, weight: .semibold)
            MarkdownText(text).frame(maxWidth: .infinity, alignment: .leading)
            if let actions { footer(actions, started: false) }
        }
    }

    private func steps(_ plan: PlanDraft) -> some View {
        // Only the newest plan follows the task list; an older one is history.
        let states = newest ? plan.progress(todos) : plan.steps.map { _ in nil }
        let done = states.filter { $0 == .completed }.count
        let startedAt = newest ? env?.startedAt : nil
        let started = startedAt != nil || states.contains { $0 != nil }
        return VStack(alignment: .leading, spacing: Space.s3) {
            // One line, like the task list: "Plan  <title>", the count on the right (2026-12-03: calm, no slabs).
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text("Plan").coreFont(size: ThreadText.ui, weight: .semibold)
                if let t = plan.title { Text(t).coreFont(size: ThreadText.ui).lineLimit(1) }
                Spacer(minLength: Space.s2)
                Text(started ? "\(done) of \(plan.steps.count) done" : Self.meta(plan)).coreFont(size: ThreadText.meta)
                    .foregroundStyle(ThreadInk.ink3).monospacedDigit()
            }
            if started {
                GeometryReader { g in
                    coreShape(2).fill(ThreadInk.well2)
                        .overlay(alignment: .leading) {
                            coreShape(2).fill(ThreadInk.ink2)
                                .frame(width: g.size.width * CGFloat(done) / CGFloat(max(plan.steps.count, 1)))
                        }
                }
                .frame(height: 3)
                .animation(Motion.calm(Motion.out(0.3), reduce), value: done)
                .accessibilityHidden(true)
            }
            if started && newest {
                // Started: the steps tick off in the side panel, so the conversation keeps one line, the step under way
                // (Ahmed, 2026-12-03: the conversation keeps scrolling past a long card).
                current(plan, states)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(plan.steps.enumerated()), id: \.offset) { i, s in
                        step(i, s, state: states[i], editable: actions != nil && !started)
                    }
                    if editing == plan.steps.count { field("Describe the new step") }
                }
            }
            if let actions, !started { footer(actions, started: started) }
            if let startedAt {
                Label {
                    Text(
                        done == plan.steps.count
                            ? "Done"
                            : working
                                ? "Started \(startedAt.formatted(date: .omitted, time: .shortened))"
                                : "Paused: the AI is waiting for you")
                } icon: {
                    Image(systemName: done == plan.steps.count ? "checkmark" : working ? "play.fill" : "pause.fill")
                }
                .labelStyle(QuietFileLabel())
                .coreFont(size: ThreadText.meta)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The step under way, or the next one to do, as one row; the whole list is one click away in the side panel.
    @ViewBuilder private func current(_ plan: PlanDraft, _ states: [TodoItem.Status?]) -> some View {
        let i = states.firstIndex(of: .inProgress) ?? states.firstIndex { $0 != .completed }
        HStack(spacing: Space.s3) {
            if let i {
                Text("\(i + 1)").font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(ThreadInk.ink)
                    .frame(width: 22, height: 22)
                    .background(
                        states[i] == .inProgress ? GlassInk.accent(paneAccent).opacity(0.28) : ThreadInk.well2,
                        in: coreShape(6))
                Text(plan.steps[i].title).coreFont(size: ThreadText.ui, weight: .semibold).lineLimit(1)
                if working && states[i] == .inProgress { CoreWorkingBar() }
            }
            Spacer(minLength: Space.s2)
            if let env {
                Button("All Steps", systemImage: "sidebar.right", action: env.showSteps)
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help("Show the plan's steps in the side panel")
            }
        }
    }

    private func step(_ i: Int, _ s: PlanDraft.Step, state: TodoItem.Status?, editable: Bool) -> some View {
        let running = state == .inProgress
        return HStack(alignment: .top, spacing: Space.s3) {
            ZStack {
                coreShape(6).fill(
                    state == .completed
                        ? ThreadInk.add.opacity(0.16)
                        : running ? GlassInk.accent(paneAccent).opacity(0.28) : ThreadInk.well2)
                if state == .completed {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(ThreadInk.add)
                } else {
                    Text("\(i + 1)").font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(running ? ThreadInk.ink : ThreadInk.ink2)
                }
            }
            .frame(width: 22, height: 22)
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).coreFont(size: ThreadText.ui, weight: .semibold)
                    .foregroundStyle(state == .completed ? ThreadInk.ink2 : ThreadInk.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !s.detail.isEmpty {
                    Text(LocalizedStringKey(s.detail)).coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !s.files.isEmpty { files(s.files).padding(.top, 3) }
                if editing == i { field("What should change in this step?") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The running step shows the working bar where a working step does in the thread: the row's right end.
            if running && working { CoreWorkingBar().padding(.top, 8) }
            if editable {
                HStack(spacing: 2) {
                    CoreIconButton(symbol: "pencil", label: "Change This Step") { begin(i) }
                    CoreIconButton(symbol: "xmark", label: "Remove This Step") {
                        env?.say("Remove step \(i + 1) (“\(s.title)”) from the plan.")
                    }
                }
                .opacity(hovered == i || editing == i ? 1 : 0)
            }
        }
        // A row, not a box: it lights up only under the pointer (no card inside the card).
        .padding(.vertical, Space.s2).padding(.horizontal, Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(editable && (hovered == i || editing == i) ? palette.rowHover : .clear, in: coreShape(8))
        .padding(.horizontal, -Space.s2)
        .contentShape(coreShape(8))
        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Step \(i + 1): \(s.title)"
                + (state == .completed ? ", done" : running ? ", in progress" : ""))
    }
    @State private var hovered: Int?

    /// The files as one quiet line: each repo, then the names in it ("AinkradCore  openapi.json  api/v1"); the whole path on
    /// hover. Monospaced paths in pills read as noise (Ahmed, 2026-12-03).
    private func files(_ paths: [String]) -> some View {
        let groups = Self.fileGroups(paths)
        return HStack(spacing: Space.s3) {
            ForEach(Array(groups.prefix(3).enumerated()), id: \.offset) { _, g in
                HStack(spacing: Space.s2) {
                    if let repo = g.repo {
                        Text(repo).coreFont(size: ThreadText.meta, weight: .medium).foregroundStyle(ThreadInk.ink2)
                    }
                    ForEach(Array(g.names.prefix(4).enumerated()), id: \.offset) { _, n in
                        Label(n.name, systemImage: n.folder ? "folder" : "doc")
                            .labelStyle(QuietFileLabel())
                            .help(n.path)
                    }
                    if g.names.count > 4 {
                        Text("+\(g.names.count - 4)").foregroundStyle(ThreadInk.ink3)
                    }
                }
            }
        }
        .coreFont(size: ThreadText.meta)
        .lineLimit(1)
    }

    /// Paths grouped by their first folder when it names a repo (several repos sit side by side in a project's folder).
    static func fileGroups(_ paths: [String]) -> [(repo: String?, names: [(name: String, path: String, folder: Bool)])]
    {
        var out: [(repo: String?, names: [(name: String, path: String, folder: Bool)])] = []
        for p in paths {
            let parts = p.split(separator: "/").map(String.init).filter { $0 != "…" && $0 != "..." }
            guard let last = parts.last else { continue }
            let repo = parts.count > 1 ? parts[0].replacingOccurrences(of: "…", with: "") : nil
            let leaf = last.replacingOccurrences(of: "…", with: "")
            let folder = !leaf.contains(".")
            // A folder reads better with its parent ("api/v1"); a file by its own name.
            let name = folder && parts.count > 2 ? "\(parts[parts.count - 2])/\(leaf)" : leaf
            if let i = out.firstIndex(where: { $0.repo == repo }) {
                out[i].names.append((name, p, folder))
            } else {
                out.append((repo, [(name, p, folder)]))
            }
        }
        return out
    }

    private func field(_ prompt: String) -> some View {
        CoreTextField(
            "", placeholder: prompt, text: $note, autofocus: true, compact: true, onSubmit: submit
        )
        .padding(.top, 4)
        .onExitCommand { editing = nil }
    }

    private func begin(_ i: Int) {
        note = ""
        editing = editing == i ? nil : i
    }

    private func submit() {
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = editing, !words.isEmpty, let plan else { return }
        if i < plan.steps.count {
            env?.say("Change step \(i + 1) of the plan (“\(plan.steps[i].title)”): \(words)")
        } else {
            env?.say("Add a step to the plan: \(words)")
        }
        editing = nil
        note = ""
    }

    private func footer(_ a: PlanActions, started: Bool) -> some View {
        HStack(spacing: Space.s2) {
            if plan != nil {
                Button("Add a Step", systemImage: "plus") { begin(plan?.steps.count ?? 0) }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
            } else {
                Button("Change Plan…", action: a.change)
                    .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "⇧⌘⏎")
                    .help("Write what to change in the plan (⇧⌘⏎)")
            }
            Spacer(minLength: 0)
            Button("Ask About It", action: a.ask)
                .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                .help("Ask the AI about the plan before it starts")
            Button("Start", action: a.goAhead)
                .buttonStyle(CoreButtonStyle(.prominent, size: .small)).environment(\.coreKeycap, "⌘⏎")
                .help("Approve the plan: the AI starts building it (⌘⏎)")
        }
    }

    /// "4 steps · 6 files".
    static func meta(_ p: PlanDraft) -> String {
        let files = Set(p.steps.flatMap(\.files)).count
        return [
            "\(p.steps.count) \(p.steps.count == 1 ? "step" : "steps")",
            files > 0 ? "\(files) \(files == 1 ? "file" : "files")" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// The plan as text, for Copy.
    static func words(_ p: PlanDraft) -> String {
        ([p.title.map { "Plan: \($0)" }].compactMap { $0 }
            + p.steps.enumerated().map { i, s in "\(i + 1). \(s.title)" + (s.detail.isEmpty ? "" : ": \(s.detail)") })
            .joined(separator: "\n")
    }
}

/// A file name with its symbol, small and quiet.
private struct QuietFileLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 9.5)).foregroundStyle(ThreadInk.ink3)
            configuration.title.foregroundStyle(ThreadInk.ink3)
        }
    }
}
