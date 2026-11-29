import CoreUI
import ImageIO
import SwiftUI

/// A picture from a file on this Mac, decoded once, off the main thread, at the size it is shown (never in a view body: a
/// large photo decoded on every redraw made typing and scrolling hitch). `failed` shows when it cannot be read.
struct FileImage<Failed: View>: View {
    let url: URL
    /// The longest side to decode, in pixels.
    var maxPixel: CGFloat = 1024
    var fill = true
    @ViewBuilder var failed: () -> Failed
    @State private var phase: Phase = .loading
    private enum Phase {
        case loading
        case loaded(CGImage)
        case failed
    }

    var body: some View {
        Group {
            switch phase {
            case .loading: CoreSkeleton(coreShape(Radius.chip))
            case .loaded(let cg):
                let image = Image(decorative: cg, scale: 1).resizable()
                if fill { image.scaledToFill() } else { image.scaledToFit() }
            case .failed: failed()
            }
        }
        .task(id: url) {
            let u = url
            let px = maxPixel
            if let cg = await decodeThumbnail(u, maxPixel: px) { phase = .loaded(cg) } else { phase = .failed }
        }
    }
}

/// Reads and shrinks the file off the main thread (a free function, so the generic view's conformances never cross).
@concurrent private func decodeThumbnail(_ url: URL, maxPixel: CGFloat) async -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let opts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
    ]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}
