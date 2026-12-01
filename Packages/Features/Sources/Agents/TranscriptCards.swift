import CoreUI
import SwiftUI

/// The words of the live line and the start line (AI Sessions v5). Pure, so they are tested.
enum LiveWords {
    /// "Working · 1:12 · $0.18 so far" (the cost drops out when the Core has not said one).
    static func working(seconds: Int, cost: Int64?) -> String {
        (["Working", coreClock(seconds)] + [AgentWords.cost(cost).map { "\($0) so far" }].compactMap { $0 })
            .joined(separator: " · ")
    }

    /// "Waiting for your answer · 0:23".
    static func answer(seconds: Int) -> String { "Waiting for you · \(coreClock(seconds))" }

    /// What a session that is not working yet says: never "Thinking".
    static func starting(runner: String, resuming: Bool) -> String {
        resuming ? "Resuming on \(runner)…" : "Starting on \(runner)…"
    }

    /// "Today 9:58 · mac-studio · ~/code/orbit-web".
    static func start(
        at: Date, runner: String, folder: String?, now: Date = Date(), calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let day: String
        if calendar.isDate(at, inSameDayAs: now) {
            day = "Today"
        } else if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(at, inSameDayAs: y) {
            day = "Yesterday"
        } else {
            day = at.formatted(.dateTime.month(.abbreviated).day().locale(locale))
        }
        let time = at.formatted(.dateTime.hour().minute().locale(locale))
        return [day + " " + time, runner, folder.map(home)].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    /// `/Users/ahmed/code/orbit-web` as `~/code/orbit-web`.
    static func home(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2, ["Users", "home"].contains(String(parts[0])) else { return path }
        return "~" + (parts.count > 2 ? "/" + parts.dropFirst(2).joined(separator: "/") : "")
    }
}

extension ConversationWords {
    /// How long the newest finished turn took.
    static func lastTurnSeconds(_ turns: [Int64: Turn]) -> Int? { turns.max { $0.key < $1.key }?.value.seconds }

    /// "Thought for 4 s": the time from a thinking block to the next entry, by the block's seq. Nil for the last entry.
    static func thinkingSeconds(_ entries: [TranscriptEntry]) -> [Int64: Int] {
        var out: [Int64: Int] = [:]
        for (i, e) in entries.enumerated() {
            guard case .thinking = e.kind, i + 1 < entries.count else { continue }
            out[e.seq] = max(1, Int(entries[i + 1].at.timeIntervalSince(e.at).rounded()))
        }
        return out
    }
}

/// The line under a working turn: a small breathing bar and what it is doing. The bar breathes through opacity under Reduce Motion.
struct LiveLine: View {
    enum Kind: Equatable {
        case working(since: Date, cost: Int64?)
        case starting(runner: String, resuming: Bool)
        case answer(since: Date)
    }
    let kind: Kind

    var body: some View {
        HStack(spacing: Space.s3) {
            // Waiting on you is the amber words alone, as in the mockup; working keeps its breathing bar.
            if case .answer = kind {} else { CoreWorkingBar(width: 44) }
            switch kind {
            case .working(let since, let cost): ticking(since) { LiveWords.working(seconds: $0, cost: cost) }
            case .answer(let since): ticking(since) { LiveWords.answer(seconds: $0) }
            case .starting(let runner, let resuming): text(LiveWords.starting(runner: runner, resuming: resuming))
            }
        }
        .padding(.vertical, Space.s1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch kind {
        case .working: "The AI session is working"
        case .answer: "Waiting for your answer"
        case .starting(let r, let resuming): LiveWords.starting(runner: r, resuming: resuming)
        }
    }

    private func ticking(_ since: Date, _ words: @escaping (Int) -> String) -> some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            text(words(max(0, Int(ctx.date.timeIntervalSince(since)))))
        }
    }

    private func text(_ s: String) -> some View {
        let waiting = { if case .answer = kind { return true } else { return false } }()
        return Text(s).coreFont(size: ThreadText.ui, weight: waiting ? .medium : .regular)
            .foregroundStyle(waiting ? ThreadInk.amber : ThreadInk.ink3).monospacedDigit()
    }
}

/// The helpers (sub-AI sessions) a turn started, as one card (v6 `helpers.png`): "3 helpers · 2 working · 1 done · Stop All",
/// then a row per helper: a state square, its job, what it is, its time, Stop or Open, and the result in a well when done.
/// Stop needs a tool that can stop one on its own; Open shows the report in the panel.
struct SubSessionsCard: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]
    @Environment(\.screen) private var screen
    @Environment(\.sessionOver) private var over

    var body: some View {
        let list = SubAgentInfo.all(entries)
        let working = list.filter { $0.ok == nil && !over }
        let done = list.filter { $0.ok == true }.count
        let canStop = session.canStopSubagents && model.canStopTurn(session)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("\(list.count) \(list.count == 1 ? "helper" : "helpers")")
                    .coreFont(size: ThreadText.ui, weight: .semibold)
                Text(Self.counts(working: working.count, done: done, failed: list.filter { $0.ok == false }.count))
                    .coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink3)
                Spacer(minLength: 0)
                if !working.isEmpty {
                    Button("Stop All") { for a in working { model.stopSubagent(session.id, a.id) } }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(!canStop)
                        .help(canStop ? "Stop every helper; the rest of the turn goes on" : "This tool cannot stop one helper on its own.")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            ForEach(list) { row($0, canStop: canStop) }
        }
        .padding(6).frame(maxWidth: .infinity, alignment: .leading)
        .background(ThreadInk.raise, in: coreShape(14))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Helpers, \(list.count)")
    }

    /// "2 working · 1 done".
    static func counts(working: Int, done: Int, failed: Int) -> String {
        [working > 0 ? "\(working) working" : nil, done > 0 ? "\(done) done" : nil, failed > 0 ? "\(failed) failed" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func row(_ a: SubAgentInfo, canStop: Bool) -> some View {
        let live = a.ok == nil && !over
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                HelperSquare(tone: live ? .run : a.ok == false ? .fail : .done)
                Text(a.task).coreFont(size: ThreadText.ui, weight: .medium).lineLimit(1)
                Spacer(minLength: Space.s2)
                if live {
                    TimelineView(.periodic(from: a.at, by: 1)) { ctx in
                        Text(AgentWords.clock(max(0, ctx.date.timeIntervalSince(a.at)))).monospacedDigit()
                    }
                    .coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3)
                    Button("Stop") { model.stopSubagent(session.id, a.id) }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(!canStop)
                        .help(canStop ? "Stop this one; the rest of the turn goes on" : "This tool cannot stop one helper on its own.")
                } else {
                    Text(done(a)).coreFont(size: ThreadText.meta).foregroundStyle(a.ok == false ? ThreadInk.bad : ThreadInk.ink3)
                    Button("Open") { screen.openPanel(.plan) }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small))
                        .help("Open its report in the panel, under Helpers")
                }
            }
            Text(live ? SubAgentInfo.kind(a.type) : (a.ok == nil ? "Stopped" : SubAgentInfo.kind(a.type)))
                .coreFont(size: ThreadText.meta).foregroundStyle(ThreadInk.ink3).lineLimit(1).padding(.leading, 18)
            if !live, let r = a.result, !r.isEmpty {
                Text(r).coreFont(size: ThreadText.ui).foregroundStyle(ThreadInk.ink2).lineLimit(6)
                    .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(ThreadInk.well, in: coreShape(8)).padding(.leading, 18).padding(.top, 4)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .help(a.task)
        .accessibilityElement(children: .combine)
    }

    private func done(_ a: SubAgentInfo) -> String {
        if a.ok == nil { return "Stopped" }
        let t = a.ms.map { ConversationWords.took(max(1, ($0 + 500) / 1000)) }
        return a.ok == true ? "Done" + (t.map { " in \($0)" } ?? "") : "Failed" + (t.map { " after \($0)" } ?? "")
    }
}

/// The state square of a helper or a task: accent breathing while it works, outlined when done, red when failed.
struct HelperSquare: View {
    @Environment(\.coreAccent) private var paneAccent
    @Environment(\.accessibilityReduceMotion) private var reduce
    let tone: Tone
    @State private var dim = false

    var body: some View {
        Group {
            switch tone {
            case .run:
                coreShape(2.5).fill(GlassInk.accent(paneAccent)).opacity(dim ? 0.3 : 1)
                    .animation(.easeInOut(duration: reduce ? 1.2 : 0.8).repeatForever(autoreverses: true), value: dim)
                    .onAppear { dim = true }
            case .fail: coreShape(2.5).fill(ThreadInk.bad)
            case .done: coreShape(2.5).stroke(ThreadInk.ink3, lineWidth: 1.5)
            case .warn: coreShape(2.5).fill(ThreadInk.amber)
            case .queue: coreShape(2.5).fill(ThreadInk.ink3)
            }
        }
        .frame(width: 8, height: 8).frame(width: 14).accessibilityHidden(true)
    }
}
