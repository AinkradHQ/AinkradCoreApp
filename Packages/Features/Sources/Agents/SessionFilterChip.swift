import CoreUI
import SwiftUI

/// A compact filter chip, "Project All": its name in quiet text, the chosen value after it, a glass menu under it.
struct SessionFilterChip<V: Hashable>: View {
    let name: String
    let value: V
    let options: [(value: V, title: String)]
    let pick: (V) -> Void
    @State private var open = false
    @Environment(\.corePalette) private var palette

    var body: some View {
        let current = options.first { $0.value == value }?.title ?? ""
        CoreDropdown(
            items: options.map { o in CoreDropdownItem(o.title, checked: o.value == value) { pick(o.value) } },
            isPresented: $open
        ) {
            HStack(spacing: Space.s2) {
                (Text(name + " ").foregroundColor(palette.text2) + Text(current)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").coreFont(size: MacTextSize.meta, weight: .semibold)
                    .foregroundStyle(palette.text2).accessibilityHidden(true)
            }
            .coreFont(size: MacTextSize.body)
            .padding(.horizontal, Space.s3).frame(minHeight: MacSize.controlLg)
            .contentShape(coreShape(Radius.control))
            .coreFieldSurface(focused: open)
        }
        .fixedSize()
        .help("Filter by \(name.lowercased())")
        .accessibilityLabel(name)
        .accessibilityValue(current)
    }
}
