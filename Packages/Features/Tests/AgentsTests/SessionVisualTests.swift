import Foundation
import Testing

@testable import Agents

@Suite struct SessionVisualTests {
    /// 2026-12-02: steps read as raw `grep … | head` lines; the AI's own description is the sentence now.
    @Test func aDescribedCommandReadsAsItsWords() {
        let s = EntryParser.summary(["command": "git status --short | head -5", "description": "List what changed"])
        #expect(StepText.words(s) == "List what changed")
        #expect(StepText.target(s) == "git status --short | head -5")
        let plain = EntryParser.summary(["command": "ls -la"])
        #expect(StepText.words(plain) == nil && StepText.target(plain) == "ls -la")
        #expect(
            ToolStep(TranscriptEntry(seq: 1, at: Date(), kind: .toolUse(id: "t", name: "Bash", summary: s)))?.text
                == "git status --short | head -5")
    }

    @Test func aPlanBlockInAnAnswerBecomesSteps() throws {
        let text = """
            I've mapped it. Here is the plan:

            ```plan
            {"title":"Draft run setups with AI","steps":[
             {"title":"The Core asks an AI session for a draft","detail":"Read-only, on a runner.","files":["AinkradCore/crates/server/src/store/run_specs/"]},
             {"title":"Refuse unsafe drafts","detail":"One test each.","files":[]}]}
            ```

            Press Start when it looks right.
            """
        let f = try #require(PlanDraft.fenced(text))
        #expect(f.before == "I've mapped it. Here is the plan:")
        #expect(f.after == "Press Start when it looks right.")
        #expect(f.plan.title == "Draft run setups with AI")
        #expect(f.plan.steps.map(\.title) == ["The Core asks an AI session for a draft", "Refuse unsafe drafts"])
        #expect(f.plan.steps[0].files == ["AinkradCore/crates/server/src/store/run_specs/"])
        #expect(PlanDraft.fenced("```plan\nnot json\n```") == nil)
    }

    /// The plan of session as_51hy… (2026-12-02), as Claude wrote it in Markdown.
    @Test func aMarkdownPlansNumberedListBecomesSteps() throws {
        let text = """
            **Proposed plan, using the recommended defaults:**
            1. **Core:** when no converter applies, start a read-only agent session. Saved with origin `ai`.
            2. **Negative tests:** the AI output must be rejected when it contains a privileged flag.
            3. **App:** a "Draft with AI" action in Run setup, in `RunsPage.swift`.
            4. **Contract:** add `ai` to `ORIGINS`, bump `API_MINOR`.

            **Things to know before building:**
            - The Core is public.
            """
        let p = try #require(PlanDraft.markdown(text))
        #expect(p.steps.map(\.title) == ["Core", "Negative tests", "App", "Contract"])
        #expect(p.steps[0].detail.hasPrefix("when no converter applies"))
        #expect(p.steps[2].files == ["RunsPage.swift"])
        #expect(PlanDraft.markdown("1. Only one step") == nil)
    }

    @Test func stepsTickOffFromTheTaskList() {
        let p = PlanDraft(
            title: nil,
            steps: ["Core draft", "Refuse unsafe drafts", "App button"].map { .init(title: $0, detail: "", files: []) })
        #expect(p.progress([]) == [nil, nil, nil])
        let same = [
            TodoItem(text: "a", status: .completed), .init(text: "b", status: .inProgress),
            .init(text: "c", status: .pending),
        ]
        #expect(p.progress(same) == [.completed, .inProgress, .pending])
        #expect(p.progress([.init(text: "Refuse unsafe drafts", status: .inProgress)]) == [nil, .inProgress, nil])
    }

    @Test @MainActor func aTaskListThatIsThePlanIsNotShownTwice() {
        let plan = "```plan\n{\"steps\":[{\"title\":\"One\"},{\"title\":\"Two\"}]}\n```"
        let todos = [TodoItem(text: "One", status: .completed), .init(text: "Two", status: .pending)]
        let other = [TodoItem(text: "Something else", status: .pending)]
        let e = [
            TranscriptEntry(seq: 1, at: Date(), kind: .toolTodos(id: "a", items: todos)),
            TranscriptEntry(seq: 2, at: Date(), kind: .assistant(plan)),
            TranscriptEntry(seq: 3, at: Date(), kind: .toolTodos(id: "b", items: todos)),
            TranscriptEntry(seq: 4, at: Date(), kind: .toolTodos(id: "c", items: other)),
        ]
        #expect(TranscriptView.dropPlanTodos(e).map(\.seq) == [1, 2, 4])
    }

    @Test @MainActor func planFilesReadAsRepoThenNames() {
        let g = PlanCard.fileGroups([
            "AinkradCore/api/openapi.json", "AinkradCore/crates/server/src/api/v1",
            "AinkradCoreApp/P…ts/RunsPage.swift", "Makefile",
        ])
        #expect(g.map(\.repo) == ["AinkradCore", "AinkradCoreApp", nil])
        #expect(g[0].names.map(\.name) == ["openapi.json", "api/v1"])
        #expect(g[0].names.map(\.folder) == [false, true])
        #expect(g[1].names.map(\.name) == ["RunsPage.swift"])
        #expect(g[2].names.map(\.name) == ["Makefile"])
        #expect(g[0].names[1].path == "AinkradCore/crates/server/src/api/v1", "the whole path stays for the hover")
    }

    private static let planText = """
        Here's the plan:
        ```plan
        {"title": "Two steps", "steps": [{"title": "Add the route", "detail": "", "files": []}, \
        {"title": "Test it", "detail": "", "files": []}]}
        ```
        """

    private func e(_ seq: Int64, _ kind: EntryKind) -> TranscriptEntry {
        TranscriptEntry(seq: seq, at: .now, kind: kind)
    }

    @Test func stepLinesAreReadAndNeverShown() {
        let t = "Adding the route now.\n\n<!-- step: 1 -->\n\nThen tests. <!--step:2--> done <!-- step: done -->"
        #expect(StepMark.marks(t) == [.step(1), .step(2), .done])
        #expect(!NextLine.strip(t).contains("<!--") && NextLine.strip(t).hasPrefix("Adding the route now."))
        #expect(StepMark.marks("no marks <!-- next: Go -->").isEmpty)
    }

    @Test @MainActor func thePlanTicksOffTheStepLinesWithNoTaskTool() {
        // 2026-12-03: Claude Code had no TodoWrite, so the card never moved.
        let started = [e(1, .assistant(Self.planText)), e(2, .user(PlanActions.startWords))]
        #expect(SessionView.planProgress(started).isEmpty)
        let working = started + [e(3, .assistant("Testing it.\n<!-- step: 2 -->"))]
        #expect(SessionView.planProgress(working).map(\.status) == [.completed, .inProgress])
        let done = working + [e(4, .assistant("All done.\n<!-- step: done -->"))]
        #expect(SessionView.planProgress(done).map(\.status) == [.completed, .completed])
        // A task list the AI writes later still counts.
        let listed = done + [e(5, .toolTodos(id: "t", items: [TodoItem(text: "Add the route", status: .pending)]))]
        #expect(SessionView.planProgress(listed).map(\.status) == [.pending])
    }

    @Test @MainActor func startIsShownOnTheCardNotAsABubble() {
        let entries = [
            e(1, .user(PlanActions.startWords)), e(2, .assistant(Self.planText)), e(3, .user(PlanActions.startWords)),
        ]
        let shown = TranscriptView.dropPlanTodos(entries).map(\.seq)
        #expect(shown == [1, 2], "the same words before any plan are an ordinary message")
    }
}
