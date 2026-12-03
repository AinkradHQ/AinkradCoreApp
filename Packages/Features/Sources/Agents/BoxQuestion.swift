import CoreUI
import Foundation
import SwiftUI

/// A question the AI session asks you (Claude Code's AskUserQuestion), read from the approval request that carries it:
/// `{"questions":[{"question","header","multiSelect","options":[{"label","description"}]}]}`.
struct AgentQuestion: Equatable {
    struct Option: Equatable {
        var label: String
        var detail: String
        var recommended: Bool
    }
    var header: String
    var text: String
    var multi: Bool
    var options: [Option]

    /// Exactly Yes and No: two buttons, Y and N.
    var yesNo: Bool {
        !multi && options.count == 2 && options.map { $0.label.lowercased() } == ["yes", "no"]
    }
    /// The rows: the options, and for a single choice an "Other" row that points at the field.
    var rows: Int { options.count + (multi || yesNo ? 0 : 1) }
    func isOther(_ i: Int) -> Bool { !multi && !yesNo && i == options.count }

    /// The questions of a request, nil when it is not one (or carries none the app can read).
    static func parse(_ r: ApprovalRequest) -> [AgentQuestion]? {
        guard r.tool.lowercased() == "askuserquestion",
            let d = r.input.data(using: .utf8),
            let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
            let qs = o["questions"] as? [[String: Any]]
        else { return nil }
        let out = qs.compactMap { q -> AgentQuestion? in
            guard let text = q["question"] as? String, let opts = q["options"] as? [[String: Any]], !opts.isEmpty else {
                return nil
            }
            let options = opts.compactMap { o -> Option? in
                guard var label = o["label"] as? String else { return nil }
                var rec = false
                if let r = label.range(of: " (Recommended)", options: [.caseInsensitive, .backwards]) {
                    label.removeSubrange(r)
                    rec = true
                }
                return Option(label: label, detail: o["description"] as? String ?? "", recommended: rec)
            }
            return AgentQuestion(
                header: q["header"] as? String ?? "", text: text, multi: q["multiSelect"] as? Bool ?? false,
                options: options)
        }
        return out.isEmpty ? nil : out
    }
}

/// Where you are in the questions: the step, the highlighted row, and what is picked per step. Pure, so it is tested.
struct QuestionState: Equatable {
    var step = 0
    var cursor = 0
    var picks: [Int: Set<Int>] = [:]

    mutating func move(_ by: Int, _ qs: [AgentQuestion]) {
        cursor = min(max(cursor + by, 0), qs[step].rows - 1)
    }

    /// A number key, a click or space: picks the row (single) or toggles it (many).
    mutating func pick(_ i: Int, _ qs: [AgentQuestion]) {
        guard i >= 0, i < qs[step].rows else { return }
        cursor = i
        if qs[step].multi {
            if picks[step, default: []].contains(i) { picks[step]?.remove(i) } else { picks[step, default: []].insert(i) }
        } else {
            picks[step] = [i]
        }
    }

    /// What is chosen on this step: the picks, or the highlighted row for a single choice.
    func chosen(_ qs: [AgentQuestion]) -> Set<Int> {
        let p = picks[step] ?? []
        return p.isEmpty && !qs[step].multi ? [cursor] : p
    }

    func ready(_ qs: [AgentQuestion], typed: String) -> Bool {
        let c = chosen(qs)
        if c.isEmpty { return false }
        return !c.contains { qs[step].isOther($0) } || !typed.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Next, or true when the last step is ready to send.
    mutating func advance(_ qs: [AgentQuestion], typed: String) -> Bool {
        guard ready(qs, typed: typed) else { return false }
        if last(qs) { return true }
        picks[step] = chosen(qs)
        next(qs)
        return false
    }

    var back: Bool { step > 0 }
    func last(_ qs: [AgentQuestion]) -> Bool { step == qs.count - 1 }

    mutating func next(_ qs: [AgentQuestion]) { step = min(step + 1, qs.count - 1); cursor = 0 }
    mutating func previous() { step = max(step - 1, 0); cursor = 0 }

    /// The answer to one step, in words.
    func words(_ qs: [AgentQuestion], step s: Int, typed: String) -> String {
        let q = qs[s]
        return (picks[s] ?? (s == step ? chosen(qs) : [])).sorted().map {
            q.isOther($0) ? typed.trimmingCharacters(in: .whitespacesAndNewlines) : q.options[$0].label
        }.joined(separator: ", ")
    }

    /// The message that goes back: the answer itself for one question; "Header: answer" lines for several.
    func message(_ qs: [AgentQuestion], typed: String) -> String {
        if qs.count == 1 { return words(qs, step: 0, typed: typed) }
        return qs.indices.map { i in
            let h = qs[i].header.isEmpty ? qs[i].text : qs[i].header
            return "\(h): " + words(qs, step: i, typed: typed)
        }.joined(separator: "\n")
    }
}

/// The question in the composer box (mockup `q-*.png`): its header, the question in 15 pt semibold, the options as rows with
/// their key, a recommended mark and a quiet line; Answer (or Next and Back for several) at the right.
struct BoxQuestion: View {
    let who: String
    let questions: [AgentQuestion]
    @Binding var state: QuestionState
    let typed: String
    /// Asked in the conversation (a card on the pane) rather than inside the composer box.
    var inline = false
    let send: () -> Void
    @Environment(\.coreAccent) private var paneAccent
    @Environment(\.corePalette) private var palette

    private var q: AgentQuestion { questions[state.step] }
    private var many: Bool { questions.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").accessibilityHidden(true)
                Text(
                    many ? "\(who) has \(questions.count) questions" : "\(who) is asking" + (q.multi ? " \u{00B7} pick any" : "")
                )
                Spacer()
                if many { Text("\(state.step + 1) of \(questions.count)").monospacedDigit() }
            }
            .coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3)
            if many { steps }
            Text(q.text).coreFont(size: MacTextSize.body, weight: .semibold).fixedSize(horizontal: false, vertical: true)
            if q.yesNo {
                HStack(spacing: 8) {
                    DockButton(title: "Yes", key: "Y", kind: .primary) { answerNow(0) }
                    DockButton(title: "No", key: "N") { answerNow(1) }
                }
            } else {
                VStack(spacing: 4) { ForEach(0..<q.rows, id: \.self) { row($0) } }
            }
            footer
        }
        .padding(inline ? 0 : 14).frame(maxWidth: .infinity, alignment: .leading)
        // In the composer, a step darker than the box it sits in (Ahmed, 2026-12-01); in the conversation, a thread card.
        .background(inline ? Color.clear : ThreadInk.code, in: coreShape(12))
        .modifier(InlineCard(on: inline))
        .accessibilityElement(children: .contain)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(questions.indices, id: \.self) { i in
                    coreShape(2).frame(height: 3).foregroundStyle(
                        i == state.step ? GlassInk.accent(paneAccent) : i < state.step ? ThreadInk.ink2 : ThreadInk.well2)
                }
            }
            HStack(spacing: 4) {
                ForEach(questions.indices, id: \.self) { i in
                    let done = i < state.step
                    Text((done ? "\u{2713} " : "") + (questions[i].header.isEmpty ? "Question \(i + 1)" : questions[i].header)
                        + (done ? ": " + state.words(questions, step: i, typed: typed) : ""))
                        .coreFont(size: MacTextSize.meta).lineLimit(1)
                        .foregroundStyle(done ? ThreadInk.add : i == state.step ? ThreadInk.ink : ThreadInk.ink2)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(i == state.step ? ThreadInk.well2 : ThreadInk.raise, in: coreShape(7))
                }
            }
        }
    }

    private func row(_ i: Int) -> some View {
        let other = q.isOther(i)
        let on = q.multi ? (state.picks[state.step] ?? []).contains(i) : state.cursor == i
        let opt = other ? nil : q.options[i]
        let fg: Color = on && !q.multi ? .white : ThreadInk.ink
        let sub: Color = on && !q.multi ? .white.opacity(0.75) : ThreadInk.ink3
        return Button { state.pick(i, questions) } label: {
            HStack(alignment: .top, spacing: 10) {
                if q.multi {
                    coreShape(4).fill(on ? GlassInk.accent(paneAccent) : .clear)
                        .overlay { if !on { coreShape(4).strokeBorder(ThreadInk.ink3, lineWidth: 1.5) } }
                        .overlay { if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) } }
                        .frame(width: 16, height: 16).padding(.top, 2)
                } else {
                    Text("\(i + 1)").font(.system(size: 12, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .background(on ? Color.white.opacity(0.22) : ThreadInk.well2, in: coreShape(6))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(opt?.label ?? "Other \u{2014} type it below").coreFont(size: MacTextSize.body - 1, design: q.multi && opt != nil && looksLikeCode(opt!.label) ? .monospaced : .default)
                        .foregroundStyle(other ? ThreadInk.ink3 : fg)
                    if let d = opt?.detail, !d.isEmpty {
                        Text(d).coreFont(size: MacTextSize.meta + 0.5).foregroundStyle(sub).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if opt?.recommended == true { Text("Recommended").coreFont(size: MacTextSize.meta).foregroundStyle(sub) }
                else if q.multi { Text("\(i + 1)").coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3) }
            }
            .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
            .background(on && !q.multi ? GlassInk.accent(paneAccent) : ThreadInk.raise, in: coreShape(10))
            .contentShape(coreShape(10))
        }
        .buttonStyle(.plain)
        .help(other ? "Type your own answer in the field below (\(i + 1))" : "\(opt?.label ?? "") (\(i + 1))")
    }

    private func looksLikeCode(_ s: String) -> Bool { s.contains("/") || s.hasPrefix("GET ") || s.hasPrefix("POST ") }

    private var footer: some View {
        HStack(spacing: 8) {
            if q.multi {
                Text("\((state.picks[state.step] ?? []).count) picked \u{00B7} space toggles")
            } else if many {
                if state.back { DockButton(title: "Back", key: "\u{21E7}\u{21E5}", kind: .quiet) { state.previous() } }
            } else if !q.yesNo {
                Text("1\u{2013}\(q.rows) picks \u{00B7} \u{23CE} sends")
            }
            Spacer(minLength: 0)
            if q.multi {
                DockButton(title: "Select All") {
                    for i in 0..<q.rows where !(state.picks[state.step] ?? []).contains(i) { state.pick(i, questions) }
                }
            }
            if q.multi, many, state.back { DockButton(title: "Back", key: "\u{21E7}\u{21E5}", kind: .quiet) { state.previous() } }
            if !q.yesNo {
                let ready = state.ready(questions, typed: typed)
                DockButton(
                    title: many && !state.last(questions) ? "Next" : "Answer", key: "\u{23CE}", kind: .primary
                ) { advance() }
                .disabled(!ready)
                .help(ready ? "Send the answer (⏎)" : "Pick an option, or type your own answer below")
            }
        }
        .coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3)
    }

    private func answerNow(_ i: Int) {
        state.pick(i, questions)
        advance()
    }

    private func advance() {
        if state.advance(questions, typed: typed) { send() }
    }
}

/// The thread card around a question asked in the conversation.
private struct InlineCard: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.threadCard() } else { content }
    }
}
