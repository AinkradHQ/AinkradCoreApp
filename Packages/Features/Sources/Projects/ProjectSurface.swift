import CoreUI
import SwiftUI

extension View {
    /// A gallery card's surface: CoreUI's well inside the pane, lit while `lit` (hover) as Accounts' cards are.
    func projectCardSurface(radius: CGFloat = Radius.pane, lit: Bool = false) -> some View {
        coreWell(radius: radius, active: lit)
    }
}

/// A status dot: an 8 pt rounded square (the design has no circles), in the tone's colour.
struct StatusDot: View {
    let colour: Color
    var body: some View {
        coreShape(2).fill(colour).frame(width: Space.s2, height: Space.s2).accessibilityHidden(true)
    }
}
