import CoreUI
import SwiftUI

/// The words of the conversation screen (ui-fixes ai-session-conversation): quiet centred event lines in sentence case, the
/// one notice above the transcript, and the composer's placeholder. Pure, so the copy is tested.
enum ConversationWords {
    /// An event line: "Started on Oracle", "Ended: finished", "Interrupted: …". Nil for entries that are not events.
    static func event(_ kind: EntryKind, runner: String) -> String? {
        switch kind {
        case .started(_, let resumed): resumed ? "Woke up on \(runner)" : "Started on \(runner)"
        case .interrupted(let reason):
            "Interrupted" + (reason.isEmpty ? "" : ": \(AgentWords.reasonWords(reason))")
        case .gap(let from, let to): "Entries \(from) to \(to) were not kept"
        case .ended(let kind, let reason):
            {
                let budget =
                    kind == "budget" || (kind == "cancelled" && reason?.lowercased().contains("budget") == true)
                let why = budget ? nil : reason.flatMap { $0.isEmpty ? nil : AgentWords.reasonWords($0) }
                return AgentWords.endedWords(budget ? "budget" : kind) + (why.map { " · \($0)" } ?? "")
            }()
        case .note("mode_changed", let detail): detail.isEmpty ? "Mode changed" : "Switched to \(detail)"
        case .note(let type, let detail): detail.isEmpty ? words(type) : "\(words(type)): \(detail)"
        default: nil
        }
    }

    /// `approval_escalated` → `Approval escalated`.
    static func words(_ code: String) -> String {
        let w = code.replacingOccurrences(of: "_", with: " ")
        return w.prefix(1).uppercased() + w.dropFirst()
    }

    /// One finished turn: its number and how long it took, from your message to the turn's end (nil without a message).
    /// `counted` is false when earlier turns are not loaded: the number is then only a place in the window, so it is not shown.
    struct Turn: Equatable {
        let number: Int
        let seconds: Int?
        var counted = true
    }

    /// When the turn in flight began: your message after the last finished turn (F-30/U-30). Nil when it is not in the window.
    static func turnStart(_ entries: [TranscriptEntry]) -> Date? {
        var start: Date?
        for e in entries.reversed() {
            switch e.kind {
            case .turnEnded: return start
            case .user: start = e.at
            default: break
            }
        }
        return start
    }

    /// Every `turnEnded` entry's turn, by seq, in one pass. The time is worked out from the entries' own timestamps.
    static func turns(_ entries: [TranscriptEntry], counted: Bool = true) -> [Int64: Turn] {
        var out: [Int64: Turn] = [:]
        var n = 0
        var asked: Date?
        for e in entries {
            switch e.kind {
            case .user: if asked == nil { asked = e.at }
            case .turnEnded:
                n += 1
                out[e.seq] = Turn(
                    number: n, seconds: asked.map { max(0, Int(e.at.timeIntervalSince($0).rounded())) },
                    counted: counted)
                asked = nil
            default: break
            }
        }
        return out
    }

    /// "41 s", "2 min 5 s".
    static func took(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min" + (seconds % 60 == 0 ? "" : " \(seconds % 60) s")
    }

    /// The Context card: how full the window is and its line. The usage figure counts every turn, so it can pass the
    /// window; then the meter stays full and the line says so instead of "500k of 200k".
    static func context(used: Int64, window: Int64) -> (fill: Double, text: String) {
        let w = max(window, 1)
        guard used > w else {
            return (Double(max(used, 0)) / Double(w), "\(AgentWords.tokens(used)) of \(AgentWords.tokens(w)) tokens")
        }
        return (1, "\(AgentWords.tokens(used)) used, more than the \(AgentWords.tokens(w)) window")
    }

    /// "Turn 1 done · 41 s · $0.04" (ui-fixes mockup); the time of day is added by the line, the tokens go in its tooltip.
    static func turn(_ turn: Turn?, cost: Int64?) -> [String] {
        [
            turn.flatMap { $0.counted ? "Turn \($0.number) done" : nil } ?? "Turn done", turn?.seconds.map(took),
            AgentWords.cost(cost),
        ].compactMap { $0 }
    }

    /// The one notice above the transcript, most urgent first (audit: one notice at a time). Lost carries Resume.
    struct Banner: Equatable {
        let symbol: String
        let tone: Tone
        let title: String
        let text: String
        var resume = false
    }

    static func banner(_ s: AgentSessionInfo, runner: String, reconnecting: Bool, notice: InlineNotice?) -> Banner? {
        // Lost first: it is the only notice that carries Resume, so nothing may hide it.
        if s.state == .lost {
            return Banner(
                symbol: "wifi.exclamationmark", tone: .fail, title: "Session lost",
                text: "\(runner) dropped it. The transcript is kept.", resume: true)
        }
        if reconnecting {
            return Banner(
                symbol: "arrow.triangle.2.circlepath", tone: .warn, title: "Reconnecting",
                text: "It resumes from where it left off.")
        }
        if let n = notice { return Banner(symbol: n.symbol, tone: n.tone, title: n.title, text: n.detail) }
        if s.idleEnded {
            return Banner(
                symbol: "moon.zzz", tone: .queue, title: "Ended (idle)",
                text: "Send a message to continue in the same conversation.")
        }
        if s.keepsOpen == false && !s.over {
            return Banner(
                symbol: "info.square", tone: .warn, title: "One answer, then it ends",
                text: "\(runner) runs an older version. Update the runner for live AI sessions.")
        }
        if let raw = s.state.unknownRaw {
            return Banner(
                symbol: "questionmark.square", tone: .queue, title: raw, text: "This state is newer than this app.")
        }
        return nil
    }

    static func placeholder(_ s: AgentSessionInfo) -> String {
        let tool = AgentWords.toolName(s.harness)
        switch s.state {
        case .running: return "Type to queue a message for after this turn"
        case .waiting: return "Message \(tool)"
        case .starting: return "Starting. You can type now; it is sent when the session is up."
        case .interrupted: return "Resuming. You can type now."
        case .ended where s.idleEnded: return "Send a message to continue"
        case .ended: return "This AI session ended. Start again opens a new one with the same first message."
        default: return "Send a message to bring it back"
        }
    }

    /// Recent places to start in, newest first, one per project: the empty session's "Or start in a project".
    struct Place: Equatable, Identifiable {
        let project: String
        let branch: String?
        let runner: String
        var id: String { project }
    }

    static func recentPlaces(_ sessions: [AgentSessionInfo], limit: Int = 3) -> [Place] {
        var seen = Set<String>()
        var out: [Place] = []
        for s in sessions.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            guard let p = s.project, !p.isEmpty, seen.insert(p).inserted else { continue }
            out.append(Place(project: p, branch: s.branch, runner: s.runner))
            if out.count == limit { break }
        }
        return out
    }
}
