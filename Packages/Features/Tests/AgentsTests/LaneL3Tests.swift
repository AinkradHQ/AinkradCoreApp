import CoreUI
import Foundation
import Testing

@testable import Agents

/// The CodeDen-style layout (lane L3): sidebar grouping, the ⌘J palette, turn footer, follow-up chips, Inbox tabs and the
/// Markdown copies. All pure, so no Core and no window.
struct LaneL3Tests {
    private func t(_ s: TimeInterval) -> Date { Date(timeIntervalSince1970: s) }

    private func session(
        _ id: String, project: Int64? = nil, repo: String? = nil, state: SessionState = .running,
        updated: TimeInterval = 0
    ) -> AgentSessionInfo {
        AgentSessionInfo(
            id: id, runner: "r", harness: "claude", state: state, createdAt: t(0), updatedAt: t(updated),
            project: repo, projectID: project)
    }

    // MARK: sidebar grouping

    @Test func projectsGroupByIdWithTheCoresNameAndNoProjectLast() {
        let rows = [
            session("a", project: 1, state: .waiting, updated: 10), session("b", project: 2, updated: 50),
            session("c", state: .waiting, updated: 90), session("d", project: 1, updated: 20),
            session("e", project: 9, repo: "orbit-web", state: .waiting, updated: 5),
        ]
        let g = SidebarGroups.byProject(rows, names: [1: "Orbit Web", 2: "Ledger API"], needsYou: ["a"])
        #expect(g.map(\.name) == ["Orbit Web", "Ledger API", "orbit-web", "No Project"])
        #expect(g[0].rows.map(\.id) == ["a", "d"] && g[0].count == 2)
        #expect(g[0].urgent?.id == "a", "needs you beats running")
        #expect(g[1].urgent?.id == "b", "running is urgent when nothing needs you")
        #expect(g[2].urgent == nil, "an idle one is not urgent")
        #expect(g[3].id == SidebarGroups.noProjectID)
    }

    @Test func aSessionOfAnUnnamedProjectStillGetsAGroup() {
        let g = SidebarGroups.byProject([session("a", project: 4)], names: [:], needsYou: [])
        #expect(g.map(\.name) == ["Unnamed Project"])
    }

    @Test func foldStateRoundTrips() {
        var raw = ""
        raw = SidebarGroups.toggled(raw, "p:1")
        raw = SidebarGroups.toggled(raw, "none")
        #expect(SidebarGroups.isFolded(raw, "p:1") && SidebarGroups.isFolded(raw, "none"))
        raw = SidebarGroups.toggled(raw, "p:1")
        #expect(!SidebarGroups.isFolded(raw, "p:1") && SidebarGroups.isFolded(raw, "none"))
        #expect(!SidebarGroups.isFolded(raw, "p:10"), "an id is matched whole")
    }

    // MARK: palette

    @Test func matchesRankPrefixThenWordThenInside() {
        #expect(CommandPalette.score("Rate limit", "rate") == 0)
        #expect(CommandPalette.score("Add a rate limit", "rate") == 1)
        #expect(CommandPalette.score("Migrate it", "rate") == 2)
        #expect(CommandPalette.score("Tidy", "rate") == nil)
        #expect(CommandPalette.score("Café", "cafe") == 0, "accents are ignored")
        let (a, m, b) = CommandPalette.split("Add a Rate limit", "rate")
        #expect(a == "Add a " && m == "Rate" && b == " limit")
    }

    @Test func sessionsRankByMatchThenUrgencyThenRecency() {
        func ps(_ id: String, _ title: String, urgent: Bool = false, at: TimeInterval) -> PaletteSession {
            PaletteSession(
                id: id, title: title, project: nil, status: "Running", tone: .run, updatedAt: t(at), urgent: urgent)
        }
        let list = [
            ps("inside", "Migrate the db", at: 90), ps("word", "Add a rate limit", at: 10),
            ps("prefix", "Rate card", at: 1), ps("urgent", "Rate it", urgent: true, at: 5),
        ]
        let out = CommandPalette.items("rate", sessions: list, transcripts: [])
        let ids = out.filter { $0.group == CommandPalette.groups.sessions }.compactMap { item -> String? in
            if case .openSession(let id) = item.action { id } else { nil }
        }
        #expect(ids == ["urgent", "prefix", "word", "inside"])
    }

    @Test func conversationHitsCarryTheTurnAndASnippet() {
        let e = [
            TranscriptEntry(seq: 1, at: t(0), kind: .user("Add a limit")),
            TranscriptEntry(seq: 2, at: t(1), kind: .assistant("Done.")),
            TranscriptEntry(seq: 3, at: t(2), kind: .turnEnded(costMicros: nil, tokens: nil)),
            TranscriptEntry(seq: 4, at: t(3), kind: .user("Why 429?")),
            TranscriptEntry(seq: 5, at: t(4), kind: .assistant("It answers 429 when the rate is over the limit.")),
        ]
        let hits = CommandPalette.conversationHits("rate", [PaletteTranscript(id: "s", title: "Limits", entries: e)])
        #expect(hits.count == 1)
        #expect(hits[0].action == .showEntry(session: "s", seq: 5))
        #expect(hits[0].detail == "Limits · turn 2")
        #expect(hits[0].title.contains("rate"))
        let long = String(repeating: "word ", count: 40) + "needle " + String(repeating: "tail ", count: 40)
        let s = CommandPalette.snippet(long, "needle")
        #expect(s.hasPrefix("…") && s.hasSuffix("…") && s.contains("needle") && s.count < 100)
    }

    @Test func noQueryListsRecentSessionsAndEveryAction() {
        let s = PaletteSession(
            id: "a", title: "One", project: "Orbit Web", status: "Running", tone: .run, updatedAt: t(1))
        let out = CommandPalette.items("", sessions: [s], transcripts: [])
        #expect(out.map(\.group) == ["AI Sessions", "Actions", "Actions", "Actions"])
        #expect(out[0].detail == "Orbit Web · Running")
        #expect(out.suffix(3).map(\.action) == [.newSession, .openInbox, .copyTranscript])
        let one = CommandPalette.items("inbox", sessions: [], transcripts: [])
        #expect(one.map(\.action) == [.openInbox])
    }

    @Test func theNewKeysAreFreeInTheApp() {
        // ⌘K is the Launcher and ⌃1 to ⌃9 switch workspaces (Shell/Shortcuts.swift): the palette and chips avoid them.
        #expect(SessionShortcut.palette.label == "⌘J" && SessionShortcut.followUp1.label == "⌥1")
        #expect(SessionShortcut.match("j", .command) == .palette)
        #expect(SessionShortcut.match("2", .option) == .followUp2)
        #expect(SessionShortcut.match("k", .command) == nil)
        #expect(SessionShortcut.match("1", .control) == nil)
    }

    // MARK: turn footer, header chip

    @Test func theTurnFooterReadsWorkedForTimeCostAndTokens() {
        #expect(TurnFooter.words(seconds: 31, cost: 460_000, tokens: 12_400) == "Worked for 31 s · $0.46 · 12K tokens")
        #expect(TurnFooter.words(seconds: 125, cost: nil, tokens: nil) == "Worked for 2 min 5 s")
        #expect(TurnFooter.words(seconds: nil, cost: 2_000, tokens: 0) == "Turn done · < $0.01")
        let e = [
            TranscriptEntry(seq: 1, at: t(100), kind: .user("a")),
            TranscriptEntry(seq: 2, at: t(131), kind: .turnEnded(costMicros: 460_000, tokens: 12_400)),
        ]
        #expect(ConversationWords.turns(e)[2]?.seconds == 31)
    }

    @Test func theHeaderChipSaysCostAndContext() {
        #expect(HeaderWords.costChip(cost: "$1.46", used: 88_000, window: 200_000) == "$1.46 · 88K of 200K")
        #expect(HeaderWords.costChip(cost: nil, used: 88_000, window: 200_000) == "88K of 200K")
        #expect(HeaderWords.costChip(cost: "$1.46", used: nil, window: 200_000) == "$1.46")
        #expect(HeaderWords.costChip(cost: nil, used: 0, window: 200_000) == nil)
    }

    // MARK: follow-up chips

    @Test func followUpsAreChosenFromFacts() {
        let done = [TranscriptEntry(seq: 1, at: t(0), kind: .turnEnded(costMicros: nil, tokens: nil))]
        let all = FollowUps.chips(entries: done, idle: true, filesChanged: 2, branch: "feat/x")
        #expect(all.map(\.title) == ["Open a PR for This Branch", "Commit These Changes", "Explain the Change"])
        #expect(all.map(\.id) == [.followUp1, .followUp2, .followUp3])
        #expect(
            FollowUps.chips(entries: done, idle: true, filesChanged: 2, branch: nil).map(\.title)
                == ["Commit These Changes", "Explain the Change"])
        #expect(
            FollowUps.chips(entries: done, idle: true, filesChanged: 0, branch: "feat/x").map(\.title)
                == ["Explain the Change"])
        #expect(FollowUps.chips(entries: done, idle: false, filesChanged: 2, branch: "b").isEmpty, "a turn is running")
        let mid = done + [TranscriptEntry(seq: 2, at: t(1), kind: .user("more"))]
        #expect(
            FollowUps.chips(entries: mid, idle: true, filesChanged: 2, branch: "b").isEmpty, "not after a finished turn"
        )
    }

    // MARK: Markdown

    private var convo: [TranscriptEntry] {
        [
            TranscriptEntry(seq: 1, at: t(0), kind: .user("Add a limit")),
            TranscriptEntry(seq: 2, at: t(1), kind: .assistant("Reading the routes.")),
            TranscriptEntry(
                seq: 3, at: t(2),
                kind: .toolDone(
                    id: "x", name: "Read", summary: "src/routes.rs", ok: true, exitCode: nil, output: "SECRET=hunter2",
                    durationMs: 10)),
            TranscriptEntry(
                seq: 4, at: t(3),
                kind: .toolEdit(
                    id: "y", name: "Edit", path: "src/limits.rs", old: "", new: "TOKEN=abc", ok: true, durationMs: 1)),
            TranscriptEntry(seq: 5, at: t(4), kind: .assistant("Done.")),
            TranscriptEntry(seq: 6, at: t(5), kind: .turnEnded(costMicros: nil, tokens: nil)),
            TranscriptEntry(seq: 7, at: t(6), kind: .user("Thanks")),
            TranscriptEntry(seq: 8, at: t(7), kind: .assistant("Welcome.")),
            TranscriptEntry(seq: 9, at: t(8), kind: .turnEnded(costMicros: nil, tokens: nil)),
        ]
    }

    @Test func theTranscriptExportsAsMarkdownWithoutToolOutput() {
        let md = TranscriptMarkdown.export(convo, title: "Limits")
        #expect(md.hasPrefix("# Limits\n\n**You**\n\nAdd a limit\n\nReading the routes.\n\n"))
        #expect(md.contains("- Read src/routes.rs\n- Edited src/limits.rs"))
        #expect(!md.contains("hunter2") && !md.contains("TOKEN"), "outputs and file bodies never reach the clipboard")
        #expect(md.contains("**You**\n\nThanks"))
    }

    @Test func aTurnExportsOnlyItsOwnEntries() {
        let one = TranscriptMarkdown.turn(convo, endingAt: 6)
        #expect(one.contains("Add a limit") && one.contains("Done.") && !one.contains("Thanks"))
        let two = TranscriptMarkdown.turn(convo, endingAt: 9)
        #expect(two.contains("Thanks") && two.contains("Welcome.") && !two.contains("Add a limit"))
    }

    // MARK: Inbox tabs

    @Test func inboxTabsFilterWaitingAndLapsedRequests() {
        func req(_ id: String, _ tool: String, decision: Bool? = nil, closed: Bool = false) -> ApprovalRequest {
            ApprovalRequest(
                id: id, session: "s", tool: tool, input: "", requestedAt: t(0), timeoutSecs: nil, decision: decision,
                decidedAt: nil, closed: closed)
        }
        let status = { (r: ApprovalRequest) in r.status(now: self.t(1), sessionOver: false) }
        let pending = [req("1", "Bash"), req("2", "ExitPlanMode"), req("3", "Secrets")]
        let decided = [req("4", "Bash", decision: true), req("5", "Bash", closed: true)]
        #expect(InboxTab.answers.pending(pending).map(\.id) == ["1", "3"])
        #expect(InboxTab.reviews.pending(pending).map(\.id) == ["2"])
        #expect(InboxTab.all.pending(pending).count == 3 && InboxTab.problems.pending(pending).isEmpty)
        #expect(InboxTab.problems.decided(decided, status: status).map(\.id) == ["5"])
        #expect(InboxTab.all.decided(decided, status: status).count == 2)
        #expect(InboxTab.answers.decided(decided, status: status).isEmpty)
        let counts = InboxTab.allCases.map { InboxTab.count($0, pending: pending, decided: decided, status: status) }
        #expect(counts == [4, 2, 1, 1])
        let all = InboxTab.all.sections(pending: pending, decided: decided, status: status)
        #expect(all.map(\.kind) == [.answers, .reviews, .problems, .answered])
        #expect(all.map(\.requests.count) == [2, 1, 1, 1])
        #expect(InboxTab.problems.sections(pending: pending, decided: decided, status: status).map(\.kind) == [.problems])
        #expect(InboxTab.reviews.sections(pending: pending, decided: decided, status: status).map(\.kind) == [.reviews])
    }

    /// A pending request (pinned above the composer) and hidden entries take no row, so they leave no gap in the column.
    @MainActor @Test func pendingAndHiddenEntriesTakeNoRow() {
        let at = Date(timeIntervalSince1970: 0)
        let es = [
            TranscriptEntry(seq: 1, at: at, kind: .user("go")),
            TranscriptEntry(seq: 2, at: at, kind: .hidden),
            TranscriptEntry(seq: 3, at: at, kind: .approvalRequest(id: "a", tool: "Bash", input: "ls", timeoutSecs: nil)),
            TranscriptEntry(seq: 4, at: at, kind: .approvalRequest(id: "b", tool: "Bash", input: "ls", timeoutSecs: nil)),
        ]
        #expect(TranscriptView.visible(es, pending: { $0 == "a" }).map(\.seq) == [1, 4])
    }
}
