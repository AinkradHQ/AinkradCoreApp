import CoreUI
import SwiftUI

/// The follow-up chips above the composer once a turn has finished. A chip fills the message field (it never sends) and has
/// its own key, shown on it.
struct FollowUpBar: View {
    let chips: [FollowUp]
    let pick: (FollowUp) -> Void
    @Environment(\.corePalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s2) {
                if !chips.isEmpty {
                    Image(systemName: "sparkles").coreFont(size: MacTextSize.meta).foregroundStyle(palette.text2)
                        .accessibilityHidden(true).padding(.horizontal, Space.s1)
                    ForEach(chips) { chip in
                        Button {
                            pick(chip)
                        } label: {
                            HStack(spacing: Space.s2) {
                                Text(chip.title).lineLimit(1)
                                CoreKeycap(chip.id.label)
                            }
                            .coreFont(size: MacTextSize.meta + 1).foregroundStyle(palette.text)
                            .padding(.leading, Space.s3).padding(.trailing, Space.s1).frame(height: MacSize.controlMd)
                            .sessionFloat(radius: Radius.control)
                            .contentShape(coreShape(Radius.control))
                        }
                        .buttonStyle(CoreQuietPressStyle(radius: Radius.control, scale: 0.97, hoverFill: true))
                        .help("Put “\(chip.prompt)” in the message field (\(chip.id.label))")
                        .keyHint(chip.id)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .scrollIndicators(.never)
        .padding(.bottom, chips.isEmpty ? 0 : Space.s2)
        .transition(.opacity)
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: chips.map(\.title))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Follow-ups")
    }
}
