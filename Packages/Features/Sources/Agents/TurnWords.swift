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
        // The AI's own offers for this answer (the Core asks for them at start); the facts below only when it gave none.
        let answer = entries.last { if case .assistant = $0.kind { true } else { false } }
        if case .assistant(let text) = answer?.kind {
            for offer in NextLine.offers(text) { add(offer, offer) }
            if !out.isEmpty { return out }
        }
        if filesChanged > 0, let b = branch, !b.isEmpty {
            add("Open a PR for This Branch", "Open a pull request for the branch \(b).")
        }
        if filesChanged > 0 { add("Commit These Changes", "Commit these changes with a clear message.") }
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

/// The line an answer ends with to offer the person's likely next messages: `<!-- next: Run the tests | Open a PR -->`
/// (the Core asks every person's session for it, 2026-12-02). Hidden wherever the answer is drawn; read for the chips.
enum NextLine {
    static let mark = "<!-- next:"

    /// The line's range, only when it ends the text (closed, or still being written).
    private static func range(_ t: String) -> Range<String.Index>? {
        guard let r = t.range(of: mark, options: .backwards) else { return nil }
        guard let close = t.range(of: "-->", range: r.upperBound..<t.endIndex) else { return r.lowerBound..<t.endIndex }
        return t[close.upperBound...].allSatisfy(\.isWhitespace) ? r.lowerBound..<t.endIndex : nil
    }

    /// The text without the line, and without the blank space before it. Step lines go too (`StepMark`).
    static func strip(_ t: String) -> String {
        let t = StepMark.strip(t)
        guard let r = range(t) else { return t }
        var out = t[..<r.lowerBound]
        while out.last?.isWhitespace == true { out.removeLast() }
        return String(out)
    }

    /// The offers, at most three, once the line is closed.
    static func offers(_ t: String) -> [String] {
        guard let r = range(t), let close = t.range(of: "-->", range: r.lowerBound..<t.endIndex) else { return [] }
        let inside = t[t.index(r.lowerBound, offsetBy: mark.count)..<close.lowerBound]
        return Array(
            inside.split(separator: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.count <= 60 }.prefix(3))
    }
}

/// The lines an AI writes while it builds a plan (Core orientation, 2026-12-03): `<!-- step: 2 -->` as it starts step 2,
/// `<!-- step: done -->` after the last. They tick the plan card off whatever task tool the harness has, and never show.
enum StepMark: Equatable {
    case step(Int)
    case done

    nonisolated(unsafe) private static let line = /<!--\s*step:\s*(\d+|done)\s*-->/

    /// Every mark in `t`, in order.
    static func marks(_ t: String) -> [StepMark] {
        guard t.contains("<!--") else { return [] }
        return t.matches(of: line).compactMap { m in
            m.output.1 == "done" ? .done : Int(m.output.1).map { .step($0) }
        }
    }

    /// `t` without its marks, and without the blank lines they leave.
    static func strip(_ t: String) -> String {
        guard t.contains("<!--") else { return t }
        let out = t.replacing(line, with: "")
        return out.replacing(/\n{3,}/, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The steps of a plan of `count` steps once `mark` is the newest: earlier ones done, that one running, the rest to do.
    static func todos(_ steps: [String], _ mark: StepMark) -> [TodoItem] {
        steps.enumerated().map { i, title in
            switch mark {
            case .done: TodoItem(text: title, status: .completed)
            case .step(let n):
                TodoItem(text: title, status: i + 1 < n ? .completed : i + 1 == n ? .inProgress : .pending)
            }
        }
    }
}
