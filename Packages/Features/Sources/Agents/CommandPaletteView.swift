import CoreUI
import SwiftUI

/// ⌘J: one field that finds an AI session by title, a line inside the conversations that are loaded, or runs an action.
/// ↑ ↓ move, ⏎ chooses, esc closes. A pane-level overlay with the app's pop-up frame and modal entrance.
struct CommandPaletteView: View {
    @Bindable var model: AgentsModel
    let choose: (PaletteAction) -> Void
    let close: () -> Void
    @State private var query = ""
    @State private var picked: String?
    @FocusState private var focused: Bool
    @Environment(\.corePalette) private var palette

    var body: some View {
        let items = CommandPalette.items(
            query, sessions: model.paletteSessions(), transcripts: model.paletteTranscripts())
        let on = items.contains { $0.id == picked } ? picked : items.first?.id
        ZStack(alignment: .top) {
            ThreadInk.scrim.ignoresSafeArea().onTapGesture(perform: close).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                field(items, on)
                results(items, on)
            }
            .padding(6)
            .frame(maxWidth: 640, maxHeight: 460, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .background(ThreadInk.raise, in: coreShape(16))
            .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
            .coreModalEntrance()
            .padding(.top, 120).padding(.horizontal, Space.s4)
            .coreEscape {
                close()
                return true
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Search or run")
        }
    }

    private func field(_ items: [PaletteItem], _ on: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(ThreadInk.ink2).accessibilityHidden(true)
            TextField("Search sessions or run an action", text: $query)
                .textFieldStyle(.plain).focused($focused)
                .onSubmit { if let it = items.first(where: { $0.id == on }) { choose(it.action) } }
                .onKeyPress(.downArrow) { step(items, on, 1) }
                .onKeyPress(.upArrow) { step(items, on, -1) }
                .accessibilityLabel("Search or run")
            Text("esc").coreFont(size: 12).foregroundStyle(ThreadInk.ink3).accessibilityHidden(true)
        }
        .coreFont(size: 15)
        .padding(.horizontal, 12).frame(height: 46)
        .onAppear {
            focused = true
            #if DEBUG
            if let q = model.debugPaletteQuery { query = q }
            #endif
        }
    }

    private func step(_ items: [PaletteItem], _ on: String?, _ d: Int) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let i = items.firstIndex { $0.id == on } ?? 0
        picked = items[min(max(i + d, 0), items.count - 1)].id
        return .handled
    }

    private func results(_ items: [PaletteItem], _ on: String?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                        if i == 0 || items[i - 1].group != it.group {
                            Text(it.group).coreFont(size: 11.5, weight: .semibold).foregroundStyle(ThreadInk.ink3)
                                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 4)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(it, on: it.id == on).id(it.id)
                    }
                    if items.isEmpty {
                        Text("Nothing matches “\(query)”.").coreFont(size: MacTextSize.body)
                            .foregroundStyle(ThreadInk.ink3).padding(12)
                    }
                }
            }
            .scrollIndicators(.never)
            .onChange(of: on) { _, id in if let id { proxy.scrollTo(id) } }
        }
    }

    private func row(_ it: PaletteItem, on: Bool) -> some View {
        Button {
            choose(it.action)
        } label: {
            HStack(spacing: 10) {
                if let tone = it.tone {
                    ThreadSquare(kind: Self.kind(tone)).frame(width: 15)
                } else {
                    Image(systemName: it.symbol).foregroundStyle(ThreadInk.ink2).frame(width: 15)
                }
                Text(
                    Self.highlighted(
                        it.group == CommandPalette.groups.conversations ? "“\(it.title)”" : it.title, query)
                )
                .coreFont(size: MacTextSize.body).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                if !it.detail.isEmpty {
                    Text(it.detail).coreFont(size: 12).foregroundStyle(ThreadInk.ink3).lineLimit(1)
                        .truncationMode(.tail).frame(maxWidth: 260, alignment: .trailing)
                } else if let key = it.key, on || it.group == CommandPalette.groups.actions {
                    Text(key).coreFont(size: 12).foregroundStyle(ThreadInk.ink3)
                }
            }
            .foregroundStyle(ThreadInk.ink)
            .padding(.horizontal, 12).frame(height: 34)
            .background(on ? ThreadInk.well : .clear, in: coreShape(9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([it.title, it.detail].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The tone a palette row carries, as the sidebar's state square.
    private static func kind(_ tone: Tone) -> SidebarKind {
        switch tone {
        case .warn: .needs
        case .run: .run
        case .fail: .fail
        case .done: .done
        default: .hollow
        }
    }

    /// The matched words in bold, as in the mockup.
    static func highlighted(_ text: String, _ query: String) -> AttributedString {
        let (a, m, b) = CommandPalette.split(text, query)
        var out = AttributedString(a)
        var mid = AttributedString(m)
        mid.inlinePresentationIntent = .stronglyEmphasized
        out.append(mid)
        out.append(AttributedString(b))
        return out
    }
}
