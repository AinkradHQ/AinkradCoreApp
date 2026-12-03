import CoreUI
import Foundation
import Testing

@testable import Agents

/// The v5 panel's pure rules: its width, when it opens by itself, what "This Turn" holds, the keys, and the home hero's cards.
struct PanelV5Tests {
    private let now = Date(timeIntervalSince1970: 10_000_000)

    private func entry(_ seq: Int64, _ kind: EntryKind) -> TranscriptEntry {
        TranscriptEntry(seq: seq, at: now, kind: kind)
    }
    private func edit(_ seq: Int64, _ path: String) -> TranscriptEntry {
        entry(seq, .toolEdit(id: "e\(seq)", name: "Edit", path: path, old: "a", new: "b", ok: true, durationMs: nil))
    }
    private var done: EntryKind { .turnEnded(costMicros: nil, tokens: nil) }

    @Test @MainActor func panelNeverSqueezesTheConversationUnder560() {
        #expect(PanelRules.width == 560)
        #expect(!PanelRules.fits(PanelRules.width + PanelRules.minConversation))  // the gap is part of the room
        #expect(PanelRules.fits(PanelRules.width + PanelRules.minConversation + Space.s3))
        #expect(!PanelRules.fits(900))
        #expect(PanelRules.fits(1300))
    }

    @Test @MainActor func thisTurnIsTheRunningTurnWhenItEditedElseTheLastFinishedOne() {
        let entries = [
            edit(1, "a.swift"), entry(2, done), edit(3, "b.swift"), edit(4, "c.swift"), entry(5, done),
        ]
        #expect(PanelRules.edited(PanelRules.turnSlice(entries)) == ["b.swift", "c.swift"])
        let running = entries + [edit(6, "d.swift")]
        #expect(PanelRules.edited(PanelRules.turnSlice(running)) == ["d.swift"])
        #expect(PanelRules.finishedTurns(running) == 2)
        #expect(PanelRules.edited(PanelRules.turnSlice([])).isEmpty)
        // A refused edit is not a change.
        let refused = [
            entry(1, .toolEdit(id: "x", name: "Edit", path: "z", old: "a", new: "b", ok: false, durationMs: nil))
        ]
        #expect(PanelRules.edited(refused[...]).isEmpty)
    }

    @Test @MainActor func aFilesEditsAddUpAcrossTheTurn() {
        let t = PanelRules.touches([edit(1, "a.swift"), edit(2, "a.swift")][...])
        #expect(t.count == 1)
        #expect(t[0].added == 2 && t[0].removed == 2)
        #expect(PanelRules.diff([edit(1, "a.swift")][...], path: "a.swift").contains { $0.kind == .added })
    }

    @Test @MainActor func tasksListHelpersMonitorsAndBackgroundShells() {
        let es = [
            entry(
                1,
                .subAgent(id: "h1", type: "explore", task: "Audit", prompt: "p", result: nil, ok: nil, durationMs: nil)),
            entry(2, .toolUse(id: "m1", name: "Monitor", summary: "ci")),
            entry(3, .toolUse(id: "b1", name: "Bash", summary: "npm run dev &")),
            entry(4, .toolUse(id: "b2", name: "Bash", summary: "ls")),
        ]
        #expect(SessionTask.all(es).map(\.kind) == [.helper, .monitor, .shell])
        #expect(SessionTask.all(es).allSatisfy { $0.running(over: false) })
        #expect(SessionTask.helpers(es).count == 1)
    }

    @Test @MainActor func tabsKeepTheMockupsOrderAndKeys() {
        #expect(PanelTab.allCases.map(\.title) == ["Overview", "Changes", "Files", "Terminal"])
        #expect(PanelTab.allCases.map(\.key) == ["⌥⌘1", "⌥⌘2", "⌥⌘3", "⌥⌘4"])
        #expect(PanelRules.tab(forDigit: 4) == .terminal)
        #expect(PanelRules.tab(forDigit: 5) == nil)
        #expect(SessionShortcut.tabFiles.label == "⌥⌘3")
        #expect(SessionShortcut.match("3", [.command, .option]) == .tabFiles)
        #expect(SessionShortcut.match("2", .option) == .followUp2)
    }

    @Test @MainActor func onlyScopesWithDataAreOn() {
        #expect(ChangeScope.thisTurn.unavailable == nil)
        #expect(ChangeScope.all.unavailable == nil)
        #expect(ChangeScope.uncommitted.unavailable == GitRoutes.why)
    }

    @Test @MainActor func theHeroOffersWaitingThenRunningSessionsButNotTheOpenOne() {
        func s(_ id: String, _ state: SessionState, age: Double) -> AgentSessionInfo {
            AgentSessionInfo(
                id: id, runner: "r", harness: "claude", state: state, outcome: nil,
                createdAt: now.addingTimeInterval(-age), updatedAt: now.addingTimeInterval(-age), project: nil)
        }
        let items = [
            s("run1", .running, age: 5), s("wait", .running, age: 50), s("done", .ended, age: 1),
            s("open", .running, age: 0), s("idle", .waiting, age: 2),
        ]
        let out = NewSessionHero.recent(items, waiting: ["wait"], current: "open").map(\.id)
        #expect(out == ["wait", "run1"])
        #expect(NewSessionHero.recent(items, waiting: [], current: "open", limit: 1).count == 1)
    }

    @Test @MainActor func permissionRowsAreTheNewSessionModes() {
        #expect(NewPermission.all.map(\.id) == SessionMode.all)
        #expect(NewPermission.all.map(\.title) == ["Asks First", "Accepts Edits", "Full Access", "Sandboxed"])
    }

    /// Full access (2026-12-03): picked from the menu, never cycled into or out of with ⇧⇥.
    @Test func fullAccessIsAModeOfItsOwn() {
        #expect(SessionMode.fullAccess.change.policy == "full_access")
        #expect(SessionMode.fullAccess.next(harness: "claude") == nil)
        #expect(SessionMode.allCases.compactMap { $0.next(harness: "claude") }.contains(.fullAccess) == false)
        #expect(SessionMode.words(policy: "full_access", plan: false) == "Full access")
    }
}
