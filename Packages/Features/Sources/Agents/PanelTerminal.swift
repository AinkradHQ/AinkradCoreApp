import CoreUI
import SwiftUI

/// The Terminal tab: a real shell in the session's folder on its runner, drawn by the Terminals module's own emulator. It gets
/// the panel's whole height and width, so a powerline prompt keeps its own line; the folder and branch also show above it, the
/// path cut in the middle, so they are never lost to a wrapped prompt. Scrollback stays in the emulator. Where the app has no
/// terminals, the button opens the Terminals app instead.
struct TerminalTab: View {
    @Bindable var model: AgentsModel
    let session: AgentSessionInfo

    var body: some View {
        if let terminal = model.host?.embeddedTerminal(on: session.runner, session: session.id) {
            VStack(alignment: .leading, spacing: Space.s2) {
                Text(
                    [
                        model.runnerName(session.runner),
                        session.folder.map(PathWords.short) ?? session.project ?? "Fresh Folder", session.branch,
                    ].compactMap { $0 }.joined(separator: " · ")
                )
                .coreFont(size: MacTextSize.meta).foregroundStyle(SessionInk.text2).lineLimit(1)
                .truncationMode(.middle).help(session.folder ?? "")
                terminal.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(Space.s2).background(SessionInk.code, in: coreShape(Radius.cardMac))
                    .clipShape(coreShape(Radius.cardMac))
                    .accessibilityLabel("Terminal in the session's folder")
            }
        } else {
            VStack(alignment: .leading, spacing: Space.s3) {
                Text("A terminal opens on \(model.runnerName(session.runner)).")
                    .coreFont(size: MacTextSize.body).foregroundStyle(SessionInk.text2)
                Button {
                    model.host?.openTerminal(on: session.runner, session: session.id)
                } label: {
                    Label("Open a Terminal Here", systemImage: "terminal")
                }
                .buttonStyle(CoreButtonStyle(.secondary, size: .small)).keyHint(.terminal)
                .environment(\.coreKeycap, SessionShortcut.terminal.label)
                Spacer(minLength: 0)
            }
        }
    }
}
