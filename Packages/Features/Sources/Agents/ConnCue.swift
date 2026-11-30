import CoreUI
import SwiftUI

/// CN5: an agent's call through a Core connection (the runner's typed tools, `github.get_issue`, `jira.create_issue`) as
/// one quiet line in the transcript; a refused one as a warning line with the way to allow it. Names only, never payloads.
struct ConnCue: View {
    @Environment(\.coreAccent) private var paneAccent
    let tool: String
    let summary: String
    /// nil while it runs.
    let ok: Bool?
    let why: String
    /// What the call answered with: a pull request it opened shows as a card.
    var output = ""
    var openConnections: (() -> Void)?

    nonisolated static let kinds = ["github": "GitHub", "jira": "Jira", "linear": "Linear", "slack": "Slack"]

    /// The service of a connection tool, or nil for any other tool.
    nonisolated static func kind(_ tool: String) -> String? {
        let p = tool.split(separator: ".", maxSplits: 1)
        return p.count == 2 ? kinds[p[0].lowercased()] : nil
    }

    /// `github.get_issue` + `#142` → `Get issue #142 with GitHub`.
    nonisolated static func line(_ tool: String, _ summary: String, done: Bool = false) -> String {
        let op =
            tool.split(separator: ".", maxSplits: 1).last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? tool
        var words = op.split(separator: " ").map(String.init)
        // Done reads in the past: "Got issue #142 from GitHub" (review 2026-11-16).
        if done, let v = words.first { words[0] = past(v) }
        let phrase = words.joined(separator: " ")
        let verb = phrase.prefix(1).uppercased() + phrase.dropFirst()
        let with = done && op.hasPrefix("get") ? "from" : "with"
        return "\(verb)\(summary.isEmpty ? "" : " \(summary)") \(with) \(kind(tool) ?? "a connection")"
    }

    /// Only the first letter: a provider's name keeps its capitals ("with GitHub", never "with github").
    nonisolated static func lowerFirst(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }

    /// The past tense of a connection verb: irregular ones by name, the rest with -ed.
    nonisolated static func past(_ verb: String) -> String {
        let irregular = ["get": "got", "read": "read", "send": "sent", "find": "found", "make": "made", "run": "ran"]
        if let p = irregular[verb.lowercased()] { return p }
        if verb.hasSuffix("e") { return verb + "d" }
        return verb + "ed"
    }

    var body: some View {
        if ok == false {
            // A refused call: a warning line with the way to allow it (amber means it needs you).
            ThreadNotice(
                symbol: "exclamationmark.triangle", tone: .warn,
                title: "Couldn't \(Self.lowerFirst(Self.line(tool, summary)))", text: why
            ) {
                if let openConnections {
                    Button("Allow in Connections", action: openConnections)
                        .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("Open Connections to allow this tool")
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                StepLine(
                    symbol: "link", verb: Self.kind(tool) ?? "Connection", target: Self.phrase(tool, summary, done: ok == true),
                    mono: false, help: Self.line(tool, summary, done: ok == true)
                ) {
                    if ok == nil { CoreWorkingBar(width: 44) } else { Text("via Connections") }
                }
                if let pr = PullRequestLink(output: output) { PullRequestCard(link: pr).padding(.leading, 24) }
            }
        }
    }

    /// `github.create_pull_request` + `#52` → `Created pull request #52` (no "with GitHub": the verb column says it).
    nonisolated static func phrase(_ tool: String, _ summary: String, done: Bool) -> String {
        let op = tool.split(separator: ".", maxSplits: 1).last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? tool
        var words = op.split(separator: " ").map(String.init)
        if done, let v = words.first { words[0] = past(v) }
        let phrase = words.joined(separator: " ")
        return phrase.prefix(1).uppercased() + phrase.dropFirst() + (summary.isEmpty ? "" : " \(summary)")
    }
}
