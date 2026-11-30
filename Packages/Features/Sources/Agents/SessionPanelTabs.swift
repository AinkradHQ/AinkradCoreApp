import CoreUI
import SwiftUI

/// The side pane's five tabs, in the mockup's order: Review, Files, Terminal, Plan, Tasks. `context` is the pane's sixth view
/// (Context and cost, from /context or /cost); it has no tab. The chosen tab is remembered.
enum PanelTab: String, CaseIterable, Sendable {
    case review, files, terminal, plan, tasks, context

    static var allCases: [PanelTab] { [.review, .files, .terminal, .plan, .tasks] }
    /// What the Changes tab was called before v6.
    static var changes: PanelTab { .review }

    var title: String {
        switch self {
        case .review: "Review"
        case .files: "Files"
        case .terminal: "Terminal"
        case .plan: "Plan"
        case .tasks: "Tasks"
        case .context: "Context and Cost"
        }
    }

    /// ⌥⌘1 to ⌥⌘5, in tab order.
    var key: String { Self.allCases.firstIndex(of: self).map { "⌥⌘" + String($0 + 1) } ?? "" }
}

/// The todo list as rows: done struck through, the current one outlined in the accent, the rest open boxes.
struct TodoRows: View {
    @Environment(\.coreAccent) private var paneAccent
    let items: [TodoItem]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Image(systemName: t.status == .completed ? "checkmark.square.fill" : "square")
                        .foregroundStyle(
                            t.status == .inProgress ? GlassInk.accent(paneAccent) : SessionInk.text2
                        )
                        .frame(width: Space.s4)
                    Text(t.text).strikethrough(t.status == .completed)
                        .foregroundStyle(t.status == .completed ? SessionInk.text2 : SessionInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .coreFont(size: MacTextSize.body)
                .accessibilityElement(children: .combine)
                .accessibilityValue(t.status == .inProgress ? "In progress" : "")
            }
        }
    }
}

/// The todo strip above the composer: one line with the step in progress and "3 of 5"; it opens upward to the whole list.
/// It shows only while the agent keeps a todo list that is not finished. Under Reduce Motion it opens without sliding.
struct TodoStrip: View {
    let items: [TodoItem]
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// The newest to-do list in the transcript.
    static func latest(_ entries: [TranscriptEntry]) -> [TodoItem]? {
        for e in entries.reversed() { if case .toolTodos(_, let items) = e.kind, !items.isEmpty { return items } }
        return nil
    }

    /// The newest list, or nil when there is none or every item is done (a finished list is history, not a strip).
    static func items(_ entries: [TranscriptEntry]) -> [TodoItem]? {
        guard let list = TodoStrip.latest(entries), list.contains(where: { $0.status != .completed }) else {
            return nil
        }
        return list
    }

    var body: some View {
        let done = items.filter { $0.status == .completed }.count
        let now = items.first { $0.status == .inProgress } ?? items.first { $0.status == .pending }
        VStack(alignment: .leading, spacing: 0) {
            if open {
                TodoRows(items: items).padding([.horizontal, .top], Space.s3).padding(.bottom, Space.s2)
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: Space.s1)))
            }
            Button {
                withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { open.toggle() }
            } label: {
                HStack(spacing: Space.s2) {
                    Image(systemName: "checklist").foregroundStyle(SessionInk.text2).frame(width: Space.s4)
                    Text(now?.text ?? "All steps done").coreFont(size: MacTextSize.body).lineLimit(1)
                        .truncationMode(.tail).foregroundStyle(SessionInk.text)
                    Spacer(minLength: Space.s2)
                    Text("\(done) of \(items.count)").coreFont(size: MacTextSize.meta).monospacedDigit()
                        .foregroundStyle(SessionInk.text2)
                    Image(systemName: "chevron.up").coreFont(size: MacTextSize.meta, weight: .semibold)
                        .foregroundStyle(SessionInk.text2).rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg).contentShape(Rectangle())
            }
            .buttonStyle(CoreQuietPressStyle(radius: Radius.row, scale: 0.99, hoverFill: true))
            .help(open ? "Fold the list" : "Show every step")
            .accessibilityLabel("Steps: \(done) of \(items.count) done")
        }
        .background(SessionInk.row, in: coreShape(Radius.row))
    }
}

/// The Plan tab: the plan card (progress and steps), the plan the AI proposed, then the Helpers card.
struct PlanTab: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            let plan = entries.reversed().compactMap { e -> String? in
                if case .plan(_, let t) = e.kind { return t }
                return nil
            }.first
            let todos = TodoStrip.latest(entries)
            if plan == nil && todos == nil {
                Text("No plan yet. Switch to Plan mode (⇧⇥) and the AI writes one before it edits anything.")
                    .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
            }
            if let todos {
                let done = todos.filter { $0.status == .completed }.count
                VStack(alignment: .leading, spacing: Space.s3) {
                    HStack(spacing: Space.s2) {
                        Text("Plan").coreFont(size: MacTextSize.body, weight: .semibold)
                        Text("\(done) of \(todos.count) done").coreFont(size: MacTextSize.meta).monospacedDigit()
                            .foregroundStyle(SessionInk.text2)
                    }
                    CoreMeter(todos.isEmpty ? 0 : Double(done) / Double(todos.count), label: "Steps done")
                    TodoRows(items: todos)
                }
                .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
                .background(SessionInk.card, in: coreShape(Radius.cardMac))
            }
            if let plan { PlanCard(text: plan) }
            let helpers = SessionTask.helpers(entries)
            if !helpers.isEmpty { HelpersCard(tasks: helpers, over: session.over) }
        }
    }
}
