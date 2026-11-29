import CoreUI
import SwiftUI

/// Home of a new AI session (AI Sessions v5): "What should we work on?", one field (the composer: Attach, tool, permission, Start),
/// Advanced… ⌥↩, three suggestions ⌥1 to ⌥3 (⌃1–⌃9 switch workspaces), and up to three sessions that need you or are running. The session is already
/// open and waiting, so the field is its own message field and Start is its Send.
struct NewSessionHero: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    var focused: FocusState<Bool>.Binding
    var command: (SessionShortcut) -> Bool = { _ in false }
    @Environment(\.corePalette) private var palette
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
        VStack(spacing: Space.s4) {
            Spacer(minLength: Space.s8)
            VStack(spacing: Space.s2) {
                Text("What should we work on?").coreFont(size: MacTextSize.large + Space.s2, weight: .semibold)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    "It starts in \(project) with \(AgentWords.toolName(session.harness)) on \(model.runnerName(session.runner))."
                )
                .foregroundStyle(palette.text2).multilineTextAlignment(.center).lineLimit(2)
            }
            VStack(spacing: Space.s2) {
                ComposerView(model: model, session: session, focused: focused, command: command)
                HStack(spacing: Space.s2) {
                    Button("Advanced…") { model.openNewSession(advanced: true) }
                        .buttonStyle(CoreButtonStyle(.plain, size: .small)).environment(\.coreKeycap, "⌥↩")
                        .keyboardShortcut(.return, modifiers: .option)
                        .help("Choose the tool, runner, folder or repo, model, account order and budget (⌥↩)")
                    Spacer(minLength: 0)
                }
                .readingColumn().padding(.horizontal, Space.s4)
            }
            HStack(spacing: Space.s2) {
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
                HStack(alignment: .top, spacing: Space.s2) {
                    ForEach(recent) { s in card(s, waiting: waiting.contains(s.id)) }
                }
                .readingColumn().padding(.horizontal, Space.s4)
            }
            Spacer(minLength: Space.s8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(palette.text)
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduce ? 0 : Space.s2)
        .onAppear { withAnimation(Motion.calm(Motion.out(Motion.ui), reduce)) { shown = true } }
    }

    private func card(_ s: AgentSessionInfo, waiting: Bool) -> some View {
        let st = AgentWords.status(s, waiting: waiting)
        return Button {
            model.switchSession(from: session.id, to: s.id)
        } label: {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(model.title(s)).coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: Space.s1 + 2) {
                    coreShape(Space.s1 / 2).fill(palette.tone(st.tone).ink).frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(st.label + " · " + (model.projectName(s).map(PathWords.short) ?? "Fresh Folder"))
                        .coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).lineLimit(1)
                }
            }
            .padding(Space.s3).frame(maxWidth: .infinity, minHeight: Space.s8 + Space.s4, alignment: .topLeading)
            .background(GlassInk.well, in: coreShape(Radius.row)).contentShape(coreShape(Radius.row))
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.row, scale: 0.98, hoverFill: true))
        .help("Open “\(model.title(s))”")
    }
}
