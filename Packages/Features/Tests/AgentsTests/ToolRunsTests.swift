import Foundation
import SwiftUI
import Testing

@testable import Agents

struct ToolRunsTests {
    private func e(_ seq: Int64, _ kind: EntryKind) -> TranscriptEntry {
        TranscriptEntry(seq: seq, at: .now, kind: kind)
    }
    private func done(_ seq: Int64, _ name: String, ok: Bool = true) -> TranscriptEntry {
        e(seq, .toolDone(id: "\(seq)", name: name, summary: "", ok: ok, exitCode: nil, output: "", durationMs: 100))
    }

    @Test func activityCutsTheTranscriptIntoTurnsWithTheRunningOneLast() {
        let end = { (seq: Int64, t: Int64?) in self.e(seq, .turnEnded(costMicros: nil, tokens: t)) }
        let all = [done(1, "Read"), done(2, "Bash", ok: false), end(3, 900), e(4, .user("more")), end(5, nil)]
        let turns = ActivityCard.turns(all + [done(6, "Grep")])
        #expect(turns.map { $0.map(\.seq) } == [[1, 2, 3], [4, 5], [6]])
        #expect(ActivityCard.tokens(turns[0]) == 900 && ActivityCard.tokens(turns.last ?? []) == nil)
        // A tail without tools is not a turn.
        #expect(ActivityCard.turns(all + [e(6, .assistant("hi"))]).count == 2)
    }

    @Test func aTurnsToolStepsFoldIntoOneRunWhereTheFirstStood() {
        let items = TranscriptItem.items([
            e(1, .assistant("Reading")), done(2, "Read"), done(3, "Edit"), done(4, "Bash"),
            e(5, .assistant("Done")), done(6, "Read"),
        ])
        #expect(items.map(\.id) == [1, 2, 5])
        guard case .run(let run) = items[1] else {
            Issue.record("no run")
            return
        }
        #expect(run.map(\.seq) == [2, 3, 4, 6])
        // The next turn starts a new run.
        let two = TranscriptItem.items([done(1, "Read"), e(2, .turnEnded(costMicros: nil, tokens: nil)), e(3, .user("more")), done(4, "Read")])
        #expect(two.map(\.id) == [1, 2, 3, 4])
    }

    @Test func aFoldedRunIsOneRowAndAnOpenRunListsItsStepsAfterIt() {
        let items = TranscriptItem.items([e(1, .assistant("Go")), done(2, "Read"), done(3, "Edit")])
        #expect(ColumnRow.rows(items) { _, _ in false }.map(\.id) == [1, -3])
        #expect(ColumnRow.rows(items) { _, _ in true }.map(\.id) == [1, -3, 2, 3])
        #expect(!ColumnRow.openByDefault([done(2, "Read"), done(3, "Edit")]))
        #expect(ColumnRow.openByDefault([done(2, "Read"), done(3, "Bash", ok: false)]))
    }

    @Test func composerButtonFollowsWhatIsHappening() {
        #expect(ComposerAction.of(running: true, hasText: false, canSend: false) == .stop)
        #expect(ComposerAction.of(running: true, hasText: true, canSend: true) == .queue)
        #expect(ComposerAction.of(running: false, hasText: true, canSend: true) == .send)
        #expect(ComposerAction.of(running: false, hasText: false, canSend: false) == .idle)
        #expect(ComposerAction.of(running: false, hasText: true, canSend: false) == .idle)
        #expect(ComposerAction.of(running: false, hasText: true, canSend: true, over: true) == .over)
    }

    @Test func connectionCallsJoinTheTurnsRun() {
        let items = TranscriptItem.items([done(1, "Read"), done(2, "github.get_issue"), done(3, "Read")])
        #expect(items.count == 1)
    }

    @MainActor @Test func questionsAndBackgroundWorkStandApartFromTheRun() {
        let answered = e(2, .toolDone(id: "q", name: "AskUserQuestion", summary: "", ok: true, exitCode: nil, output: "User has answered your questions: \"Store?\"=\"Redis\", \"Window?\"=\"1 minute\".", durationMs: nil))
        let bg = e(4, .toolDone(id: "b", name: "Bash", summary: "npm run dev", ok: true, exitCode: nil, output: "Command running in background with ID: b1", durationMs: nil))
        let items = TranscriptItem.items([done(1, "Read"), answered, done(3, "Edit"), bg])
        #expect(items.map(\.id) == [1, 2, 4])
        #expect(TurnSpecial.answers("\"Store?\"=\"Redis\", \"Window?\"=\"1 minute\"").map(\.answer) == ["Redis", "1 minute"])
        #expect(BackgroundCard.tail("a\nb\nc\nd\ne\nf") == "c\nd\ne\nf")
    }

    @MainActor @Test func searchMatchesSplitAndMarkTheHit() {
        #expect(SearchMatches.split("routes/auth.ts:22:router.post('/login(')")?.line == "22")
        #expect(SearchMatches.split("src/a.ts") == nil)
    }

    @MainActor @Test func pullRequestLinksAndWebSources() {
        #expect(PullRequestLink(output: "Created https://github.com/acme/orbit-web/pull/52 ok")?.number == 52)
    }

    @MainActor @Test func webSourcesFindTheirAddresses() {
        #expect(WebSources.urls("MDN https://developer.mozilla.org/x, RFC https://www.rfc-editor.org/rfc/6585.").count == 2)
    }

    @Test func gapsKeepStepsCloseUnderTheirLine() {
        let items = TranscriptItem.items([e(1, .user("go")), done(2, "Read"), done(3, "Edit"), e(4, .assistant("ok")), e(5, .turnEnded(costMicros: nil, tokens: nil))])
        let rows = ColumnRow.rows(items) { _, _ in true }
        #expect(rows.indices.map { TranscriptView.gap(rows, $0, changes: [:]) } == [0, 18, 6, 2, 18, 10])
        #expect(TranscriptView.gap(rows, 5, changes: [5: []]) == 18)
    }

    @MainActor @Test func notesReadAsSentencesNeverCodes() {
        #expect(NoteWords.interrupted("") == "You stopped it mid-turn · What should it do instead?")
        if case .notice(let tone, _, _, _) = NoteWords.look(type: "rate_limit", detail: "") { #expect(tone == .bad) } else { Issue.record("not a notice") }
        #expect(NoteWords.look(type: "mode_changed", detail: "Accepts Edits") == .line(symbol: "shield", text: "Switched to Accepts Edits"))
        #expect(NoteWords.look(type: "compacted", detail: "x") == .compacted)
    }

    @Test func summaryCountsEachKindInPlainWords() {
        let steps = [done(1, "Read"), done(2, "Read"), done(3, "Edit"), done(4, "Bash", ok: false)]
            .compactMap(ToolStep.init)
        #expect(ToolStep.summary(steps) == "Read 2 files · edited 1 file · ran 1 command")
    }

    @MainActor @Test func summaryReadsLikeTheMockupLine() {
        let steps = [done(1, "Read"), done(2, "Read"), done(3, "Grep"), done(4, "Edit")].compactMap(ToolStep.init)
        #expect(ToolStep.summary(steps) == "Read 2 files · searched 1 pattern · edited 1 file")
        #expect(ToolStep.duration(ms: 1_200) == "1.2 s")
        #expect(ToolStep.duration(ms: 9_000) == "9 s")
        #expect(ToolStep.duration(ms: 110_000) == "1 min 50 s")
        let live = [e(1, .toolUse(id: "1", name: "Bash", summary: "npm test"))].compactMap(ToolStep.init)
        #expect(ToolStep.running(live) == "Running 1 command")
    }

    @MainActor @Test func sub_AISessionsOfOneTurnShareACard() {
        let sub = { (seq: Int64) in
            self.e(seq, .subAgent(id: "s\(seq)", type: "Explore", task: "Find it", prompt: "", result: nil, ok: nil, durationMs: nil))
        }
        let items = TranscriptItem.items([e(1, .assistant("Go")), sub(2), sub(3), done(4, "Read"), done(5, "Edit")])
        #expect(items.map(\.id) == [1, 2, 4])
        guard case .subs(let list) = items[1] else {
            Issue.record("no card")
            return
        }
        #expect(list.count == 2)
        #expect(ColumnRow.rows(items) { _, _ in false }.map(\.id) == [1, -3, -5])
    }

    @MainActor @Test func liveAndStartLinesNeverSayThinking() {
        #expect(LiveWords.working(seconds: 72, cost: 180_000) == "Working · 1:12 · $0.18 so far")
        #expect(LiveWords.working(seconds: 5, cost: nil) == "Working · 0:05")
        #expect(LiveWords.answer(seconds: 23) == "Waiting for Your Answer · 0:23")
        #expect(LiveWords.starting(runner: "mac-studio", resuming: false) == "Starting on mac-studio…")
        #expect(!LiveWords.starting(runner: "x", resuming: true).contains("Thinking"))
        #expect(LiveWords.home("/Users/ahmed/code/orbit-web") == "~/code/orbit-web")
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        let line = LiveWords.start(at: at, runner: "mac-studio", folder: "/Users/a/code/web", now: at, locale: Locale(identifier: "en_US"))
        #expect(line.hasPrefix("Today ") && line.hasSuffix(" · mac-studio · ~/code/web"))
    }

    @Test func shortcutsMatchWithoutCaseAndHaveNoDuplicates() {
        #expect(SessionShortcut.match("G", [.command, .shift]) == .findPrevious)
        #expect(SessionShortcut.match("f", .command) == .find)
        #expect(SessionShortcut.match("f", []) == nil)
        let labels = SessionShortcut.allCases.map(\.label)
        #expect(Set(labels).count == labels.count)
        #expect(SessionShortcut.review.label == "⇧⌘R")
    }
}

/// The Session card's turn strip copes with very long sessions (Ahmed, 2026-11-16: "over 100 turns").
@MainActor
struct TurnStripTests {
    private func turn(_ n: Int) -> TurnStrip.Turn {
        TurnStrip.Turn(number: n, start: Int64(n), seconds: n, cost: nil, interrupted: false, running: false)
    }

    @Test func manyTurnsShareBarsAndKeepTheirOrder() {
        let turns = (1...250).map(turn)
        let g = TurnStrip.groups(turns, slots: 100)
        #expect(g.count <= 100)
        #expect(g.flatMap { $0 }.map(\.number) == Array(1...250))
        #expect(TurnStrip.groups(Array(turns.prefix(40)), slots: 100).count == 40)
        #expect(TurnStrip.help(g[0]).hasPrefix("Turns 1–3"))
    }
}

/// The transcript finds the latest message and answer in one backward pass (the scroll fix, 2026-11-16).
@MainActor
struct LatestRowsTests {
    @Test func latestUserAndAnswerInOnePass() {
        let kinds: [EntryKind] = [
            .user("a"), .assistant("b"), .user("c"), .note(type: "x", detail: ""), .assistant("d"),
        ]
        let es = kinds.enumerated().map { TranscriptEntry(seq: Int64($0 + 1), at: .now, kind: $1) }
        #expect(TranscriptView.latest(es) == [3, 5])
        #expect(TranscriptView.latest([]).isEmpty)
    }
}
