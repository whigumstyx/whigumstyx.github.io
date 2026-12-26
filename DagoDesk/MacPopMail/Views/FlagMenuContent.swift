import AppKit
import SwiftUI

/// Shared Flag menu: colors + Clear Flag + Toggle Flag (Apple Mail style).
/// Uses a `Picker` so macOS menus show a native checkmark on the current color
/// (custom trailing `Image(systemName: "checkmark")` inside `Button` labels is stripped).
struct FlagMenuContent: View {
    let current: MessageFlagColor?
    var onSet: (MessageFlagColor?) -> Void
    var onToggle: () -> Void
    /// When true, Toggle Flag gets ⇧⌘L (menu bar Flag menu).
    var toggleKeyboardShortcut: Bool = false

    private var selection: Binding<MessageFlagColor?> {
        Binding(
            get: { current },
            set: { onSet($0) }
        )
    }

    var body: some View {
        Picker(selection: selection) {
            ForEach(MessageFlagColor.allCases) { color in
                Label {
                    Text(color.title)
                } icon: {
                    Image(nsImage: color.flagGlyphImage(pointSize: 13))
                        .renderingMode(.original)
                }
                .tag(Optional(color))
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.inline)
        .labelsHidden()

        Divider()

        Button("Clear Flag") {
            onSet(nil)
        }
        .disabled(current == nil)

        if toggleKeyboardShortcut {
            Button("Toggle Flag") {
                onToggle()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
        } else {
            Button("Toggle Flag") {
                onToggle()
            }
        }
    }
}

extension MessageFlagColor {
    /// Fixed-color flag glyph immune to SwiftUI `.tint` / selection recoloring.
    var menuFlagImage: NSImage { flagGlyphImage(pointSize: 13) }

    func flagGlyphImage(pointSize: CGFloat) -> NSImage {
        let symbol = NSImage(systemSymbolName: "flag.fill", accessibilityDescription: title)
            ?? NSImage(size: NSSize(width: pointSize, height: pointSize))
        let configured = symbol.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        ) ?? symbol

        let size = configured.size.width > 0
            ? configured.size
            : NSSize(width: pointSize + 2, height: pointSize + 2)
        let tinted = NSImage(size: size)
        tinted.lockFocus()
        defer { tinted.unlockFocus() }

        let rect = NSRect(origin: .zero, size: size)
        configured.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        nsColor.set()
        rect.fill(using: .sourceAtop)
        tinted.isTemplate = false
        return tinted
    }
}

/// SwiftUI wrapper that never inherits parent tint for message flags.
struct FlagGlyph: View {
    let color: MessageFlagColor
    var pointSize: CGFloat = 11

    var body: some View {
        Image(nsImage: color.flagGlyphImage(pointSize: pointSize))
            .renderingMode(.original)
            .accessibilityLabel("\(color.title) flag")
    }
}
