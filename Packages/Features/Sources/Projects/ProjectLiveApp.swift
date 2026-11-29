import CoreUI
import SwiftUI

/// The Core's start steps in order: done, the one under way, those waiting, and the one that failed with its reason.
/// One `CoreRow` per step with its state as a `StateBadge`; the one under way breathes.
struct StartStepsList: View {
    let steps: [StartStep]
    var body: some View {
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: Space.s1) {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                    CoreRow(s.title, subtitle: s.detail) {
                        let b = badge(s)
                        StateBadge(b.0, tone: b.1, symbol: b.2).coreBreathing(s.state == .active)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(s.title), \(s.state.rawValue)\(s.detail.map { ", \($0)" } ?? "")")
                }
            }
        }
    }

    private func badge(_ s: StartStep) -> (String, Tone, String) {
        switch s.state {
        case .done: ("Done", .done, "checkmark")
        case .active: ("Working", .run, "gearshape")
        case .pending: ("Waiting", .queue, "clock")
        case .failed: ("Failed", .fail, "xmark.octagon")
        }
    }
}
