import CoreUI
import Foundation
import Shell
import SwiftUI

/// The module's place in the shell: panes, the dialog for new sessions and approvals, launcher entries, the bell.
extension AgentsModel {
    static let listPane = "agents.list"
    static let inboxPane = "agents.inbox"
    static func paneID(_ session: String) -> String { "agents.s-\(session)" }

    static func harnessSymbol(_ h: String) -> String {
        switch h {
        case "claude": "sparkles"
        case "codex": "chevron.left.forwardslash.chevron.right"
        default: "terminal"
        }
    }

    // MARK: panes

    public func openList() {
        var spec = PaneSpec(
            id: Self.listPane, title: "AI Sessions", sub: "Home Core", symbol: "text.cursor", chip: listChip,
            minHeight: ShellMetrics.listPaneMinHeight
        ) {
            AgentsListView(model: self)
        }
        spec.tab = "AI Sessions"
        shell.openPane(spec)
    }

    /// Shows session `id` in the pane that shows `current` (the session sidebar): the pane switches, no new tab.
    public func switchSession(from current: String, to id: String) {
        guard current != id, let s = sessions.session(id) else { return }
        selected = id
        _ = transcript(id)
        retryTranscript(id)
        loadTitle(id)
        let head = head(s)
        shell.replacePane(
            current.isEmpty ? Self.inboxPane : Self.paneID(current),
            with: PaneSpec(
                id: Self.paneID(id), title: head.title, sub: head.sub, symbol: Self.harnessSymbol(s.harness),
                chip: head.chip, minWidth: 460
            ) { SessionView(model: self, sessionID: id) })
    }

    public func openSession(_ id: String) {
        selected = id
        shell.closeDialog()
        guard let s = sessions.session(id) else {
            // Not in the loaded page (an old one from a notification): fetch it first, so its transcript starts from its end
            // and not from seq 0, then open. A session that cannot be read says so.
            Task { [weak self] in
                guard let self, let api = self.api else { return }
                do {
                    self.sessions.upsert(try await api.session(id))
                    self.openSession(id)
                } catch {
                    self.shell.showToast("That AI session could not be opened. \(Self.sentence(Self.plain(error)))")
                }
            }
            return
        }
        _ = transcript(id)
        retryTranscript(id)
        loadTitle(id)
        let head = head(s)
        shell.openPane(
            PaneSpec(
                id: Self.paneID(id), title: head.title, sub: head.sub, symbol: Self.harnessSymbol(s.harness),
                chip: head.chip, minWidth: 460
            ) { SessionView(model: self, sessionID: id) })
    }

    func head(_ s: AgentSessionInfo) -> (title: String, sub: String, chip: PaneChip) {
        let st = AgentWords.status(s, waiting: waiting(s.id))
        return (
            // The tab shows `sub`: the prompt's first line. The title (hover, close label) names harness, runner and id.
            "\(AgentWords.harnessName(s.harness)) on \(runnerName(s.runner)) · \(s.id)", title(s),
            PaneChip(st.label, tone: st.tone, symbol: st.symbol)
        )
    }

    /// A session's name: its prompt's first line, else the harness and the id's tail.
    public func title(_ s: AgentSessionInfo) -> String {
        if let t = s.title, !t.isEmpty { return t }
        if let t = titles[s.id] { return t }
        if let line = transcripts[s.id]?.entries.lazy.compactMap({ e -> String? in
            if case .user(let t) = e.kind { return AgentWords.title(prompt: t) }
            return nil
        }).first {
            return line
        }
        return AgentWords.fallbackTitle(s)
    }

    /// Reads the first prompt of a session that has no name yet (once), so a tile can show it.
    func loadTitle(_ id: String) {
        guard let api, titles[id] == nil, sessions.session(id)?.title?.isEmpty != false, !titleTried.contains(id),
            !titleLoading.contains(id)
        else { return }
        titleLoading.insert(id)
        titleTried.insert(id)
        Task { [weak self] in
            let page = try? await api.transcript(id, after: 0, limit: 12)
            guard let self else { return }
            self.titleLoading.remove(id)
            var line: String?
            for e in page?.entries ?? [] {
                if case .user(let t) = e.kind, let l = AgentWords.title(prompt: t) {
                    line = l
                    break
                }
            }
            self.titleBatch.append((id, line))
            self.scheduleTitleFlush()
        }
    }

    /// Applies the titles that came back in one pass, a quarter second after the first one lands.
    private func scheduleTitleFlush() {
        guard titleFlush == nil else { return }
        titleFlush = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self else { return }
            let batch = self.titleBatch
            self.titleBatch = []
            self.titleFlush = nil
            var found = self.titles
            var checked = self.titleChecked
            for b in batch {
                checked.insert(b.id)
                if let l = b.line { found[b.id] = l }
            }
            self.titles = found
            self.titleChecked = checked
            if batch.contains(where: { $0.line != nil }) { self.refreshHeads() }
        }
    }

    var listChip: PaneChip? {
        let n = pending.count
        return n > 0 ? PaneChip("\(n) waiting on you", tone: .warn, symbol: "hand.raised") : nil
    }

    func refreshHeads() {
        for p in shell.allPanes where p.id.hasPrefix("agents.s-") {
            let id = String(p.id.dropFirst("agents.s-".count))
            if let s = sessions.session(id) {
                let h = head(s)
                shell.updatePane(p.id, title: h.title, sub: .some(h.sub), chip: .some(h.chip))
            }
        }
        shell.updatePane(Self.listPane, title: nil, sub: nil, chip: .some(listChip))
        shell.updatePane(Self.inboxPane, title: nil, sub: nil, chip: .some(listChip))
    }

    // MARK: budget

    /// The budget that stopped a session: the app (L2/L6) sets this to open its Raise dialog; until it does, Accounts opens.
    public var onRaiseBudget: ((AgentSessionInfo) -> Void)? {
        get { raiseBudgetHook }
        set { raiseBudgetHook = newValue }
    }
    func raiseBudget(_ s: AgentSessionInfo) {
        if let hook = raiseBudgetHook { hook(s) } else { openAccounts() }
    }
    func openAccounts() { shell.launcher.entry("accounts")?.run() }

    // MARK: dialogs

    /// Quick by default (one prompt, the defaults); `advanced` opens the full sheet (Ahmed, 2026-11-05).
    public func openNewSession(advanced: Bool = false, runner: String? = nil) {
        openNewSession(advanced: advanced, runner: runner, place: nil)
    }

    /// The same, opening the advanced sheet on a repo and branch (the empty session's project tiles).
    func openNewSession(advanced: Bool, runner: String?, place: ConversationWords.Place?) {
        Task { await loadRunners() }
        newSessionRunner = runner
        newSessionPlace = place
        if advanced || runner != nil {
            shell.present(ShellDialog(id: "agents.new") { NewSessionSheet(model: self) })
        } else {
            // ⌘N: the session opens at once with the defaults and an empty composer. A refusal shows as a sheet.
            Task { [weak self] in
                guard let self, let n = await self.startLiveSession() else { return }
                self.shell.presentSheet(
                    title: n.title, message: n.detail,
                    actions: [
                        ShellSheetAction("Close"),
                        ShellSheetAction("Advanced…", primary: true) { [weak self] in
                            self?.openNewSession(advanced: true)
                        },
                    ])
            }
        }
    }

    /// The Inbox is a page in the AI Sessions pane, with the session sidebar beside it; Esc closes it again.
    public func openInbox() {
        shell.closeDialog()
        shell.openPane(
            PaneSpec(
                id: Self.inboxPane, title: "Inbox", sub: "Home Core", symbol: "tray", chip: listChip,
                minHeight: ShellMetrics.listPaneMinHeight
            ) { InboxPage(model: self) })
    }

    public func closeInbox() { shell.closePane(Self.inboxPane) }

    // MARK: launcher

    /// "Ask AI about …" when the launcher finds nothing: a new session that starts with the words typed.
    func askAI(_ prompt: String) {
        Task { [weak self] in
            guard let self, let n = await self.startLiveSession(prompt: prompt) else { return }
            self.shell.presentSheet(
                title: n.title, message: n.detail,
                actions: [
                    ShellSheetAction("Close"),
                    ShellSheetAction("Advanced…", primary: true) { [weak self] in self?.openNewSession(advanced: true)
                    },
                ])
        }
    }

    func registerBase() {
        shell.launcher.registerFallback(
            LauncherFallback(id: "agents-ask", symbol: "sparkles", title: { "Ask AI about “\($0)”" }) { [weak self] q in
                self?.askAI(q)
            })
        shell.launcher.register(
            LauncherEntry(
                id: "agents.list", title: "AI sessions", sub: "Your AI sessions", symbol: "text.cursor",
                keywords: ["sessions", "claude", "codex", "agent", "ai"]
            ) { [weak self] in self?.openList() })
        shell.launcher.register(
            LauncherEntry(
                id: "agents.new", title: "New AI session", sub: "Opens at once with the defaults · needs Touch ID",
                symbol: "plus", keywords: ["start", "create", "agent", "claude", "codex", "ai"], isAction: true
            ) { [weak self] in self?.openNewSession() })
        shell.launcher.register(
            LauncherEntry(
                id: "agents.new-advanced", title: "New AI session (advanced)…",
                sub: "Choose the tool, runner, folder or repo, model and account order", symbol: "slider.horizontal.3",
                keywords: ["start", "agent", "harness", "codex", "model"], isAction: true
            ) { [weak self] in self?.openNewSession(advanced: true) })
        shell.launcher.register(
            LauncherEntry(
                id: "agents.inbox", title: "Approvals", sub: "what AI sessions are waiting on you for",
                symbol: "lock.shield", keywords: ["inbox", "approve", "touch id", "deny"]
            ) { [weak self] in self?.openInbox() })
        shell.launcher.register(
            LauncherEntry(
                id: "settings.agents", title: "AI Sessions settings",
                sub: "Surface and the defaults for new AI sessions",
                symbol: "gearshape", keywords: ["appearance", "defaults", "harness", "agent"]
            ) { [weak self] in
                self?.shell.settings.selected = "agents"
                self?.shell.open(.settings)
            })
        shell.settings.section(
            SettingsSection(
                id: "agents", group: .apps, title: "AI Sessions", sub: "Surface and the defaults for new AI sessions",
                symbol: "text.cursor", order: 2,
                tabs: [
                    SettingsTab("look", "Look", order: 0) { AgentSettingsView(model: self, part: .look) },
                    SettingsTab("options", "Options", order: 1) { AgentSettingsView(model: self, part: .options) },
                ]))
        shell.settings.section(
            SettingsSection(
                id: "agent-chains", group: .apps, title: "Account orders",
                sub: "Which order of accounts AI sessions draw from", symbol: "link", order: 3
            ) { AgentChainsSection(model: self) })
        shell.launcher.register(
            LauncherEntry(
                id: "settings.agent-chains", title: "Account orders",
                sub: "Settings, AI Sessions · the order of accounts", symbol: "link",
                keywords: ["bind", "unbind", "chain", "agent", "fallback", "accounts"]
            ) { [weak self] in self?.openChainBinding() })
        shell.settings.section(
            SettingsSection(
                id: "notifications", group: .general, title: "Notifications", symbol: "bell", order: 2
            ) {
                NotificationsSection(model: self)
            })
    }

    /// One entry per loaded session, so ⌘K finds a session by its harness, runner or state.
    func syncLauncher() {
        let items = sessions.items.prefix(40)
        let ids = Set(items.map { "agents.s-\($0.id)" })
        for old in launcherIDs.subtracting(ids) { shell.launcher.unregister(old) }
        for s in items {
            let st = AgentWords.status(s, waiting: false).label
            let sig = "\(title(s))|\(s.harness)|\(runnerName(s.runner))|\(st)"
            if launcherSig["agents.s-\(s.id)"] == sig, launcherIDs.contains("agents.s-\(s.id)") { continue }
            launcherSig["agents.s-\(s.id)"] = sig
            shell.launcher.register(
                LauncherEntry(
                    id: "agents.s-\(s.id)", title: title(s),
                    sub: "\(AgentWords.harnessName(s.harness)) · \(runnerName(s.runner)) · \(st)",
                    symbol: Self.harnessSymbol(s.harness),
                    keywords: ["agent", "ai", "session", s.harness, runnerName(s.runner), st]
                ) { [weak self] in self?.openSession(s.id) })
        }
        launcherIDs = ids
    }

    // MARK: bell, notifications, heads

    /// After anything changed: panes' heads, launcher entries, the bell, macOS notifications for new approvals.
    func syncDerived() {
        let list = computePending()
        pendingPass = list  // one pass works the approvals out once, however many readers it has
        defer { pendingPass = nil }
        // A session that is no longer live is not being stopped any more (F-25, U-2).
        for id in stopping.keys where sessions.session(id)?.live != true { stopping[id] = nil }
        flushQueues()
        refreshHeads()
        syncLauncher()
        let now = Date()
        let live = Set(list.map { $0.key })
        for gone in registered.subtracting(live) {
            shell.bell.remove(gone)
            notifier.clear(id: gone)
        }
        registered = live
        for r in list {
            shell.bell.add(bellItem(r, now: now))
            let id = r.key
            if primed, !announced.contains(id) {
                announced.insert(id)
                let h = sessions.session(r.session).map { AgentWords.harnessName($0.harness) } ?? "An AI session"
                CoreAnnounce.settled("approval", "\(h) needs approval")
                if notifyApprovals {
                    notifier.post(
                        id: id, title: "\(h) needs approval",
                        body: "\(r.tool): \(r.shownInput)".prefix(180).description,
                        session: r.session)
                }
            } else {
                announced.insert(id)
            }
        }
        if list.isEmpty {
            ticker?.cancel()
            ticker = nil
        } else if ticker == nil {
            ticker = Task { [weak self] in
                // Expiry is only noticed by looking: one look a second while something waits, none otherwise.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, !Task.isCancelled else { return }
                    if self.pending.count != self.registered.count { self.syncDerived() }
                }
            }
        }
    }

    func bellItem(_ r: ApprovalRequest, now: Date) -> BellItem {
        let s = sessions.session(r.session)
        let left = r.remaining(now: now).map { "expires in \(AgentWords.clock($0))" }
        return BellItem(
            id: r.key, kind: .approval,
            title: "\(s.map { AgentWords.harnessName($0.harness) } ?? "An AI session") wants to use \(r.tool)",
            sub: [s.map { runnerName($0.runner) }, r.shownInput.isEmpty ? nil : r.shownInput, left].compactMap { $0 }
                .joined(separator: " · "),
            time: AgentWords.ago(r.requestedAt, now: now),
            actions: [
                BellAction("Deny") { [weak self] in Task { await self?.decide(r, approved: false) } },
                BellAction("Review") { [weak self] in
                    self?.shell.toggleBell()
                    self?.openSession(r.session)
                },
                BellAction("Approve", primary: true) { [weak self] in Task { await self?.decide(r, approved: true) } },
            ])
    }
}
