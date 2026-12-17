import AppKit
import SwiftUI

/// Plays a bundled animated GIF via `NSImageView` (SwiftUI `Image` shows only the first frame).
struct AnimatedGIFView: NSViewRepresentable {
    let resourceName: String
    var contentMode: NSImageScaling = .scaleProportionallyUpOrDown

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = contentMode
        view.imageAlignment = .alignCenter
        view.animates = true
        view.canDrawSubviewsIntoLayer = true
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        view.image = Self.loadGIF(named: resourceName)
        return view
    }

    func updateNSView(_ nsView: NSImageView, context: Context) {
        nsView.imageScaling = contentMode
        nsView.animates = true
        if nsView.image == nil {
            nsView.image = Self.loadGIF(named: resourceName)
        }
    }

    private static func loadGIF(named name: String) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "gif"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        // Fallback: asset-catalog still image if the GIF is missing from the bundle.
        return NSImage(named: name)
    }
}
