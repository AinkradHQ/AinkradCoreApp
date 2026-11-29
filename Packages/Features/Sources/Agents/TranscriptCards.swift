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
    static func answer(seconds: Int) -> String { "Waiting for Your Answer · \(coreClock(seconds))" }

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
            if case .answer = kind {
                Image(systemName: "hand.raised").foregroundStyle(GlassInk.amberInk).frame(width: Space.s8)
            } else {
                CoreWorkingBar(width: Space.s8)
            }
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
        Text(s).coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2).monospacedDigit()
    }
}

/// The sub-AI sessions a turn started, as one card (the mockup's `v5-subs`): a square for the state, the job, how it is going,
/// and Stop or Open at the right. Stop needs a tool that can stop one on its own; Open shows the report in the panel.
struct SubSessionsCard: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]
    @Environment(\.screen) private var screen
    @Environment(\.sessionOver) private var over
    @Environment(\.corePalette) private var palette

    var body: some View {
        let list = SubAgentInfo.all(entries)
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(spacing: Space.s2) {
                Image(systemName: "square.stack").coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2)
                    .frame(width: Space.s4)
                Text("Sub-AI Sessions").coreFont(size: MacTextSize.body, weight: .semibold)
                Text("\(list.count) started by this turn").coreFont(size: MacTextSize.meta)
                    .foregroundStyle(SessionInk.text2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.s2).padding(.bottom, Space.s1)
            ForEach(list) { row($0) }
        }
        .padding(Space.s2).frame(maxWidth: .infinity, alignment: .leading)
        .background(SessionInk.card, in: coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sub-AI sessions, \(list.count)")
    }

    private func row(_ a: SubAgentInfo) -> some View {
        let working = a.ok == nil && !over
        let tone: Tone = working ? .run : a.ok == false ? .fail : .done
        return HStack(spacing: Space.s3) {
            coreShape(Space.s1 / 2).fill(palette.tone(tone).ink).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.task).coreFont(size: MacTextSize.body, weight: .medium).lineLimit(1)
                if working {
                    TimelineView(.periodic(from: a.at, by: 1)) { ctx in
                        Text("Working · \(AgentWords.clock(max(0, ctx.date.timeIntervalSince(a.at)))) · \(SubAgentInfo.kind(a.type))")
                            .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
                    }
                } else {
                    Text(done(a)).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                }
            }
            Spacer(minLength: Space.s2)
            if working {
                CoreWorkingBar(width: Space.s8 * 2)
                stop(a)
            } else {
                Button("Open") { screen.openPanel(.plan) }
                    .buttonStyle(CoreButtonStyle(.plain, size: .small))
                    .help("Open its report in the panel, under Helpers")
            }
        }
        .padding(.horizontal, Space.s2).frame(minHeight: 40)
        .help(a.task)
        .accessibilityElement(children: .combine)
    }

    private func done(_ a: SubAgentInfo) -> String {
        if a.ok == nil { return "Stopped" }
        let t = a.ms.map { ConversationWords.took(max(1, ($0 + 500) / 1000)) }
        return a.ok == true ? "Done" + (t.map { " in \($0)" } ?? "") : "Failed" + (t.map { " after \($0)" } ?? "")
    }

    private func stop(_ a: SubAgentInfo) -> some View {
        let can = session.canStopSubagents && model.canStopTurn(session)
        return Button("Stop") { model.stopSubagent(session.id, a.id) }
            .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(!can)
            .help(can ? "Stop this one; the rest of the turn goes on" : "This tool cannot stop one sub-AI session on its own.")
    }
}
