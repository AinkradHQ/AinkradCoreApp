import Testing

@testable import Agents

/// The New Session tray checks a repo and branch the way the Core does, so a bad one is said where it is typed.
struct RepoRulesTests {
    @Test func theCoreTakesHttpsSshAndScpURLsOnly() {
        for ok in [
            "https://github.com/AinkradHQ/AinkradCore", "ssh://git@github.com/org/repo.git", "git@github.com:org/repo",
        ] {
            #expect(RepoRules.urlProblem(ok) == nil, "\(ok)")
        }
        for bad in [
            "AinkradCore", "/Users/me/repo", "~/repo", "https://user:pw@github.com/x", "-x", "https://h/x?y", "",
        ] {
            #expect(RepoRules.urlProblem(bad) != nil, "\(bad)")
        }
    }

    @Test func branchNamesFollowTheCoresRule() {
        #expect(RepoRules.branchProblem("feat/login-rate_limit.2") == nil)
        for bad in ["", "-x", "/x", "a..b", "a//b", "a@{1}", "x/", "x.", "has space"] {
            #expect(RepoRules.branchProblem(bad) != nil, "\(bad)")
        }
    }
}
