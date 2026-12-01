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
}
