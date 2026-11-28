import CoreUI
import SwiftUI

/// A doc as a large tile: a plain well that lights on hover and sinks a little on press (CoreUI's press).
struct DocTile: View {
    let title: String
    let symbol: String
    let group: String
    var excerpt = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.s2) {
                HStack {
                    Image(systemName: symbol).coreFont(size: MacTextSize.large).foregroundStyle(GlassInk.secondary)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Text(group).foregroundStyle(GlassInk.secondary)
                }
                Spacer(minLength: 0)
                Text(title).coreFont(size: MacTextSize.headline, weight: .semibold).lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !excerpt.isEmpty {
                    Text(excerpt).foregroundStyle(GlassInk.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .padding(Space.s3).frame(maxWidth: .infinity, minHeight: Space.s8 * 3, alignment: .topLeading)
            .coreWell(radius: Radius.cardMac, active: hovering)
            .animation(Motion.out(Motion.hover), value: hovering)
        }
        .buttonStyle(CoreQuietPressStyle())
        .onHover { hovering = $0 }
        .help("Open “\(title)”")
    }
}
