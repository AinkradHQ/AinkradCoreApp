import CoreUI
import Foundation
import SwiftUI

/// What an approval shows in its code well (mockup `approval.png`, `ask-*.png`): a command, a diff, the first lines of a new
/// file, a URL, a connected tool's arguments, or a Code Mode ask. Read from the request's `input`, which is the command, a path,
/// or the tool's JSON.
enum BoxTarget: Equatable {
    case none
    case command(String)
    case path(String)
    case diff(path: String, lines: [DiffLine])
    case newFile(path: String, lines: [String])
    case url(String)
    case grid([(key: String, value: String)])
    case code(CodeModeAsk)

    static func == (a: Self, b: Self) -> Bool {
        switch (a, b) {
        case (.none, .none): true
        case (.command(let x), .command(let y)), (.path(let x), .path(let y)), (.url(let x), .url(let y)): x == y
        case (.code(let x), .code(let y)): x == y
        case (.newFile(let p, let x), .newFile(let q, let y)): p == q && x == y
        case (.diff(let p, let x), .diff(let q, let y)): p == q && x.map(\.text) == y.map(\.text)
        case (.grid(let x), .grid(let y)): x.map(\.key) == y.map(\.key) && x.map(\.value) == y.map(\.value)
        default: false
        }
    }

    static func of(_ r: ApprovalRequest) -> Self {
        if let code = r.codeMode { return .code(code) }
        let tool = r.tool.lowercased()
        if tool == "exitplanmode" { return .none }
        let input = r.input
        let json = (input.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        func str(_ k: String...) -> String? { k.lazy.compactMap { json?[$0] as? String }.first }
        switch ApprovalWords.ask(r.tool).verb {
        case "run a command": return input.isEmpty ? .none : .command(str("command") ?? input)
        case "change a file":
            let path = str("file_path", "path") ?? input
            if let old = str("old_string"), let new = str("new_string") {
                return .diff(path: path, lines: Array(DiffLines.make(old: old, new: new).prefix(8)))
            }
            if let content = str("content") {
                return .newFile(path: path, lines: Array(content.components(separatedBy: "\n").prefix(6)))
            }
            return path.isEmpty ? .none : .path(path)
        case "reach the internet": return input.isEmpty ? .none : .url(str("url", "query") ?? input)
        default:
            if let json, !json.isEmpty, tool.hasPrefix("mcp__") {
                return .grid(
                    json.keys.sorted().prefix(6).map { k in
                        (k.replacingOccurrences(of: "_", with: " "), "\(json[k] ?? "")")
                    })
            }
            return input.isEmpty ? .none : .command(input)
        }
    }

    /// "example.com" for a URL (the "Always for <domain>" button), else nil.
    static func domain(_ url: String) -> String? { URL(string: url)?.host }
}

/// A button of the composer box: Deny, Allow, Answer, Go Ahead. Text and its key on a well2 or accent tile (radius 8).
struct DockButton: View {
    enum Kind { case primary, secondary, quiet }
    let title: String
    var key: String?
    var symbol: String?
    var kind: Kind = .secondary
    let run: () -> Void
    @Environment(\.corePalette) private var palette
    @Environment(\.coreAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: Space.s2) {
                if let symbol { Image(systemName: symbol) }
                Text(title).coreFont(size: MacTextSize.meta + 1, weight: kind == .quiet ? .regular : .semibold)
                if let key { Text(key).font(.system(size: 11, weight: .medium)).opacity(0.6) }
            }
            .foregroundStyle(kind == .primary ? Color.white : kind == .quiet ? ThreadInk.ink3 : ThreadInk.ink)
            .padding(.horizontal, kind == .quiet ? Space.s2 : 12).frame(height: 28)
            .background(fill, in: coreShape(8))
            .contentShape(coreShape(8))
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .opacity(enabled ? 1 : 0.5)
    }

    private var fill: Color {
        switch kind {
        case .primary: ThreadInk.accent(accent).opacity(hover ? 0.88 : 1)
        case .secondary: hover ? ThreadInk.well2.opacity(0.8) : ThreadInk.well2
        case .quiet: hover ? ThreadInk.well2 : .clear
        }
    }
}

/// An approval waiting on you, inside the composer box: "Run this command?", the plain reason, the time left, the target in a
/// code well, "Always for <project>" at the left, Deny and Allow at the right. Every decide, expiry, Touch ID and always-allow
/// rule is the transcript card's (`ApprovalEntryCard`); only the place and the look changed.
struct BoxApproval: View {
    @Bindable var model: AgentsModel
    let request: ApprovalRequest
    /// Others waiting behind this one.
    let more: Int
    @Environment(\.screen) private var screen
    @Environment(\.planActions) private var plan

    private var session: AgentSessionInfo? { model.sessions.session(request.session) }
    private var ask: ApprovalWords.Ask { ApprovalWords.ask(request.tool) }
    private var isPlan: Bool { request.tool.lowercased() == "exitplanmode" }
    private var elevated: Bool { model.shell.elevatedUntil.map { $0 > Date() } ?? false }
    private var target: BoxTarget { BoxTarget.of(request) }

    static func reason(_ r: ApprovalRequest) -> String {
        switch ApprovalWords.ask(r.tool).verb {
        case "run a command": "It runs on the runner, so it needs your OK."
        case "change a file": "It changes a file in the project."
        case "read files": "It reads files outside the project."
        case "reach the internet": "It reaches the internet."
        case "use a secret": "Shared once, for this command only."
        default: r.codeMode?.reason.isEmpty == false ? r.codeMode!.reason : "It uses a tool outside this AI session."
        }
    }

    /// "Always for orbit-web" (the project), or the site for a web request.
    private var alwaysTitle: String {
        if case .url(let u) = target, let d = BoxTarget.domain(u) { return "Always for \(d)" }
        return "Always for " + (session?.project.map { $0.split(separator: "/").last.map(String.init) ?? $0 } ?? "This Project")
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in content(left: request.remaining(now: ctx.date)) }
            .accessibilityElement(children: .contain)
    }

    private func content(left: TimeInterval?) -> some View {
        let busy = model.deciding.contains(request.key)
        let reason = isPlan ? "Nothing has changed yet." : Self.reason(request)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(isPlan ? "Go ahead with this plan?" : ask.question).coreFont(size: MacTextSize.body, weight: .semibold)
                    .layoutPriority(1)
                Text(reason).foregroundStyle(ThreadInk.ink3).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: Space.s2)
                if let left {
                    Text("Asks again in \(AgentWords.clock(left))").coreFont(size: MacTextSize.meta).fixedSize()
                        .foregroundStyle(left <= 60 ? ThreadInk.amber : ThreadInk.ink3).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .help("When the request lapses, the AI session carries on without it and asks again.")
                }
            }
            .coreFont(size: MacTextSize.body - 1)
            targetView
            if let n = model.approvalNotices[request.key] { NoticeBanner(notice: n) }
            HStack(spacing: Space.s2) {
                if !isPlan, model.sessionTools, request.codeModeOp == nil {
                    DockButton(title: alwaysTitle, kind: .quiet) { Task { await model.approveAlways(request) } }
                        .disabled(busy)
                        .help("Approve this and every request like it from now on. Safe requests only.")
                }
                if busy { Text("Waiting for your Core…").coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3) }
                Spacer(minLength: 0)
                deny(busy)
                allow(busy)
            }
            if more > 0 {
                Button { model.openInbox() } label: {
                    Text("\(more) more waiting in Needs You").coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3)
                }
                .buttonStyle(.plain).help("Open Needs You to answer them all")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ThreadInk.well, in: coreShape(12))
    }

    @ViewBuilder private var targetView: some View {
        switch target {
        case .none: EmptyView()
        case .command(let c): well { Text(PathWords.short(c)).lineLimit(3).help(c).agentCopyMenu(c) }
        case .path(let p): well { Text(PathWords.short(p)).lineLimit(1).truncationMode(.middle).help(p) }
        case .url(let u): well { Text(u).lineLimit(2).truncationMode(.middle).help(u) }
        case .code(let c):
            CodeModeAskView(ask: c, compact: true).padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading).background(ThreadInk.code, in: coreShape(8))
        case .diff(let path, let lines):
            VStack(alignment: .leading, spacing: 0) {
                Text(PathWords.short(path)).foregroundStyle(ThreadInk.ink3).padding(.bottom, 4)
                ForEach(lines) { l in
                    HStack(spacing: 8) {
                        Text(l.kind == .added ? "+" : l.kind == .removed ? "\u{2212}" : " ").frame(width: 10)
                        Text(l.text.isEmpty ? " " : l.text).lineLimit(1)
                    }
                    .foregroundStyle(l.kind == .added ? ThreadInk.add : l.kind == .removed ? ThreadInk.del : ThreadInk.ink2)
                }
            }
            .coreFont(size: 12, design: .monospaced).wellFrame()
        case .newFile(let path, let lines):
            VStack(alignment: .leading, spacing: 0) {
                Text("New file \u{00B7} " + PathWords.short(path)).foregroundStyle(ThreadInk.ink3).padding(.bottom, 4)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in Text(l.isEmpty ? " " : l).lineLimit(1) }
            }
            .coreFont(size: 12, design: .monospaced).wellFrame()
        case .grid(let rows):
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(r.key).foregroundStyle(ThreadInk.ink3).frame(width: 110, alignment: .leading).lineLimit(1)
                        Text(r.value).lineLimit(2).truncationMode(.tail)
                    }
                }
            }
            .coreFont(size: 12, design: .monospaced).wellFrame()
        }
    }

    private func well<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c().coreFont(size: 12, design: .monospaced).textSelection(.enabled).wellFrame()
    }

    private func deny(_ busy: Bool) -> some View {
        let live = live
        let b = DockButton(title: isPlan ? "Change Plan…" : "Deny", key: isPlan ? nil : "\u{2318}\u{232B}") {
            if isPlan, let plan { plan.change() } else { Task { await model.decide(request, approved: false) } }
        }
        .disabled(busy)
        .help(isPlan ? "Say what to change in the plan" : "Tell the AI session no (⌘Delete). It carries on without it.")
        .accessibilityLabel(isPlan ? "Change the plan" : "Deny \(request.tool)")
        return Group { if live { b.keyboardShortcut(.delete, modifiers: .command) } else { b } }
    }

    private func allow(_ busy: Bool) -> some View {
        let live = live
        let title = isPlan ? "Go Ahead" : elevated ? "Allow" : "Approve with Touch ID"
        let b = DockButton(
            title: title, key: "\u{2318}\u{23CE}", symbol: !isPlan && !elevated ? "touchid" : nil, kind: .primary
        ) { Task { await model.decide(request, approved: true) } }
        .disabled(busy)
        .help("Let the AI session \(ask.verb) (⌘Return). Asks for Touch ID when this Mac is locked.")
        .accessibilityLabel("Approve \(request.tool)")
        return Group { if live { b.keyboardShortcut(.return, modifiers: .command) } else { b } }
    }

    private var live: Bool { model.shell.activePane == AgentsModel.paneID(request.session) && !model.shell.coverOpen }
}

private extension View {
    /// The code well of an approval: code tone, radius 8, 9 × 12 padding.
    func wellFrame() -> some View {
        foregroundStyle(ThreadInk.ink).padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading).background(ThreadInk.code, in: coreShape(8))
    }
}
