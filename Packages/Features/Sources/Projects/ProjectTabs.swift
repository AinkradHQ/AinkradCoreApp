import CoreUI
import SwiftUI

/// A Brain record as one quiet row: its kind and its text, plain.
struct KnownRow: View {
    let r: KnownRecord
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Image(systemName: "externaldrive").foregroundStyle(GlassInk.secondary).accessibilityHidden(true)
            Text(r.body).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            StateBadge(r.kind.isEmpty ? "Note" : r.kind.capitalized, tone: .queue, symbol: "square")
        }
        .padding(Space.s3).frame(maxWidth: .infinity, alignment: .leading)
        .coreWell(radius: Radius.row)
    }
}
