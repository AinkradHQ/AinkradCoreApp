import AppKit
import CoreUI
import SwiftUI

/// What waits on you, pinned above the composer with its timer (Ahmed, 2026-11-15): never scrolled out of sight. Answered
/// or expired, a request leaves here and stays in the transcript as history. Rechecked every second for expiry.
struct PinnedApprovals: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var pendingIDs: [String] {
        (model.transcripts[session.id]?.approvalList ?? []).filter {
            $0.status(now: Date(), sessionOver: session.over) == .pending
        }.map(\.id)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let pending = (model.transcripts[session.id]?.approvalList ?? [])
                .filter { $0.status(now: ctx.date, sessionOver: session.over) == .pending }
            if !pending.isEmpty {
                VStack(alignment: .trailing, spacing: Space.s2) {
                    // One card at a time: the rest wait behind it, so a pile never pushes the conversation out of view.
                    if pending.count > 1 {
                        Button(action: { model.openInbox() }) {
                            Text("\(pending.count - 1) more waiting").coreFont(size: MacTextSize.meta)
                        }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small))
                        .help("Open the Approvals window to answer them all")
                    }
                    if let first = pending.first { ApprovalEntryCard(model: model, request: first, floating: true) }
                }
                .padding(.bottom, Space.s2)
                // It rises out of the message field (8 pt, from 98%), and fades away once answered.
                .transition(
                    .asymmetric(
                        insertion: reduce
                            ? .opacity
                            : .opacity.combined(with: .offset(y: 8)).combined(
                                with: .scale(scale: 0.98, anchor: .bottom)),
                        removal: .opacity))
            }
        }
        .animation(Motion.calm(Motion.out(0.24), reduce), value: pendingIDs)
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
