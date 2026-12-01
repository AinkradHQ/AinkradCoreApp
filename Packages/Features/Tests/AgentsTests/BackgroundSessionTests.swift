import Foundation
import Testing

@testable import Agents

/// The Core's own sessions (a module drives them) stay out of the person's lists (2026-11-30).
@MainActor
struct BackgroundSessionTests {
    private func s(_ id: String, title: String? = nil, owner: String? = nil) -> AgentSessionInfo {
        var info = AgentSessionInfo(
            id: id, runner: "d_mac", harness: "claude", state: .running, createdAt: Date(), updatedAt: Date())
        info.title = title
        info.ownerModule = owner
        return info
    }

    @Test func moduleSessionsAndSealedDistillationsAreHidden() {
        #expect(SessionsStore.background(s("a", owner: "brain")))
        #expect(SessionsStore.background(s("b", title: "Brain distillation")))
        #expect(!SessionsStore.background(s("c", title: "Fix the login limit")))
    }

    @Test func aModulesAgentHidesItsSessionWithNoOwner() {
        var design = s("d")
        design.route = SessionRoute(agent: "design-compose")
        #expect(SessionsStore.background(design))
        var mine = s("e")
        mine.route = SessionRoute(agent: "reviewer")
        #expect(!SessionsStore.background(mine))
    }

    @Test func anUpsertOfAModuleSessionNeverShowsAndRemovesAHeldOne() {
        let store = SessionsStore()
        store.upsert(s("x"))
        store.upsert(s("x", owner: "brain"))
        store.upsert(s("y", owner: "brain"))
        #expect(store.items.isEmpty)
    }
}
