import CoreUI
import SwiftUI

/// A service's last readings as a small calm line (API 110, `run/metrics`): no axes, no numbers, the words say the rest.
/// Drawn by CoreUI's `CoreSpark`.
struct Sparkline: View {
    let values: [Double]
    /// What it shows, for VoiceOver: "web CPU, last hour".
    let label: String
    var tone: Tone = .run
    /// The scale never shrinks below this, so a service idling at 1 % does not look busy.
    var floor = 1.0

    /// 0...1 per reading against the larger of the biggest reading and `floor`.
    nonisolated static func normalized(_ v: [Double], floor: Double) -> [Double] {
        let top = max(v.max() ?? 0, floor, .leastNonzeroMagnitude)
        return v.map { min(1, max(0, $0 / top)) }
    }

    var body: some View {
        let shown = values.count > 1
        CoreSpark(values, tone: tone, ceiling: max(values.max() ?? 0, floor))
            .frame(width: Space.s8 * 2)
            .opacity(shown ? 1 : 0)
            .accessibilityElement()
            .accessibilityLabel(shown ? label : "")
            .accessibilityHidden(!shown)
    }
}
