import AppKit
import CoreUI
import Shell
import SwiftUI

/// A tool call as one quiet line (v6): icon, verb, mono target, and the time or result at the right. It opens to its detail:
/// search matches with the hit marked, a command's output, the web sources of a search.
struct ToolCard: View {
    enum Status {
        case running
        case ok(String)
        case failed(String)
    }
    let name: String
    let summary: String
    let status: Status
    let output: String
    var ranOn: JobPlace?
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.sessionOver) private var over

    private static func lower(_ n: String) -> String { n.lowercased() }
    private static func connection(_ name: String) -> String? {
        guard name.lowercased().hasPrefix("mcp__") else { return nil }
        return server(String(name.dropFirst(5).components(separatedBy: "__").first ?? ""))
    }

    /// An MCP server's id as a name: `ainkrad-connections` and `ainkrad` are "Ainkrad", `github` is "Github".
    private static func server(_ id: String) -> String? {
        if id.isEmpty { return nil }
        if id.lowercased().hasPrefix("ainkrad") { return "Ainkrad" }
        let words = id.split(whereSeparator: { $0 == "-" || $0 == "_" })
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// What the tool did, as a verb: "Read", "Searched for", "Listed", "Ran", or the connection's name.
    static func verb(_ name: String) -> String {
        switch lower(name) {
        case "read", "notebookread": "Read"
        case "grep": "Searched for"
        case "glob", "ls": "Listed"
        case "edit", "multiedit", "notebookedit": "Edited"
        case "write": "Created"
        case "bash", "shell": "Ran"
        case "webfetch": "Fetched"
        case "websearch": "Searched the web for"
        case "toolsearch": "Loaded tools"
        default: connection(name) ?? name
        }
    }

    /// The same, while it is still happening: "reading", "editing", "running".
    static func gerund(_ name: String) -> String {
        switch lower(name) {
        case "read", "notebookread": "reading"
        case "grep": "searching for"
        case "glob", "ls": "listing"
        case "edit", "multiedit", "notebookedit": "editing"
        case "write": "creating"
        case "bash", "shell": "running"
        case "webfetch": "fetching"
        case "websearch": "searching the web for"
        default: "using"
        }
    }

    /// A connected tool's id (`mcp__github__get_issue`) as words ("Github get issue"; Ainkrad's own as "Ainkrad search");
    /// other names as they are.
    static func plain(_ name: String) -> String {
        guard name.lowercased().hasPrefix("mcp__") else { return name }
        let parts = name.dropFirst(5).components(separatedBy: "__")
        var tool = (parts.dropFirst().first ?? "").replacingOccurrences(of: "_", with: " ")
        if tool.lowercased().hasPrefix("ainkrad ") { tool = String(tool.dropFirst(8)) }
        return [server(parts.first ?? ""), tool.isEmpty ? nil : tool].compactMap { $0 }.joined(separator: " ")
    }

    /// What a `ToolSearch` loaded (`select:mcp__a__x,mcp__a__y`, or search words) as names: "Ainkrad search, Ainkrad run".
    static func loaded(_ query: String) -> String {
        guard query.hasPrefix("select:") else { return query }
        return query.dropFirst(7).split(separator: ",").map { plain(String($0).trimmingCharacters(in: .whitespaces)) }
            .joined(separator: ", ")
    }

    static func symbol(_ name: String) -> String {
        switch lower(name) {
        case "bash", "shell": "terminal"
        case "read", "notebookread": "doc"
        case "grep": "magnifyingglass"
        case "glob", "ls": "folder"
        case "edit", "write", "multiedit", "notebookedit": "pencil"
        case "webfetch", "websearch": "globe"
        default: "link"
        }
    }

    private var quoted: Bool { ["grep", "websearch"].contains(Self.lower(name)) }
    private var searches: Bool { ["grep", "glob", "ls"].contains(Self.lower(name)) }

    /// The AI's own words for this step ("List the repos and their git status"): the line reads as that sentence.
    private var words: String? { StepText.words(summary) }
    /// The command or path, without the words.
    private var command: String { StepText.target(summary) }

    private var target: String {
        if let words { return words }
        if Self.lower(name) == "toolsearch" { return Self.loaded(command) }
        let t = command.isEmpty ? Self.plain(name) : PathWords.short(command)
        return quoted ? "“\(t)”" : t
    }

    private var hasDetail: Bool { !output.isEmpty || command.count > 60 || words != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StepLine(
                symbol: Self.symbol(name), verb: words == nil ? Self.verb(name) : "", target: target, failed: failed,
                mono: words == nil,
                toggle: hasDetail ? {
                    withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { expanded.toggle() }
                } : nil,
                open: expanded, help: command.isEmpty ? Self.plain(name) : command
            ) {
                HStack(spacing: Space.s2) {
                    RanOnChip(ranOn)
                    trailing.animation(Motion.out(0.2), value: statusKey)
                }
            }
            if expanded && hasDetail {
                StepWell {
                    ToolDetail(name: name, summary: command, output: output, searches: searches)
                }
                .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s1)))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: expanded ? .contain : .combine)
        .accessibilityLabel(expanded ? "" : words ?? "Tool \(Self.plain(name)): \(command)")
    }

    private var failed: Bool {
        if case .failed = status { return true }
        return false
    }

    private var statusKey: Int {
        switch status {
        case .running: 0
        case .ok: 1
        case .failed: 2
        }
    }

    /// "6 matches · 0.1 s": a finished search says how many it found.
    private func counted(_ facts: String) -> String {
        guard searches, !output.isEmpty else { return facts }
        let n = output.split(separator: "\n").count
        let word = Self.lower(name) == "grep" ? (n == 1 ? "match" : "matches") : (n == 1 ? "file" : "files")
        return ["\(n) \(word)", facts.isEmpty ? nil : facts].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var trailing: some View {
        switch status {
        case .running where over: Text("stopped")
        case .running: CoreWorkingBar(width: 44)
        case .ok(let facts): Text(counted(facts))
        case .failed(let facts):
            HStack(spacing: Space.s1) {
                Text(facts.isEmpty ? "Failed" : facts)
                Image(systemName: "xmark").accessibilityLabel("Failed")
            }
        }
    }
}

/// What a step shows when it opens.
struct ToolDetail: View {
    let name: String
    let summary: String
    let output: String
    var searches = false

    private var lower: String { name.lowercased() }
    private var isShell: Bool { ["bash", "shell"].contains(lower) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if searches, lower == "grep", !output.isEmpty {
                SearchMatches(output: output, pattern: summary)
            } else if lower == "websearch", !output.isEmpty {
                WebSources(output: output)
            } else {
                if isShell || summary.count > 60, !summary.isEmpty {
                    Text((isShell ? "$ " : "") + summary).coreFont(size: ThreadText.mono, design: .monospaced)
                        .foregroundStyle(ThreadInk.ink).codeWell().textSelection(.enabled)
                }
                if !output.isEmpty {
                    FoldedOutput(text: output).codeWell().textSelection(.enabled)
                }
            }
            if let pr = PullRequestLink(output: output) { PullRequestCard(link: pr) }
        }
        .agentCopyMenu(output.isEmpty ? summary : output)
    }
}

/// A search's matches, one per line: the line number, the file, the text with the hit marked. Plain lines (a file list) stay plain.
struct SearchMatches: View {
    let output: String
    let pattern: String
    static let shown = 8

    /// `path:12:text` as its three parts; nil for a plain line.
    static func split(_ line: String) -> (file: String, line: String, text: String)? {
        let p = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard p.count == 3, !p[0].isEmpty, Int(p[1]) != nil else { return nil }
        return (String(p[0]), String(p[1]), String(p[2]).trimmingCharacters(in: .whitespaces))
    }

    /// The text with every occurrence of the pattern marked (case-insensitive).
    static func marked(_ text: String, pattern: String) -> AttributedString {
        var out = AttributedString(text)
        let needle = pattern.trimmingCharacters(in: CharacterSet(charactersIn: "“”\" "))
        guard !needle.isEmpty else { return out }
        var from = text.startIndex
        while from < text.endIndex, let r = text.range(of: needle, options: .caseInsensitive, range: from..<text.endIndex) {
            if let ar = Range(r, in: out) {
                out[ar].backgroundColor = ThreadWash.hit
                out[ar].foregroundColor = ThreadInk.ink
            }
            from = r.upperBound
        }
        return out
    }

    var body: some View {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.prefix(Self.shown).enumerated()), id: \.offset) { _, l in
                if let m = Self.split(l) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(m.line).foregroundStyle(ThreadInk.ink3).frame(width: 30, alignment: .trailing)
                        Text(PathWords.short(m.file)).foregroundStyle(ThreadInk.ink3).lineLimit(1)
                        Text(Self.marked(m.text, pattern: pattern)).foregroundStyle(ThreadInk.ink2).lineLimit(1)
                            .truncationMode(.tail)
                    }
                } else {
                    Text(l).foregroundStyle(ThreadInk.ink2).lineLimit(1).truncationMode(.middle)
                }
            }
            if lines.count > Self.shown {
                Text("and \(lines.count - Self.shown) more").foregroundStyle(ThreadInk.ink3)
            }
        }
        .coreFont(size: ThreadText.mono, design: .monospaced).codeWell().textSelection(.enabled)
    }
}

/// The addresses a web search answered with, as small chips that open in the browser.
struct WebSources: View {
    let output: String

    static func urls(_ text: String) -> [URL] {
        var seen = Set<String>()
        var out: [URL] = []
        for word in text.split(whereSeparator: { $0.isWhitespace || "()[]<>\"'".contains($0) }) {
            guard word.hasPrefix("http://") || word.hasPrefix("https://") else { continue }
            let clean = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
            if let u = URL(string: clean), u.host != nil, seen.insert(clean).inserted { out.append(u) }
        }
        return out
    }

    var body: some View {
        let urls = Self.urls(output)
        if urls.isEmpty {
            FoldedOutput(text: output).codeWell().textSelection(.enabled)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(urls.prefix(8), id: \.absoluteString) { u in
                    Link(destination: u) {
                        Text((u.host ?? "").replacingOccurrences(of: "www.", with: ""))
                            .coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink2).lineLimit(1)
                            .padding(.horizontal, 9).frame(height: 26)
                            .background(ThreadInk.raise, in: coreShape(7))
                    }
                    .help(u.absoluteString)
                }
            }
        }
    }
}

/// A pull request a connected tool opened: `https://github.com/owner/repo/pull/52`.
struct PullRequestLink: Equatable {
    let url: URL
    let repo: String
    let number: Int

    init?(output: String) {
        guard let m = output.range(of: #"https://github\.com/[\w.-]+/[\w.-]+/pull/\d+"#, options: .regularExpression),
            let url = URL(string: String(output[m]))
        else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 4, parts[2] == "pull", let n = Int(parts[3]) else { return nil }
        (self.url, self.repo, self.number) = (url, parts[0] + "/" + parts[1], n)
    }
}

struct PullRequestCard: View {
    let link: PullRequestLink

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.branch").coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink2)
                .frame(width: 30, height: 30).background(ThreadInk.well, in: coreShape(8))
            VStack(alignment: .leading, spacing: 1) {
                Text("Pull request #\(link.number)").coreFont(size: ThreadText.ui, weight: .semibold)
                Text(link.repo).coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3)
            }
            Spacer(minLength: Space.s2)
            Button("Open PR") { NSWorkspace.shared.open(link.url) }
                .buttonStyle(CoreButtonStyle(.secondary, size: .small)).help("Open the pull request on GitHub")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(ThreadInk.raise, in: coreShape(12))
    }
}

/// A file edit as one line that opens to its diff.
struct EditCard: View {
    let name: String
    let path: String
    let ok: Bool?
    let ms: Int?
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.sessionOver) private var over
    /// Worked out once when the row is made, not on every redraw (a 5,000-line Write froze the scroll).
    private let lines: [DiffLine]
    private let add: Int
    private let del: Int

    init(name: String, path: String, old: String, new: String, ok: Bool?, ms: Int?, expanded: Binding<Bool>) {
        self.name = name
        self.path = path
        self.ok = ok
        self.ms = ms
        _expanded = expanded
        let lines = DiffLines.make(old: old, new: new)
        self.lines = lines
        add = lines.filter { $0.kind == .added }.count
        del = lines.filter { $0.kind == .removed }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StepLine(
                symbol: "pencil", verb: ToolCard.verb(name), target: PathWords.short(path), failed: ok == false,
                toggle: {
                    withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { expanded.toggle() }
                },
                open: expanded, help: path
            ) {
                HStack(spacing: Space.s2) {
                    if ok != false {
                        Text("+\(add)").foregroundStyle(ThreadInk.add)
                        Text("−\(del)").foregroundStyle(ThreadInk.del)
                    }
                    switch ok {
                    case true?: if let ms { Text(coreUnit(coreDecimal(Double(ms) / 1000, 1), "s")) }
                    case false?: Text("Failed")
                    case nil where over: Text("stopped")
                    case nil: CoreWorkingBar(width: 44)
                    }
                }
            }
            if expanded {
                StepWell { DiffBlock(lines: lines) }
                    .transition(reduce ? .opacity : .opacity.combined(with: .offset(y: -Space.s1)))
            }
        }
        .accessibilityElement(children: expanded ? .contain : .combine)
        .accessibilityLabel(expanded ? "" : "\(ToolCard.verb(name)) \(path), \(add) added, \(del) removed")
    }
}
