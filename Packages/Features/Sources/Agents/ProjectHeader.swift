import CoreUI
import SwiftUI

/// A project's header in the sidebar: chevron, its initial on a small rounded tile, its name, a quiet square for the most
/// urgent session (needs you, then running) and how many sessions it holds. Click folds it.
struct ProjectHeader: View {
    let group: ProjectGroup
    let folded: Bool
    let waiting: Set<String>
    let toggle: () -> Void
    @Environment(\.corePalette) private var palette

    var body: some View {
        let st = group.urgent.map { AgentWords.status($0, waiting: waiting.contains($0.id)) }
        Button(action: toggle) {
            HStack(spacing: Space.s2) {
                Image(systemName: "chevron.down").coreFont(size: MacTextSize.floor, weight: .semibold)
                    .rotationEffect(.degrees(folded ? -90 : 0)).frame(width: Space.s3)
                    .foregroundStyle(palette.text2)
                Text(group.name.prefix(1).uppercased()).coreFont(size: MacTextSize.meta, weight: .semibold)
                    .foregroundStyle(palette.text2).frame(width: Space.s4 + 2, height: Space.s4 + 2)
                    .background(palette.uDim, in: coreShape(Space.s1 + 2))
                    .accessibilityHidden(true)
                Text(group.name).coreFont(size: MacTextSize.body, weight: .semibold).lineLimit(1)
                    .truncationMode(.tail)
                if let st {
                    coreShape(Space.s1 / 2).fill(palette.tone(st.tone).ink).frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: Space.s2)
                Text("\(group.count)").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                    .monospacedDigit()
            }
            .padding(.horizontal, Space.s2).frame(minHeight: MacSize.controlMd).contentShape(Rectangle())
        }
        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.99, hoverFill: true))
        .help(folded ? "Show the sessions of \(group.name)" : "Fold the sessions of \(group.name)")
        .accessibilityLabel("\(group.name), \(group.count)" + (st.map { ", \($0.label)" } ?? ""))
        .accessibilityValue(folded ? "folded" : "open")
    }
}
