import Foundation

/// The Markdown of a transcript: your messages, the answers and one line per tool step. Tool outputs are left out, so a secret a
/// command printed never reaches the clipboard. Pure, so it is tested without a window.
enum TranscriptMarkdown {
    static func export(_ entries: [TranscriptEntry], title: String) -> String {
        "# \(title)\n\n" + body(entries)
    }

    /// One turn: from just after the previous turn's end up to the end at `seq`.
    static func turn(_ entries: [TranscriptEntry], endingAt seq: Int64) -> String {
        var slice: [TranscriptEntry] = []
        for e in entries where e.seq <= seq {
            if case .turnEnded = e.kind, e.seq < seq { slice = [] } else { slice.append(e) }
        }
        return body(slice)
    }

    private static func body(_ entries: [TranscriptEntry]) -> String {
        var blocks: [String] = []
        var steps: [String] = []
        func flush() {
            if !steps.isEmpty { blocks.append(steps.joined(separator: "\n")) }
            steps = []
        }
        for e in entries {
            switch e.kind {
            case .user(let t):
                flush()
                blocks.append("**You**\n\n" + t)
            case .assistant(let t):
                flush()
                blocks.append(t)
            case .plan(_, let t):
                flush()
                blocks.append("**Plan**\n\n" + t)
            case .toolUse(_, let name, let summary), .toolDone(_, let name, let summary, _, _, _, _):
                steps.append(step(name, StepText.target(summary)))
            case .toolEdit(_, let name, let path, _, _, _, _): steps.append(step(name, path))
            case .subAgent(_, let type, let task, _, _, _, _): steps.append("- Sub-agent (\(type)): \(task)")
            default: break
            }
        }
        flush()
        return blocks.joined(separator: "\n\n") + "\n"
    }

    private static func step(_ name: String, _ summary: String) -> String {
        let words = [ToolCard.verb(name), summary].filter { !$0.isEmpty }.joined(separator: " ")
        return "- " + (words.split(separator: "\n").first.map(String.init) ?? "")
    }
}

/// The line after a finished turn: "31 s · $0.46 · 12K tokens".
enum TurnFooter {
    static func words(seconds: Int?, cost: Int64?, tokens: Int64?) -> String {
        let parts = [
            seconds.map { ConversationWords.took($0) }, AgentWords.cost(cost),
            tokens.flatMap { $0 > 0 ? "\(AgentWords.tokens($0)) tokens" : nil },
        ].compactMap { $0 }
        return parts.isEmpty ? "Turn done" : parts.joined(separator: " · ")
    }
}

/// The chips above the composer once a turn has finished: a fixed set, chosen from facts about the session.
struct FollowUp: Equatable, Identifiable {
    let id: SessionShortcut
    let title: String
    /// What goes into the message field (it is not sent).
    let prompt: String
}

enum FollowUps {
    /// Nothing while a turn runs, or when the conversation does not end on a finished turn.
    static func chips(entries: [TranscriptEntry], idle: Bool, filesChanged: Int, branch: String?) -> [FollowUp] {
        guard idle, let last = entries.last(where: { $0.kind != .hidden }),
            case .turnEnded = last.kind
        else { return [] }
        var out: [FollowUp] = []
        let keys: [SessionShortcut] = [.followUp1, .followUp2, .followUp3]
        func add(_ title: String, _ prompt: String) {
            out.append(FollowUp(id: keys[out.count], title: title, prompt: prompt))
        }
        if filesChanged > 0, let b = branch, !b.isEmpty {
            add("Open a PR for This Branch", "Open a pull request for the branch \(b).")
        }
        if filesChanged > 0 { add("Commit These Changes", "Commit these changes with a clear message.") }
        add("Explain the Change", "Explain what you changed and why, in plain words.")
        return out
    }
}

/// The header's cost chip: "$1.46 · 88K of 200K".
enum HeaderWords {
    static func costChip(cost: String?, used: Int64?, window: Int64) -> String? {
        let context = used.flatMap { $0 > 0 ? "\(AgentWords.tokens($0)) of \(AgentWords.tokens(window))" : nil }
        let parts = [cost, context].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
