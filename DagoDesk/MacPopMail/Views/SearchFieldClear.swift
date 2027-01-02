import AppKit
import SwiftUI

/// Little x that clears a search field.
struct SearchClearButton: View {
    @Binding var text: String

    var body: some View {
        if !text.isEmpty {
            Button {
                text = ""
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Clear")
            .accessibilityLabel("Clear")
        }
    }
}

extension View {
    /// Places a little x on the right side of a search field. The x clears the field.
    func searchClearButton(_ text: Binding<String>) -> some View {
        HStack(spacing: 4) {
            self
            SearchClearButton(text: text)
        }
    }
}

/// Keeps the window search field's clear button available.
enum DDSearchClear {
    private static var installed = false
    private static var lastCheck = Date.distantPast

    static func install() {
        guard !installed else { return }
        installed = true
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            ensureCancelButtons()
        }
        center.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { _ in
            ensureCancelButtons()
        }
        ensureCancelButtons()
    }

    private static func ensureCancelButtons() {
        guard Date().timeIntervalSince(lastCheck) > 0.4 else { return }
        lastCheck = Date()
        for window in NSApp.windows {
            walk(window.contentView?.superview ?? window.contentView)
        }
    }

    private static func walk(_ view: NSView?) {
        guard let view else { return }
        if let field = view as? NSSearchField, let cell = field.cell as? NSSearchFieldCell {
            if cell.cancelButtonCell == nil {
                let button = NSButtonCell()
                button.isBordered = false
                button.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Clear")
                cell.cancelButtonCell = button
            }
            if let cancel = cell.cancelButtonCell, !cancel.isEnabled { cancel.isEnabled = true }
        }
        for child in view.subviews {
            walk(child)
        }
    }
}
