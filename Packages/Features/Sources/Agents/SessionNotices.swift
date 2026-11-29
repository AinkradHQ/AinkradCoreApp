import CoreUI
import SwiftUI

/// The one notice above the transcript (AI Sessions v5 cue cards), most urgent first: the Core link, then the session's own
/// banner, then the route cues (waiting for an account, moved). A lost session is not here: its end card at the foot of the
/// conversation carries Recover.
struct SessionNotices: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Group {
            if case .ended(let why) = model.link {
                SessionCueCard(symbol: "wifi.slash", tone: .fail, title: "Live Updates Stopped", text: why) {
                    Button("Reconnect") { if let api = model.api { model.attach(api) } }
                        .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                        .help("Follow the Core again and reload this AI session")
                }
            } else if let b = ConversationWords.banner(
                session, runner: model.runnerName(session.runner), reconnecting: model.link == .reconnecting,
                notice: nil), !b.resume
            {
                SessionCueCard(
                    symbol: b.symbol, tone: b.tone, title: Self.title(b.title), text: b.text
                ) {
                    if model.link == .reconnecting {
                        CoreWorkingBar(width: Space.s8)
                        Button("Try Now") { if let api = model.api { model.attach(api) } }
                            .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                            .help("Follow the Core again now")
                    }
                }
            } else {
                SessionRouteCues(model: model, session: session)
            }
        }
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: model.link)
    }

    /// Title Case for a notice's words: small words stay lower case after the first ("Waiting for an Account").
    static func title(_ s: String) -> String {
        if s == "Reconnecting" { return "Reconnecting to Core…" }
        let small: Set<String> = ["a", "an", "the", "for", "to", "of", "in", "on", "and", "or", "at", "by", "with", "from", "it"]
        return s.split(separator: " ", omittingEmptySubsequences: true).enumerated().map { i, w in
            let word = String(w)
            return i > 0 && small.contains(word.lowercased()) ? word.lowercased() : word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}

/// "Not sent": the held queue of a session whose last send did not reach the Core. One action, wired to the model.
struct SendFailedCue: View {
    @Bindable var model: AgentsModel
    let id: String

    var body: some View {
        if model.queueHeld.contains(id) {
            SessionCueCard(
                symbol: "exclamationmark.triangle", tone: .fail, title: "Not Sent",
                text: "The Core did not answer. Your messages are kept and go out when you retry."
            ) {
                Button("Retry") { model.retryQueue(id) }
                    .buttonStyle(CoreButtonStyle(.prominent, size: .small))
                    .help("Send the held messages again")
            }
        }
    }
}
