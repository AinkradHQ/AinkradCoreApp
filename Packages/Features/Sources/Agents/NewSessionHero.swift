import CoreUI
import SwiftUI

/// Home of a new AI session (AI Sessions v5): "What should we work on?", one field (the composer: Attach, tool, permission, Start),
/// Advanced… ⌥↩, three suggestions ⌥1 to ⌥3 (⌃1–⌃9 switch workspaces), and up to three sessions that need you or are running. The session is already
/// open and waiting, so the field is its own message field and Start is its Send.
struct NewSessionHero: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    var focused: FocusState<Bool>.Binding
    /// The field glides into the conversation's message box on Send (matched by id "composer").
    let space: Namespace.ID
    var command: (SessionShortcut) -> Bool = { _ in false }
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var shown = false

    /// The starting points under the field; one click puts its words in the field and leaves the sending to you.
    static let suggestions = ["Fix the failing tests", "Review my last commit", "Explain this project"]

    /// The sessions the hero offers to go back to: the ones that wait for you, then the ones that run. Never the open one.
    static func recent(_ items: [AgentSessionInfo], waiting: Set<String>, current: String, limit: Int = 3)
        -> [AgentSessionInfo]
    {
        let open = items.filter { $0.id != current && ($0.live || waiting.contains($0.id)) }
        let need = open.filter { waiting.contains($0.id) }.sorted { $0.updatedAt > $1.updatedAt }
        let busy = open.filter { !waiting.contains($0.id) && !$0.idle }.sorted { $0.updatedAt > $1.updatedAt }
        return Array((need + busy).prefix(limit))
    }

    var body: some View {
        let project = model.projectName(session).map(PathWords.short) ?? "a fresh folder"
        let waiting = Set(model.pending.map(\.session))
        let recent = Self.recent(model.sessions.items, waiting: waiting, current: session.id)
        let first = model.sessions.items.allSatisfy { $0.id == session.id }
        let tool = AgentWords.toolName(session.harness)
        VStack(spacing: 18) {
            Spacer(minLength: Space.s8)
            VStack(spacing: 10) {
                Text(first ? "Start your first AI session" : "What should we work on?")
                    .coreFont(size: 30, weight: .bold).foregroundStyle(ThreadInk.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    first
                        ? "Describe a task. It runs with \(tool) on your best ready runner."
                        : "In \(project) with \(tool) on \(model.runnerName(session.runner))"
                )
                .coreFont(size: 14).foregroundStyle(ThreadInk.ink2).multilineTextAlignment(.center).lineLimit(2)
            }
            if session.id == AgentsModel.draftID {
                // The field, and under it the tray that says where the session works (Ahmed, 2026-12-01).
                VStack(spacing: 0) {
                    ComposerView(model: model, session: session, roomy: true, focused: focused, command: command)
                        .matchedGeometryEffect(id: "composer", in: space)
                        .shadow(color: GlassInk.shade(0.22), radius: 18, y: 8)
                        .zIndex(1)
                    DraftTray(model: model, session: session).frame(maxWidth: ComposerDock.width).frame(
                        maxWidth: .infinity
                    )
                    .padding(.horizontal, 24)
                }
            } else {
                VStack(spacing: 8) {
                    ComposerView(model: model, session: session, focused: focused, command: command)
                        .matchedGeometryEffect(id: "composer", in: space)
                    HStack(spacing: Space.s2) {
                        Spacer(minLength: 0)
                        Button("Options…") { model.openNewSession(advanced: true) }
                            .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "⌥↩")
                            .keyboardShortcut(.return, modifiers: .option)
                            .help("Choose the tool, runner, folder or repo, model, account order and budget (⌥↩)")
                    }
                    .readingColumn().padding(.horizontal, Space.s4)
                }
            }
            HStack(spacing: 8) {
                ForEach(Array(Self.suggestions.enumerated()), id: \.offset) { i, text in
                    Button(text) {
                        model.drafts[session.id] = text
                        focused.wrappedValue = true
                    }
                    .buttonStyle(CoreButtonStyle(.secondary, size: .small)).environment(\.coreKeycap, "⌥\(i + 1)")
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .option)
                    .opacity(shown || reduce ? 1 : 0).offset(y: shown || reduce ? 0 : Space.s1)
                    .animation(Motion.out(Motion.ui).delay(Double(i) * 0.04), value: shown)
                    .help("Start the field with “\(text)” (⌥\(i + 1))")
                }
            }
            if !recent.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(recent) { s in card(s, waiting: waiting.contains(s.id)) }
                }
                .frame(maxWidth: ThreadMetrics.column).padding(.horizontal, 32)
            }
            Spacer(minLength: Space.s8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(ThreadInk.ink)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduce ? 0 : Space.s2)
        .onAppear { withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { shown = true } }
    }

    private func card(_ s: AgentSessionInfo, waiting: Bool) -> some View {
        let st = SidebarGroups.stateWord(s, waiting: waiting)
        return Button {
            model.switchSession(from: session.id, to: s.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.title(s)).coreFont(size: MacTextSize.body).foregroundStyle(ThreadInk.ink).lineLimit(1)
                HStack(spacing: 6) {
                    ThreadSquare(kind: st.kind)
                    Text(st.word + " · " + (model.projectName(s).map(PathWords.short) ?? "No project"))
                        .coreFont(size: 12).foregroundStyle(ThreadInk.ink3).lineLimit(1)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(ThreadInk.raise, in: coreShape(12)).contentShape(coreShape(12))
        }
        .buttonStyle(.plain)
        .help("Open “\(model.title(s))”")
    }
}
