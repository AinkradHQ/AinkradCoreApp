import AinkradClient
import CoreKit
import CoreUI
import Foundation
import OpenAPIRuntime
import UniformTypeIdentifiers

/// The generated client's agent routes, mapped to this module's types. Errors come out as `CoreError`.
public struct LiveAgentsAPI: AgentsAPI {
    let connection: CoreConnection
    var client: Client { connection.client }
    public init(connection: CoreConnection) { self.connection = connection }

    public func runners() async throws -> [RunnerInfo] {
        try await run {
            try await client.listRunners().ok.body.json.map { r in
                RunnerInfo(
                    id: r.id, name: Self.runnerName(r.name), online: r.online ?? false, degraded: r.degraded ?? false,
                    load: Int(r.load ?? 0), capacity: r.capacity.map(Int.init),
                    drivers: (r.drivers ?? []).compactMap(\.name))
            }
        }
    }

    /// The Core's own runner is stored as "This Core (built-in)"; people call it the Core Server (2026-12-01).
    static func runnerName(_ stored: String) -> String { stored == "This Core (built-in)" ? "Core Server" : stored }

    public func projectNames() async throws -> [Int64: String] {
        do {
            return try await run {
                Dictionary(
                    try await client.listProjects().ok.body.json.map { ($0.id, $0.name) },
                    uniquingKeysWith: { a, _ in a })
            }
        } catch CoreError.forbiddenScope { return [:] }
    }

    public func chains() async throws -> [ChainOption] {
        do {
            return try await run {
                try await client.listChains().ok.body.json.map { c in
                    ChainOption(
                        id: c.id, name: c.name, isDefault: c.isDefault,
                        steps: c.entries.map { "\($0.harness) · \($0.model ?? "default model")" })
                }
            }
        } catch CoreError.forbiddenScope { return [] }
    }

    public func agents() async throws -> [String] {
        do {
            return try await run {
                Array(Set(try await client.listChainBindings().ok.body.json.map(\.agent))).sorted()
            }
        } catch CoreError.forbiddenScope { return [] }
    }

    public func bindings() async throws -> [AgentBinding] {
        do {
            return try await run {
                try await client.listChainBindings().ok.body.json.map { AgentBinding(agent: $0.agent, chain: $0.chain) }
            }
        } catch CoreError.forbiddenScope { return [] }
    }

    public func bind(agent: String, chain: Int64) async throws {
        try await run {
            _ = try await client.bindAgentChain(path: .init(agent: agent), body: .json(.init(chain: chain))).ok
        }
    }

    public func unbind(agent: String) async throws {
        try await run { _ = try await client.unbindAgentChain(path: .init(agent: agent)).ok }
    }

    public func sessions(before: Int64?, limit: Int) async throws -> [AgentSessionInfo] {
        try await run {
            let q = Operations.ListAgentSessions.Input.Query(before: before, limit: Int32(limit))
            return try await client.listAgentSessions(query: q).ok.body.json.map(Self.session)
        }
    }

    public func attempts(run: String) async throws -> [AgentSessionInfo] {
        try await self.run {
            let q = Operations.ListAgentSessions.Input.Query(limit: 20, run: run)
            return try await client.listAgentSessions(query: q).ok.body.json.map(Self.session)
        }
    }

    public func accountName(_ id: Int64) async throws -> String? {
        try await run { try await client.getAccount(path: .init(id: String(id))).ok.body.json.label }
    }

    public func session(_ id: String) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.getAgentSession(path: .init(id: id)) {
            case .ok(let o): return Self.session(try o.body.json)
            case .notFound(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func transcript(_ id: String, after: Int64, limit: Int) async throws -> TranscriptPage {
        try await run {
            switch try await client.getAgentTranscript(
                path: .init(id: id), query: .init(after: after, limit: Int32(limit)))
            {
            case .ok(let o):
                let t = try o.body.json
                return TranscriptPage(entries: t.entries.map(Self.entry), lastSeq: t.lastSeq)
            case .notFound(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func create(_ new: NewAgentSession) async throws -> AgentSessionInfo {
        try await run {
            let policy = try OpenAPIObjectContainer(unvalidatedValue: ["mode": new.mode])
            // From a chain or an agent the account the Core picks sets the harness and model: sending either is a 400.
            let plain = new.chain == nil && new.agent == nil
            let body = Components.Schemas.NewAgentSession(
                agent: new.agent, branchName: new.projectID == nil ? nil : new.branchName, chain: new.chain,
                harness: plain ? new.harness : nil, model: plain ? new.model : nil,
                plan: new.plan ? true : nil, policy: policy, projectId: new.projectID,
                prompt: new.prompt.isEmpty ? nil : new.prompt,
                runner: new.runner,
                secrets: new.secrets.isEmpty ? nil : new.secrets.map { .init(name: $0, _var: $0) },
                workspace: try Self.workspace(new))
            switch try await client.createAgentSession(body: .json(body)) {
            case .ok(let o): return Self.session(try o.body.json)
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func send(_ id: String, text: String, files: [URL]) async throws -> AgentSessionInfo {
        guard !files.isEmpty, await connection.serverSupports(minor: 81) else {
            return try await send(id, text: AgentsModel.outgoing(words: text, files: files))
        }
        // Every size is checked before the first upload: a file that is too big fails before anything is sent (F-41).
        for url in files {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > Self.attachmentLimit { throw Self.tooBig(url) }
        }
        var ids: [String] = []
        for url in files { ids.append(try await upload(id, url)) }
        return try await run {
            switch try await client.sendAgentMessage(
                path: .init(id: id), body: .json(.init(attachments: ids, text: text)))
            {
            case .ok(let o): return Self.session(try o.body.json)
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    /// One file to the Core, kept with the session until it is sent; returns its `at_…`.
    private func upload(_ id: String, _ url: URL) async throws -> String {
        let data = try Data(contentsOf: url)
        guard data.count <= Self.attachmentLimit else { throw Self.tooBig(url) }
        let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        return try await run {
            switch try await client.addAgentAttachment(
                path: .init(id: id),
                body: .json(.init(contentType: type, data: data.base64EncodedString(), name: url.lastPathComponent)))
            {
            case .ok(let o): return try o.body.json.id
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }
    static let attachmentLimit = 10 << 20

    private static func tooBig(_ url: URL) -> CoreError {
        CoreError.http(
            status: 413, code: "attachment_too_large",
            message: "\(url.lastPathComponent) is over 10 MB, the most one attached file can be.")
    }

    public func send(_ id: String, text: String) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.sendAgentMessage(path: .init(id: id), body: .json(.init(text: text))) {
            case .ok(let o): return Self.session(try o.body.json)
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func stopTurn(_ id: String) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.interruptAgentSession(path: .init(id: id)) {
            case .ok(let o): return Self.session(try o.body.json)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func stopSubagent(_ id: String, _ subagent: String) async throws {
        try await run {
            switch try await client.stopAgentSubagent(path: .init(id: id, toolUseId: subagent)) {
            case .ok: return
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func setMode(_ id: String, policy: String?, plan: Bool?) async throws -> AgentSessionInfo {
        try await run {
            let body = Components.Schemas.AgentModeChange(plan: plan, policy: policy)
            switch try await client.setAgentSessionMode(path: .init(id: id), body: .json(body)) {
            case .ok(let o): return Self.session(try o.body.json)
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func rename(_ id: String, title: String) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.titleAgentSession(path: .init(id: id), body: .json(.init(title: title))) {
            case .ok(let o): return Self.session(try o.body.json)
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func cancel(_ id: String, discard: Bool) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.cancelAgentSession(path: .init(id: id), query: .init(discard: discard ? true : nil))
            {
            case .ok(let o): return Self.session(try o.body.json)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func kill(_ id: String, discard: Bool) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.killAgentSession(path: .init(id: id), query: .init(discard: discard ? true : nil)) {
            case .ok(let o): return Self.session(try o.body.json)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func resume(_ id: String) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.resumeAgentSession(path: .init(id: id)) {
            case .ok(let o): return Self.session(try o.body.json)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func wake(_ id: String, key: String, text: String?) async throws {
        try await run {
            switch try await client.wakeAgentSession(path: .init(id: id), body: .json(.init(key: key, text: text))) {
            case .ok: return
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func decide(_ id: String, request: String, approved: Bool) async throws -> AgentSessionInfo {
        try await run {
            switch try await client.decideAgentApproval(
                path: .init(id: id, request: request), body: .json(.init(approved: approved)))
            {
            case .ok(let o): return Self.session(try o.body.json)
            case .badRequest(let r): throw Self.fail(r)
            case .notFound(let r): throw Self.fail(r)
            case .conflict(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func approvals(_ id: String) async throws -> [CoreApproval] {
        try await run {
            switch try await client.listAgentApprovals(path: .init(id: id)) {
            case .ok(let o):
                return try o.body.json.approvals.map {
                    let input =
                        (try? JSONEncoder().encode($0.input)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    return CoreApproval(
                        id: $0.id, tool: $0.tool, input: input, requestedAt: $0.requestedAt, expiresAt: $0.expiresAt)
                }
            case .notFound(let r): throw Self.fail(r)
            case .undocumented(let status, let p): throw await Self.status(status, p)
            default: throw Self.unknown
            }
        }
    }

    public func events() -> AsyncStream<AgentFeed> {
        let source = connection.events()
        // Bounded like CoreKit's own stream: when this app falls behind, the oldest events go and a `gap` follows, so the model reads
        // the list again instead of the queue growing without end (F-23).
        return AsyncStream(bufferingPolicy: .bufferingNewest(1024)) { out in
            let task = Task {
                var behind = false
                func put(_ f: AgentFeed) {
                    if behind {
                        behind = false
                        out.yield(.gap)
                    }
                    if case .dropped = out.yield(f) { behind = true }
                }
                for await update in source {
                    switch update {
                    case .live: put(.live)
                    case .reconnecting: put(.reconnecting)
                    case .gap: put(.gap)
                    case .ended(let e): put(.ended(AgentsModel.plain(e)))
                    case .event(let e):
                        guard e.kind.hasPrefix("agent.") || e.kind.hasPrefix("runner.") else { continue }
                        let p = e.payload.value
                        put(
                            .event(
                                AgentEvent(
                                    kind: e.kind, session: p["session"] as? String, request: p["request"] as? String,
                                    tool: p["tool"] as? String, from: (p["from"] as? NSNumber)?.int64Value,
                                    to: (p["to"] as? NSNumber)?.int64Value, text: p["text"] as? String,
                                    seq: (p["seq"] as? NSNumber)?.int64Value, thinking: p["thinking"] as? Bool)))
                    }
                }
                out.finish()
            }
            out.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: mapping

    static let unknown = CoreError.protocolViolation("The Core answered something this app does not know.")

    public func putClaudeProfile(_ tarGz: Data) async throws {
        try await run {
            _ = try await client.putClaudeProfile(body: .json(.init(data: tarGz.base64EncodedString()))).ok
        }
    }

    func run<T>(_ body: () async throws -> T) async throws -> T {
        do { return try await body() } catch {
            throw CoreFailure.of(error) ?? error
        }
    }

    /// The Core's workspace (`{"repo", "base", "branch"}`): the repo to copy, the branch it is cut from, and the branch the session
    /// works on (the base itself when none is named). Nil for a fresh folder.
    static func workspace(_ new: NewAgentSession) throws -> OpenAPIObjectContainer? {
        guard let repo = new.project, !repo.isEmpty else { return nil }
        let base = new.base.flatMap { $0.isEmpty ? nil : $0 } ?? "main"
        return try OpenAPIObjectContainer(
            unvalidatedValue: [
                "repo": repo, "base": base, "branch": new.branch.flatMap { $0.isEmpty ? nil : $0 } ?? base,
            ])
    }

    /// The repo folders of a workspace that names several (`name`, then each of `also`); none for one repo.
    static func repoFolders(_ w: [String: (any Sendable)?]?) -> [String] {
        func name(_ o: [String: (any Sendable)?]) -> String? { (o["name"] ?? nil) as? String }
        guard let w, let also = (w["also"] ?? nil) as? [(any Sendable)?], !also.isEmpty else { return [] }
        let rest = also.compactMap { (($0 ?? nil) as? [String: (any Sendable)?]).flatMap(name) }
        return (name(w).map { [$0] } ?? []) + rest
    }

    /// The project's name for lists: the last part of the repo's URL or path, without `.git`.
    static func projectName(_ repo: String) -> String {
        let last = repo.split(whereSeparator: { $0 == "/" || $0 == ":" }).last.map(String.init) ?? repo
        return last.hasSuffix(".git") ? String(last.dropLast(4)) : last
    }

    static func session(_ s: Components.Schemas.AgentSession) -> AgentSessionInfo {
        let outcome = s.outcome?.value
        let u = s.usage
        var info = AgentSessionInfo(
            id: s.id, runner: s.runner, harness: s.harness, model: s.model, state: SessionState(rawValue: s.state),
            outcome: (outcome?["kind"] as? String).map { SessionOutcome(rawValue: $0) },
            outcomeReason: outcome?["reason"] as? String, createdAt: s.createdAt, updatedAt: s.updatedAt,
            endedAt: s.endedAt, lastSeq: s.lastSeq,
            usage: u.map {
                AgentUsageInfo(
                    input: $0.input, output: $0.output, cacheRead: $0.cacheRead, cacheWrite: $0.cacheWrite,
                    costMicros: $0.costUsdMicros)
            }, resumes: s.resumes.map(Int.init), index: s.index, route: route(s, outcome), title: s.title,
            project: (s.workspace?.value["repo"] as? String).map(projectName),
            branch: s.workspace?.value["branch"] as? String, keepsOpen: s.live, idleSince: s.idleSince,
            policy: s.policy, plan: s.plan ?? false, folder: s.folder, projectID: s.projectId)
        info.repo = s.workspace?.value["repo"] as? String
        info.repos = Self.repoFolders(s.workspace?.value)
        info.turnCostMicros = s.turnCostUsdMicros
        info.turnCostApproximate = s.turnCostApproximate ?? false
        info.canStopSubagents = s.canStopSubagents ?? false
        #if CORE_CLIENT_95
        info.placeReason = s.placeReason
        info.placedOn = s.placedOn
        info.effort = s.effort
        info.canSetEffort = s.canSetEffort ?? false
        #endif
        info.ownerModule = s.ownerModule
        return info
    }

    /// Everything the scheduler adds to a session; nil when the Core gave none of it (not an admin, or no chain).
    static func route(_ s: Components.Schemas.AgentSession, _ outcome: [String: (any Sendable)?]?) -> SessionRoute? {
        let f = outcome?["failover"] as? [String: Any]
        let r = SessionRoute(
            agent: s.agent, chainID: s.chainId, chainPos: s.chainPos.map(Int.init),
            steps: (s.chain ?? []).map { "\($0.harness) · \($0.model ?? "default model")" }, account: s.account,
            repicked: s.repicked.map(Int.init), upstreamClass: s.upstreamClass,
            waiting: s.waiting.map { SessionWaiting(since: $0.since, until: $0.until, why: $0.why) }, run: s.run,
            attempt: s.attempt.map(Int.init), failoverOf: s.failoverOf, failedOverTo: s.failedOverTo,
            failoverClass: s.failoverClass,
            ended: f.map {
                FailoverEnd(
                    result: $0["result"] as? String ?? "", why: $0["why"] as? String,
                    reasons: $0["reasons"] as? [String] ?? [])
            })
        return r == SessionRoute() ? nil : r
    }

    static func entry(_ e: Components.Schemas.AgentTranscriptEntry) -> TranscriptEntry {
        let body = e.body.value.compactMapValues { $0 }
        return TranscriptEntry(
            seq: e.seq, at: Date(timeIntervalSince1970: TimeInterval(e.atMs) / 1000), kind: EntryParser.kind(body))
    }

    /// A status the contract does not list (502 `runner_failed`, 503 `runner_busy`): its error body, when it has one.
    static func status(_ code: Int, _ payload: UndocumentedPayload) async -> CoreError {
        var code_ = "error"
        var message = "The Core could not do that (\(code))."
        if let body = payload.body, let data = try? await Data(collecting: body, upTo: 16 * 1024),
            let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            code_ = o["code"] as? String ?? code_
            message = o["message"] as? String ?? message
        }
        return .http(status: code, code: code_, message: message)
    }
    static func fail(_ r: Components.Responses.Conflict) -> CoreError {
        let b = try? r.body.json
        return .http(status: 409, code: b?.code ?? "conflict", message: b?.message ?? "The Core refused that.")
    }
    static func fail(_ r: Components.Responses.BadRequest) -> CoreError {
        .badRequest(message: (try? r.body.json)?.message ?? "The Core refused that.")
    }
    static func fail(_ r: Components.Responses.NotFound) -> CoreError {
        .http(status: 404, code: "not_found", message: (try? r.body.json)?.message ?? "The Core does not know that.")
    }
}
