import CoreUI
import Foundation
import Testing

@testable import Agents

/// Long-session bench (QA plan L4): a 2,000-entry conversation streamed in one entry at a time, then every pass a redraw
/// runs, plus 150 sessions through the sidebar and the ⌘J palette. Budgets are loose (a Debug build on a busy Mac); they
/// catch an n × n slip, not a few percent.
@MainActor
struct LongSessionTests {
    private func t(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: s) }

    private func entries(_ n: Int) -> [TranscriptEntry] {
        (1...n).map { i in
            let kind: EntryKind =
                switch i % 8 {
                case 0: .user("Next step \(i): add a rate limit to the login route")
                case 1: .assistant("Reading how the module mounts its routes, pass \(i).")
                case 2: .toolUse(id: "t\(i)", name: "Read", summary: "crates/citadel/src/routes.rs")
                case 3: .toolResult(id: "t\(i - 1)", name: "Read", ok: true, exitCode: nil, output: "180 lines", durationMs: 90)
                case 4: .toolUse(id: "b\(i)", name: "Bash", summary: "cargo test -p citadel")
                case 5: .toolResult(id: "b\(i - 1)", name: "Bash", ok: i % 3 != 0, exitCode: 0, output: "ok", durationMs: 900)
                case 6: .assistant("Two handlers still return 500 instead of 409. Fixing them.")
                default: .turnEnded(costMicros: Int64(i) * 1_000, tokens: Int64(i) * 10)
                }
            return TranscriptEntry(seq: Int64(i), at: t(TimeInterval(i)), kind: kind)
        }
    }

    private func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1e3 }

    @Test func twoThousandEntriesStreamAndRedrawWithinBudget() {
        let all = entries(2_000)
        let store = TranscriptStore(sessionID: "as_long")
        let clock = ContinuousClock()

        let stream = clock.measure { for e in all { _ = store.append([e]) } }
        #expect(store.entries.count > 1_000)  // tool results fold into their calls

        let redraw = clock.measure {
            for _ in 0..<10 {
                let es = store.entries
                _ = ConversationWords.turns(es, counted: true)
                _ = TranscriptView.latest(es)
                let items = TranscriptItem.items(TranscriptView.visible(es))
                _ = ColumnRow.rows(items) { _, _ in false }
                _ = TurnStrip.turns(es, running: true)
                _ = ActivityCard.turns(es)
            }
        }
        print("long-session: stream 2,000 = \(ms(stream)) ms, one redraw pass = \(ms(redraw) / 10) ms")
        #expect(stream < .seconds(3))
        #expect(redraw / 10 < .milliseconds(150))
    }

    @Test func manySessionsGroupAndSearchWithinBudget() {
        let states: [SessionState] = [.running, .waiting, .ended, .lost]
        let sessions = (0..<150).map { (i: Int) -> AgentSessionInfo in
            AgentSessionInfo(
                id: "as_\(i)", runner: "r", harness: i % 2 == 0 ? "claude" : "codex",
                state: states[i % 4], createdAt: t(0), updatedAt: t(TimeInterval(i)),
                project: nil, projectID: i % 5 == 0 ? nil : Int64(i % 12))
        }
        let names = Dictionary(uniqueKeysWithValues: (0..<12).map { (Int64($0), "Project \($0)") })
        let palette = sessions.map {
            PaletteSession(id: $0.id, title: "Add a rate limit \($0.id)", project: "Orbit", status: "Running", tone: .run, updatedAt: $0.updatedAt)
        }
        let transcripts = (0..<10).map { PaletteTranscript(id: "as_\($0)", title: "S\($0)", entries: entries(2_000)) }
        let clock = ContinuousClock()
        let group = clock.measure {
            for _ in 0..<10 { _ = SidebarGroups.byProject(sessions, names: names, needsYou: ["as_1", "as_5"]) }
        }
        let search = clock.measure {
            for q in ["r", "ra", "rat", "rate"] { _ = CommandPalette.items(q, sessions: palette, transcripts: transcripts) }
        }
        print("long-session: group 150 = \(ms(group) / 10) ms, palette keystroke over 10 × 2,000 = \(ms(search) / 4) ms")
        #expect(group / 10 < .milliseconds(30))
        #expect(search / 4 < .milliseconds(150))
    }
}
