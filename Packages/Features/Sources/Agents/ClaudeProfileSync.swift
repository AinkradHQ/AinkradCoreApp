import Foundation

/// Sends the person's Claude Code profile from `~/.claude` to the Core (API 116), so a Claude session on any runner loads
/// the same CLAUDE.md, skills, agents and commands as their local CLI (2026-12-03: "replace my current workspace").
/// Text files only: top-level `*.md`, and `skills/`, `agents/`, `commands/` with links followed. Sent while the app is
/// unlocked, at once and then every 10 minutes, only when a file was added, removed or changed.
@MainActor
public final class ClaudeProfileSync {
    private var loop: Task<Void, Never>?
    private var sent: String?
    private let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude")) {
        self.home = home
    }

    public func start(_ api: any AgentsAPI, every: Duration = .seconds(600)) {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.syncOnce(api)
                try? await Task.sleep(for: every)
            }
        }
    }

    public func stop() {
        loop?.cancel()
        loop = nil
    }

    func syncOnce(_ api: any AgentsAPI) async {
        let home = home
        let files = await Task.detached { Self.files(in: home) }.value
        let print = Self.fingerprint(files)
        guard !files.isEmpty, print != sent else { return }
        guard let tarGz = await Task.detached(operation: { Self.tarGz(home, files.map(\.path)) }).value else { return }
        do {
            try await api.putClaudeProfile(tarGz)
            sent = print
        } catch {
            // Tried again at the next round; a session meanwhile runs with the profile the Core already has.
        }
    }

    struct File: Equatable, Sendable {
        var path: String
        var size: Int
        var modified: Date
    }

    /// The most a file may be, and the files a profile may hold: the Core takes 8 MiB packed and 5000 entries.
    nonisolated static let largestFile = 256 * 1024
    nonisolated static let mostFiles = 4000
    nonisolated static let skipped: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "ico", "icns", "mp4", "mov", "mp3", "wav", "pdf", "zip", "gz",
        "tgz",
        "woff", "woff2", "ttf", "otf", "sqlite", "db", "bin", "dylib", "so", "o", "a", "pyc", "class", "jar", "wasm",
    ]

    nonisolated static func files(in home: URL) -> [File] {
        let fm = FileManager.default
        var out: [File] = []
        func add(_ url: URL, as path: String) {
            guard out.count < mostFiles,
                let v = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [
                    .isRegularFileKey, .fileSizeKey, .contentModificationDateKey,
                ]),
                v.isRegularFile == true, let size = v.fileSize, size <= largestFile,
                !skipped.contains(url.pathExtension.lowercased())
            else { return }
            out.append(File(path: path, size: size, modified: v.contentModificationDate ?? .distantPast))
        }
        for name in (try? fm.contentsOfDirectory(atPath: home.path)) ?? [] where name.hasSuffix(".md") {
            add(home.appending(path: name), as: name)
        }
        for folder in ["skills", "agents", "commands"] {
            walk(home.appending(path: folder), folder, depth: 0, add)
        }
        return out.sorted { $0.path < $1.path }
    }

    /// Follows linked folders (most skills are links), skips hidden names (`.git`), and stops 8 levels down.
    nonisolated private static func walk(_ dir: URL, _ path: String, depth: Int, _ add: (URL, String) -> Void) {
        guard depth < 8, let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = dir.appending(path: name)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                walk(url, "\(path)/\(name)", depth: depth + 1, add)
            } else {
                add(url, "\(path)/\(name)")
            }
        }
    }

    nonisolated static func fingerprint(_ files: [File]) -> String {
        files.map { "\($0.path)\t\($0.size)\t\($0.modified.timeIntervalSince1970)" }.joined(separator: "\n")
    }

    /// The files as a gzip tar, links followed, with no macOS metadata (`._` files, xattrs) the Core would refuse.
    nonisolated static func tarGz(_ home: URL, _ paths: [String]) -> Data? {
        let list = FileManager.default.temporaryDirectory.appending(path: "claude-profile-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: list) }
        guard (try? paths.joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)) != nil else {
            return nil
        }
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/tar")
        p.arguments = [
            "-c", "-z", "-h", "-n", "--no-mac-metadata", "--no-xattrs", "--no-acls", "--no-fflags",
            "-f", "-", "-C", home.path, "-T", list.path,
        ]
        p.environment = ["COPYFILE_DISABLE": "1"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }
}
