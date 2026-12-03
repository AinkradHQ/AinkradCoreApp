import CoreUI
import SwiftUI

/// How a session works (Ahmed, 2026-11-16: "no option shows the permissions or the harness type (build or plan)"):
/// Plan reads and plans, edits nothing; Build asks first, or accepts edits in its folder; Sandboxed runs in a sandbox and
/// asks for nothing (chosen at start: it decides where the session runs). The Core enforces it (`setAgentSessionMode`).
public enum SessionMode: String, CaseIterable, Equatable, Sendable {
    case plan, ask, acceptEdits, fullAccess, sandboxed

    public static func of(_ s: AgentSessionInfo) -> SessionMode? {
        guard let p = s.policy else { return nil }
        if s.plan { return .plan }
        return switch p {
        case "accept_edits": .acceptEdits
        case "sandboxed": .sandboxed
        case "full_access": .fullAccess
        default: .ask
        }
    }

    /// What the Core takes: the permission and Plan.
    var change: (policy: String?, plan: Bool) {
        switch self {
        case .plan: (nil, true)
        case .ask: ("ask", false)
        case .acceptEdits: ("accept_edits", false)
        case .fullAccess: ("full_access", false)
        case .sandboxed: ("sandboxed", false)
        }
    }

    public var title: String {
        switch self {
        case .plan: "Plan"
        case .ask: "Asks first"
        case .acceptEdits: "Accepts edits"
        case .fullAccess: "Full access"
        case .sandboxed: "Sandboxed"
        }
    }

    var symbol: String {
        switch self {
        case .plan: "list.bullet.clipboard"
        case .ask: "hand.raised"
        case .acceptEdits: "pencil.line"
        case .fullAccess: "bolt.shield"
        case .sandboxed: "shippingbox"
        }
    }

    var help: String {
        switch self {
        case .plan: "Plan: it reads and plans, edits nothing, and ends with a plan for you to approve."
        case .ask: "Build, asks first: every edit and command waits for your approval."
        case .acceptEdits: "Build, accepts edits: edits in the session's folder go ahead; commands still ask."
        case .fullAccess:
            "Full access: every edit and command on the runner goes ahead without asking. Ainkrad tools that act outside it, like Jira, still ask. Admin devices only."
        case .sandboxed: "Sandboxed: runs in a sandbox and asks for nothing. Chosen when the session starts."
        }
    }

    /// ⇧⇥, as in Claude Code: Asks first → Accepts edits → Plan → Asks first. Plan only where the tool has it; a
    /// sandboxed session does not cycle.
    public func next(harness: String) -> SessionMode? {
        switch self {
        case .ask: .acceptEdits
        case .acceptEdits: harness == "claude" ? .plan : .ask
        case .plan: .ask
        // Chosen on purpose, never by cycling into it or out of it.
        case .fullAccess, .sandboxed: nil
        }
    }

    /// The permission modes a new session can start in (the new-session sheet), in plain words.
    static let all = ["ask", "accept_edits", "full_access", "sandboxed"]
    static func words(_ mode: String) -> String {
        switch mode {
        case "ask": "Asks first"
        case "full_access": "Full access"
        case "sandboxed": "Sandboxed"
        default: "Accepts edits"
        }
    }
    static func help(_ mode: String) -> String {
        switch mode {
        case "ask": "Asks you before each tool call that changes something."
        case "full_access": "Edits and runs anything on the runner without asking. Needs the admin scope."
        case "sandboxed": "Runs in a sandbox and asks for nothing. Needs the admin scope."
        default: "Edits files without asking; still asks before running commands."
        }
    }

    static func words(policy: String, plan: Bool) -> String {
        plan
            ? "Plan"
            : policy == "accept_edits"
                ? "Accepts edits"
                : policy == "full_access" ? "Full access" : policy == "sandboxed" ? "Sandboxed" : "Asks first"
    }
}

extension AgentsModel {
    /// Switches the session's mode; a step-up first, as the Core asks for it (it can widen what the tool does unasked).
    public func setMode(_ id: String, policy: String?, plan: Bool?) async {
        // The draft has no session on the Core yet: the mode is kept for its start.
        if id == Self.draftID, var d = sessions.draft {
            if let policy { d.policy = policy }
            if let plan { d.plan = plan }
            sessions.draft = d
            return
        }
        guard let api, sessions.session(id) != nil else { return }
        note(id, nil)
        do {
            let s = try await elevated("Change how the AI session works.") {
                try await api.setMode(id, policy: policy, plan: plan)
            }
            sessions.upsert(s)
            if let t = transcripts[id] { await t.refresh(api, knownLast: s.lastSeq) }
        } catch {
            note(id, Self.notice(error, doing: "Changing the mode"))
        }
    }

    func setMode(_ id: String, to mode: SessionMode) async {
        let c = mode.change
        await setMode(id, policy: c.policy, plan: c.plan)
    }
}

extension SessionMode {
    /// The quiet second line of its menu row.
    var line: String {
        switch self {
        case .plan: "Reads and plans, edits nothing"
        case .ask: "Every edit and command waits for you"
        case .acceptEdits: "Edits go ahead; commands still ask"
        case .fullAccess: "Runs anything on the runner, never asks"
        case .sandboxed: "Runs in a sandbox, asks for nothing"
        }
    }
}

/// The composer's mode chip (shield and the mode word); its menu is the app's own dropdown. ⇧⇥ cycles the modes.
struct ModeChip: View {
    let session: AgentSessionInfo
    @Binding var open: Bool

    var body: some View {
        if let mode = SessionMode.of(session) {
            Button {
                open.toggle()
            } label: {
                ComposerChipLabel(symbol: "shield", text: mode.title.capitalized, on: open)
            }
            .buttonStyle(.plain)
            .help(mode.help + " (⇧⇥ switches)")
            .accessibilityLabel("Mode: \(mode.title)")
        }
    }
}
