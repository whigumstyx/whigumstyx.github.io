import AppKit
import SwiftUI

/// Shared Flag menu: colors + Clear Flag + Toggle Flag (Apple Mail style).
/// Uses pre-colored NSImages so menu tint never recolors every option to the selection.
struct FlagMenuContent: View {
    let current: MessageFlagColor?
    var onSet: (MessageFlagColor?) -> Void
    var onToggle: () -> Void

    var body: some View {
        ForEach(MessageFlagColor.allCases) { color in
            Button {
                onSet(color)
            } label: {
                HStack {
                    Image(nsImage: color.menuFlagImage)
                    Text(color.title)
                    if current == color {
                        Spacer(minLength: 12)
                        Image(systemName: "checkmark")
                    }
                }
            }
        }

        Divider()

        Button("Clear Flag") {
            onSet(nil)
        }
        .disabled(current == nil)

        Button("Toggle Flag") {
            onToggle()
        }
    }
}

extension MessageFlagColor {
    /// Fixed-color flag for menus (immune to parent `.tint`).
    var menuFlagImage: NSImage {
        let base = NSImage(systemSymbolName: "flag.fill", accessibilityDescription: title)
            ?? NSImage(size: NSSize(width: 14, height: 14))
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(color)]))
        return base.withSymbolConfiguration(config) ?? base
    }
}
