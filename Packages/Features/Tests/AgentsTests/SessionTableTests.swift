import Foundation
import Testing

@testable import Agents

/// The All AI Sessions table's pure parts: which columns fit, the order, the words and the footer sums.
struct SessionTableTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(
        _ id: String, harness: String = "claude", cost: Int64? = nil, start: TimeInterval = 0, end: TimeInterval = 0
    ) -> AgentSessionInfo {
        AgentSessionInfo(
            id: id, runner: "r", harness: harness, state: .ended, outcome: .succeeded,
            createdAt: now.addingTimeInterval(-start), updatedAt: now.addingTimeInterval(-end),
            usage: cost.map { AgentUsageInfo(input: 1, output: 1, costMicros: $0) }, project: nil, projectID: nil)
    }

    @Test func columnsDropFromTheRight() {
        #expect(SessionTable.visible(width: 2000) == [.tool, .runner, .time, .started])
        let base = SessionTable.titleMin + SessionTable.project + SessionTable.state + SessionTable.cost
            + SessionTable.gap * 3
        #expect(SessionTable.visible(width: base) == [])
        let toolOnly = base + SessionTable.width(.tool) + SessionTable.gap
        #expect(SessionTable.visible(width: toolOnly) == [.tool])
        // Runner does not fit: Time and Started never show without it.
        #expect(SessionTable.visible(width: toolOnly + SessionTable.width(.time) + SessionTable.gap) == [.tool])
    }

    @Test func needsYouSortsFirstThenNewest() {
        let rows = [session("old", end: 900), session("new", end: 10), session("ask", end: 5000)]
        #expect(SessionTable.ordered(rows, needsYou: ["ask"]).map(\.id) == ["ask", "new", "old"])
    }

    @Test func durationWords() {
        #expect(SessionTable.duration(session("a", start: 252, end: 0), now: now) == "4m 12s")
        #expect(SessionTable.duration(session("a", start: 720, end: 0), now: now) == "12m")
        #expect(SessionTable.duration(session("a", start: 41, end: 0), now: now) == "41s")
        #expect(SessionTable.duration(session("a", start: 3900, end: 0), now: now) == "1h 05m")
    }

    @Test func startedWords() {
        #expect(SessionTable.started(now.addingTimeInterval(-10), now: now) == "Now")
        #expect(SessionTable.started(now.addingTimeInterval(-180), now: now) == "3 min")
        #expect(SessionTable.started(now.addingTimeInterval(-7200), now: now) == "2 h")
    }

    @Test func totalsOnlyClaimWhatIsLoaded() {
        let a = session("a", harness: "claude", cost: 1_000_000, start: 100)
        let b = session("b", harness: "codex", cost: 2_000_000, start: 100)
        let old = session("o", harness: "claude", cost: 5_000_000, start: 90 * 86400)
        // Everything is loaded: both windows are known.
        let all = SessionTable.totals(all: [a, b, old], shown: [a, b, old], hasMore: false, now: now)
        #expect(all.perTool.map(\.tool) == ["Claude Code", "Codex"] && all.perTool.map(\.micros) == [6_000_000, 2_000_000])
        #expect(all.month == 3_000_000 && all.today == 3_000_000)
        // More on the server and none loaded reaches before today: no figure rather than a guess.
        let partial = SessionTable.totals(all: [a, b], shown: [a, b], hasMore: true, now: now)
        #expect(partial.today == nil && partial.month == nil)
        // The oldest loaded one is older than the month: the month is known.
        let reach = SessionTable.totals(all: [a, old], shown: [a], hasMore: true, now: now)
        #expect(reach.month != nil)
    }
}
