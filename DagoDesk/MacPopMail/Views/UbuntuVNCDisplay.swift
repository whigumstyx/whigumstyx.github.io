import AppKit
import SwiftUI

/// Draws the QEMU framebuffer and forwards keyboard and mouse events to the guest.
struct UbuntuVNCDisplay: NSViewRepresentable {
    var image: CGImage?
    var isRunning: Bool
    var isWorkspaceVisible: Bool
    var client: UbuntuVNCClient

    func makeNSView(context: Context) -> UbuntuVNCNSView {
        let view = UbuntuVNCNSView()
        view.client = client
        return view
    }

    func updateNSView(_ nsView: UbuntuVNCNSView, context: Context) {
        nsView.client = client
        nsView.image = image
        nsView.acceptsInput = isRunning && isWorkspaceVisible
        nsView.needsDisplay = true
        if isRunning && isWorkspaceVisible {
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
            }
        }
    }
}

final class UbuntuVNCNSView: NSView {
    var image: CGImage?
    var client: UbuntuVNCClient?
    var acceptsInput = false
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { acceptsInput }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let image else { return }
        let imageSize = NSSize(width: image.width, height: image.height)
        let fitted = Self.fittedRect(for: imageSize, in: bounds)
        if let context = NSGraphicsContext.current?.cgContext {
            context.interpolationQuality = .none
            context.draw(image, in: fitted)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        sendPointer(event, buttons: 1)
    }

    override func mouseDragged(with event: NSEvent) {
        sendPointer(event, buttons: 1)
    }

    override func mouseUp(with event: NSEvent) {
        sendPointer(event, buttons: 0)
    }

    override func mouseMoved(with event: NSEvent) {
        sendPointer(event, buttons: 0)
    }

    override func rightMouseDown(with event: NSEvent) {
        sendPointer(event, buttons: 4)
    }

    override func rightMouseUp(with event: NSEvent) {
        sendPointer(event, buttons: 0)
    }

    override func otherMouseDown(with event: NSEvent) {
        sendPointer(event, buttons: 2)
    }

    override func otherMouseUp(with event: NSEvent) {
        sendPointer(event, buttons: 0)
    }

    override func scrollWheel(with event: NSEvent) {
        guard acceptsInput else { return }
        let button: UInt8 = event.scrollingDeltaY > 0 ? 8 : 16
        sendPointer(event, buttons: button)
        sendPointer(event, buttons: 0)
    }

    override func keyDown(with event: NSEvent) {
        sendKey(event, down: true)
    }

    override func keyUp(with event: NSEvent) {
        sendKey(event, down: false)
    }

    override func flagsChanged(with event: NSEvent) {
        let mapping: [(NSEvent.ModifierFlags, UInt32)] = [
            (.shift, 0xffe1),
            (.control, 0xffe3),
            (.option, 0xffe9),
            (.command, 0xffeb)
        ]
        for (flag, keysym) in mapping {
            client?.sendKey(keysym: keysym, down: event.modifierFlags.contains(flag))
        }
    }

    private func sendPointer(_ event: NSEvent, buttons: UInt8) {
        guard acceptsInput, let image, let client else { return }
        let point = convert(event.locationInWindow, from: nil)
        let fitted = Self.fittedRect(for: NSSize(width: image.width, height: image.height), in: bounds)
        guard fitted.width > 0, fitted.height > 0 else { return }
        let x = Int(((point.x - fitted.minX) / fitted.width) * CGFloat(image.width))
        let y = Int(((point.y - fitted.minY) / fitted.height) * CGFloat(image.height))
        client.sendPointer(x: max(0, min(image.width - 1, x)), y: max(0, min(image.height - 1, y)), buttons: buttons)
    }

    private func sendKey(_ event: NSEvent, down: Bool) {
        guard acceptsInput, let keysym = UbuntuVNCKeysyms.keysym(for: event) else { return }
        client?.sendKey(keysym: keysym, down: down)
    }

    private static func fittedRect(for imageSize: NSSize, in bounds: NSRect) -> NSRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = NSSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return NSRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }
}
