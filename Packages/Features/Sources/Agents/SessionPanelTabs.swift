import CoreUI
import SwiftUI

/// The side pane's five tabs, in the mockup's order: Review, Files, Terminal, Plan, Tasks. `context` is the pane's sixth view
/// (Context and cost, from /context or /cost); it has no tab. The chosen tab is remembered.
enum PanelTab: String, CaseIterable, Sendable {
    case overview, review, files, terminal, plan, tasks

    /// The tabs shown (v7, 2026-12-01). Plan, Tasks, context and cost live in Overview; the whole Tasks list still opens as a
    /// view of its own from it, with no tab.
    static var allCases: [PanelTab] { [.overview, .review, .files, .terminal] }
    /// What the Changes tab was called before v6.
    static var changes: PanelTab { .review }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .review: "Changes"
        case .files: "Files"
        case .terminal: "Terminal"
        case .plan: "Plan"
        case .tasks: "Tasks"
        }
    }

    /// The tab that shows it: Plan is part of Overview, and Tasks lights Overview while open.
    var shownAs: PanelTab { Self.allCases.contains(self) ? self : .overview }

    /// ⌥⌘1 to ⌥⌘4, in tab order.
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
