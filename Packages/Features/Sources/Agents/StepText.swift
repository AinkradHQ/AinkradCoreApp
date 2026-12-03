import Foundation

/// A tool step's summary that carries the AI's own words for it (Claude Code's `description`, "List the repos and their
/// git status") before the command: `words` + U+001F + `target`. The step line shows the words; the command opens on click.
/// Every other summary is the target alone.
enum StepText {
    static let mark: Character = "\u{1F}"

    static func pack(words: String, target: String) -> String { words + String(mark) + target }

    /// The AI's words for the step, if it gave any.
    static func words(_ summary: String) -> String? {
        guard let i = summary.firstIndex(of: mark) else { return nil }
        return String(summary[..<i])
    }

    /// The command or path the step acted on.
    static func target(_ summary: String) -> String {
        guard let i = summary.firstIndex(of: mark) else { return summary }
        return String(summary[summary.index(after: i)...])
    }
}
