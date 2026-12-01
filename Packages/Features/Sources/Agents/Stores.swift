import CoreUI
import Foundation
import Observation

public enum AgentsLoad: Equatable, Sendable {
    case idle, loading, ready
    case failed(String)
}

/// One session's transcript: append-only, held as a window of the tail with earlier pages loaded on demand. The view reads
/// `entries` (visible ones, by seq) so an appended entry adds one row and leaves the others alone.
@MainActor @Observable
public final class TranscriptStore {
    public let sessionID: String
    public private(set) var entries: [TranscriptEntry] = []
    /// The newest seq seen, visible or not: the cursor a refresh continues from.
    public private(set) var lastSeq: Int64 = 0
    /// Entries with seq above this are held. Zero means the start of the transcript is held.
    public private(set) var heldAfter: Int64 = 0
    public private(set) var load: AgentsLoad = .idle
    public private(set) var loadingEarlier = false
    public private(set) var approvals: [String: ApprovalRequest] = [:]
    /// Decisions seen before their request was (an earlier page loads later).
    private var earlyDecisions: [String: Bool] = [:]
    private var earlyDecidedAt: [String: Date] = [:]
    /// Tool calls still waiting for their result, by tool id.
    private var toolSeq: [String: Int64] = [:]
    /// Bumped whenever the entries change, so derived facts (files touched) can be cached per revision.
    public private(set) var revision = 0
    /// Results whose call lies before the window: kept out of sight until the page with the call is loaded (F-40).
    private var orphans: [String: TranscriptEntry] = [:]
    /// Earlier pages were loaded: the window may grow to twice its size before it trims, so they are not thrown away at once.
    private var readingEarlier = false
    @ObservationIgnored private var inflight: Task<Void, Never>?
    @ObservationIgnored private var dirty = false
    static let tail: Int64 = 200
    static let page = 500
    /// How many entries are held at once; the oldest fall out of the window and `loadEarlier` pages them back.
    static let window = 2000

    public init(sessionID: String) { self.sessionID = sessionID }

    public var hasEarlier: Bool { heldAfter > 0 }

    /// The Core-held ids the last `holdCore` listed.
    private var coreHeld: Set<String> = []
    /// Every id the Core ever listed here, so an answered one stays as a card after the Core stops listing it.
    private var coreSeen: Set<String> = []

    /// The Core-held cards of this session, drawn after the transcript's own entries.
    var heldList: [ApprovalRequest] { approvalList.filter { coreSeen.contains($0.id) } }

    /// Takes the Core's list of Code Mode writes it holds now. One it no longer lists was closed (answered, expired, or its
    /// session ended): if nobody here answered it, it goes, because the Core has no word on how it ended.
    func holdCore(_ list: [CoreApproval]) {
        for a in list {
            var r = ApprovalRequest(
                id: a.id, session: sessionID, tool: a.tool, input: a.input, requestedAt: a.requestedAt,
                timeoutSecs: max(1, Int(a.expiresAt.timeIntervalSince(a.requestedAt).rounded())))
            r.decision = approvals[a.id]?.decision
            r.decidedAt = approvals[a.id]?.decidedAt
            approvals[a.id] = r
            coreSeen.insert(a.id)
        }
        let now = Set(list.map(\.id))
        for gone in coreHeld.subtracting(now) where approvals[gone]?.decision == nil {
            approvals[gone] = nil
            coreSeen.remove(gone)
        }
        coreHeld = now
    }

    /// Pending (or lately decided) approvals, oldest first.
    public var approvalList: [ApprovalRequest] { approvals.values.sorted { $0.requestedAt < $1.requestedAt } }

    // MARK: pure updates (tested without a Core)

    /// Adds entries after `lastSeq`, once each and in order: a resend or an out-of-order entry is dropped. Returns how many were
    /// new. A hole in the numbers is the runner's own `gap` entry or the Core's trimming: it is shown, never filled in.
    @discardableResult
    func append(_ page: [TranscriptEntry]) -> Int {
        var added = 0
        for e in page.sorted(by: { $0.seq < $1.seq }) where e.seq > lastSeq {
            lastSeq = e.seq
            added += 1
            absorb(e)
            let e = perTurn(e)
            if foldResult(e) { continue }
            if hasEarlier, case .toolResult(let id, _, _, _, _, _) = e.kind, toolSeq[id] == nil {
                orphans[id] = e
                continue
            }
            switch e.kind {
            case .toolUse(let id, _, _), .toolEdit(let id, _, _, _, _, _, _), .toolTodos(let id, _),
                .subAgent(let id, _, _, _, _, _, _), .plan(let id, _):
                toolSeq[id] = e.seq
            default: break
            }
            if e.visible, !repeatsDecision(e) { entries.append(e) }
        }
        trim()
        if added > 0 { revision += 1 }
        return added
    }

    /// The session's cost at the last turn seen, to turn the cumulative figure of the next one into that turn's own.
    private var costSoFar: Int64?

    /// A `usage` entry carries the session's cost so far; this swaps it for what the turn cost. The first turn held has no
    /// earlier figure to subtract from, so it shows none rather than the whole total.
    func perTurn(_ e: TranscriptEntry) -> TranscriptEntry {
        guard case .turnEnded(let total?, let tokens) = e.kind else { return e }
        defer { costSoFar = total }
        guard let before = costSoFar else {
            return TranscriptEntry(seq: e.seq, at: e.at, kind: .turnEnded(costMicros: nil, tokens: tokens))
        }
        return TranscriptEntry(
            seq: e.seq, at: e.at, kind: .turnEnded(costMicros: max(0, total - before), tokens: tokens))
    }

    /// The Core records one approval twice (the answer the app sent, and the one the harness reports): one row is enough.
    private func repeatsDecision(_ e: TranscriptEntry) -> Bool {
        guard case .approvalDecided(let id, _) = e.kind else { return false }
        return entries.contains {
            if case .approvalDecided(let other, _) = $0.kind { return other == id }
            return false
        }
    }

    /// Keeps the newest `window` entries; what falls off is paged back in by `loadEarlier`. While the person has paged earlier
    /// entries in, the trim waits until the window has doubled, so what they are reading is not taken away the next second.
    /// ponytail: memory is bounded at twice the window; a pin tied to the view's scroll position would be exact.
    func trim() {
        guard entries.count > (readingEarlier ? Self.window * 2 : Self.window) else { return }
        let drop = entries.count - Self.window
        heldAfter = entries[drop - 1].seq
        entries.removeFirst(drop)
        readingEarlier = false
    }

    /// A tool's result joins its call's row (one row for the pair, the way the prototype shows it).
    private func foldResult(_ e: TranscriptEntry) -> Bool {
        guard case .toolResult(let id, _, _, _, _, _) = e.kind, let seq = toolSeq[id],
            let i = entries.lastIndex(where: { $0.seq == seq }), let folded = Self.fold(e, into: entries[i])
        else { return false }
        if let n = folded { entries[i] = n }
        toolSeq[id] = nil
        return true
    }

    /// The call's row with the result folded in; `.some(nil)` when the result says nothing and is just dropped, nil when the row
    /// is not a call this result belongs to. Shared by live appends and earlier pages.
    static func fold(_ result: TranscriptEntry, into call: TranscriptEntry) -> TranscriptEntry?? {
        guard case .toolResult(let id, let name, let ok, let code, let out, let ms) = result.kind else { return nil }
        switch call.kind {
        case .toolEdit(let tid, let n, let path, let old, let new, _, _):
            return .some(
                TranscriptEntry(
                    seq: call.seq, at: call.at,
                    kind: .toolEdit(id: tid, name: n, path: path, old: old, new: new, ok: ok, durationMs: ms)))
        case .toolTodos, .plan:
            return .some(nil)  // the CLI's own answer to a todo update or a plan says nothing
        case .subAgent(let tid, let type, let task, let prompt, _, _, _):
            // The sub-agent's report joins its card.
            return .some(
                TranscriptEntry(
                    seq: call.seq, at: call.at,
                    kind: .subAgent(
                        id: tid, type: type, task: task, prompt: prompt, result: out, ok: ok, durationMs: ms)))
        case .toolUse(_, let n, let summary):
            return .some(
                TranscriptEntry(
                    seq: call.seq, at: call.at,
                    kind: .toolDone(
                        id: id, name: name ?? n, summary: summary, ok: ok, exitCode: code, output: out, durationMs: ms))
            )
        default: return nil
        }
    }

    /// Entries from before the first one held. Calls and results are paired the way `append` does it, and a result that was waiting
    /// for its call joins it now.
    func prepend(_ page: [TranscriptEntry], after: Int64) {
        let first = entries.first?.seq ?? lastSeq + 1
        let raw = page.filter { $0.seq < first }.sorted { $0.seq < $1.seq }
        for e in raw { absorb(e) }
        let latest = costSoFar
        costSoFar = nil
        let older = raw.map(perTurn)
        costSoFar = latest
        var seen = Set<String>()
        let shown = older.filter(\.visible).filter { e in
            guard case .approvalDecided(let id, _) = e.kind else { return true }
            return seen.insert(id).inserted && !repeatsDecision(e)
        }
        var out: [TranscriptEntry] = []
        var calls: [String: Int] = [:]
        for e in shown {
            if case .toolResult(let id, _, _, _, _, _) = e.kind, let i = calls[id],
                let folded = Self.fold(e, into: out[i])
            {
                if let n = folded { out[i] = n }
                calls[id] = nil
                continue
            }
            switch e.kind {
            case .toolUse(let id, _, _), .toolEdit(let id, _, _, _, _, _, _), .toolTodos(let id, _),
                .subAgent(let id, _, _, _, _, _, _), .plan(let id, _):
                calls[id] = out.count
            default: break
            }
            out.append(e)
        }
        // A result held back until its call turned up joins it; a call still unanswered waits for a live result.
        for (id, i) in calls {
            if let r = orphans[id], let folded = Self.fold(r, into: out[i]) {
                if let n = folded { out[i] = n }
                orphans[id] = nil
            } else {
                toolSeq[id] = out[i].seq
            }
        }
        heldAfter = min(heldAfter, after)
        entries.insert(contentsOf: out, at: 0)
        if !hasEarlier {  // nothing earlier can pair with what is left: show it where it belongs
            for o in orphans.values.sorted(by: { $0.seq < $1.seq }) where o.visible {
                entries.insert(o, at: entries.firstIndex { $0.seq > o.seq } ?? entries.count)
            }
            orphans = [:]
        }
        readingEarlier = true
        revision += 1
    }

    func start(after: Int64) {
        heldAfter = after
        lastSeq = max(lastSeq, after)
    }

    private func absorb(_ e: TranscriptEntry) {
        switch e.kind {
        case .approvalRequest(let id, let tool, let input, let timeout):
            var r = ApprovalRequest(
                id: id, session: sessionID, tool: tool, input: input, requestedAt: e.at, timeoutSecs: timeout)
            r.decision = approvals[id]?.decision ?? earlyDecisions[id]
            r.decidedAt = approvals[id]?.decidedAt ?? earlyDecidedAt[id]
            approvals[id] = r
        case .approvalDecided(let id, let approved):
            if approvals[id] != nil {
                approvals[id]?.decision = approved
                if approvals[id]?.decidedAt == nil { approvals[id]?.decidedAt = e.at }
            } else {
                earlyDecisions[id] = approved
                earlyDecidedAt[id] = e.at
            }
        default: break
        }
    }

    /// The Core closed this request and no answer is held: show it expired (F-27).
    func close(_ id: String) {
        guard approvals[id]?.decision == nil else { return }
        approvals[id]?.closed = true
    }

    /// The person's choice shown at once; `unmark` takes it back when the Core refuses.
    func mark(_ id: String, approved: Bool) {
        approvals[id]?.decision = approved
        approvals[id]?.decidedAt = Date()
    }
    func unmark(_ id: String) {
        approvals[id]?.decision = nil
        approvals[id]?.decidedAt = nil
    }

    // MARK: fetching

    /// The tail of the transcript the first time, then whatever came after `lastSeq`. Calls that overlap share the run in flight
    /// (which goes once more, so what arrived meanwhile is read) and return when it is done.
    func refresh(_ api: any AgentsAPI, knownLast: Int64) async {
        if let running = inflight {
            dirty = true
            await running.value
            return
        }
        let task = Task { await self.run(api, knownLast: knownLast) }
        inflight = task
        await task.value
        inflight = nil
    }

    private func run(_ api: any AgentsAPI, knownLast: Int64) async {
        if load != .ready { load = .loading }
        repeat {
            dirty = false
            do {
                if lastSeq == 0 && heldAfter == 0 && knownLast > Self.tail { start(after: knownLast - Self.tail) }
                while true {
                    let page = try await api.transcript(sessionID, after: lastSeq, limit: Self.page)
                    let n = append(page.entries)
                    if page.entries.count < Self.page || n == 0 { break }
                }
                load = .ready
            } catch {
                if entries.isEmpty { load = .failed(Self.words(error)) } else if load == .loading { load = .ready }
                return
            }
        } while dirty
    }

    func loadEarlier(_ api: any AgentsAPI) async {
        guard hasEarlier, !loadingEarlier else { return }
        loadingEarlier = true
        defer { loadingEarlier = false }
        let from = max(0, heldAfter - Self.tail)
        guard let page = try? await api.transcript(sessionID, after: from, limit: Int(heldAfter - from)) else { return }
        prepend(page.entries, after: from)
    }

    /// The events were trimmed: what is held may be stale, so go on from the newest seq (the transcript only grows).
    func resync(_ api: any AgentsAPI, knownLast: Int64) async { await refresh(api, knownLast: knownLast) }

    static func words(_ error: any Error) -> String { AgentsModel.plain(error) }
}

/// The list of sessions, newest first, paged by `index`.
@MainActor @Observable
public final class SessionsStore {
    public private(set) var items: [AgentSessionInfo] = []
    public private(set) var load: AgentsLoad = .idle
    public private(set) var hasMore = true
    public private(set) var loadingMore = false
    /// Tokens used per session as this Mac has seen them change, oldest first. The Core reports a total, not a history, so the
    /// burn chart is what this app sampled: it starts empty and fills while the app watches.
    public private(set) var burn: [String: [Double]] = [:]
    /// The older pages failed to load (a retry row shows) / the last refresh of the list failed while a list is shown.
    public private(set) var loadMoreFailed = false
    public private(set) var reloadFailed = false
    /// "Load more" continues below this row: set only from a page the Core sent, never from a session that was upserted.
    private var pageCursor: Int64?
    static let page = 50
    static let maxPages = 5
    static let burnKeep = 48

    public init() {}

    /// New Session before its first message (Ahmed, 2026-12-01): shown like a session, never listed, nothing on the Core yet.
    public var draft: AgentSessionInfo?

    public func session(_ id: String) -> AgentSessionInfo? { items.first { $0.id == id } ?? (draft?.id == id ? draft : nil) }

    /// A newer view of a session replaces it in place; a new one goes where its creation time puts it. An older reply (a POST
    /// that waited on the runner while an event already brought the session's end) never overwrites a newer view.
    public func upsert(_ s: AgentSessionInfo) {
        if Self.background(s) {
            items.removeAll { $0.id == s.id }
            return
        }
        if let i = items.firstIndex(where: { $0.id == s.id }) {
            if Self.isOlder(s, than: items[i]) { return }
            sample(s)
            if case .ended = s.state, case .ended = items[i].state {
            } else if case .ended = s.state {
                let end = AgentWords.status(s, waiting: false)
                if end.tone == .fail { CoreAnnounce.post("A session ended with an error: \(end.label)") }
            }
            if items[i] != s { items[i] = s }
        } else {
            sample(s)
            let at = items.firstIndex { $0.createdAt <= s.createdAt } ?? items.count
            items.insert(s, at: at)
        }
    }

    /// Sessions the Core runs for itself (a module drives them, like the Brain's distillation), which the person never
    /// started and never reads: they stay out of every list and count (Ahmed, 2026-11-30). A Core before API 113 sends no
    /// owner, so the title the Brain gives a sealed one still counts. The Core's modules start theirs with no owner today
    /// (Brain's distil/judge/tidy, Design's compose), so the agent they name counts too.
    static func background(_ s: AgentSessionInfo) -> Bool {
        s.ownerModule != nil
            || s.title?.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Brain distillation") == .orderedSame
            || moduleAgents.contains { s.route?.agent?.hasPrefix($0) == true }
    }

    /// ponytail: the module agent names the Core uses today; a Core that sets `owner_module` on them makes this moot.
    static let moduleAgents = ["brain-", "design-"]

    static func isOlder(_ s: AgentSessionInfo, than held: AgentSessionInfo) -> Bool {
        s.updatedAt < held.updatedAt || s.lastSeq < held.lastSeq
    }

    /// Notes a session's token total when it changed since the last sample.
    func sample(_ s: AgentSessionInfo) {
        guard let t = s.usage?.tokens else { return }
        var list = burn[s.id] ?? []
        guard list.last != Double(t) else { return }
        list.append(Double(t))
        if list.count > Self.burnKeep { list.removeFirst(list.count - Self.burnKeep) }
        burn[s.id] = list
    }

    /// The cost of every loaded session that reported one, and how many did not.
    public var totalCostMicros: Int64 { items.reduce(0) { $0 + ($1.usage?.costMicros ?? 0) } }

    #if DEBUG
    func debugSeedBurn(_ id: String, _ values: [Double]) { burn[id] = values }

    func debugSet(load: AgentsLoad, items: [AgentSessionInfo]? = nil) {
        self.load = load
        if let items { self.items = items }
    }
    #endif

    /// The newest pages: a page is 50, and the read goes on while a page still holds a live session (a pending approval lives
    /// only in a live session's transcript). `keeping` are sessions that stay even when older than what was read (an open pane).
    /// ponytail: a live session behind a page of ended ones is still missed; the Core wants a `live=true` filter.
    func reload(_ api: any AgentsAPI, keeping: Set<String> = []) async {
        if items.isEmpty { load = .loading }
        do {
            var page = try await api.sessions(before: nil, limit: Self.page)
            var more = page
            var pages = 1
            while more.count >= Self.page, more.contains(where: \.live), pages < Self.maxPages,
                let cursor = more.last?.index
            {
                more = try await api.sessions(before: cursor, limit: Self.page)
                page += more
                pages += 1
            }
            let full = more.count >= Self.page
            // A session newer than the page (created while it was in flight) stays, and so does what "load more" or a
            // notification brought in from below it; the rest is replaced. The held copy wins when it is newer (F-11).
            let held = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let ids = Set(page.map(\.id))
            let top = page.first?.createdAt ?? .distantPast
            let bottom = page.last?.createdAt ?? .distantFuture
            let newer = items.filter { !ids.contains($0.id) && $0.createdAt > top }
            let older = items.filter {
                !ids.contains($0.id) && $0.createdAt <= bottom && (full || keeping.contains($0.id))
            }
            let fresh = page.map { p in held[p.id].map { Self.isOlder(p, than: $0) ? $0 : p } ?? p }
            items = (newer + fresh + older).filter { !Self.background($0) }.sorted { $0.createdAt > $1.createdAt }
            for s in items { sample(s) }
            if older.isEmpty || !full {
                hasMore = full
                pageCursor = page.last?.index
            }
            reloadFailed = false
            load = .ready
        } catch {
            if items.isEmpty { load = .failed(TranscriptStore.words(error)) } else { reloadFailed = true }
        }
    }

    func loadMore(_ api: any AgentsAPI) async {
        guard hasMore, !loadingMore, let before = pageCursor ?? items.last?.index else { return }
        loadingMore = true
        loadMoreFailed = false
        defer { loadingMore = false }
        do {
            let page = try await api.sessions(before: before, limit: Self.page)
            for s in page { upsert(s) }
            hasMore = page.count >= Self.page
            pageCursor = page.last?.index ?? pageCursor
        } catch { loadMoreFailed = true }
    }
}
