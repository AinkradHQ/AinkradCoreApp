import CoreKit
import CoreUI
import Foundation
import Shell
import Testing

@testable import Agents

@MainActor
final class FakeHost: AgentsHost {
    var notice: InlineNotice?
    private(set) var asked: [(String, Bool)] = []
    /// Runs while Touch ID is "open": what the person does meanwhile.
    var during: (() -> Void)?
    func elevate(reason: String, force: Bool) async -> InlineNotice? {
        asked.append((reason, force))
        during?()
        return notice
    }
}

@MainActor
final class FakeNotifier: ApprovalNotifier {
    var permission: NotificationPermission = .allowed
    var onOpen: (@MainActor (String) -> Void)?
    private(set) var posted: [String] = []
    private(set) var requested = 0
    func refresh() async {}
    func request() async -> NotificationPermission {
        requested += 1
        permission = .allowed
        return .allowed
    }
    func post(id: String, title: String, body: String, session: String) { posted.append(id) }
    func clear(id: String) {}
}

@MainActor
struct ModelTests {
    private func make(_ api: FakeAgentsAPI = FakeAgentsAPI.prototypeWorld(), host: FakeHost? = FakeHost()) async -> (
        AgentsModel, FakeAgentsAPI, FakeHost?, FakeNotifier
    ) {
        let notifier = FakeNotifier()
        let defaults = UserDefaults(suiteName: "agents-tests-\(UUID())")!
        let m = AgentsModel(shell: ShellModel(), notifier: notifier, defaults: defaults, host: host)
        m.attach(api)
        await m.firstLoad?.value  // attach's own load finishes first, so it cannot overlap the test's calls
        await m.reloadAll()
        return (m, api, host, notifier)
    }

    @Test func toolRequestsReadAsSentences() {
        #expect(ApprovalWords.ask("Bash").verb == "run a command")
        #expect(ApprovalWords.ask("Edit").verb == "change a file")
        #expect(ApprovalWords.ask("WebFetch").verb == "reach the internet")
        #expect(ApprovalWords.ask("Secrets").verb == "use a secret")
        #expect(ApprovalWords.ask("Frobnicate").verb == "use Frobnicate")
    }

    @Test func ledgerSpendIsMeasuredAgainstTheAccountsSessionLimit() {
        #expect(SessionLedger(costMicros: 4_000_000, tokens: 0, unpriced: false, maxUSDMicros: 5_000_000).share == 0.8)
        #expect(SessionLedger(costMicros: 0, tokens: 500, unpriced: false, maxTokens: 1_000).share == 0.5)
        #expect(SessionLedger(costMicros: 9, tokens: 9, unpriced: true).share == nil)
    }

    @Test func startupFindsTheThreeWaitingApprovalsAndPutsThemInTheBell() async {
        let (m, _, _, n) = await make()
        #expect(m.sessions.items.count == 12)
        #expect(m.pending.count == 3)
        #expect(m.shell.bell.items.filter { $0.kind == .approval }.count == 3)
        #expect(m.count(.needsYou) == 3 && m.count(.active) == 6 && m.count(.ended) == 6)
        #expect(n.posted.isEmpty)  // what was waiting when the app opened is in the bell, not a banner
        #expect(m.shown().prefix(3).allSatisfy { m.waiting($0.id) })
    }

    @Test func approveAsksForTouchIDThenDecides() async throws {
        let (m, api, host, _) = await make()
        let r = try #require(m.pending.first)
        await m.decide(r, approved: true)
        #expect(host?.asked.count == 1 && host?.asked.first?.1 == false)
        #expect(api.calls.contains("decide:true"))
        #expect(m.transcripts[r.session]?.approvals[r.id]?.decision == true)
        #expect(m.pending.count == 2 && m.shell.bell.items.count == 2)
    }

    @Test func touchIDDeclinedLeavesTheApprovalPendingWithAnInlineNotice() async throws {
        let host = FakeHost()
        host.notice = InlineNotice(title: "Cancelled, nothing was done.")
        let (m, api, _, _) = await make(host: host)
        let r = try #require(m.pending.first)
        await m.decide(r, approved: true)
        #expect(!api.calls.contains { $0.hasPrefix("decide") })
        #expect(m.pending.count == 3)
        #expect(m.approvalNotices[r.key]?.title == "Cancelled, nothing was done.")
    }

    @Test func theCoreSayingStepUpRequiredElevatesAndRetriesOnce() async throws {
        let (m, api, host, _) = await make()
        api.failNext = CoreError.stepUpRequired
        let r = try #require(m.pending.first)
        await m.decide(r, approved: false)
        #expect(host?.asked.map(\.1) == [false, true])
        #expect(
            api.calls.filter { $0.hasPrefix("decide") }.count == 2
                || m.transcripts[r.session]?.approvals[r.id]?.decision == false)
    }

    @Test func aRefusedDecisionTakesTheChoiceBackAndSaysWhy() async throws {
        let (m, api, _, _) = await make()
        api.failNext = CoreError.http(status: 502, code: "runner_failed", message: "no such request waits")
        let r = try #require(m.pending.first)
        await m.decide(r, approved: true)
        #expect(m.pending.count == 3)
        #expect(m.approvalNotices[r.key]?.detail.contains("No such request") == true)
    }

    @Test func aNewApprovalOnTheFeedReachesTheBellAndMacOS() async {
        let (m, api, _, n) = await make()
        api.append(
            "as_01JC4X7Q3MZ8N5V2K9R004",
            [.approvalRequest(id: "req_new", tool: "Bash", input: "rm -rf node_modules", timeoutSecs: 300)])
        api.update("as_01JC4X7Q3MZ8N5V2K9R004") { $0.state = .running }
        await m.handle(
            .event(
                AgentEvent(
                    kind: "agent.approval_requested", session: "as_01JC4X7Q3MZ8N5V2K9R004", request: "req_new",
                    tool: "Bash")))
        #expect(m.pending.count == 4)
        #expect(m.shell.bell.items.contains { $0.id == "agents.ap.as_01JC4X7Q3MZ8N5V2K9R004.req_new" })
        #expect(n.posted == ["agents.ap.as_01JC4X7Q3MZ8N5V2K9R004.req_new"])
        m.notifyApprovals = false
        api.append(
            "as_01JC4X7Q3MZ8N5V2K9R004", [.approvalRequest(id: "req_2", tool: "Bash", input: "ls", timeoutSecs: 300)])
        await m.handle(
            .event(AgentEvent(kind: "agent.approval_requested", session: "as_01JC4X7Q3MZ8N5V2K9R004", request: "req_2"))
        )
        #expect(n.posted.count == 1 && m.pending.count == 5)
    }

    @Test func accountBannersAreForAdminsAndFollowTheirTile() async {
        let (m, _, _, n) = await make()
        m.postAccountBanner("account_health", "a1", "Work is not working", "")
        #expect(n.posted.isEmpty, "a device without admin gets no account banners")
        m.isAdmin = true
        m.postAccountBanner("account_health", "a1", "Work is not working", "")
        m.setNotifies("account_expired", false)
        m.postAccountBanner("account_expired", "a2", "Work was turned off", "")
        #expect(n.posted == ["a1"] && m.notifies("account_health") && !m.notifies("account_expired"))
    }

    @Test func aGapRefetchesTheListAndTheTranscripts() async {
        let (m, api, _, _) = await make()
        api.add(
            AgentSessionInfo(
                id: "as_late", runner: "d_mac", harness: "codex", state: .running, createdAt: Date(), updatedAt: Date(),
                index: 99))
        await m.handle(.gap)
        #expect(m.sessions.session("as_late") != nil)
    }

    @Test func transcriptEventsAppendToAnOpenTranscriptOnly() async {
        let (m, api, _, _) = await make()
        let id = "as_01JC4X7Q3MZ8N5V2K9R001"
        // The open transcript loads in the background; read its end only once it is there.
        #expect(await until { (m.transcripts[id]?.lastSeq ?? 0) > 0 })
        let before = m.transcripts[id]?.lastSeq ?? 0
        api.append(id, [.assistant("more")])
        await m.handle(.event(AgentEvent(kind: "agent.transcript", session: id, from: before + 1, to: before + 1)))
        #expect(m.transcripts[id]?.lastSeq == before + 1)
        let ended = "as_01JC4X7Q3MZ8N5V2K9R006"
        let calls = api.calls.filter { $0 == "transcript" }.count
        await m.handle(.event(AgentEvent(kind: "agent.transcript", session: ended)))
        #expect(api.calls.filter { $0 == "transcript" }.count == calls)  // nobody is reading it
    }

    @Test func anUnknownEventKindIsSkipped() async {
        let (m, _, _, _) = await make()
        await m.handle(.event(AgentEvent(kind: "agent.from_the_future", session: "as_x")))
        #expect(m.sessions.items.count == 12)
    }

    @Test func theComposerSendsOnlyWhileRunningOrFinishedWell() async throws {
        let (m, api, host, _) = await make()
        let running = "as_01JC4X7Q3MZ8N5V2K9R001"
        let ended = "as_01JC4X7Q3MZ8N5V2K9R006"
        api.update(ended) { $0.outcome = .failed }
        await m.reloadAll()
        m.drafts[running] = "hello"
        m.drafts[ended] = "hello"
        #expect(m.canSend(running) && !m.canSend(ended))
        await m.send(running)
        #expect(api.calls.contains("send") && host?.asked.count == 1 && m.drafts[running] == "")
        m.drafts[running] = String(repeating: "x", count: 16 * 1024 + 1)
        #expect(!m.canSend(running))
    }

    @Test func cancelActsAtOnceAndTheToastHasNoUndo() async throws {
        let (m, api, _, _) = await make()
        let id = "as_01JC4X7Q3MZ8N5V2K9R001"
        m.cancel(id)
        #expect(m.shell.sheet == nil, "no question")
        let toast = try #require(m.shell.toast)
        #expect(toast.message.contains("Cancelling") && toast.undo == nil, "it cannot be taken back")
        #expect(await until { m.sessions.session(id)?.over == true })
        #expect(api.calls.contains("cancel"))
    }

    /// 2026-12-03: the Core refuses to stop a session whose repos hold unsaved work; the app asks Continue or Discard.
    @Test func aStopRefusedForUnsavedWorkAsksAndDiscardEndsIt() async throws {
        let api = FakeAgentsAPI.prototypeWorld()
        let id = "as_01JC4X7Q3MZ8N5V2K9R001"
        api.unsavedWork = [id]
        let (m, _, _, _) = await make(api)
        m.cancel(id)
        #expect(await until { m.shell.sheet != nil })
        let sheet = try #require(m.shell.sheet)
        #expect(sheet.title == "This session has unsaved work" && sheet.message.contains("unsaved work in web"))
        #expect(m.sessions.session(id)?.live == true && m.stopping[id] == nil, "still open")
        let discard = try #require(sheet.actions.first { $0.label == "Discard and End" })
        discard.run()
        #expect(await until { m.sessions.session(id)?.over == true })
        #expect(api.calls.contains("discard"))
    }

    @Test func aCancelTheAgentHasNotObeyedYetShowsAsCancellingAndCannotBeRepeated() async throws {
        let api = FakeAgentsAPI.prototypeWorld()
        api.cancelEndsSession = false
        let (m, _, _, _) = await make(api)
        let id = "as_01JC4X7Q3MZ8N5V2K9R001"
        m.cancel(id)
        #expect(m.stopping[id] == .cancelling, "shown at once, before the Core answers")
        #expect(await until { api.calls.contains("cancel") })
        await m.reloadAll()  // the Core has answered the cancel and the list is read again
        #expect(api.calls.filter { $0 == "cancel" }.count == 1)
        #expect(
            m.sessions.session(id)?.live == true && m.stopping[id] == .cancelling, "still running: reads as cancelling")
        api.update(id) { $0.state = .ended }
        await m.reloadAll()
        #expect(m.sessions.session(id)?.over == true)
    }

    @Test func theSameRequestIdInAnotherSessionIsAnotherApprovalAndNotifiesAgain() async {
        let (m, api, _, n) = await make()
        let a = "as_01JC4X7Q3MZ8N5V2K9R004"
        let b = "as_01JC4X7Q3MZ8N5V2K9R001"
        for s in [a, b] {
            api.append(s, [.approvalRequest(id: "req1", tool: "Bash", input: "git push", timeoutSecs: 300)])
            api.update(s) { $0.state = .running }
            await m.handle(
                .event(AgentEvent(kind: "agent.approval_requested", session: s, request: "req1", tool: "Bash")))
        }
        #expect(n.posted.contains("agents.ap.\(a).req1") && n.posted.contains("agents.ap.\(b).req1"))
        #expect(Set(m.shell.bell.items.map(\.id)).isSuperset(of: ["agents.ap.\(a).req1", "agents.ap.\(b).req1"]))
    }

    @Test func resumeAndWakeGoThroughTouchID() async throws {
        let (m, api, host, _) = await make()
        m.resume("as_01JC4X7Q3MZ8N5V2K9R011")
        m.wake("as_01JC4X7Q3MZ8N5V2K9R006")
        #expect(await until { api.calls.contains("resume") && api.calls.contains("wake") })
        #expect(host?.asked.count == 2)
    }

    @Test func aLiveSessionTakesMessagesAndAFinishedOneDoesNot() async throws {
        let (m, api, _, _) = await make()
        let live = "as_01JC4X7Q3MZ8N5V2K9R004"
        api.update(live) { $0.state = .waiting }
        await m.reloadAll()
        m.drafts[live] = "list the files"
        #expect(m.canSend(live))
        await m.send(live)
        #expect(api.calls.contains("send") && !api.calls.contains("wake"))
        #expect(m.drafts[live] == "")
        // The first message names a session nobody named.
        #expect(m.title(m.sessions.session(live)!) != "")
        let done = "as_01JC4X7Q3MZ8N5V2K9R006"
        m.drafts[done] = "again"
        #expect(!m.canSend(done))
    }

    @Test func stopTurnKeepsTheSessionOpenAndEndSessionClosesIt() async throws {
        let (m, api, _, _) = await make()
        let id = "as_01JC4X7Q3MZ8N5V2K9R004"
        api.update(id) { $0.state = .running }
        await m.reloadAll()
        m.stopTurn(id)
        #expect(await until { m.sessions.session(id)?.idle == true })
        #expect(api.calls.contains("stopTurn"))
        #expect(m.canWrite(m.sessions.session(id)!) && !m.canStopTurn(m.sessions.session(id)!))
        m.end(id)
        #expect(m.shell.sheet == nil, "ending asks nothing")
        #expect(await until { m.sessions.session(id)?.live == false })
        #expect(api.calls.contains("end"))
        #expect(m.shell.toast?.message.contains("Ended") == true && m.shell.toast?.undo == nil)
    }

    @Test func theEndShortcutAsksFirstAndOnlyConfirmingEnds() async throws {
        let (m, api, _, _) = await make()
        let id = "as_01JC4X7Q3MZ8N5V2K9R004"
        api.update(id) { $0.state = .running }
        await m.reloadAll()
        m.confirmEnd(id)
        let sheet = try #require(m.shell.sheet)
        #expect(sheet.title == "End this session?" && !api.calls.contains("end"))
        sheet.actions.first { $0.label == "Keep Running" }?.run()
        #expect(!api.calls.contains("end"))
        m.confirmEnd(id)
        m.shell.sheet?.actions.first { $0.primary }?.run()
        #expect(await until { api.calls.contains("end") })
    }

    @Test func aNewLiveSessionOpensWithNoPromptAndWaits() async throws {
        let (m, api, _, _) = await make()
        let n = await m.startLiveSession()
        #expect(n == nil)
        #expect(api.calls.contains("create"))
        let made = try #require(m.sessions.items.first { $0.id.hasPrefix("as_new") })
        #expect(made.idle && m.selected == made.id)
    }

    @Test func pinAndArchiveAreKeptAcrossModels() async {
        let (m, _, _, _) = await make()
        m.togglePin("a")
        m.toggleArchive("b")
        #expect(m.pinned == ["a"] && m.archived == ["b"])
        m.toggleArchive("b")
        #expect(m.archived.isEmpty)
    }

    @Test func aRefusedNewSessionComesBackAsWords() async {
        let (m, api, _, _) = await make()
        api.failNext = CoreError.http(status: 409, code: "runner_offline", message: "mac-studio is not connected")
        let n = await m.create(NewAgentSession(runner: "d_mac", harness: "claude", prompt: "go"))
        #expect(n?.title == "That runner is offline")
        #expect(n?.detail == "mac-studio is not connected. Pick another runner, or bring this one back online.")
        let ok = await m.create(NewAgentSession(runner: "d_mac", harness: "claude", prompt: "go"))
        #expect(ok == nil && m.shell.panes.contains { $0.id.hasPrefix("agents.s-as_new") })
    }

    @Test func chainsLoadForAdminsAndAreEmptyOtherwise() async {
        let api = FakeAgentsAPI.prototypeWorld()
        api.chainList = [ChainOption(id: 1, name: "daily", isDefault: true, steps: ["claude · sonnet"])]
        let (m, _, _, _) = await make(api)
        await m.loadRunners()
        #expect(m.chains.map(\.name) == ["daily"])
        let (plain, _, _, _) = await make()
        await plain.loadRunners()
        #expect(plain.chains.isEmpty)
    }

    @Test func aBusyRunnerSaysWhatToDo() async {
        let (m, api, _, _) = await make()
        api.failNext = CoreError.http(status: 503, code: "runner_busy", message: "mac-studio has no free slot")
        let n = await m.create(NewAgentSession(runner: "d_mac", harness: "claude", prompt: "go", chain: 1))
        #expect(n?.title == "That runner is too busy right now")
        #expect(n?.detail == "mac-studio has no free slot. Wait a moment and choose Try again, or pick another runner.")
    }

    @Test func aChainForANonAdminIsRefusedPlainly() async {
        let (m, api, _, _) = await make()
        api.failNext = CoreError.forbiddenScope
        let n = await m.create(NewAgentSession(runner: "d_mac", harness: "claude", prompt: "go", chain: 1))
        #expect(n?.title == "Only an admin can start an AI session from an account order.")
        #expect(n?.detail.contains("tool") == true)
    }

    @Test func agentIdsFollowTheCoresRule() {
        #expect(SessionSource.validAgent("atlas:1.a_b-c"))
        #expect(!SessionSource.validAgent(""))
        #expect(!SessionSource.validAgent("two words"))
        #expect(!SessionSource.validAgent(String(repeating: "a", count: 65)))
    }

    @Test func theNotificationQuestionIsAskedOnceInTheAppsWordsFirst() async {
        let api = FakeAgentsAPI.prototypeWorld()
        let notifier = FakeNotifier()
        notifier.permission = .notAsked
        let m = AgentsModel(
            shell: ShellModel(), notifier: notifier, defaults: UserDefaults(suiteName: "agents-tests-\(UUID())")!)
        m.attach(api)
        await m.refreshPermission()
        #expect(m.shouldAskAboutNotifications && notifier.requested == 0)
        await m.turnOnNotifications()
        #expect(notifier.requested == 1 && !m.shouldAskAboutNotifications && m.notifierPermission == .allowed)
        m.declineNotificationsForNow()
        #expect(!m.shouldAskAboutNotifications)
    }

    @Test func launcherAndPaneHeadsFollowTheSessions() async {
        let (m, _, _, _) = await make()
        #expect(m.shell.launcher.entry("agents.list") != nil && m.shell.launcher.entry("agents.new")?.isAction == true)
        #expect(m.shell.launcher.entries.filter { $0.id.hasPrefix("agents.s-") }.count == 12)
        m.openSession("as_01JC4X7Q3MZ8N5V2K9R001")
        #expect(m.shell.panes.first?.chip?.label == "Needs You")
    }

    @Test func detachClearsTheBell() async {
        let (m, _, _, _) = await make()
        m.detach()
        #expect(m.shell.bell.items.isEmpty)
    }
}

@MainActor
struct RunnerEventTests {
    @Test func aRunnerEventRefreshesTheRunnerChips() async {
        let api = FakeAgentsAPI.prototypeWorld()
        let m = AgentsModel(
            shell: ShellModel(), notifier: FakeNotifier(), defaults: UserDefaults(suiteName: "rt-\(UUID())")!,
            host: FakeHost())
        m.attach(api)
        await m.reloadAll()
        #expect(m.runners.first { $0.id == "d_ora" }?.online == true)
        api.runnerList = api.runnerList.map { r in
            var r = r
            if r.id == "d_ora" { r.online = false }
            return r
        }
        await m.handle(.event(AgentEvent(kind: "runner.disconnected")))
        #expect(m.runners.first { $0.id == "d_ora" }?.online == false)
    }
}
