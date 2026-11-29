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
        #expect(PanelRules.width == 520)
        #expect(!PanelRules.fits(PanelRules.width + PanelRules.minConversation))  // the gap is part of the room
        #expect(PanelRules.fits(PanelRules.width + PanelRules.minConversation + Space.s3))
        #expect(!PanelRules.fits(900))
        #expect(PanelRules.fits(1300))
    }

    @Test @MainActor func aFinishedTurnWithChangesOpensTheClosedPanel() {
        func open(_ before: Int, _ nowN: Int, age: Double = 1, changed: Int = 2, on: Bool = false, room: Bool = true)
            -> Bool
        {
            PanelRules.shouldAutoOpen(
                finishedBefore: before, finishedNow: nowN, age: age, changed: changed, panelOpen: on, room: room)
        }
        #expect(open(0, 1), "the first turn finishing opens it")
        #expect(open(3, 4))
        #expect(!open(3, 4, changed: 0), "no file changes: stays closed")
        #expect(!open(3, 4, on: true), "already open")
        #expect(!open(3, 4, room: false), "no room beside the conversation")
        #expect(!open(0, 12), "a history loading is not a finished turn")
        #expect(!open(0, 1, age: 3600), "an old turn loaded late")
        #expect(!open(4, 4), "nothing finished")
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
        let refused = [entry(1, .toolEdit(id: "x", name: "Edit", path: "z", old: "a", new: "b", ok: false, durationMs: nil))]
        #expect(PanelRules.edited(refused[...]).isEmpty)
    }

    @Test @MainActor func aFilesEditsAddUpAcrossTheTurn() {
        let t = PanelRules.touches([edit(1, "a.swift"), edit(2, "a.swift")][...])
        #expect(t.count == 1)
        #expect(t[0].added == 2 && t[0].removed == 2)
        #expect(PanelRules.diff([edit(1, "a.swift")][...], path: "a.swift").contains { $0.kind == .added })
    }

    @Test @MainActor func tabsKeepTheMockupsOrderAndKeys() {
        #expect(PanelTab.allCases.map(\.title) == ["Changes", "Files", "Terminal", "Plan"])
        #expect(PanelTab.allCases.map(\.key) == ["⌥⌘1", "⌥⌘2", "⌥⌘3", "⌥⌘4"])
        #expect(PanelRules.tab(forDigit: 3) == .terminal)
        #expect(PanelRules.tab(forDigit: 5) == nil)
        #expect(SessionShortcut.tabFiles.label == "⌥⌘2")
        #expect(SessionShortcut.match("2", [.command, .option]) == .tabFiles)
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

    @Test @MainActor func permissionRowsAreTheThreeNewSessionModes() {
        #expect(NewPermission.all.map(\.id) == SessionMode.all)
        #expect(NewPermission.all.map(\.title) == ["Asks First", "Accepts Edits", "Sandboxed"])
    }
}
