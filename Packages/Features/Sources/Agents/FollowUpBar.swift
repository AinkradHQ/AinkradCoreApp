import CoreUI
import SwiftUI

/// The follow-up chips above the composer once a turn has finished. A chip fills the message field (it never sends) and has
/// its own key, shown on it.
struct FollowUpBar: View {
    let chips: [FollowUp]
    let pick: (FollowUp) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        HStack(spacing: 6) {
            ForEach(chips) { chip in
                Button {
                    pick(chip)
                } label: {
                    HStack(spacing: 8) {
                        Text(chip.title).lineLimit(1).truncationMode(.tail)
                        Text(chip.id.label).font(.system(size: 11, weight: .medium)).opacity(0.55)
                    }
                    .coreFont(size: MacTextSize.meta + 1).foregroundStyle(ThreadInk.ink2)
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(ThreadInk.raise, in: coreShape(8))
                    .contentShape(coreShape(8))
                }
                .buttonStyle(CoreQuietPressStyle(radius: 8, scale: 0.97, hoverFill: true))
                .help("Put “\(chip.prompt)” in the message field (\(chip.id.label))")
                .keyHint(chip.id)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: ComposerDock.width).frame(maxWidth: .infinity)
        .padding(.bottom, chips.isEmpty ? 0 : ComposerDock.gap)
        .transition(.opacity)
        .animation(Motion.calm(Motion.out(Motion.ui), reduce), value: chips.map(\.title))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Follow-ups")
    }
}
