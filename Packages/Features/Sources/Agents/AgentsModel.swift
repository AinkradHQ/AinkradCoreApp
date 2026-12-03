import CoreKit
import CoreUI
import Foundation
import Observation
import Shell
import SwiftUI

/// Why an elevated action did not run, in words for an inline banner.
public struct InlineNotice: Equatable, Sendable {
    public var title: String
    public var detail: String
    public var symbol: String
    public var tone: Tone
    public init(title: String, detail: String = "", symbol: String = "exclamationmark.triangle", tone: Tone = .warn) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.tone = tone
    }
}

/// What the app gives this module: Touch ID. Returns nil when the session is elevated, else the notice to show in place.
@MainActor
public protocol AgentsHost: AnyObject {
    func elevate(reason: String, force: Bool) async -> InlineNotice?
    /// The runner built into this Mac, once it is registered; nil otherwise.
    var thisMacRunnerID: String? { get }
    /// Opens a new terminal on a runner (the Terminals module owns it), in `session`'s folder when the Core can.
    func openTerminal(on runner: String, session: String?)
    /// A live terminal for the session's Terminal tab (the Terminals module draws it); nil where there is none.
    func embeddedTerminal(on runner: String, session: String) -> AnyView?
}

extension AgentsHost {
    public var thisMacRunnerID: String? { nil }
    public func openTerminal(on runner: String, session: String?) {}
    public func embeddedTerminal(on runner: String, session: String) -> AnyView? { nil }
}

struct ElevationDeclined: Error { let notice: InlineNotice }

public enum BindingsPhase: Equatable, Sendable {
    case loading, ready
    case failed(String)
}

public enum AgentFilter: String, CaseIterable, Sendable { case all, needsYou, active, ended }
public enum AgentsLink: Equatable, Sendable {
    case live, reconnecting
    case ended(String)
}

/// The agents area: the session list, the transcripts, approvals, and everything done to a session. Fed by the Core's event
/// stream; it refetches on a gap. Views read it; they hold no state of the Core's.
@MainActor @Observable
public final class AgentsModel {
    public let shell: ShellModel
    public let sessions = SessionsStore()
    public internal(set) var transcripts: [String: TranscriptStore] = [:]
    /// The answer each session is writing right now (`agent.partial`), until its own entry arrives (AgentsModel+Partial).
    public internal(set) var partials: [String: AnswerPartial] = [:]
    public internal(set) var runners: [RunnerInfo] = []
    /// The Core's project names by id, for the sidebar's By Project groups. Empty until read, or for a device that may not.
    public internal(set) var projectNames: [Int64: String] = [:]
    /// Chains a session can start from. Empty for a device that is not an admin: the sheet then offers a harness only.
    public internal(set) var chains: [ChainOption] = []
    public internal(set) var link: AgentsLink = .live
    public var filter: AgentFilter = .all
    /// What is typed in each session's composer.
    /// Kept on this Mac as it changes, so a half-written message survives a relaunch and a send that finishes after the pane
    /// switched cannot bring a sent draft back (F-32).
    /// Where you are in each session's waiting question: shared by its card in the conversation and the composer's keys.
    var questionStates: [String: QuestionState] = [:]
    public var drafts: [String: String] = [:] {
        didSet {
            for (id, text) in drafts where oldValue[id] != text { DraftStore.save(id, text) }
            for id in oldValue.keys where drafts[id] == nil { DraftStore.save(id, "") }
        }
    }
    /// Messages typed during a turn, held here and sent when the turn ends (`AgentsModel+Queue`). Kept on this Mac (F-13).
    public var queued: [String: [QueuedMessage]] = [:] {
        didSet { QueueStore.save(queued, in: defaults) }
    }
    /// Sessions whose queue failed to send: it waits for the person (send, edit or a new message) instead of retrying on every
    /// event (F-2).
    /// Sessions whose held queue did not reach the Core: the conversation says "Not Sent" with a Retry.
    var queueHeld: Set<String> = []
    /// A new session is being started (⌘N, Ask AI): a second press while it is in flight is ignored (F-35).
    @ObservationIgnored var starting = false
    /// The words of the draft's first Send while the Core starts its session: the screen shows them at once (2026-12-01:
    /// the New Session screen stayed put for seconds after Send).
    var draftSending: String?
    /// The list was asked for by name (the sidebar, Esc from Needs You): it shows even with nothing in it. Opened as the
    /// app's front page with nothing to show, AI Sessions goes straight to New Session (Ahmed, 2026-12-02).
    var listStays = false
    /// A session whose header should open its rename field (Rename… from the sidebar).
    public var renameRequest: String?
    /// A session whose conversation should open its find bar (Find from the sidebar).
    var findRequest: String?
    /// Sessions started from New Session with their first message: never shown as an empty start screen, even before
    /// the Core's transcript has the message (it flashed back to "What should we work on?", 2026-12-01).
    var startedWithWords: [String: String] = [:]
    /// Sessions whose title was looked for already, so a row scrolling in again does not ask again (F-20).
    @ObservationIgnored var titleTried: Set<String> = []
    /// Sessions whose first-prompt lookup has come back (found or not): observed, but written once per batch, so a sidebar
    /// scrolling through a hundred rows redraws a few times, not once per row (the 2026-11-30 scroll stutter).
    var titleChecked: Set<String> = []
    @ObservationIgnored var titleBatch: [(id: String, line: String?)] = []
    @ObservationIgnored var titleFlush: Task<Void, Never>?
    /// Files touched per session, by transcript revision (F-16), and the diff counts of each edit entry by seq.
    @ObservationIgnored var touchCache: [String: TouchCache] = [:]
    /// What each launcher entry showed when last registered (F-24).
    @ObservationIgnored var launcherSig: [String: String] = [:]
    /// The approvals of one `syncDerived` pass, worked out once (F-24).
    @ObservationIgnored var pendingPass: [ApprovalRequest]?
    /// Transcripts by last use, newest last, to let go of the ones nobody looks at (F-15).
    @ObservationIgnored var transcriptUse: [String] = []
    /// The folders listed so far per session, by directory ("" is the root): the Files tab and the @ picker read them.
    var folders: [String: [String: FolderListing]] = [:]
    /// Each session's git repos by folder, as its runner last read them (the Changes tab).
    var repoStates: [String: [String: RepoGitState]] = [:]
    /// The Core has the API 95 session routes: the tree, revert, write, effort and always-allow show only then.
    var sessionTools = false
    /// Files attached to each session's message, sent as `@path` after its words (pasted, dropped or picked).
    public var attachments: [String: [URL]] = [:]
    /// The quick popup's prompt, carried into the advanced sheet.
    public var draftPrompt = ""
    /// The chain picked on the quick sheet's chip, carried into the advanced sheet.
    public var draftChain: Int64?
    public internal(set) var sending: Set<String> = []
    /// Sessions asked to stop that have not ended yet: the Core answers a cancel at once but the agent only stops after its tool
    /// call in flight (or the runner's grace), so the session reads as still running until then. Shown as "Cancelling".
    public internal(set) var stopping: [String: StopKind] = [:]
    /// Inline outcome of the last thing done to a session (composer, cancel, resume…), cleared by the next try.
    public internal(set) var notices: [String: InlineNotice] = [:]
    /// Approvals being decided, and why one did not go through.
    public internal(set) var deciding: Set<String> = []
    public internal(set) var approvalNotices: [String: InlineNotice] = [:]
    public internal(set) var notifierPermission: NotificationPermission = .notAsked
    public var selected: String?
    /// The runner the New session sheet starts on (set by the runner page); nil: the best ready one.
    public var newSessionRunner: String?
    /// The project the New session sheet opens on (the empty session's "Or start in a project"); nil: a fresh folder.
    var newSessionPlace: ConversationWords.Place?
    /// Each session's name: the first line of its prompt (Core sends no title yet, KAN-455). Filled on create, from a loaded
    /// transcript, or by `loadTitle` when a tile shows.
    public internal(set) var titles: [String: String] = [:]
    /// Agents a session can be started as (those with a chain bound). Empty for a device that is not an admin.
    public internal(set) var agentNames: [String] = []
    /// Agent to chain, for Settings, Agents and chains. Empty for a device that is not an admin.
    public internal(set) var bindings: [AgentBinding] = []
    public internal(set) var bindingsPhase: BindingsPhase = .loading
    /// What the last bind or unbind of an agent said, in place, and the agent being written now.
    public internal(set) var bindingNotices: [String: InlineNotice] = [:]
    public internal(set) var bindingBusy: String?
    /// A write came back `forbidden_scope`: this device can read but not change.
    public internal(set) var bindingsReadOnly = false
    /// The AI Sessions sidebar entry, the filters, and what the person pinned or archived by hand (kept on this Mac).
    var scope: SessionScope = .recent
    var filters = SessionFilters()
    public internal(set) var pinned: Set<String> = []
    public internal(set) var archived: Set<String> = []
    /// The notes Lore imported from a session's `.md` files, and how to open one (the app wires both; Agents does not
    /// depend on Lore, D-28).
    @ObservationIgnored public var loreNotes: (@MainActor (String) -> [String])?
    @ObservationIgnored public var openNoteInLore: (@MainActor (String) -> Void)?
    @ObservationIgnored var raiseBudgetHook: ((AgentSessionInfo) -> Void)?
    @ObservationIgnored var titleLoading: Set<String> = []
    /// A palette hit in another session: the entry to bring into view when its screen opens, by session.
    @ObservationIgnored var pendingJump: [String: Int64] = [:]

    var api: (any AgentsAPI)?
    /// Each open session's spend from Core's ledger (`SessionSpend.swift`).
    var ledgers: [String: SessionLedger] = [:]
    /// A run's attempts by run id, and account names by id, for the route cues (`SessionRouteView.swift`).
    var attempts: [String: [AgentSessionInfo]] = [:]
    var accountNames: [Int64: String] = [:]
    weak var host: (any AgentsHost)?
    let notifier: any ApprovalNotifier
    let defaults: UserDefaults
    @ObservationIgnored var feed: Task<Void, Never>?
    /// The load `attach` starts; tests await it so it cannot overlap their own calls.
    @ObservationIgnored var firstLoad: Task<Void, Never>?
    @ObservationIgnored var ticker: Task<Void, Never>?
    @ObservationIgnored var primed = false
    @ObservationIgnored var announced: Set<String> = []
    @ObservationIgnored var registered: Set<String> = []
    @ObservationIgnored var launcherIDs: Set<String> = []
    #if DEBUG
    /// Opens the ⌘J palette on this query in the snapshot walk; nil closes it.
    public var debugPaletteQuery: String?
    /// Opens this sidebar row's right-click menu in the snapshot walk.
    public var debugRowMenu: String?
    /// Which Inbox tab the snapshot walk shows (`all`, `answers`, `reviews`, `problems`).
    public var debugInboxTab: String?
    @ObservationIgnored var held: [AgentSessionInfo] = []
    /// Which source the New session sheet opens on in the snapshot walk (`chain`, `agent` or `busy`).
    @ObservationIgnored public var debugSource: String?
    @ObservationIgnored var debugChainList: [ChainOption]?
    /// Keeps the Agents and chains page in the state a snapshot scene set (loading, failed) instead of reading again.
    @ObservationIgnored var debugFreezeBindings = false
    #endif

    public init(
        shell: ShellModel, notifier: any ApprovalNotifier, defaults: UserDefaults = .standard,
        host: (any AgentsHost)? = nil
    ) {
        self.shell = shell
        self.notifier = notifier
        self.defaults = defaults
        self.host = host
        pinned = Set(defaults.stringArray(forKey: "aisessions.pinned") ?? [])
        archived = Set(defaults.stringArray(forKey: "aisessions.archived") ?? [])
        queued = QueueStore.load(from: defaults)
        registerBase()
        notifier.onOpen = { [weak self] id in
            if id == "connections" {
                self?.shell.launcher.entry("connections")?.run()
            } else if !id.isEmpty {
                self?.openSession(id)
            }
        }
    }

    /// A notification that is not about a session (a connection that needs you, CN5); a click opens Connections.
    public func notifyConnections(id: String, title: String, body: String) {
        notifier.post(id: id, title: title, body: body, session: "connections")
    }

    func setChains(_ list: [ChainOption]) {
        #if DEBUG
        chains = debugChainList ?? list
        #else
        chains = list
        #endif
    }

    public func setHost(_ host: any AgentsHost) { self.host = host }

    // MARK: preferences

    /// Banners for new approvals. On by default; the macOS permission still has the last word.
    public var notifyApprovals: Bool {
        get {
            access(keyPath: \.notifyApprovals)
            return defaults.object(forKey: "agents.notify.approvals") as? Bool ?? true
        }
        set {
            withMutation(keyPath: \.notifyApprovals) { defaults.set(newValue, forKey: "agents.notify.approvals") }
        }
    }

    /// This device holds the admin scope: only then does the Core send it account news, and only then the tiles show.
    public var isAdmin = false

    /// Banners for the account push kinds (`account_health`, `account_failover`, `account_expired`). On by default.
    public func notifies(_ pushKind: String) -> Bool {
        access(keyPath: \.notifyApprovals)
        return defaults.object(forKey: "agents.notify.\(pushKind)") as? Bool ?? true
    }
    public func setNotifies(_ pushKind: String, _ on: Bool) {
        withMutation(keyPath: \.notifyApprovals) { defaults.set(on, forKey: "agents.notify.\(pushKind)") }
    }

    /// A banner for an account event, when the person wants that kind and macOS allows it.
    public func postAccountBanner(_ pushKind: String, _ id: String, _ title: String, _ body: String) {
        guard isAdmin, notifies(pushKind) else { return }
        notifier.post(id: id, title: title, body: body, session: "")
    }

    /// The app has put its own question about notifications to the person once. Never again on its own.
    public var askedAboutNotifications: Bool {
        get {
            access(keyPath: \.askedAboutNotifications)
            return defaults.bool(forKey: "agents.notify.asked")
        }
        set {
            withMutation(keyPath: \.askedAboutNotifications) { defaults.set(newValue, forKey: "agents.notify.asked") }
        }
    }

    /// Show the polite question: macOS has not been asked and the person has not been either.
    public var shouldAskAboutNotifications: Bool { notifierPermission == .notAsked && !askedAboutNotifications }

    public func refreshPermission() async {
        await notifier.refresh()
        notifierPermission = notifier.permission
    }

    /// The person said yes in the app's words: now macOS asks, once.
    public func turnOnNotifications() async {
        askedAboutNotifications = true
        notifierPermission = await notifier.request()
    }

    public func declineNotificationsForNow() { askedAboutNotifications = true }

    // MARK: connection

    /// Starts following the Core. The stream goes first so nothing that happens during the first load is missed.
    public func attach(_ api: any AgentsAPI) {
        detach()
        self.api = api
        link = .live
        feed = Task { [weak self] in
            for await f in api.events() {
                guard let self, !Task.isCancelled else { return }
                await self.handle(f)
            }
        }
        Task { await refreshPermission() }
        firstLoad = Task { await reloadAll() }
    }

    public func detach() {
        feed?.cancel()
        ticker?.cancel()
        feed = nil
        ticker = nil
        api = nil
        primed = false
        announced = []
        for id in registered { shell.bell.remove(id) }
        registered = []
    }

    /// The list, the runners' names and every live session's tail (a pending approval is only in a transcript).
    public func reloadAll() async {
        guard let api else { return }
        await sessions.reload(api, keeping: Set(transcripts.keys))
        if let r = try? await api.runners() { runners = r }
        if let names = try? await api.projectNames() { projectNames = names }
        setChains((try? await api.chains()) ?? [])
        agentNames = (try? await api.agents()) ?? []
        await loadBindings()
        for s in sessions.items where s.live && transcripts[s.id] == nil { _ = store(s.id) }
        // Only what is open or live is read again; the rest reads when it is opened (F-15).
        let open = openSessionIDs
        for (id, t) in transcripts where open.contains(id) || sessions.session(id)?.live == true {
            await t.refresh(api, knownLast: sessions.session(id)?.lastSeq ?? 0)
            await loadHeld(id)
        }
        // A queue for a session that cannot take a message any more goes back into its field, not into the void.
        for id in Array(queued.keys) {
            if let s = sessions.session(id), !canReply(s) {
                editAllQueued(id)
            }
        }
        syncDerived()
        primed = true
    }

    func store(_ id: String) -> TranscriptStore {
        if let t = transcripts[id] { return t }
        let t = TranscriptStore(sessionID: id)
        transcripts[id] = t
        return t
    }

    /// The sessions with a pane open (or selected): their transcripts stay.
    var openSessionIDs: Set<String> {
        var ids = Set(shell.allPanes.compactMap { $0.id.hasPrefix("agents.s-") ? String($0.id.dropFirst(9)) : nil })
        if let selected { ids.insert(selected) }
        return ids
    }

    /// Lets go of the transcripts nobody looks at: keeps the ten used last, plus every live or open one (F-15).
    func evictTranscripts(keeping id: String) {
        transcriptUse.removeAll { $0 == id }
        transcriptUse.append(id)
        let open = openSessionIDs
        let keep = Set(transcriptUse.suffix(10))
        for gone in transcriptUse
        where !keep.contains(gone) && !open.contains(gone) && sessions.session(gone)?.live != true {
            transcripts[gone] = nil
            folders[gone] = nil
            repoStates[gone] = nil
            ledgers[gone] = nil
            touchCache[gone] = nil
        }
        transcriptUse = transcriptUse.filter { transcripts[$0] != nil }
    }

    /// A session's transcript, loaded on first ask.
    public func transcript(_ id: String) -> TranscriptStore {
        let first = transcripts[id] == nil
        let t = store(id)
        if first { evictTranscripts(keeping: id) }
        if first, let api {
            Task { [weak self] in
                await t.refresh(api, knownLast: self?.sessions.session(id)?.lastSeq ?? 0)
                await self?.loadHeld(id)
                self?.syncDerived()
            }
        }
        return t
    }

    public func retryList() { Task { await reloadAll() } }
    /// Reads a transcript that failed to load again (the banner's Try Again); does nothing for one that loaded.
    public func retryTranscript(_ id: String) {
        guard let api, let t = transcripts[id], case .failed = t.load else { return }
        Task { [weak self] in
            await t.refresh(api, knownLast: self?.lastSeq(id) ?? 0)
            await self?.loadHeld(id)
            self?.syncDerived()
        }
    }
    /// Live updates stopped for good (`link` is `.ended`): follow the Core again.
    public func reconnect() { if let api { attach(api) } }
    public func loadMore() { if let api { Task { await sessions.loadMore(api) } } }
    public func loadEarlier(_ id: String) {
        guard let api, let t = transcripts[id] else { return }
        Task { await t.loadEarlier(api) }
    }

    // MARK: events

    func handle(_ f: AgentFeed) async {
        switch f {
        case .live: link = .live
        case .reconnecting: link = .reconnecting
        case .gap: await reloadAll()
        case .ended(let why): link = .ended(why)
        case .event(let e): await apply(e)
        }
    }

    func apply(_ e: AgentEvent) async {
        guard let api else { return }
        if e.kind.hasPrefix("runner.") {  // a runner came or went: its chip and slots must follow
            if let r = try? await api.runners() { runners = r }
            return
        }
        guard let id = e.session else { return }
        if e.kind == "agent.partial" { return livePartial(e, id) }
        defer { settlePartial(id) }
        switch e.kind {
        case "agent.created", "agent.state", "agent.ended", "agent.message", "agent.turn_ended", "agent.title",
            "agent.renamed":
            await refreshSession(id)
            if e.kind != "agent.created", let t = transcripts[id] { await t.refresh(api, knownLast: lastSeq(id)) }
        case "agent.transcript":
            if let t = transcripts[id], e.to.map({ t.lastSeq < $0 }) ?? true {
                // The running answer's cost moves with its transcript (Core API minor 82).
                // ponytail: one session read per entry of an open session; debounce if bursts get heavy.
                if sessions.session(id)?.turnCostMicros != nil { await refreshSession(id) }
                await t.refresh(api, knownLast: lastSeq(id))
            }
        case "agent.approval_requested", "agent.approval_decided":
            await refreshSession(id)
            await store(id).refresh(api, knownLast: lastSeq(id))
            await loadHeld(id)
        default: break  // a kind this build does not know
        }
        syncDerived()
    }

    /// The Code Mode writes the Core holds for this session. A failed read keeps what is shown.
    func loadHeld(_ id: String) async {
        guard let api, let list = try? await api.approvals(id) else { return }
        store(id).holdCore(list)
    }

    func lastSeq(_ id: String) -> Int64 { sessions.session(id)?.lastSeq ?? 0 }

    func refreshSession(_ id: String) async {
        guard let api, let s = try? await api.session(id) else { return }
        sessions.upsert(s)
    }

    // MARK: derived

    public func runnerName(_ id: String) -> String { runners.first { $0.id == id }?.name ?? id }

    /// Approvals nobody has answered yet, oldest first.
    public var pending: [ApprovalRequest] { pendingPass ?? computePending() }

    func computePending() -> [ApprovalRequest] {
        let now = Date()
        return transcripts.values.flatMap { t in
            let over = sessions.session(t.sessionID)?.over ?? false
            return t.approvals.values.filter { $0.status(now: now, sessionOver: over) == .pending }
        }
        .sorted { $0.requestedAt < $1.requestedAt }
    }

    /// Approvals answered or expired in this run, newest first, for the inbox's Decided list.
    public var decided: [ApprovalRequest] {
        let now = Date()
        return transcripts.values.flatMap { t in
            let over = sessions.session(t.sessionID)?.over ?? false
            return t.approvals.values.filter { $0.status(now: now, sessionOver: over) != .pending }
        }
        .sorted { $0.requestedAt > $1.requestedAt }
    }

    /// What a session's pane shows above its composer: what waits on you, and the latest request nobody answered in time (while the
    /// session is still going, so you know to ask it again).
    public func cards(for id: String) -> [ApprovalRequest] {
        let now = Date()
        guard let t = transcripts[id] else { return [] }
        let over = sessions.session(id)?.over ?? false
        let all = t.approvalList
        let waiting = all.filter { $0.status(now: now, sessionOver: over) == .pending }
        let lapsed = over ? nil : all.last { $0.status(now: now, sessionOver: over) == .expired }
        return waiting + (lapsed.map { [$0] } ?? [])
    }

    /// "Waiting on you": approvals nobody has answered, and nothing else. Alerts and Brain-inbox items are counted by their own
    /// owners. The list header, the filter, the footer and the shell's status bar and bell all read this one number.
    public var waitingOnYou: Int { pending.count }

    /// Running and needing-you AI sessions, counted by the list's own index, so the status chip, the list's sidebar and
    /// its groups always agree.
    public var sessionCounts: (running: Int, needYou: Int) {
        let c = makeIndex().counts
        return (c[.running] ?? 0, c[.needsYou] ?? 0)
    }

    public func waiting(_ id: String) -> Bool { pending.contains { $0.session == id } }

    public func shown() -> [AgentSessionInfo] {
        let waitingIDs = Set(pending.map(\.session))
        let rows = sessions.items.filter { s in
            switch filter {
            case .all: true
            case .needsYou: waitingIDs.contains(s.id)
            case .active: s.live
            case .ended: s.over
            }
        }
        return rows.sorted { waitingIDs.contains($0.id) && !waitingIDs.contains($1.id) }
    }

    public func count(_ f: AgentFilter) -> Int {
        let waitingIDs = Set(pending.map(\.session))
        return sessions.items.filter { s in
            switch f {
            case .all: true
            case .needsYou: waitingIDs.contains(s.id)
            case .active: s.live
            case .ended: s.over
            }
        }.count
    }
}

extension AgentsModel {
    /// What a failure says to a person, in plain words, one line per kind of failure. The Core's own message is kept for the
    /// failures it words well (a refusal); the rest never show a URL error, a status line or a JSON body. The raw text belongs
    /// in a tooltip only.
    nonisolated static func plain(_ error: any Error) -> String {
        guard let e = CoreError.unwrapping(error) else { return fallback(error.localizedDescription) }
        switch e {
        case .offline: return "The Core cannot be reached. Check the connection and try again."
        case .authFailed, .revoked, .sessionExpired, .notPaired:
            return "This Mac is not signed in to the Core any more. Pair it again."
        case .clockSkew: return "This Mac's clock is too far from the Core's. Fix the time and try again."
        case .stepUpRequired, .unlockRequired, .stepUpCancelled: return "This needs Touch ID."
        case .forbiddenScope: return "This Mac is not allowed to do that."
        case .rateLimited: return "Too many requests. Wait a moment and try again."
        case .bodyTooLarge: return "That is too large to send."
        case .coreUnproven, .coreIdentityMismatch, .noSharedMinor, .protocolViolation:
            return "The Core did not answer as expected. Try again in a moment."
        case .pastRetention: return "Some updates were missed. The list was read again."
        case .http(let status, _, let message):
            if message.hasPrefix("HTTP ") || message.first == "{" {
                return fallback(status >= 500 ? "The Core had a problem" : "The Core refused that")
            }
            return message
        case .badRequest(let message), .invalidInput(let message): return message
        default: return fallback(e.localizedDescription)
        }
    }

    private nonisolated static func fallback(_ text: String) -> String {
        text.contains("URLError") || text.contains("NSURLError") || text.first == "{"
            ? "Something went wrong. Try again." : text
    }
}
