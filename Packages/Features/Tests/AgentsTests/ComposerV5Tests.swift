import Testing

@testable import Agents

@Suite struct ComposerV5Tests {
    @Test func contextBarFillsTenBarsWithTones() {
        #expect(ContextBar.on(0) == 1)
        #expect(ContextBar.on(0.21) == 2)
        #expect(ContextBar.on(0.5) == 5)
        #expect(ContextBar.on(1) == 10)
        #expect(ContextBar.on(3) == 10)
        #expect(ContextBar.tone(0.7) == nil)
        #expect(ContextBar.tone(0.71) == .warn)
        #expect(ContextBar.tone(0.9) == .warn)
        #expect(ContextBar.tone(0.91) == .fail)
        #expect(!ContextBar.alwaysShowsPercent(0.7))
        #expect(ContextBar.alwaysShowsPercent(0.71))
    }

    @Test func keyLineFollowsTheTurn() {
        #expect(ComposerKeyLine.keys(running: true).map(\.name) == ["Queue", "Steer Now", "Stop"])
        #expect(ComposerKeyLine.keys(running: false).map(\.name) == ["Send", "New Line", "Files", "Commands"])
        #expect(ComposerKeyLine.clock(72) == "1:12")
        #expect(ComposerKeyLine.clock(5) == "0:05")
        #expect(ComposerKeyLine.clock(-3) == "0:00")
    }

    @Test func effortBars() {
        #expect(Effort.level("low") == 1)
        #expect(Effort.level("medium") == 2)
        #expect(Effort.level("high") == 3)
        #expect(Effort.level("max") == 3)
        #expect(Effort.level(nil) == 2)
    }

    @Test func idleButtonSaysWhy() {
        #expect(ComposerAction.idle.help == "Type a message first")
        #expect(ComposerAction.of(running: true, hasText: false, canSend: true) == .stop)
    }

    @Test func modelIdsReadAsWords() {
        #expect(AgentWords.modelName("claude-sonnet-4-5") == "Sonnet 4.5")
        #expect(AgentWords.modelName("claude-opus-4-1-20250805") == "Opus 4.1")
        #expect(AgentWords.modelName("opus") == "Opus")
        #expect(AgentWords.modelName("gpt-5-codex") == "gpt-5-codex")
    }
}
