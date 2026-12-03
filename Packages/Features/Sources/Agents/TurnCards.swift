import CoreUI
import SwiftUI

/// Tool entries that stand on their own in the column instead of folding into the turn's run: the answered questions of
/// AskUserQuestion, and work left running in the background (a shell started with run_in_background, a Monitor).
enum TurnSpecial {
    static func isQuestion(_ name: String) -> Bool { name.lowercased() == "askuserquestion" }

    static func isMonitor(_ name: String) -> Bool { name.lowercased() == "monitor" }

    /// A shell the tool left running says so in its answer ("Command running in background with ID: …").
    static func isBackground(_ name: String, output: String) -> Bool {
        if isMonitor(name) { return true }
        guard ["bash", "shell"].contains(name.lowercased()) else { return false }
        let o = output.lowercased()
        return o.contains("in the background") || o.contains("in background") || o.contains("background with id")
    }

    /// True for the entries above: they never join a run.
    static func apart(_ kind: EntryKind) -> Bool {
        switch kind {
        case .toolUse(_, let name, _): isQuestion(name) || isMonitor(name)
        case .toolDone(_, let name, _, _, _, let output, _): isQuestion(name) || isBackground(name, output: output)
        case .toolResult(_, let name?, _, _, let output, _): isQuestion(name) || isBackground(name, output: output)
        default: false
        }
    }

    /// `"Where should it live?"="Redis", "How long?"="1 minute"` as question and answer pairs.
    static func answers(_ output: String) -> [(question: String, answer: String)] {
        guard let re = try? NSRegularExpression(pattern: #""([^"]+)"\s*=\s*"([^"]*)""#) else { return [] }
        return re.matches(in: output, range: NSRange(output.startIndex..., in: output)).compactMap { m in
            guard let q = Range(m.range(at: 1), in: output), let a = Range(m.range(at: 2), in: output) else { return nil }
            return (String(output[q]), String(output[a]))
        }
    }
}

/// Your answers to the AI's questions, kept in the conversation (`q-answered.png`): "You answered 3 questions" and a row each.
struct AnsweredQuestionsCard: View {
    let output: String
    let ok: Bool
    let at: Date

    var body: some View {
        let pairs = TurnSpecial.answers(output)
        if ok, !pairs.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text("You answered \(pairs.count) \(pairs.count == 1 ? "question" : "questions")")
                        .coreFont(size: ThreadText.ui, weight: .semibold)
                    Text(at.formatted(date: .omitted, time: .shortened)).coreFont(size: ThreadText.ui)
                        .foregroundStyle(ThreadInk.ink3)
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 2)
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 10) {
                        Text(p.question).foregroundStyle(ThreadInk.ink3).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: Space.s3)
                        Text(p.answer).foregroundStyle(ThreadInk.ink).lineLimit(2).multilineTextAlignment(.trailing)
                    }
                    .coreFont(size: ThreadText.ui).frame(minHeight: 28)
                }
            }
            .threadCard().textSelection(.enabled)
            .accessibilityElement(children: .combine)
        }
        // Not answered in the request: an answer from the question card goes as your message, shown right after.
    }
}

/// Work left running in the background: its command, how it stands, and the tail of its output (`background.png`). Stopping one
/// needs the Core, so Stop says so.
struct BackgroundCard: View {
    let name: String
    let summary: String
    let output: String

    private var monitor: Bool { TurnSpecial.isMonitor(name) }

    /// The last few lines of what it printed.
    static func tail(_ output: String, lines: Int = 4) -> String {
        output.split(separator: "\n", omittingEmptySubsequences: true).suffix(lines).joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: monitor ? "gauge.with.dots.needle.33percent" : "terminal")
                    .coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink2)
                Text(summary.isEmpty ? (monitor ? "Watching" : "Shell") : StepText.words(summary) ?? PathWords.short(StepText.target(summary)))
                    .coreFont(size: ThreadText.ui, weight: .semibold, design: monitor ? .default : .monospaced)
                    .lineLimit(1).truncationMode(.middle)
                Text(monitor ? "monitor · tells the AI when it changes" : "running in the background")
                    .coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink3).lineLimit(1)
                Spacer(minLength: Space.s2)
                Button("Stop") {}.buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(true)
                    .help("Stopping background work needs the Core's task routes (coming). Ask the AI to stop it.")
            }
            let tail = Self.tail(output)
            if !tail.isEmpty {
                Text(tail).coreFont(size: ThreadText.mono, design: .monospaced).foregroundStyle(ThreadInk.ink2)
                    .lineSpacing(3).codeWell().textSelection(.enabled)
            }
        }
        .threadCard()
        .accessibilityElement(children: .contain)
    }
}
