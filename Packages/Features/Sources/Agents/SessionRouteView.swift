import CoreUI
import SwiftUI

extension AgentsModel {
    /// Reads the account's name and, for a run that moved, its attempts, now and every 15 s while the session is live.
    func followRoute(_ id: String) async {
        while !Task.isCancelled {
            if let api, let r = sessions.session(id)?.route {
                if let a = r.account, accountNames[a] == nil, let n = try? await api.accountName(a) {
                    accountNames[a] = n
                }
                if let run = r.run, r.moved || r.attempt ?? 0 > 0, let list = try? await api.attempts(run: run),
                    !list.isEmpty
                {
                    attempts[run] = list.sorted { ($0.route?.attempt ?? 0) < ($1.route?.attempt ?? 0) }
                }
            }
            guard sessions.session(id)?.live == true else { return }
            try? await Task.sleep(for: .seconds(15))
        }
    }

    func chainName(_ r: SessionRoute) -> String? { chains.first { $0.id == r.chainID }?.name }
}

/// Under the session's head: where the scheduler put it, in plain sentences. Waiting, moved and "no account left" are notices;
/// the attempts of a run that moved are a list. Nothing shows for a device that was given no route.
struct SessionRouteCues: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo

    var body: some View {
        if let r = session.route {
            VStack(spacing: Space.s2) {
                if let w = r.waiting, session.live {
                    let t = SessionCues.waiting(w, now: Date())
                    SessionCueCard(symbol: "hourglass", tone: .warn, title: Self.title(t.title), text: t.text) {
                        Button("Open Accounts") { model.openAccounts() }
                            .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                    }
                }
                if let m = SessionCues.moved(r) {
                    SessionCueCard(
                        symbol: "arrow.triangle.branch", tone: .queue, title: Self.title(m.title), text: m.text
                    ) {
                        Button("Account Chain…") { model.openAccounts() }
                            .buttonStyle(CoreButtonStyle(.plain, size: .small))
                    }
                }
                if let e = r.ended, let t = SessionCues.notMoved(e, steps: r.steps) {
                    SessionCueCard(symbol: "xmark.octagon", tone: .fail, title: Self.title(t.title), text: t.text) {
                        // The fix, not Resume alone: free an account, then resume.
                        Button("Open Accounts") { model.openAccounts() }
                            .buttonStyle(CoreButtonStyle(.secondary, size: .small))
                        if session.over {
                            Button("Resume") { model.resume(session.id) }
                                .buttonStyle(CoreButtonStyle(.prominent, size: .small))
                                .environment(\.coreKeycap, "R")
                        }
                    }
                }
                if session.live, let u = SessionCues.upstream(r.upstreamClass) {
                    SessionCueCard(symbol: "exclamationmark.triangle", tone: .warn, title: Self.title(u), text: "")
                        { EmptyView() }
                        .help("The provider's last answer to this AI session was a problem on its side.")
                }
                if let run = r.run, let list = model.attempts[run], list.count > 1 {
                    AttemptList(model: model, attempts: list, current: session.id)
                }
            }
        }
    }

    /// Title Case for the route words.
    static func title(_ s: String) -> String { SessionNotices.title(s) }
}

/// Every attempt of one run: which account it held and how it ended. Open one to see its transcript.
private struct AttemptList: View {
    @Environment(\.coreAccent) private var paneAccent
    @Bindable var model: AgentsModel
    let attempts: [AgentSessionInfo]
    let current: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text("Attempts of this run").coreFont(size: MacTextSize.meta, weight: .semibold)
                .foregroundStyle(GlassInk.secondary)
            ForEach(attempts) { a in
                Button {
                    model.openSession(a.id)
                } label: {
                    HStack(spacing: Space.s2) {
                        Image(systemName: a.id == current ? "square.inset.filled" : "square.stack")
                            .foregroundStyle(a.id == current ? GlassInk.accentInk(paneAccent) : GlassInk.secondary)
                        Text(SessionCues.attempt(a))
                        if let acc = a.route?.account, let n = model.accountNames[acc] {
                            Text("on \(n)").foregroundStyle(GlassInk.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .coreFont(size: MacTextSize.body).contentShape(Rectangle())
                }
                .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 1, hoverFill: true))
                .help("Open this attempt")
            }
        }
        .padding(Space.s3)
        .background(GlassInk.well.opacity(0.7), in: coreShape(Radius.cardMac))
        .accessibilityElement(children: .contain)
    }
}
