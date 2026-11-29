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
            GlassInk.shade(0.22).ignoresSafeArea().onTapGesture(perform: close).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.s2) {
                field(items, on)
                results(items, on)
            }
            .padding(Space.s3)
            .frame(maxWidth: 600, maxHeight: 460, alignment: .top)
            .fixedSize(horizontal: false, vertical: true)
            .coreFrame(radius: Radius.cardMac + Space.s1, rim: Space.s1, part: .dropdowns)
            .shadow(color: GlassInk.shade(0.3), radius: 24, y: 8)
            .coreModalEntrance()
            .padding(.top, Space.s8 * 2).padding(.horizontal, Space.s4)
            .coreEscape {
                close()
                return true
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Search or run")
        }
    }

    private func field(_ items: [PaletteItem], _ on: String?) -> some View {
        HStack(spacing: Space.s2) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.text2).accessibilityHidden(true)
            TextField("Search AI sessions or run an action", text: $query)
                .textFieldStyle(.plain).focused($focused)
                .onSubmit { if let it = items.first(where: { $0.id == on }) { choose(it.action) } }
                .onKeyPress(.downArrow) { step(items, on, 1) }
                .onKeyPress(.upArrow) { step(items, on, -1) }
                .accessibilityLabel("Search or run")
            CoreKeycap("esc")
        }
        .coreFont(size: MacTextSize.body)
        .padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg)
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
                LazyVStack(alignment: .leading, spacing: Space.s1) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                        if i == 0 || items[i - 1].group != it.group {
                            Text(it.group).coreFont(size: MacTextSize.meta, weight: .semibold)
                                .foregroundStyle(palette.text2)
                                .padding(.horizontal, Space.s3).padding(.top, i == 0 ? 0 : Space.s2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(it, on: it.id == on).id(it.id)
                    }
                    if items.isEmpty {
                        Text("Nothing matches “\(query)”.").coreFont(size: MacTextSize.body)
                            .foregroundStyle(palette.text2).padding(Space.s3)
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
            HStack(spacing: Space.s2) {
                if let tone = it.tone {
                    coreShape(Space.s1 / 2).fill(palette.tone(tone).ink).frame(width: 8, height: 8)
                        .frame(width: Space.s4)
                } else {
                    Image(systemName: it.symbol).foregroundStyle(palette.text2).frame(width: Space.s4)
                }
                Text(
                    Self.highlighted(
                        it.group == CommandPalette.groups.conversations ? "“\(it.title)”" : it.title, query)
                )
                .coreFont(size: MacTextSize.body).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: Space.s2)
                if !it.detail.isEmpty {
                    Text(it.detail).coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2).lineLimit(1)
                        .truncationMode(.tail).frame(maxWidth: Space.s8 * 6, alignment: .trailing)
                }
                if let key = it.key, on || it.group == CommandPalette.groups.actions { CoreKeycap(key) }
            }
            .padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg)
            .background(on ? palette.navActive : .clear, in: coreShape(Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .accessibilityLabel([it.title, it.detail].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(on ? .isSelected : [])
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
