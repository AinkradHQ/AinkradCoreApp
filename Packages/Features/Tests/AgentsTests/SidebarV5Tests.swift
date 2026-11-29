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

    @Test func needsYouListsOnlyWaitingSessionsNewestFirst() {
        let rows = [
            session("a", state: .running, outcome: nil, age: 0.1), session("b", state: .running, outcome: nil, age: 0.5),
            session("c", age: 1),
        ]
        #expect(SidebarGroups.needsYouRows(rows, needsYou: ["b", "a"]).map(\.id) == ["a", "b"])
        #expect(SidebarGroups.needsYouRows(rows, needsYou: []).isEmpty, "hidden when none are waiting")
    }

    @Test func activeHidesProjectsWithNothingLiveOrRecent() {
        let rows = [
            session("old", project: 1, age: 30), session("live", project: 2, state: .running, outcome: nil, age: 30),
            session("new", project: 3, age: 1),
        ]
        let groups = SidebarGroups.byProject(rows, names: [1: "Old", 2: "Live", 3: "New"], needsYou: [])
        func names(_ active: Bool) -> [String] {
            SidebarGroups.lines(groups, needsYou: [], folded: "", activeOnly: active, expanded: [], now: now)
                .compactMap { if case .project(let g) = $0 { g.name } else { nil } }
        }
        #expect(Set(names(true)) == ["Live", "New"])
        #expect(Set(names(false)) == ["Old", "Live", "New"])
    }

    @Test func linesFoldCapAndLeaveNeedsYouRowsToTheWell() {
        let rows = (0..<20).map { session("s\($0)", project: 1, age: 0.01 * Double($0 + 1)) }
        let g = SidebarGroups.byProject(rows, names: [1: "P"], needsYou: ["s0"])
        let open = SidebarGroups.lines(g, needsYou: ["s0"], folded: "", activeOnly: false, expanded: [], now: now)
        #expect(open.count == 1 + SidebarGroups.cap + 1, "header, capped rows, Show More")
        #expect(!open.compactMap(\.sessionID).contains("s0"))
        #expect(open.last == .more(group: "p:1", count: 19 - SidebarGroups.cap))
        let all = SidebarGroups.lines(g, needsYou: ["s0"], folded: "", activeOnly: false, expanded: ["p:1"], now: now)
        #expect(all.count == 1 + 19)
        let folded = SidebarGroups.lines(g, needsYou: [], folded: "p:1", activeOnly: false, expanded: [], now: now)
        #expect(folded.count == 1)
    }

    @Test func hundredsOfSessionsStayCapped() {
        let rows = (0..<300).map { session("s\($0)", project: Int64($0 % 3), age: Double($0) / 100) }
        let g = SidebarGroups.byProject(rows, names: [:], needsYou: [])
        let lines = SidebarGroups.lines(g, needsYou: [], folded: "", activeOnly: false, expanded: [], now: now)
        #expect(lines.count <= 3 * (SidebarGroups.cap + 2))
    }

    @Test func titleFallbackIsNeverAnID() {
        let s = session("as_01JCK9R003ZZ", harness: "claude-code")
        let t = AgentWords.fallbackTitle(s)
        #expect(t.hasPrefix("Claude Code · ") && !t.contains("as_"))
        #expect(!t.contains("K9R"))
    }

    @Test func stateWordsAndAges() {
        #expect(SidebarGroups.stateWord(session("a", state: .running, outcome: nil), waiting: false).word == "Running")
        #expect(SidebarGroups.stateWord(session("a", state: .running, outcome: nil), waiting: true).kind == .needs)
        #expect(SidebarGroups.stateWord(session("a", outcome: .failed), waiting: false).word == "Failed")
        #expect(SidebarGroups.shortAge(now.addingTimeInterval(-180), now: now) == "3 min")
        #expect(SidebarGroups.shortAge(now.addingTimeInterval(-3700), now: now) == "1 h")
    }
}
