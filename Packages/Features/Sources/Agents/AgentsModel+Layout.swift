import AppKit
import CoreUI
import Foundation

/// What the CodeDen-style layout reads from the model: the palette's sources and the two Markdown copies.
extension AgentsModel {
    /// Every loaded session as the palette lists it.
    func paletteSessions() -> [PaletteSession] {
        let waiting = Set(pending.map(\.session))
        return sessions.items.map { s in
            let st = AgentWords.status(s, waiting: waiting.contains(s.id))
            return PaletteSession(
                id: s.id, title: title(s), project: projectName(s), status: st.label, tone: st.tone,
                updatedAt: s.updatedAt, urgent: waiting.contains(s.id))
        }
    }

    /// The transcripts that are loaded: the palette only searches what it can see without asking the Core.
    func paletteTranscripts() -> [PaletteTranscript] {
        transcripts.compactMap { id, t in
            guard let s = sessions.session(id) else { return nil }
            return PaletteTranscript(id: id, title: title(s), entries: t.entries)
        }
        .sorted { $0.id < $1.id }
    }

    /// The project a session belongs to, by the Core's name for it.
    func projectName(_ s: AgentSessionInfo) -> String? {
        s.projectID.flatMap { projectNames[$0] } ?? s.project
    }

    func copyTranscript(_ id: String) {
        guard let s = sessions.session(id), let t = transcripts[id], !t.entries.isEmpty else {
            shell.showToast("Nothing to copy yet", actionTitle: "")
            return
        }
        put(TranscriptMarkdown.export(t.entries, title: title(s)), "Copied the transcript as Markdown")
    }

    func copyTurn(_ id: String, endingAt seq: Int64) {
        guard let t = transcripts[id] else { return }
        put(TranscriptMarkdown.turn(t.entries, endingAt: seq), "Copied the turn as Markdown")
    }

    private func put(_ text: String, _ toast: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        shell.showToast(toast, actionTitle: "")
    }
}
