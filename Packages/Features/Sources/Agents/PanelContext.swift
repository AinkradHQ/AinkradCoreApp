import CoreUI
import SwiftUI

/// Context and cost in the pane (/context, /cost): the window as a 100-cell grid and the session's spend. The model knows only
/// the tokens in use against the window, not what they are made of, so the grid has used and free cells, no categories.
struct ContextCostPane: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let entries: [TranscriptEntry]
    @Environment(\.coreAccent) private var paneAccent

    var body: some View {
        let used = model.contextTokens(session.id) ?? 0
        let window = ContextWindow.tokens(model: session.model)
        let fill = min(max(Double(used) / Double(max(window, 1)), 0), 1)
        let filled = Int((fill * 100).rounded(.up))
        let secs = TurnStrip.turns(entries, running: false).map(\.seconds).reduce(0, +)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                VStack(alignment: .leading, spacing: Space.s3) {
                    HStack(spacing: Space.s2) {
                        Text("Context").coreFont(size: MacTextSize.body, weight: .semibold)
                        Text("\(AgentWords.tokens(used)) of \(AgentWords.tokens(window)) · \(Int((fill * 100).rounded()))%")
                            .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).monospacedDigit()
                    }
                    let columns = Array(repeating: GridItem(.flexible(), spacing: Space.s1), count: 20)
                    LazyVGrid(columns: columns, spacing: Space.s1) {
                        ForEach(0..<100, id: \.self) { i in
                            coreShape(Space.s1 / 2).fill(i < filled ? GlassInk.accent(paneAccent) : SessionInk.code)
                                .aspectRatio(1.3, contentMode: .fit)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Context \(Int((fill * 100).rounded())) percent used")
                    HStack(spacing: Space.s3) {
                        legend(GlassInk.accent(paneAccent), "Used \(AgentWords.tokens(used))")
                        legend(SessionInk.code, "Free \(AgentWords.tokens(max(window - used, 0)))")
                    }
                }
                .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
                .background(SessionInk.card, in: coreShape(Radius.cardMac))
                VStack(alignment: .leading, spacing: Space.s2) {
                    HStack(spacing: Space.s2) {
                        Text("Cost").coreFont(size: MacTextSize.body, weight: .semibold)
                        Text("this session").coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
                    }
                    PanelRow(label: "Spent", value: AgentWords.cost(session.usage?.costMicros) ?? "—")
                    PanelRow(
                        label: "Tokens",
                        value: "\(AgentWords.tokens(session.usage?.input ?? 0)) in · \(AgentWords.tokens(session.usage?.output ?? 0)) out")
                    if let c = session.usage?.cacheRead, c > 0 {
                        PanelRow(label: "Cache reads", value: AgentWords.tokens(c))
                    }
                    if secs > 0 { PanelRow(label: "Time", value: ConversationWords.took(secs) + " working") }
                }
                .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
                .background(SessionInk.card, in: coreShape(Radius.cardMac))
                Button("Compact Now") { model.drafts[session.id] = "/compact " }
                    .buttonStyle(CoreButtonStyle(.secondary, size: .small)).environment(\.coreKeycap, "⇧⌘K")
                    .disabled(!model.canWrite(session))
                    .help(
                        model.canWrite(session)
                            ? "Put /compact in the message field (⇧⌘K)" : "This AI session takes no messages now.")
            }
            .padding(.bottom, Space.s4)
        }
        .scrollIndicators(.never).softScrollEdges()
    }

    private func legend(_ c: Color, _ text: String) -> some View {
        HStack(spacing: Space.s1 + 2) {
            coreShape(Space.s1 / 2).fill(c).frame(width: Space.s2, height: Space.s2)
            Text(text).coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2)
        }
    }
}
