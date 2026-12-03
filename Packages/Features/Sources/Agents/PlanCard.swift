import CoreUI
import SwiftUI

/// A plan the AI proposes, as a card of numbered steps (mockup `session-v7-visual`, 2026-12-02): each step's title, what it
/// does and the files it touches as chips. On the newest plan of a live session you can change or remove a step, add one, ask
/// about it, or Start. Once the AI works through it, the steps tick off from its task list. A plan with no steps the app
/// can read shows as Markdown.
struct PlanCard: View {
    @Environment(\.coreAccent) private var paneAccent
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
        let started = states.contains { $0 != nil }
        return VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.title.map { "Plan · \($0)" } ?? "Plan").coreFont(size: ThreadText.ui, weight: .semibold)
                    Text(Self.meta(plan)).coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3)
                }
                Spacer(minLength: 0)
                if started {
                    Text("\(done) of \(plan.steps.count) done").coreFont(size: ThreadText.meta)
                        .foregroundStyle(ThreadInk.ink2).monospacedDigit()
                }
            }
            if started {
                GeometryReader { g in
                    coreShape(3).fill(ThreadInk.well)
                        .overlay(alignment: .leading) {
                            coreShape(3).fill(ThreadInk.add)
                                .frame(width: g.size.width * CGFloat(done) / CGFloat(max(plan.steps.count, 1)))
                        }
                }
                .frame(height: 6)
                .animation(Motion.calm(Motion.out(0.3), reduce), value: done)
            }
            VStack(spacing: 6) {
                ForEach(Array(plan.steps.enumerated()), id: \.offset) { i, s in
                    step(i, s, state: states[i], editable: actions != nil && !started)
                }
                if editing == plan.steps.count { field("Describe the new step") }
            }
            if let actions, !started { footer(actions, started: started) }
        }
    }

    private func step(_ i: Int, _ s: PlanDraft.Step, state: TodoItem.Status?, editable: Bool) -> some View {
        let running = state == .inProgress
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                coreShape(7).fill(
                    state == .completed
                        ? ThreadInk.add.opacity(0.2) : running ? GlassInk.accent(paneAccent).opacity(0.3) : ThreadInk.well2)
                if state == .completed {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(ThreadInk.add)
                } else {
                    Text("\(i + 1)").font(.system(size: 12, weight: .semibold)).foregroundStyle(ThreadInk.ink2)
                }
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 4) {
                Text(s.title).coreFont(size: ThreadText.ui, weight: .semibold)
                    .foregroundStyle(state == .completed ? ThreadInk.ink2 : ThreadInk.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if !s.detail.isEmpty {
                    Text(LocalizedStringKey(s.detail)).coreFont(size: ThreadText.ui - 1).foregroundStyle(ThreadInk.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !s.files.isEmpty { chips(s.files) }
                if running {
                    CoreWorkingBar().frame(maxWidth: .infinity).frame(height: 4).padding(.top, 4)
                }
                if editing == i { field("What should change in this step?") }
            }
            Spacer(minLength: 0)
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
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(running ? GlassInk.accent(paneAccent).opacity(0.12) : ThreadInk.raise, in: coreShape(10))
        .contentShape(coreShape(10))
        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Step \(i + 1): \(s.title)"
                + (state == .completed ? ", done" : running ? ", in progress" : ""))
    }
    @State private var hovered: Int?

    private func chips(_ files: [String]) -> some View {
        HStack(spacing: 6) {
            ForEach(files.prefix(5), id: \.self) { f in
                Text(f).coreFont(size: ThreadText.meta, design: .monospaced).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(ThreadInk.ink2)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(ThreadInk.well, in: coreShape(6))
            }
            if files.count > 5 {
                Text("+\(files.count - 5)").coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3)
            }
        }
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
                    .buttonStyle(CoreButtonStyle(.plain, size: .medium))
            } else {
                Button("Change Plan…", action: a.change)
                    .buttonStyle(CoreButtonStyle(.plain, size: .medium)).environment(\.coreKeycap, "⇧⌘⏎")
                    .help("Write what to change in the plan (⇧⌘⏎)")
            }
            Spacer(minLength: 0)
            Button("Ask About It", action: a.ask)
                .buttonStyle(CoreButtonStyle(.secondary, size: .medium))
                .help("Ask the AI about the plan before it starts")
            Button("Start", action: a.goAhead)
                .buttonStyle(CoreButtonStyle(.prominent, size: .medium)).environment(\.coreKeycap, "⌘⏎")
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
