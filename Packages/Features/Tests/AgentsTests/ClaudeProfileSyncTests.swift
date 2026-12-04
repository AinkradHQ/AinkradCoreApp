import Foundation
import Testing

@testable import Agents

struct ClaudeProfileSyncTests {
    /// Only what the Core accepts is packed: top-level `*.md`, and text under skills/agents/commands, linked skills followed.
    @Test func packsTheProfileTheCoreTakesAndNothingElse() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "profile-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let home = root.appending(path: ".claude")
        let elsewhere = root.appending(path: "shared-skill")
        func write(_ url: URL, _ text: String) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try write(home.appending(path: "CLAUDE.md"), "@RTK.md")
        try write(home.appending(path: "RTK.md"), "rules")
        try write(home.appending(path: "settings.json"), "{}")
        try write(home.appending(path: "history.jsonl"), "secret")
        try write(home.appending(path: "skills/own/SKILL.md"), "own")
        try write(home.appending(path: "skills/own/.git/config"), "x")
        try write(home.appending(path: "skills/own/logo.png"), "x")
        try write(home.appending(path: "skills/own/huge.md"), String(repeating: "x", count: 300 * 1024))
        try write(home.appending(path: "commands/go.md"), "go")
        try write(elsewhere.appending(path: "SKILL.md"), "linked")
        try fm.createSymbolicLink(at: home.appending(path: "skills/linked"), withDestinationURL: elsewhere)

        let files = ClaudeProfileSync.files(in: home).map(\.path)
        #expect(files == ["CLAUDE.md", "RTK.md", "commands/go.md", "skills/linked/SKILL.md", "skills/own/SKILL.md"])

        let tar = try #require(ClaudeProfileSync.tarGz(home, files))
        let packed = root.appending(path: "p.tgz")
        try tar.write(to: packed)
        let list = Process()
        list.executableURL = URL(filePath: "/usr/bin/tar")
        list.arguments = ["-tvzf", packed.path]
        let out = Pipe()
        list.standardOutput = out
        try list.run()
        let listing = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        list.waitUntilExit()
        let lines = listing.split(separator: "\n")
        #expect(lines.count == 5, "no ._ files, no folders")
        #expect(lines.allSatisfy { $0.hasPrefix("-") }, "regular files only: the link was followed")
    }

    @Test func aChangedFileChangesTheFingerprint() {
        let a = [ClaudeProfileSync.File(path: "CLAUDE.md", size: 3, modified: Date(timeIntervalSince1970: 1))]
        var b = a
        b[0].modified = Date(timeIntervalSince1970: 2)
        #expect(ClaudeProfileSync.fingerprint(a) != ClaudeProfileSync.fingerprint(b))
        #expect(ClaudeProfileSync.fingerprint(a) == ClaudeProfileSync.fingerprint(a))
    }
}
