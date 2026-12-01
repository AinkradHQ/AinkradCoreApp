import AppKit
import CoreUI
import SwiftUI

extension AgentsModel {
    /// What waits on you in a session, newest first as the transcript lists it; expired and answered ones are history.
    func pendingApprovals(_ s: AgentSessionInfo, now: Date = Date()) -> [ApprovalRequest] {
        (transcripts[s.id]?.approvalList ?? []).filter { $0.status(now: now, sessionOver: s.over) == .pending }
    }
}

/// What waits on you, inside the composer box above the field (v6): an approval, or a question from the AI session. One at a
/// time; the rest wait behind it ("N more waiting in Needs You"). Answered or expired, a request leaves here and stays in the
/// transcript as history. Rechecked every second for expiry.
struct PinnedApprovals: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @Binding var question: QuestionState
    /// What is typed in the field (the "Other" answer).
    let typed: String
    let answer: (ApprovalRequest, String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let pending = model.pendingApprovals(session, now: ctx.date)
            if let first = pending.first {
                Group {
                    if let qs = AgentQuestion.parse(first) {
                        BoxQuestion(
                            who: AgentWords.harnessName(session.harness), questions: qs, state: $question, typed: typed
                        ) { answer(first, question.message(qs, typed: typed)) }
                    } else {
                        BoxApproval(model: model, request: first, more: pending.count - 1)
                    }
                }
                .id(first.key)
                .padding(.bottom, Space.s1)
                // It rises out of the message field (8 pt, from 98%), and fades away once answered.
                .transition(
                    .asymmetric(
                        insertion: reduce
                            ? .opacity
                            : .opacity.combined(with: .offset(y: 8)).combined(with: .scale(scale: 0.98, anchor: .bottom)),
                        removal: .opacity))
            }
        }
        .animation(Motion.calm(Motion.out(0.24), reduce), value: model.pendingApprovals(session).map(\.id))
    }
}

/// Whether a click should hand the cursor back to the message field: not when the field has it already, not when another
/// text field took it (find bar, a comment), and not when words are selected to copy.
public enum ComposerFocus {
    /// Debug counts for the self-test: clicks seen, and clicks this pane acted on.
    nonisolated(unsafe) public static var clicks = 0
    nonisolated(unsafe) public static var handled = 0

    @MainActor static func shouldReturn(_ responder: NSResponder?) -> Bool {
        guard let tv = responder as? NSTextView else { return true }
        if tv is KeyTextView { return false }
        if tv.isEditable || tv.isFieldEditor { return false }
        return tv.selectedRange().length == 0
    }
}
