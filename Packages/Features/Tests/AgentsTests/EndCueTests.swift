import CoreUI
import Foundation
import Testing

@testable import Agents

/// One card per end reason, each with a plain sentence and one primary action (AI Sessions v5).
@MainActor
struct EndCueTests {
    private func session(
        _ state: SessionState = .ended, _ outcome: SessionOutcome? = nil, reason: String? = nil
    ) -> AgentSessionInfo {
        AgentSessionInfo(
            id: "as_1", runner: "r", harness: "claude", state: state, outcome: outcome, outcomeReason: reason,
            createdAt: .now, updatedAt: .now)
    }
    private func cue(_ s: AgentSessionInfo, files: Int = 0, compact: Bool = false) -> EndCue {
        EndCue.of(s, runner: "linux-01", files: files, seconds: 252, canCompact: compact)!
    }

    @Test func aLiveOrIdleEndedSessionHasNoEndCard() {
        #expect(EndCue.of(session(.running), runner: "r") == nil)
        #expect(EndCue.of(session(.waiting), runner: "r") == nil)
        // An idle end has a card with no buttons: you just type to continue.
        let idle = EndCue.of(session(.ended, .succeeded, reason: "idle_timeout"), runner: "r")
        #expect(idle?.actions.isEmpty == true && idle?.title == "Ended while idle")
    }

    @Test func eachReasonHasOnePrimaryAction() {
        let all: [EndCue] = [
            cue(session(.ended, .succeeded)), cue(session(.ended, .succeeded), files: 2),
            cue(session(.ended, .failed)), cue(session(.ended, .cancelled)), cue(session(.ended, .tokenCap)),
            cue(session(.ended, .stalled)), cue(session(.lost, .lost)),
            cue(session(.ended, .cancelled, reason: "budget")),
            cue(session(.ended)),
        ]
        for c in all {
            #expect(c.actions.filter(\.primary).count == 1, "\(c.title)")
            #expect(!c.text.isEmpty && !c.title.isEmpty)
        }
    }

    @Test func succeededSaysWhatItDidAndOffersTheReview() {
        let c = cue(session(.ended, .succeeded), files: 2)
        #expect(c.title == "Done")
        #expect(c.text.contains("Worked for 4 min 12 s") && c.text.contains("2 files changed"))
        #expect(c.actions.first?.act == .showChanges && c.actions.first?.primary == true)
        #expect(cue(session(.ended, .succeeded)).actions.first?.act == .startAgain)
    }

    @Test func failedCancelledStalledMapToTheirActions() {
        // Try Again continues the same AI session (2026-12-03), it does not open a new one.
        let failed = cue(session(.ended, .failed)).actions.first
        #expect(failed?.label == "Try Again" && failed?.act == .recover)
        #expect(cue(session(.ended, .cancelled)).title == "Stopped by you")
        #expect(cue(session(.ended, .stalled)).actions.first?.act == .openTerminal)
    }

    @Test func budgetRaisesTheBudgetAndTheCapContinues() {
        let b = cue(session(.ended, .cancelled, reason: "budget exceeded"))
        #expect(b.title == "Reached the budget" && b.actions.first?.act == .raiseBudget)
        // A cap is not a full conversation (2026-12-03): Continue resumes the same AI session.
        let cap = cue(session(.ended, .tokenCap))
        #expect(cap.title == "Reached its token limit" && !cap.title.contains("full"))
        #expect(cap.actions.first?.act == .recover && cap.actions.first?.label == "Continue")
        #expect(cap.actions.first?.why == nil)
    }

    @Test func lostRecoversAndSaysWhyMovingIsOff() {
        let c = cue(session(.lost))
        #expect(c.title == "Lost contact with linux-01")
        #expect(c.actions.first?.act == .recover && c.actions.first?.why == nil)
        #expect(c.actions.last?.act == .move && c.actions.last?.why == EndCue.noMoveRoute)
    }

    @Test func titlesAreSentenceCaseAndNeverSayAgent() {
        #expect(SessionNotices.title("Waiting for an account") == "Waiting for an account")
        #expect(SessionNotices.title("Reconnecting") == "Reconnecting to Core…")
        let c = cue(session(.ended, .failed))
        #expect(!(c.title + c.text).lowercased().contains("agent"))
    }

    /// The excerpt is the failure the session stopped on, never an older one the AI got past.
    @Test func theExcerptIsOnlyTheFailureItStoppedOn() {
        func e(_ n: Int64, _ k: EntryKind) -> TranscriptEntry { TranscriptEntry(seq: n, at: .now, kind: k) }
        let failed = EntryKind.toolDone(
            id: "t", name: "Bash", summary: "s", ok: false, exitCode: 1,
            output: "<tool_use_error>Blocked: sleep 60</tool_use_error>", durationMs: nil)
        #expect(
            TranscriptView.failedExcerpt([e(1, failed), e(2, .ended(kind: "failed", reason: nil))])
                == "Blocked: sleep 60")
        let later = [e(1, failed), e(2, .interrupted(reason: "runner")), e(3, .ended(kind: "failed", reason: nil))]
        #expect(TranscriptView.failedExcerpt(later) == nil)
        #expect(TranscriptView.failedExcerpt([e(1, failed), e(2, .assistant("fixed it"))]) == nil)
    }
}
