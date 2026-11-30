import CoreUI
import SwiftUI

/// The dock under the conversation (v6 mockup): 760 pt wide, centred, 16 pt from the bottom. The pieces above the box.
enum ComposerDock {
    static let width: CGFloat = 760
    static let bottom: CGFloat = 16
    static let gap: CGFloat = 8
    /// The context warning shows from here.
    static let warnFrom = 0.85
}

extension View {
    /// A floating pop-up over the box (/ and @ menus, model and mode): raise, radius 14, a shadow (floating things may).
    func dockPopup(width: CGFloat? = nil) -> some View {
        padding(6).frame(width: width, alignment: .leading)
            .background(ThreadInk.raise, in: coreShape(ThreadMetrics.paneRadius))
            .shadow(color: GlassInk.shade(0.35), radius: 20, y: 10)
    }
}

/// "feat/login-rate-limit +61 −3": the branch and what this session changed on it; only with a branch and changes.
struct DockBranchLine: View {
    let branch: String
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: Space.s3) {
            Image(systemName: "arrow.triangle.branch").coreFont(size: MacTextSize.meta + 1).accessibilityHidden(true)
            Text(branch).foregroundStyle(ThreadInk.ink2).lineLimit(1).truncationMode(.middle)
            Text("+\(added)").foregroundStyle(ThreadInk.add).monospacedDigit()
            Text("\u{2212}\(removed)").foregroundStyle(ThreadInk.del).monospacedDigit()
            Spacer(minLength: 0)
        }
        .coreFont(size: MacTextSize.meta + 1).foregroundStyle(ThreadInk.ink3)
        .padding(.horizontal, Space.s2)
        .help("The branch this AI session works on, and the lines it has added and removed")
        .accessibilityElement(children: .combine)
    }
}

/// The AI session's own steps as one line: "<current step> · 4 of 5" and a thin bar.
struct DockTodo: View {
    let items: [TodoItem]

    var body: some View {
        let done = items.filter { $0.status == .completed }.count
        let now = items.first { $0.status == .inProgress } ?? items.first { $0.status == .pending }
        HStack(spacing: Space.s3) {
            Image(systemName: "checklist").coreFont(size: MacTextSize.meta + 1).accessibilityHidden(true)
            Text(now?.text ?? "All steps done").lineLimit(1).truncationMode(.tail)
            Spacer(minLength: Space.s2)
            Text("\(done) of \(items.count)").monospacedDigit().foregroundStyle(ThreadInk.ink3)
            coreShape(2).fill(ThreadInk.well2).frame(width: 120, height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        coreShape(2).fill(ThreadInk.ink2).frame(width: g.size.width * CGFloat(done) / CGFloat(max(items.count, 1)))
                    }
                }
        }
        .coreFont(size: MacTextSize.body).foregroundStyle(ThreadInk.ink2)
        .padding(.horizontal, Space.s3).frame(height: 36)
        .background(ThreadInk.raise, in: coreShape(10))
        .help("The AI session's steps: \(done) of \(items.count) done")
        .accessibilityElement(children: .combine)
    }
}

/// "Context 92% full · It compacts by itself at 95% · Compact Now ⇧⌘K", an amber well from 85%.
struct DockContextWarning: View {
    let fill: Double
    let enabled: Bool
    let compact: () -> Void

    var body: some View {
        HStack(spacing: Space.s2) {
            Text("Context \(Int(fill * 100))% full").foregroundStyle(ThreadInk.ink)
            Text("\u{00B7} It compacts by itself at 95% \u{00B7}").foregroundStyle(ThreadInk.ink2)
            Button(action: compact) {
                HStack(spacing: Space.s1) {
                    Text("Compact Now")
                    CoreKeycap("\u{21E7}\u{2318}K")
                }
            }
            .buttonStyle(CoreButtonStyle(.plain, size: .small)).disabled(!enabled)
            .help(enabled ? "Summarise the conversation to free context (⇧⌘K)" : "Compact: this AI session can't take messages now")
            Spacer(minLength: Space.s3)
            coreShape(2).fill(ThreadInk.well2).frame(width: 140, height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { g in coreShape(2).fill(ThreadInk.amber).frame(width: g.size.width * min(fill, 1)) }
                }
        }
        .coreFont(size: MacTextSize.meta + 1)
        .padding(.horizontal, Space.s3).frame(height: 36)
        .background(ThreadInk.amber.opacity(0.12), in: coreShape(10))
        .accessibilityElement(children: .contain)
    }
}

/// One two-line row of a model or mode menu: title and a quiet line, a check when it is the current one.
struct DockMenuRow: View {
    let title: String
    var line: String?
    var symbol: String?
    var checked = false
    var enabled = true
    var trailing: AnyView?
    let run: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: Space.s3) {
                if let symbol {
                    Image(systemName: symbol).frame(width: 28, height: 28)
                        .background(hover && enabled ? ThreadInk.well2 : ThreadInk.well, in: coreShape(8))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).coreFont(size: MacTextSize.body, weight: .semibold)
                    if let line { Text(line).coreFont(size: MacTextSize.meta).foregroundStyle(ThreadInk.ink3) }
                }
                Spacer(minLength: Space.s3)
                if let trailing { trailing }
                if checked { Image(systemName: "checkmark").coreFont(size: MacTextSize.meta, weight: .semibold) }
            }
            .foregroundStyle(enabled ? ThreadInk.ink : ThreadInk.ink3)
            .padding(.horizontal, Space.s2 + 2).padding(.vertical, 6)
            .background(hover && enabled ? ThreadInk.well : .clear, in: coreShape(9))
            .contentShape(coreShape(9))
        }
        .buttonStyle(.plain).disabled(!enabled)
        .onHover { hover = $0 }
    }
}

struct DockMenuHeader: View {
    let text: String
    var body: some View {
        Text(text).coreFont(size: MacTextSize.meta, weight: .semibold).foregroundStyle(ThreadInk.ink3)
            .padding(.horizontal, Space.s2 + 2).padding(.top, 6).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The model menu (mockup `model.png`): a Model section with the current one checked and its note, an Effort section with bars.
struct ModelMenu: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if session.harness == "claude" {
                DockMenuHeader(text: "Model")
                ForEach(ComposerView.claudeModels, id: \.id) { m in
                    DockMenuRow(
                        title: m.title, line: m.note, checked: (session.model ?? "").lowercased().contains(m.id)
                    ) {
                        close()
                        Task { await model.say(session.id, "/model \(m.id)") }
                    }
                }
            }
            if session.canSetEffort {
                DockMenuHeader(text: "Effort").padding(.top, session.harness == "claude" ? Space.s2 : 6)
                ForEach(Effort.all, id: \.id) { e in
                    DockMenuRow(
                        title: e.title, line: e.note, checked: session.effort == e.id,
                        trailing: AnyView(ComposerBars(on: Effort.level(e.id), of: 3, rising: true))
                    ) {
                        close()
                        Task { await model.setEffort(session.id, e.id) }
                    }
                }
            }
        }
        .dockPopup(width: 280)
        .accessibilityElement(children: .contain).accessibilityLabel("Model and Effort")
    }
}

/// The mode menu (mockup `mode.png`): two-line rows; Sandboxed is chosen at start, so it is disabled with its reason.
struct ModeMenu: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo
    let close: () -> Void

    var body: some View {
        let mode = SessionMode.of(session)
        VStack(alignment: .leading, spacing: 0) {
            DockMenuHeader(text: "Mode")
            ForEach(SessionMode.allCases.filter { $0 != .plan || session.harness == "claude" }, id: \.self) { m in
                let locked = m == .sandboxed && mode != .sandboxed
                DockMenuRow(
                    title: m.title, line: locked ? "Chosen when the AI session starts" : m.line, symbol: m.symbol,
                    checked: m == mode, enabled: !locked
                ) {
                    close()
                    guard m != mode else { return }
                    Task { await model.setMode(session.id, to: m) }
                }
            }
        }
        .dockPopup(width: 320)
        .accessibilityElement(children: .contain).accessibilityLabel("Mode")
    }
}
