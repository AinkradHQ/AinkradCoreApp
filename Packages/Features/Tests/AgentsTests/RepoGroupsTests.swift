import Foundation
import OpenAPIRuntime
import Testing

@testable import Agents

/// A project's session works in several repos side by side; the app reads their folders from the workspace and files
/// each change under its repo.
struct RepoGroupsTests {
    @Test func theRepoFoldersComeFromTheWorkspace() throws {
        let json =
            #"{"repo":"https://github.com/a/web.git","base":"main","branch":"ainkrad/x","name":"web","also":[{"repo":"https://github.com/a/api.git","base":"main","branch":"ainkrad/x","name":"api"},{"repo":"https://github.com/a/docs.git","base":"main","branch":"ainkrad/x","name":"docs"}]}"#
        let w = try JSONDecoder().decode(OpenAPIObjectContainer.self, from: Data(json.utf8))
        #expect(LiveAgentsAPI.repoFolders(w.value) == ["web", "api", "docs"])
        let one = try JSONDecoder().decode(
            OpenAPIObjectContainer.self, from: Data(#"{"repo":"r","base":"main","branch":"b","name":"web"}"#.utf8))
        #expect(LiveAgentsAPI.repoFolders(one.value).isEmpty)
        #expect(LiveAgentsAPI.repoFolders(nil).isEmpty)
    }

    @Test func eachChangeGoesUnderItsRepo() {
        let files = [
            FileTouch(path: "/w/sessions/as_1/0/api/src/a.rs", added: 3, removed: 1, created: false),
            FileTouch(path: "web/index.html", added: 2, removed: 0, created: true),
            FileTouch(path: "/w/sessions/as_1/0/api/Cargo.toml", added: 1, removed: 1, created: false),
            FileTouch(path: "/tmp/notes.txt", added: 1, removed: 0, created: true),
        ]
        let groups = RepoGroups.split(files, repos: ["web", "api", "docs"])
        #expect(groups.map(\.repo) == ["web", "api", nil])
        #expect(groups[1].files.map(\.name) == ["a.rs", "Cargo.toml"])
        #expect(groups[1].added == 4 && groups[1].removed == 2)
        #expect(RepoGroups.split(files, repos: []).count == 1)
    }

    @Test func aRepoSaysWhatIsNotCommittedOrPushed() {
        #expect(RepoGitState(dir: "web", branch: "b", upstream: "origin/b", ahead: 0, behind: 0).words == "Clean")
        #expect(
            RepoGitState(dir: "web", branch: "b", upstream: "origin/b", ahead: 2, changed: 1, untracked: 2).words
                == "3 uncommitted · 2 unpushed")
        #expect(RepoGitState(dir: "web", branch: "b").words == "Not pushed")
        #expect(RepoGitState(dir: "web", unreadable: true).words == "Can't read")
    }

    @Test func reposWithWorkTheConversationMissedGetTheirOwnHeading() {
        let git = [
            "web": RepoGitState(dir: "web", branch: "b", changed: 1),
            "api": RepoGitState(dir: "api", branch: "b", changed: 4),
            "docs": RepoGitState(dir: "docs", branch: "b", upstream: "origin/b", ahead: 0),
            "ops": RepoGitState(dir: "ops", branch: "b", upstream: "origin/b", ahead: 1),
        ]
        let touched = [FileTouch(path: "web/index.html", added: 1, removed: 0, created: false)]
        let quiet = RepoGroups.quietWork(git, touched: touched, repos: ["web", "api", "docs", "ops"])
        #expect(quiet.map(\.dir) == ["api", "ops"])
    }

    @Test func aSessionBranchReadsAsItsTask() {
        #expect(BranchWords.friendly("ainkrad/fix-the-login-redirect-x7k2") == "fix the login redirect")
        #expect(BranchWords.friendly("ainkrad/39b3g2fpkq") == "Session worktree")
        #expect(BranchWords.friendly("feature/login") == "feature/login")
    }
}
