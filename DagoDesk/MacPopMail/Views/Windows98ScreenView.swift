import AppKit
import SwiftUI

/// Draws the Windows 98 framebuffer and forwards keyboard and mouse into the guest.
struct Windows98ScreenView: NSViewRepresentable {
    var image: CGImage?
    var isActive: Bool
    var onPointer: (Int, Int, UInt8) -> Void
    var onKey: (UInt32, Bool) -> Void

    func makeNSView(context: Context) -> Windows98ScreenNSView {
        let view = Windows98ScreenNSView()
        view.onPointer = onPointer
        view.onKey = onKey
        return view
    }

    func updateNSView(_ nsView: Windows98ScreenNSView, context: Context) {
        nsView.image = image
        nsView.isInputActive = isActive
        nsView.onPointer = onPointer
        nsView.onKey = onKey
        nsView.needsDisplay = true
        if isActive, nsView.window?.firstResponder !== nsView {
            nsView.window?.makeFirstResponder(nsView)
        }
        if !isActive, nsView.window?.firstResponder === nsView {
            nsView.window?.makeFirstResponder(nil)
        }
    }
}

final class Windows98ScreenNSView: NSView {
    var image: CGImage?
    var isInputActive = true
    var onPointer: ((Int, Int, UInt8) -> Void)?
    var onKey: ((UInt32, Bool) -> Void)?
    private var buttons: UInt8 = 0

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isInputActive }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let image else { return }
        let fitted = fittedRect(for: image)
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.translateBy(x: 0, y: bounds.height)
            context.scaleBy(x: 1, y: -1)
            let unflipped = CGRect(
                x: fitted.minX,
                y: bounds.height - fitted.maxY,
                width: fitted.width,
                height: fitted.height
            )
            context.interpolationQuality = .none
            context.draw(image, in: unflipped)
            context.restoreGState()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        buttons |= 1
        sendPointer(event)
    }

    override func mouseUp(with event: NSEvent) {
        buttons &= ~1
        sendPointer(event)
    }

    override func mouseDragged(with event: NSEvent) {
        sendPointer(event)
    }

    override func mouseMoved(with event: NSEvent) {
        sendPointer(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        buttons |= 4
        sendPointer(event)
    }

    override func rightMouseUp(with event: NSEvent) {
        buttons &= ~4
        sendPointer(event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        sendPointer(event)
    }

    override func otherMouseDown(with event: NSEvent) {
        buttons |= 2
        sendPointer(event)
    }

    override func otherMouseUp(with event: NSEvent) {
        buttons &= ~2
        sendPointer(event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isInputActive else { return }
        let point = guestPoint(event)
        if event.scrollingDeltaY > 0 {
            onPointer?(point.x, point.y, buttons | 8)
            onPointer?(point.x, point.y, buttons)
        } else if event.scrollingDeltaY < 0 {
            onPointer?(point.x, point.y, buttons | 16)
            onPointer?(point.x, point.y, buttons)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isInputActive else {
            super.keyDown(with: event)
            return
        }
        if event.modifierFlags.contains(.command), Self.hostCommandKeys.contains(event.charactersIgnoringModifiers ?? "") {
            super.keyDown(with: event)
            return
        }
        if let keysym = Windows98Keymap.keysym(for: event) {
            onKey?(keysym, true)
        }
    }

    override func keyUp(with event: NSEvent) {
        guard isInputActive else {
            super.keyUp(with: event)
            return
        }
        if let keysym = Windows98Keymap.keysym(for: event) {
            onKey?(keysym, false)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard isInputActive else { return }
        guard let keysym = Windows98Keymap.keysym(for: event) else { return }
        let down: Bool
        switch event.keyCode {
        case 56, 60: down = event.modifierFlags.contains(.shift)
        case 59, 62: down = event.modifierFlags.contains(.control)
        case 58, 61: down = event.modifierFlags.contains(.option)
        case 55, 54: down = event.modifierFlags.contains(.command)
        default: down = true
        }
        onKey?(keysym, down)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    private func sendPointer(_ event: NSEvent) {
        guard isInputActive else { return }
        let point = guestPoint(event)
        onPointer?(point.x, point.y, buttons)
    }

    private func guestPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        let location = convert(event.locationInWindow, from: nil)
        guard let image else { return (0, 0) }
        let fitted = fittedRect(for: image)
        guard fitted.width > 0, fitted.height > 0 else { return (0, 0) }
        let x = Int(((location.x - fitted.minX) / fitted.width) * CGFloat(image.width))
        let y = Int(((location.y - fitted.minY) / fitted.height) * CGFloat(image.height))
        return (
            min(max(x, 0), image.width - 1),
            min(max(y, 0), image.height - 1)
        )
    }

    private func fittedRect(for image: CGImage) -> CGRect {
        let imageSize = CGSize(width: image.width, height: image.height)
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else {
            return .zero
        }
        let scale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    private static let hostCommandKeys: Set<String> = ["q", "w", "h", "m", ","]
}
