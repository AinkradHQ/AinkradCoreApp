import Foundation
import Shell
import Testing

@testable import Agents

/// The answer shows while it is written (`agent.partial`, Core API 114) and gives way to its own entry (2026-11-30).
@MainActor
struct AnswerPartialTests {
    private func make() async -> AgentsModel {
        let defaults = UserDefaults(suiteName: "agents-partial-tests-\(UUID())")!
        let m = AgentsModel(shell: ShellModel(), notifier: FakeNotifier(), defaults: defaults, host: FakeHost())
        m.attach(FakeAgentsAPI())
        m.sessions.upsert(
            AgentSessionInfo(
                id: "s1", runner: "d_mac", harness: "claude", state: .running, createdAt: Date(), updatedAt: Date()))
        return m
    }

    private func partial(_ text: String, seq: Int64 = 5, thinking: Bool = false) -> AgentEvent {
        AgentEvent(kind: "agent.partial", session: "s1", text: text, seq: seq, thinking: thinking)
    }

    @Test func eachPartialReplacesTheLast() async {
        let m = await make()
        await m.apply(partial("Hel"))
        await m.apply(partial("Hello the"))
        #expect(m.partials["s1"] == AnswerPartial(seq: 5, text: "Hello the"))
    }

    @Test func reasoningPartialsAreNotShown() async {
        let m = await make()
        await m.apply(partial("hmm", thinking: true))
        #expect(m.partials["s1"] == nil)
    }

    @Test func itGoesWhenTheSessionStopsWorking() async {
        let m = await make()
        await m.apply(partial("Hello"))
        var s = m.sessions.session("s1")!
        s.state = .ended
        m.sessions.upsert(s)
        m.settlePartial("s1")
        #expect(m.partials["s1"] == nil)
    }
}
