import Foundation
import Testing

@testable import Agents

@Suite struct ComposerDockTests {
    private func request(_ tool: String, _ input: String) -> ApprovalRequest {
        ApprovalRequest(id: "r1", session: "s1", tool: tool, input: input, requestedAt: Date(), timeoutSecs: 300)
    }

    private let json = """
        {"questions":[{"question":"Where?","header":"Store","multiSelect":false,
        "options":[{"label":"Redis (Recommended)","description":"Shared"},{"label":"Memory","description":"Simple"}]},
        {"question":"Which?","header":"Routes","multiSelect":true,"options":[{"label":"/a"},{"label":"/b"}]}]}
        """

    @Test func questionsParseFromTheRequest() throws {
        let qs = try #require(AgentQuestion.parse(request("AskUserQuestion", json)))
        #expect(qs.count == 2)
        #expect(qs[0].options[0].label == "Redis" && qs[0].options[0].recommended)
        #expect(qs[0].rows == 3 && qs[1].rows == 2)
        #expect(AgentQuestion.parse(request("Bash", json)) == nil)
    }

    @Test func stepsPickAndBuildTheAnswer() throws {
        let qs = try #require(AgentQuestion.parse(request("AskUserQuestion", json)))
        var s = QuestionState()
        let first = s.advance(qs, typed: "")  // the highlighted row counts: Redis
        #expect(!first)
        #expect(s.step == 1)
        s.pick(0, qs)
        s.pick(1, qs)
        s.pick(0, qs)  // toggled off
        let done = s.advance(qs, typed: "")
        #expect(done)
        #expect(s.message(qs, typed: "") == "Store: Redis\nRoutes: /b")
    }

    @Test func otherNeedsTypedWords() throws {
        let qs = try #require(AgentQuestion.parse(request("AskUserQuestion", json)))
        var s = QuestionState()
        s.pick(2, qs)
        #expect(!s.ready(qs, typed: " "))
        #expect(s.ready(qs, typed: "Dynamo"))
    }

    @Test func approvalTargetsReadTheInput() {
        #expect(BoxTarget.of(request("Bash", "git push")) == .command("git push"))
        // 2026-12-03: the AI's words and the command were drawn as one line ("…on this hostls …/bin").
        let described = StepText.pack(words: "Inspect the toolchain on this host", target: "ls ~/bin")
        #expect(BoxTarget.of(request("Bash", described)) == .command("ls ~/bin"))
        #expect(BoxTarget.of(request("WebFetch", "https://a.dev/x")) == .url("https://a.dev/x"))
        #expect(BoxTarget.domain("https://a.dev/x") == "a.dev")
        #expect(BoxTarget.of(request("ExitPlanMode", "plan")) == .none)
        guard case .diff = BoxTarget.of(request("Edit", #"{"file_path":"a.ts","old_string":"x","new_string":"y"}"#))
        else {
            Issue.record("expected a diff")
            return
        }
    }
}
