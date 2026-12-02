import CoreUI
import SwiftUI

/// One AI session in the sidebar (the mockup's `.item`): a state square, the title on one line and its age at the right,
/// under it "repo · state word". Needs-you and failed ones you have not opened are semibold.
struct SidebarRow: View {
    let model: AgentsModel
    let session: AgentSessionInfo
    let selected: Bool
    let cursor: Bool
    let waiting: Bool
    let now: Date
    let open: () -> Void
    /// A row of the empty list: "Nothing said · date" with an Archive button.
    var nothingSaid = false
    /// "⌘1"…"⌘9": its switch key, always shown at the end of the row.
    var key: String?
    @Environment(\.corePalette) private var palette
    @State private var over = false

    var body: some View {
        let s = session
        let st = SidebarGroups.stateWord(s, waiting: waiting)
        let title = nothingSaid ? "Nothing said · " + s.updatedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()) : model.title(s)
        // Minimal (Ahmed, 2026-12-01): the day header dates the row, and "No project" says nothing.
        let sub = [model.projectName(s).map(PathWords.short), st.word].compactMap { $0 }.joined(separator: " · ")
        let unread = SidebarGroups.unread(st.kind, open: selected)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    ThreadSquare(kind: st.kind).frame(width: 14, alignment: .leading)
                    Text(title).coreFont(size: MacTextSize.body, weight: unread ? .semibold : .regular)
                        .foregroundStyle(nothingSaid ? ThreadInk.ink3 : ThreadInk.ink).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 2)
                    if nothingSaid {
                        Button("Archive") { model.toggleArchive(s.id) }
                            .buttonStyle(CoreButtonStyle(.plain, size: .small))
                            .help("Archive this empty AI session")
                    } else if let key {
                        SidebarKey(key)
                    }
                }
                if !nothingSaid {
                    Text(sub).coreFont(size: 11.5).foregroundStyle(ThreadInk.ink3)
                        .lineLimit(1).truncationMode(.tail).padding(.leading, 24)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, nothingSaid ? 6 : 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? palette.navActive : cursor || over ? palette.rowHover : .clear, in: coreShape(Radius.row)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        // Right-click: the same actions as the session's More menu (Ahmed, 2026-12-02).
        .contextMenu { SessionContextMenu(model: model, session: s) }
        // No prompt title yet: the first message becomes it, never an id.
        .onAppear { model.loadTitle(s.id) }
        .help("\(title)\n\(st.word)" + (key.map { " (\($0))" } ?? ""))
        .accessibilityLabel("\(title), \(st.word)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A sidebar row of the mockup (`.srow`): icon, name, then a trailing view (a key or a count). `on` is the page being shown.
struct SidebarPlace<Trailing: View>: View {
    let symbol: String
    let name: String
    let help: String
    var disabledWhy: String?
    var on = false
    let action: () -> Void
    @ViewBuilder let trailing: Trailing
    @Environment(\.corePalette) private var palette
    @State private var over = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 14).accessibilityHidden(true)
                Text(name).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                trailing
            }
            .coreFont(size: MacTextSize.body)
            .foregroundStyle(on ? ThreadInk.ink : ThreadInk.ink2)
            .padding(.horizontal, 10).frame(minHeight: 32)
            .background(on ? palette.navActive : over ? palette.rowHover : .clear, in: coreShape(Radius.row))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
        .disabled(disabledWhy != nil)
        .help(disabledWhy ?? help)
    }
}

/// A key at the end of a sidebar row: ink3, 11 pt.
struct SidebarKey: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).coreFont(size: 11).foregroundStyle(ThreadInk.ink3).accessibilityHidden(true) }
}

/// The error and empty blocks: a bold line, a muted paragraph and one button that shows its key.
struct SidebarNotice: View {
    let title: String
    let line: String
    let action: String
    let key: String
    var symbol = "arrow.clockwise"
    let run: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).coreFont(size: MacTextSize.body, weight: .semibold).foregroundStyle(ThreadInk.ink)
                .accessibilityAddTraits(.isHeader)
            Text(line).coreFont(size: 12).foregroundStyle(ThreadInk.ink2).fixedSize(horizontal: false, vertical: true)
            Button(action: run) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).accessibilityHidden(true)
                    Text(action)
                    Text(key).foregroundStyle(ThreadInk.ink3)
                }
                .coreFont(size: 12.5, weight: .medium).foregroundStyle(ThreadInk.ink)
                .padding(.horizontal, 11).frame(height: 28).background(ThreadInk.well2, in: coreShape(8))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20).padding(.vertical, 28).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Bars while the list loads: they breathe (still under Reduce Motion).
struct SidebarSkeleton: View {
    private static let widths: [CGFloat] = [0.78, 0.62, 0.84, 0.55, 0.7, 0.66, 0.8]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(Self.widths.enumerated()), id: \.offset) { _, w in
                GeometryReader { g in CoreSkeleton().frame(width: g.size.width * w, height: 12) }
                    .frame(height: 12).padding(.vertical, 12).padding(.horizontal, 10)
            }
        }
        .padding(.top, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading AI sessions")
    }
}

/// The More menu's rows as a right-click menu on a sidebar row. Rename and Find open the session first.
struct SessionContextMenu: View {
    let model: AgentsModel
    let session: AgentSessionInfo
    @Environment(\.sessionUI) private var ui

    var body: some View {
        let id = session.id
        let items = SessionMoreItems.make(
            model, session,
            find: {
                reveal(id)
                model.findRequest = id
            },
            rename: {
                reveal(id)
                model.renameRequest = id
            },
            details: nil, toggleDetails: {}, shortcuts: { [ui] in ui?.shortcuts.toggle() })
        ForEach(items.filter { !$0.isHeader }) { item in
            Button(role: item.destructive ? .destructive : nil, action: item.run) {
                if let symbol = item.symbol { Label(item.title, systemImage: symbol) } else { Text(item.title) }
            }
            .disabled(!item.enabled)
        }
    }

    /// Opens the session unless it is the one on screen.
    private func reveal(_ id: String) {
        if !model.shell.panes.contains(where: { $0.id == AgentsModel.paneID(id) }) { model.openSession(id) }
    }
}
