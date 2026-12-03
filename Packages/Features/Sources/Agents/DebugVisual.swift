#if DEBUG
import Foundation

extension AgentsModel {
    /// Debug only: a session that asks, plans and works the way the visual session does (mockup `session-v7-visual`):
    /// described steps, a waiting question (`stage` "asks"), a plan as a ```plan block ("plan"), and the plan under way
    /// with its task list ("working"). Made-up data.
    public func debugVisual(session: String, stage: String) async {
        guard let fake = api as? FakeAgentsAPI else { return }
        fake.update(session) {
            $0.state = .running
            $0.project = "customer-portal"
        }
        let step = { (id: String, words: String, command: String, ms: Int) -> [EntryKind] in
            [
                .toolUse(id: id, name: "Bash", summary: StepText.pack(words: words, target: command)),
                .toolResult(id: id, name: "Bash", ok: true, exitCode: 0, output: "", durationMs: ms),
            ]
        }
        var e: [EntryKind] = [
            .user("In Projects → Run setup, make it smarter: use the AI to prepare the run infrastructure and scripts.")
        ]
        e += step(
            "v1", "List the project's repos and what changed in each",
            "for d in api app; do git -C $d status --short; done", 3_200)
        e += step(
            "v2", "Find where a run spec is drafted", "grep -rnI -E \"draft\" --include='*.rs' crates | head -30", 140)
        e += step("v3", "Read the run spec converter", "sed -n 140,276p crates/server/src/run_spec.rs", 90)
        e.append(
            .assistant(
                "The Core already drafts a run setup from `docker-compose`, `run.sh`, Makefiles and `package.json`, "
                    + "without AI. Three choices change the design:"))
        let question = """
            {"questions":[{"header":"AI runner","multiSelect":false,"question":"How should the AI draft run?","options":[
            {"label":"AI session on a runner (Recommended)","description":"Reads the Core's copy of the repos and returns a run setup. Reuses AI Sessions."},
            {"label":"The Core calls the model","description":"Simpler, but the Core holds the provider key and the code leaves the runner."},
            {"label":"The Brain proposes it","description":"Keeps the Core small, but the draft isn't tied to the repo copy."}]},
            {"header":"What it drafts","multiSelect":false,"question":"What should the AI draft?","options":[
            {"label":"Run setup and scripts (Recommended)","description":"The services, their commands and a run.sh."},
            {"label":"Run setup only","description":"Leave scripts to the person."}]},
            {"header":"API version","multiSelect":false,"question":"Raise the API version?","options":[
            {"label":"New minor (Recommended)","description":"A new origin is an additive change."},
            {"label":"No bump","description":"Keep it hidden until the next release."}]}]}
            """
        e.append(.toolUse(id: "vq", name: "AskUserQuestion", summary: ""))
        e.append(.approvalRequest(id: "vq-r", tool: "AskUserQuestion", input: question, timeoutSecs: 900))
        if stage != "asks" {
            e.append(.approvalDecided(id: "vq-r", approved: false))
            e.append(
                .user(
                    "AI runner: AI session on a runner\nWhat it drafts: Run setup and scripts\nAPI version: New minor"))
            let plan = """
                Here is the plan:

                ```plan
                {"title":"Draft run setups with AI","steps":[
                {"title":"The Core asks an AI session for a draft","detail":"When no converter fits, or you press Draft with AI. Read-only, on a runner; the result is checked and saved as a new version.","files":["portal-api/run_specs/","portal-api/agents/"]},
                {"title":"Refuse unsafe drafts","detail":"A draft with a privileged flag, a host path, a secret or an unknown repo is rejected. One test for each.","files":["portal-api/tests/run_spec_ai.rs"]},
                {"title":"Draft with AI in Run setup","detail":"A button in Run setup; the proposed setup opens for review before it is saved.","files":["portal-app/RunsPage.swift"]},
                {"title":"Contract: an ai origin","detail":"Add it to the API, raise the minor version, regenerate the client.","files":["portal-api/openapi.json"]}]}
                ```
                """
            e.append(.assistant(plan))
        }
        if stage == "working" {
            e.append(.user(PlanActions.startWords))
            // The AI marks its steps in its words (Core orientation, 2026-12-03), whatever task tool it has.
            e.append(.assistant("Starting with the route the Core calls.\n\n<!-- step: 1 -->"))
            e += step("v6", "Read the run-spec routes", "sed -n 1,80p crates/server/src/run_specs.rs", 400)
            e.append(.assistant("The route is in. Now the checks that refuse unsafe drafts.\n\n<!-- step: 2 -->"))
            e += step("v4", "Run the run-spec tests", "cargo test -p portal-api run_spec", 18_000)
            e.append(
                .toolUse(
                    id: "v5", name: "Bash",
                    summary: StepText.pack(words: "Write the host-path test", target: "cargo test host_path")))
        }
        fake.append(session, e)
        await refreshSession(session)
        await store(session).refresh(fake, knownLast: 0)
        syncDerived()
    }
}
#endif
