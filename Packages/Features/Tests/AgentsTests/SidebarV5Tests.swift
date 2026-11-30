import CoreUI
import Foundation
import Testing

@testable import Agents

/// The v5 sidebar's pure parts: Needs You, the Active filter, the lines, the state words and the title fallback.
struct SidebarV5Tests {
    private let now = Date(timeIntervalSince1970: 10_000_000)
    private func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }

    private func session(
        _ id: String, project: Int64? = nil, state: SessionState = .ended, outcome: SessionOutcome? = .succeeded,
        age: Double = 0, harness: String = "claude"
    ) -> AgentSessionInfo {
        AgentSessionInfo(
            id: id, runner: "r", harness: harness, state: state, outcome: outcome, createdAt: ago(age),
            updatedAt: ago(age), project: nil, projectID: project)
    }

    @Test func sessionsGroupByDateNewestFirstAndOldOnesAreCounted() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let rows = [
            session("t", age: 0.01), session("t2", age: 0.02), session("y", age: 1), session("w", age: 4),
            session("e", age: 10), session("old", age: 30), session("live", state: .running, outcome: nil, age: 30),
        ]
        let r = SidebarGroups.byDay(rows, now: now, calendar: cal)
        #expect(r.groups.map(\.day) == [.today, .yesterday, .thisWeek, .earlier])
        #expect(r.groups[0].rows.map(\.id) == ["t", "t2"])
        #expect(r.older == 1, "an ended session over 14 days old is counted, not listed")
        #expect(r.groups[3].rows.map(\.id).contains("live"), "a live one is never older")
        #expect(SidebarGroups.byDay(rows, now: now, calendar: cal, showOlder: true).older == 0)
    }

    @Test func emptySessionsAreThoseWithNothingSaidThatAreOverOrWaiting() {
        let over = session("a")
        let idle = session("b", state: .waiting, outcome: nil)
        let busy = session("c", state: .running, outcome: nil)
        #expect(SidebarGroups.nothingSaid(over, titled: false, looked: true))
        #expect(SidebarGroups.nothingSaid(idle, titled: false, looked: true))
        #expect(!SidebarGroups.nothingSaid(busy, titled: false, looked: true))
        #expect(!SidebarGroups.nothingSaid(over, titled: true, looked: true))
        #expect(!SidebarGroups.nothingSaid(over, titled: false, looked: false), "not looked at yet: shown")
    }

    @Test func onlyNeedsYouAndFailedAreUnreadWhenNotOpen() {
        #expect(SidebarGroups.unread(.needs, open: false) && SidebarGroups.unread(.fail, open: false))
        #expect(!SidebarGroups.unread(.needs, open: true) && !SidebarGroups.unread(.run, open: false))
    }

    @Test func titleFallbackIsNeverAnID() {
        let s = session("as_01JCK9R003ZZ", harness: "claude-code")
        let t = AgentWords.fallbackTitle(s)
        #expect(t.hasPrefix("Claude Code · ") && !t.contains("as_"))
        #expect(!t.contains("K9R"))
    }

    @Test func stateWordsAndAges() {
        #expect(SidebarGroups.stateWord(session("a", state: .running, outcome: nil), waiting: false).word == "Working")
        #expect(SidebarGroups.stateWord(session("a", state: .running, outcome: nil), waiting: true).kind == .needs)
        #expect(SidebarGroups.stateWord(session("a", outcome: .failed), waiting: false).word == "Failed")
        #expect(SidebarGroups.shortAge(now.addingTimeInterval(-180), now: now) == "3m")
        #expect(SidebarGroups.shortAge(now.addingTimeInterval(-3700), now: now) == "1h")
    }
}
