import CoreUI
import SwiftUI

/// One thing running (or run) in the session: a helper, a background shell, or a monitor. Helpers come from the transcript's
/// sub-agent entries; shells and monitors from its tool steps, when it has any.
struct SessionTask: Identifiable, Equatable {
    enum Kind: String { case helper, shell, monitor }
    let id: String
    let kind: Kind
    let title: String
    let at: Date
    /// nil while it runs.
    var ok: Bool?
    var ms: Int?
    var output: String = ""
    var helper: SubAgentInfo?

    func running(over: Bool) -> Bool { ok == nil && !over }

    /// "helper · 0:52", "shell · exited 1" — the kind and its state.
    func detail(now: Date, over: Bool) -> String {
        if ok == nil && over { return kind.rawValue + " · stopped" }
        if ok == nil { return kind.rawValue + " · " + AgentWords.clock(max(0, now.timeIntervalSince(at))) }
        if kind == .helper { return kind.rawValue + " · " + (ok == true ? "done" : "failed") + took }
        return kind.rawValue + " · " + (ok == true ? "finished" : "failed") + took
    }

    private var took: String { ms.map { " in " + ConversationWords.took($0 / 1000) } ?? "" }

    static func helpers(_ entries: [TranscriptEntry]) -> [SessionTask] {
        SubAgentInfo.all(entries).map {
            SessionTask(
                id: $0.id, kind: .helper, title: $0.task, at: $0.at, ok: $0.ok, ms: $0.ms, output: $0.result ?? "",
                helper: $0)
        }
    }

    /// Helpers, monitors and background shells, in the order they started. A shell counts as background when its command ends
    /// in `&`. ponytail: the transcript does not carry the run_in_background flag; add it here when the Core sends it.
    static func all(_ entries: [TranscriptEntry]) -> [SessionTask] {
        var out: [SessionTask] = []
        var done: [String: (ok: Bool, ms: Int?, output: String)] = [:]
        for e in entries {
            switch e.kind {
            case .toolDone(let id, _, _, let ok, _, let output, let ms): done[id] = (ok, ms, output)
            case .toolResult(let id, _, let ok, _, let output, let ms): done[id] = (ok, ms, output)
            default: break
            }
        }
        for e in entries {
            switch e.kind {
            case .subAgent: out += helpers([e])
            case .toolUse(let id, let name, let summary), .toolDone(let id, let name, let summary, _, _, _, _):
                let isMonitor = name == "Monitor"
                let isShell = name == "Bash" && summary.trimmingCharacters(in: .whitespaces).hasSuffix("&")
                guard isMonitor || isShell, !out.contains(where: { $0.id == id }) else { continue }
                let d = done[id]
                out.append(
                    SessionTask(
                        id: id, kind: isMonitor ? .monitor : .shell, title: summary, at: e.at,
                        // A background shell keeps running after the call returns; only a failed start says otherwise.
                        ok: isMonitor ? d?.ok : (d?.ok == false ? false : nil), ms: d?.ms, output: d?.output ?? ""))
            default: break
            }
        }
        return out
    }
}

/// The state square: accent while it runs, red when it failed, quiet once done. Rounded, never a circle.
struct TaskSquare: View {
    @Environment(\.coreAccent) private var paneAccent
    let ok: Bool?
    let over: Bool

    var body: some View {
        coreShape(Space.s1 / 2)
            .fill(ok == false ? SessionInk.bad : ok == true || over ? SessionInk.text2 : GlassInk.accent(paneAccent))
            .frame(width: Space.s2, height: Space.s2).accessibilityHidden(true)
    }
}

/// The Plan tab's Helpers card: one line per helper with its state at the right.
struct HelpersCard: View {
    let tasks: [SessionTask]
    let over: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                Text("Helpers").coreFont(size: MacTextSize.body, weight: .semibold)
                Text("\(tasks.count)").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: Space.s2) {
                    ForEach(tasks) { t in
                        HStack(spacing: Space.s2) {
                            TaskSquare(ok: t.ok, over: over)
                            Text(t.title).coreFont(size: MacTextSize.body).lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: Space.s2)
                            Text(state(t, ctx.date)).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                                .monospacedDigit().lineLimit(1).fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
    }

    private func state(_ t: SessionTask, _ now: Date) -> String {
        if t.ok == nil { return over ? "Stopped" : "Working · " + AgentWords.clock(max(0, now.timeIntervalSince(t.at))) }
        return t.ok == true ? "Done" + (t.ms.map { " in " + ConversationWords.took($0 / 1000) } ?? "") : "Failed"
    }
}

/// The Tasks tab: "Running in this session · N", one card per helper, background shell and monitor. Opening a helper shows its
/// brief and what it reported.
struct TasksTab: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]
    @State private var opened: String?
    @State private var shown: Set<String> = []

    static let noStop = "The AI tool can't stop this one by itself yet."

    var body: some View {
        let tasks = SessionTask.all(entries)
        let over = session.over
        let live = tasks.filter { $0.running(over: over) }
        if let t = tasks.first(where: { $0.id == opened }), let h = t.helper {
            helperDetail(t, h, over: over)
        } else if tasks.isEmpty {
            Text("Nothing is running in this session. Helpers, background commands and monitors appear here.")
                .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s2) {
                    HStack {
                        Text("Running in this session · \(live.count)").coreFont(size: MacTextSize.meta)
                            .foregroundStyle(SessionInk.text2)
                        Spacer(minLength: 0)
                        let helpers = live.filter { $0.kind == .helper }
                        Button("Stop All") { for h in helpers { model.stopSubagent(session.id, h.id) } }
                            .buttonStyle(CoreButtonStyle(.plain, size: .small))
                            .disabled(helpers.isEmpty || !session.canStopSubagents)
                            .help(
                                helpers.isEmpty ? "No helper is running"
                                    : session.canStopSubagents ? "Stop every running helper" : Self.noStop)
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        VStack(alignment: .leading, spacing: Space.s2) {
                            ForEach(tasks) { card($0, now: ctx.date, over: over) }
                        }
                    }
                }
                .padding(.bottom, Space.s4)
            }
            .scrollIndicators(.never).softScrollEdges()
        }
    }

    private func card(_ t: SessionTask, now: Date, over: Bool) -> some View {
        let tail = t.output.split(separator: "\n").suffix(3).joined(separator: "\n")
        return VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                TaskSquare(ok: t.ok, over: over)
                Text(t.title).coreFont(size: MacTextSize.body, weight: .semibold,
                    design: t.kind == .shell ? .monospaced : .default)
                    .lineLimit(1).truncationMode(.tail)
                Text(t.detail(now: now, over: over)).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                    .lineLimit(1).fixedSize().monospacedDigit()
                Spacer(minLength: Space.s1)
                actions(t, over: over, hasOutput: !tail.isEmpty)
            }
            if t.kind != .helper, !tail.isEmpty, t.running(over: over) || shown.contains(t.id) || t.ok == false {
                Text(tail).coreFont(size: 12, design: .monospaced).foregroundStyle(SessionInk.text)
                    .lineLimit(4).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    .padding(Space.s2).background(SessionInk.code, in: coreShape(Radius.control))
            }
        }
        .padding(.horizontal, Space.s3).padding(.vertical, Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func actions(_ t: SessionTask, over: Bool, hasOutput: Bool) -> some View {
        let live = t.running(over: over)
        if t.kind == .helper, let h = t.helper {
            Button("Open") { opened = t.id }.buttonStyle(CoreButtonStyle(.plain, size: .small))
                .help("Show its brief and what it reported")
            if live {
                Button("Stop") { model.stopSubagent(session.id, t.id) }.buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .disabled(!session.canStopSubagents)
                    .help(session.canStopSubagents ? "Stop this helper; the rest of the turn goes on" : Self.noStop)
            } else if t.ok == false, model.canWrite(session) {
                Button("Run Again") {
                    model.drafts[session.id] =
                        "Run the \(SubAgentInfo.kind(h.type).lowercased()) helper again, with this brief:\n\n\(h.prompt)"
                }
                .buttonStyle(CoreButtonStyle(.secondary, size: .small)).help("Put its brief in the message field")
            }
        } else {
            if t.kind == .shell, model.host != nil {
                Button("Open in Terminal") { model.host?.openTerminal(on: session.runner, session: session.id) }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("Open a terminal in this session's folder")
            }
            if live {
                Button("Stop") {}.buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(true).help(Self.noStop)
            } else {
                if hasOutput && t.ok != false {
                    Button(shown.contains(t.id) ? "Hide Output" : "Show Output") {
                        if shown.contains(t.id) { shown.remove(t.id) } else { shown.insert(t.id) }
                    }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
                }
                if t.kind == .shell, model.canWrite(session) {
                    Button("Run Again") { model.drafts[session.id] = "Run this again: `\(t.title)`" }
                        .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                        .help("Put the command in the message field")
                }
            }
        }
    }

    private func helperDetail(_ t: SessionTask, _ h: SubAgentInfo, over: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                HStack(spacing: Space.s2) {
                    Button { opened = nil } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small)).help("Back to every task")
                    TaskSquare(ok: t.ok, over: over)
                    Text(t.title).coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(1)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(t.detail(now: ctx.date, over: over)).coreFont(size: MacTextSize.meta)
                            .foregroundStyle(SessionInk.text2).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    if t.running(over: over) {
                        Button("Stop") { model.stopSubagent(session.id, t.id) }
                            .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(!session.canStopSubagents)
                            .help(session.canStopSubagents ? "Stop this helper" : Self.noStop)
                    }
                }
                Text("Brief: " + h.prompt).coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text)
                    .textSelection(.enabled).padding(Space.s3)
                    .background(SessionInk.bubble, in: coreShape(Radius.cardMac))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                if let r = h.result {
                    Text(r).coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if t.running(over: over) {
                    HStack(spacing: Space.s2) {
                        CoreWorkingBar(width: Space.s8)
                        Text("Still working").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                    }
                }
            }
            .padding(.bottom, Space.s4)
        }
        .scrollIndicators(.never).softScrollEdges()
    }
}
