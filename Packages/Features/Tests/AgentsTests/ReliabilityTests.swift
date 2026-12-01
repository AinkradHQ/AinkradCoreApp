import CoreKit
import Foundation
import Shell
import Testing

@testable import Agents

/// The AI Sessions QA pass, lane L1 (2026-11-29): what each P0 and P1 finding of the functionality audit broke.
@MainActor
struct ReliabilityTests {
    private let running = "as_01JC4X7Q3MZ8N5V2K9R001"
    private let live = "as_01JC4X7Q3MZ8N5V2K9R004"
    private let ended = "as_01JC4X7Q3MZ8N5V2K9R006"

    private func make(_ api: FakeAgentsAPI = FakeAgentsAPI.prototypeWorld(), defaults: UserDefaults? = nil) async -> (
        AgentsModel, FakeAgentsAPI, FakeHost
    ) {
        let host = FakeHost()
        let d = defaults ?? UserDefaults(suiteName: "reliability-\(UUID())")!
        let m = AgentsModel(shell: ShellModel(), notifier: FakeNotifier(), defaults: d, host: host)
        m.attach(api)
        await m.firstLoad?.value
        await m.reloadAll()
        return (m, api, host)
    }

    private func entries(_ range: ClosedRange<Int>, _ kind: (Int) -> EntryKind = { .assistant("x\($0)") })
        -> [TranscriptEntry]
    {
        range.map { TranscriptEntry(seq: Int64($0), at: Date(timeIntervalSince1970: Double($0)), kind: kind($0)) }
    }

    private func many(_ n: Int) -> FakeAgentsAPI {
        let api = FakeAgentsAPI()
        for i in 1...n {  // index 1 is the oldest; the newest is listed first
            api.add(
                AgentSessionInfo(
                    id: "as_s\(i)", runner: "d", harness: "claude", state: .ended, outcome: .succeeded,
                    createdAt: Date(timeIntervalSince1970: 1_000_000 + Double(i)),
                    updatedAt: Date(timeIntervalSince1970: 1_000_000 + Double(i)), index: Int64(i)))
        }
        return api
    }

    // MARK: F-1

    @Test func stopTurnAndSteerAskForTouchID() async {
        let (m, api, host) = await make()
        m.stopTurn(running)
        #expect(await until { api.calls.contains("stopTurn") })
        #expect(host.asked.count == 1 && host.asked[0].0.contains("Stop"))
        api.update(running) { $0.state = .running }
        await m.reloadAll()
        m.drafts[running] = "do it differently"
        await m.steer(running)
        #expect(host.asked.count >= 2 && host.asked[1].0.contains("Stop"), "steer's stop is elevated too")
    }

    @Test func aDeclinedTouchIDStopsNothing() async {
        let (m, api, host) = await make()
        host.notice = InlineNotice(title: "Cancelled, nothing was done.")
        m.stopTurn(running)
        #expect(await until { m.notices[running] != nil })
        #expect(!api.calls.contains("stopTurn"))
    }

    // MARK: F-2, F-38

    @Test func aFailedQueueIsHeldNotRetriedOnEveryEvent() async {
        let (m, api, _) = await make()
        api.update(live) { $0.state = .waiting }
        await m.reloadAll()
        api.failNext = CoreError.http(status: 500, code: "runner_failed", message: "the runner dropped it")
        m.drafts[live] = "next thing"
        m.enqueue(live)
        #expect(await until { m.queueHeld.contains(live) })
        let sends = api.calls.filter { $0 == "send" }.count
        for _ in 0..<5 { m.syncDerived() }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(api.calls.filter { $0 == "send" }.count == sends, "no retry until the person acts")
        #expect(m.queued[live]?.map(\.text) == ["next thing"])
        m.retryQueue(live)
        #expect(await until { m.queued[live] == nil || m.queued[live]?.isEmpty == true })
    }

    @Test func queuedMessagesNeverJoinPastTheCoresLimit() {
        let big = String(repeating: "x", count: 10 * 1024)
        let list = [QueuedMessage(text: big), QueuedMessage(text: big), QueuedMessage(text: "short")]
        let batch = AgentsModel.batch(list)
        #expect(batch.count == 1 && AgentsModel.joined(batch).utf8.count <= AgentsModel.messageLimit)
        #expect(AgentsModel.batch([list[0]]).count == 1)
    }

    @Test func aQueueLeftOverFromAnIdleEndedSessionIsSent() async {
        let (m, api, _) = await make()
        api.update(ended) {
            $0.outcome = .succeeded
            $0.outcomeReason = "idle_timeout"
        }
        await m.reloadAll()
        m.queued[ended] = [QueuedMessage(text: "still there?")]
        m.flushQueues()
        #expect(await until { api.calls.contains("send") })
    }

    // MARK: F-3, F-4, F-40

    @Test func earlierPagesPairToolCallsWithTheirResults() {
        let t = TranscriptStore(sessionID: "as_1")
        let page = entries(1...4) { i in
            switch i {
            case 1: .toolUse(id: "a", name: "Bash", summary: "ls")
            case 2: .toolResult(id: "a", name: "Bash", ok: true, exitCode: 0, output: "out", durationMs: 5)
            case 3: .toolUse(id: "b", name: "Bash", summary: "pwd")
            default: .assistant("later")
            }
        }
        t.start(after: 2)
        t.append(Array(page[2...]))
        t.prepend(Array(page[..<2]), after: 0)
        let kinds = t.entries.map(\.kind)
        #expect(kinds.count == 3, "call and result are one row")
        if case .toolDone(let id, _, _, _, _, _, _) = kinds[0] {
            #expect(id == "a")
        } else {
            Issue.record("not folded")
        }
    }

    @Test func aResultWhoseCallIsEarlierWaitsForItAndJoinsIt() {
        let t = TranscriptStore(sessionID: "as_1")
        let page = entries(1...3) { i in
            switch i {
            case 1: .toolUse(id: "a", name: "Bash", summary: "ls")
            case 2: .toolResult(id: "a", name: "Bash", ok: true, exitCode: 0, output: "out", durationMs: 5)
            default: .assistant("later")
            }
        }
        t.start(after: 1)
        t.append(Array(page[1...]))
        #expect(t.entries.count == 1, "no lone Result row at the top of the tail")
        t.prepend([page[0]], after: 0)
        #expect(t.entries.count == 2)
        if case .toolDone = t.entries[0].kind {} else { Issue.record("the orphan result did not join its call") }
    }

    @Test func earlierEntriesStayWhenALiveEntryArrives() {
        let t = TranscriptStore(sessionID: "as_1")
        let w = TranscriptStore.window
        t.append(entries(101...(w + 100)))
        #expect(t.heldAfter == 0 || t.entries.count == w)
        t.append(entries((w + 101)...(w + 150)))  // trimmed to the window: 150 gone from the top
        let before = t.heldAfter
        t.prepend(entries(1...Int(before)), after: 0)
        let count = t.entries.count
        t.append(entries((w + 151)...(w + 151)))
        #expect(t.entries.count == count + 1, "the page just loaded is not thrown away")
        #expect(t.entries.first?.seq == 1)
    }

    // MARK: F-5, F-6, F-7, F-18, F-19

    @Test func aReloadKeepsWhatLoadMoreBroughtIn() async {
        let api = many(120)
        let s = SessionsStore()
        await s.reload(api)
        await s.loadMore(api)
        #expect(s.items.count == 100)
        await s.reload(api)  // a gap
        #expect(s.items.count == 100, "the older pages are not dropped")
        #expect(s.session("as_s30") != nil)
    }

    @Test func loadMoreContinuesFromThePageEvenAfterAnOutOfPageUpsert() async throws {
        let api = many(120)
        let s = SessionsStore()
        await s.reload(api)
        s.upsert(try await api.session("as_s1"))  // a notification opened the oldest session
        await s.loadMore(api)
        #expect(s.session("as_s70") != nil, "the sessions between the page and that one still load")
    }

    @Test func theListReadsOnWhileAPageStillHoldsALiveSession() async {
        let api = many(120)
        api.update("as_s120") { $0.state = .running }  // on page 1
        api.update("as_s30") { $0.state = .waiting }  // on page 2
        let (m, _, _) = await make(api)
        #expect(m.sessions.session("as_s30")?.live == true)
        #expect(m.transcripts["as_s30"] != nil, "its transcript is read, so its approval is found")
    }

    @Test func aFailedLoadMoreOrReloadIsKeptAsAFailure() async {
        let api = many(120)
        let s = SessionsStore()
        await s.reload(api)
        api.failNext = CoreError.offline("down")
        await s.loadMore(api)
        #expect(s.loadMoreFailed && s.items.count == 50)
        await s.loadMore(api)
        #expect(!s.loadMoreFailed && s.items.count == 100)
        api.failNext = CoreError.offline("down")
        await s.reload(api)
        #expect(s.reloadFailed && s.load == .ready)
    }

    // MARK: F-8, F-9, F-21

    @Test func aFailedTranscriptLoadCanBeTriedAgain() async {
        let (m, api, _) = await make()
        api.failNext = CoreError.offline("down")
        let t = m.transcript(ended)
        #expect(await until { if case .failed = t.load { true } else { false } })
        m.retryTranscript(ended)
        #expect(await until { t.load == .ready })
    }

    @Test func startAgainUsesTheFirstMessageNotOneFromTheMiddle() async {
        let api = FakeAgentsAPI()
        var list: [EntryKind] = [.user("the first prompt")]
        list += (0..<400).map { .assistant("a\($0)") }
        list += [.user("a later message")]
        api.add(
            AgentSessionInfo(
                id: "as_long", runner: "d", harness: "claude", state: .ended, outcome: .succeeded, createdAt: Date(),
                updatedAt: Date(), index: 1), entries: list)
        let (m, _, _) = await make(api)
        _ = m.transcript("as_long")
        #expect(await until { m.transcripts["as_long"]?.load == .ready })
        #expect(m.transcripts["as_long"]?.hasEarlier == true)
        m.startAgain("as_long")
        #expect(await until { api.calls.contains("create") })
        #expect(await until { m.sessions.items.contains { $0.id.hasPrefix("as_new") } })
        let made = m.sessions.items.first { $0.id.hasPrefix("as_new") }!
        // The words go as the new session's first message once it is up (2026-12-01), not as its start prompt.
        func first() async -> String? {
            let page = try? await api.transcript(made.id, after: 0, limit: 10)
            return page?.entries.compactMap { e -> String? in if case .user(let t) = e.kind { t } else { nil } }.first
        }
        var said: String?
        for _ in 0..<50 where said == nil {
            said = await first()
            if said == nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        #expect(said == "the first prompt")
    }

    @Test func openingAnUnknownSessionReadsItFirstAndSaysWhenItCannot() async {
        let (m, _, _) = await make()
        m.openSession("as_nowhere")
        #expect(await until { m.shell.toast != nil })
        #expect(m.transcripts["as_nowhere"] == nil, "no transcript paged from seq 0 for a session nobody could read")
    }

    // MARK: F-11, F-12, F-13, F-14

    @Test func anOlderReplyNeverOverwritesANewerView() {
        let s = SessionsStore()
        let t = Date()
        let newer = AgentSessionInfo(
            id: "as_1", runner: "d", harness: "claude", state: .ended, outcome: .succeeded, createdAt: t, updatedAt: t,
            lastSeq: 9)
        var stale = newer
        stale.state = .running
        stale.updatedAt = t.addingTimeInterval(-5)
        stale.lastSeq = 4
        s.upsert(newer)
        s.upsert(stale)
        #expect(s.session("as_1")?.state == .ended)
    }

    @Test func whatIsTypedWhileASendIsInFlightIsKept() async {
        let (m, _, host) = await make()
        m.drafts[running] = "hello"
        host.during = { m.drafts[self.running] = "hello and one more thing" }
        await m.send(running)
        #expect(m.drafts[running] == "hello and one more thing")
        host.during = nil
        m.drafts[running] = "x"
        await m.send(running)
        #expect(m.drafts[running] == "", "a draft that was sent goes")
    }

    @Test func queuedMessagesAndDraftsSurviveARelaunch() async {
        let defaults = UserDefaults(suiteName: "reliability-keep-\(UUID())")!
        let (m, _, _) = await make(defaults: defaults)
        m.queued[running] = [QueuedMessage(text: "after this turn", files: [URL(fileURLWithPath: "/tmp/a.png")])]
        let second = AgentsModel(shell: ShellModel(), notifier: FakeNotifier(), defaults: defaults)
        #expect(second.queued[running]?.first?.text == "after this turn")
        #expect(second.queued[running]?.first?.files.first?.path == "/tmp/a.png")
        m.drafts[running] = "half a thought"
        #expect(DraftStore.load(running) == "half a thought", "the model saves the draft, not the view")
        m.drafts[running] = ""
        #expect(DraftStore.load(running).isEmpty)
    }

    @Test func theContextMeterReadsTheLatestTurnNotTheSessionTotal() async {
        let (m, api, _) = await make()
        #expect(m.contextTokens("as_unknown") == nil)
        api.append(
            running,
            [.turnEnded(costMicros: nil, tokens: 90_000), .assistant("x"), .turnEnded(costMicros: nil, tokens: 12_000)])
        await m.handle(.event(AgentEvent(kind: "agent.transcript", session: running)))
        #expect(m.contextTokens(running) == 12_000)
    }

    // MARK: F-15, F-16, F-24

    @Test func transcriptsNobodyLooksAtAreLetGo() async {
        let api = many(30)
        let (m, _, _) = await make(api)
        for i in 1...25 { _ = m.transcript("as_s\(i)") }
        #expect(m.transcripts.count <= 10)
        #expect(m.transcripts["as_s25"] != nil, "the latest stays")
    }

    @Test func filesTouchedIsWorkedOutOncePerChange() async {
        let (m, api, _) = await make()
        api.append(
            running,
            [.toolEdit(id: "e1", name: "Edit", path: "a.swift", old: "a", new: "a\nb", ok: true, durationMs: 1)])
        await m.handle(.event(AgentEvent(kind: "agent.transcript", session: running)))
        let first = m.filesTouched(running)
        #expect(first.contains { $0.path == "a.swift" && $0.added >= 1 })
        #expect(m.filesTouched(running) == first)
        api.append(
            running, [.toolEdit(id: "e2", name: "Write", path: "b.swift", old: "", new: "x", ok: true, durationMs: 1)])
        await m.handle(.event(AgentEvent(kind: "agent.transcript", session: running)))
        #expect(m.filesTouched(running).map(\.path).contains("b.swift"))
    }

    // MARK: F-25, U-2, F-26, F-27, F-35

    @Test func cancellingEndsWhenTheSessionIsLostLater() async {
        let api = FakeAgentsAPI.prototypeWorld()
        api.cancelEndsSession = false
        let (m, _, _) = await make(api)
        m.cancel(running)
        #expect(await until { api.calls.contains("cancel") })
        #expect(m.stopping[running] == .cancelling)
        api.update(running) { $0.state = .lost }
        await m.reloadAll()
        #expect(m.stopping[running] == nil, "a session that is not live is not being stopped")
    }

    @Test func twoSessionsAskingTheSameRequestIdAreDecidedSeparately() async throws {
        let (m, api, host) = await make()
        let a = "as_01JC4X7Q3MZ8N5V2K9R004"
        for s in [a, running] {
            api.append(s, [.approvalRequest(id: "req1", tool: "Bash", input: "ls", timeoutSecs: 300)])
            api.update(s) { $0.state = .running }
            await m.handle(.event(AgentEvent(kind: "agent.approval_requested", session: s, request: "req1")))
        }
        let r = try #require(m.pending.first { $0.session == a && $0.id == "req1" })
        var during = (own: false, other: true)
        host.during = { during = (m.deciding.contains(r.key), m.deciding.contains("agents.ap.\(self.running).req1")) }
        await m.decide(r, approved: true)
        #expect(during.own && !during.other)
    }

    @Test func anApprovalTheCoreClosedExpiresHereToo() async throws {
        let (m, api, _) = await make()
        let r = try #require(m.pending.first)
        let before = m.pending.count
        api.failNext = CoreError.http(status: 409, code: "approval_closed", message: "closed")
        await m.decide(r, approved: true)
        #expect(m.pending.count == before - 1, "no live buttons left on an answered request")
    }

    @Test func aSecondNewSessionWhileOneStartsStartsNothing() async {
        let (m, api, _) = await make()
        async let a = m.startLiveSession()
        async let b = m.startLiveSession()
        _ = await (a, b)
        #expect(api.calls.filter { $0 == "create" }.count == 1)
    }

    // MARK: U-5, U-15, U-30, F-29

    @Test func failuresReadInPlainWords() {
        let offline = AgentsModel.plain(CoreError.offline("URLError -1001 The request timed out."))
        #expect(!offline.contains("URLError") && offline.contains("cannot be reached"))
        #expect(!AgentsModel.plain(CoreError.http(status: 403, code: "x", message: "HTTP 403")).contains("HTTP"))
        #expect(
            AgentsModel.plain(CoreError.http(status: 502, code: "x", message: "no such request waits"))
                == "no such request waits")
        #expect(!TranscriptStore.words(CoreError.offline("NSURLErrorDomain")).contains("NSURL"))
    }

    @Test func aFolderThatCouldNotBeListedStaysAFailure() async {
        let (m, _, _) = await make()
        await m.listFolder(running)
        #expect(m.folders[running]?[""]?.failure != nil && m.folders[running]?[""]?.entries.isEmpty == true)
    }

    @Test func theThinkingTimerStartsAtTheTurn() {
        let t0 = Date(timeIntervalSince1970: 100)
        let list = [
            TranscriptEntry(seq: 1, at: t0, kind: .user("a")),
            TranscriptEntry(seq: 2, at: t0.addingTimeInterval(5), kind: .turnEnded(costMicros: nil, tokens: nil)),
            TranscriptEntry(seq: 3, at: t0.addingTimeInterval(20), kind: .user("b")),
            TranscriptEntry(seq: 4, at: t0.addingTimeInterval(30), kind: .assistant("x")),
        ]
        #expect(ConversationWords.turnStart(list) == t0.addingTimeInterval(20))
        #expect(ConversationWords.turnStart(Array(list[..<2])) == nil)
    }

    @Test func turnNumbersAreNotShownWhenEarlierTurnsAreNotLoaded() {
        let list = [TranscriptEntry(seq: 9, at: Date(), kind: .turnEnded(costMicros: nil, tokens: nil))]
        let t = ConversationWords.turns(list, counted: false)[9]
        #expect(ConversationWords.turn(t, cost: nil).first == "Turn done")
        #expect(ConversationWords.turn(ConversationWords.turns(list)[9], cost: nil).first == "Turn 1 done")
    }
}
