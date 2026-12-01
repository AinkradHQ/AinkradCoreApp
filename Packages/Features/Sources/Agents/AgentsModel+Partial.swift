import Foundation
import os

private let partialLog = Logger(subsystem: "com.ainkrad.core", category: "partial")

/// The answer block an AI session is writing, as the Core streams it (Core API 114). Each one replaces the last: `text` is the
/// whole block so far.
public struct AnswerPartial: Equatable, Sendable {
    public var seq: Int64
    public var text: String
}

extension AgentsModel {
    /// Shows the newest partial. Reasoning partials are not shown: the transcript folds thinking into one quiet line anyway.
    func livePartial(_ e: AgentEvent, _ id: String) {
        guard e.thinking != true, let text = e.text, let seq = e.seq else { return }
        partials[id] = AnswerPartial(seq: seq, text: text)
        settlePartial(id)
        // Lengths only, never the text: whether partials arrive and survive is what `log show` needs to tell.
        partialLog.info("partial seq \(seq) chars \(text.count) kept \(self.partials[id] != nil)")
    }

    /// Drops the partial once its own entry is in (an answer at or after its seq) or the session stopped working.
    func settlePartial(_ id: String) {
        guard let p = partials[id] else { return }
        let done = transcripts[id]?.entries.contains { e in
            if case .assistant = e.kind { return e.seq >= p.seq }
            return false
        } ?? false
        let working = sessions.session(id).map { $0.live && !$0.idle } ?? false
        if done || !working { partials[id] = nil }
    }
}
