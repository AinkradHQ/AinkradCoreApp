import CoreUI
import SwiftUI

/// AI Sessions v6 "Thread": the pane metrics and the tone steps (ground < pane < raise < well < well2), by night and by day.
/// Values are the mockup's `style.css` variables. Lane A owns this file; the merge keeps its copy.
enum ThreadMetrics {
    static let paneRadius: CGFloat = 14
    static let paneGap: CGFloat = 6
    static let column: CGFloat = 720
}

enum ThreadInk {
    private static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    private static func pair(_ night: UInt32, _ day: UInt32) -> Color { GlassInk.adaptive(hex(night), day: hex(day)) }

    static let ground = pair(0x0C0D0F, 0xDFE2E7)
    static let pane = pair(0x15161A, 0xF7F8FA)
    static let raise = pair(0x1D1E23, 0xFFFFFF)
    static let well = pair(0x25262C, 0xEEF0F3)
    static let well2 = pair(0x2E2F36, 0xE4E6EB)
    static let code = pair(0x111215, 0xF1F2F5)
    static let ink = pair(0xECECEF, 0x15171C)
    static let ink2 = pair(0xA4A6AE, 0x5A5E68)
    static let ink3 = pair(0x6E7079, 0x9296A0)
    static let amber = pair(0xE8B04A, 0xB97A0C)
    static let add = pair(0x62C98F, 0x1B8A4E)
    static let del = pair(0xEE7B7B, 0xC63A3A)
    static let bad = pair(0xEF6B6B, 0xCC3A3A)
}
