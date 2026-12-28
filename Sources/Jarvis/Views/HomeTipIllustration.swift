import AppKit
import SwiftUI

/// Assets are bundled with the app and decoded at the card's display size.
struct HomeTipIllustration: View {
    let theme: String
    var height: CGFloat = 96
    @Environment(\.displayScale) private var displayScale
    @State private var image: NSImage?

    /// One size per display scale, independent of live window resizing.
    private var pixelSize: Int {
        Int((144 * min(3, max(1, displayScale))).rounded(.up))
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity).frame(height: height)
        .accessibilityHidden(true)
        .task(id: "\(theme)-\(pixelSize)") {
            guard let url = Bundle.main.resourceURL?.appendingPathComponent("HomeTips/\(theme).png") else { return }
            let loaded = await JarvisThumbnailCache.loadAsync(fileURL: url, maxPixelSize: pixelSize, token: "home-tip-\(theme)")
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}
