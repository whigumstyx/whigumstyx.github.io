import AppKit
import SwiftUI

/// Draws the QEMU framebuffer and forwards keyboard and mouse to the guest.
struct WindowsXPEmulatorScreen: NSViewRepresentable {
    var frame: WindowsXPVncClient.Frame?
    var isActive: Bool
    var onPointer: (Int, Int, UInt8) -> Void
    var onKey: (Bool, UInt32) -> Void

    func makeNSView(context: Context) -> WindowsXPScreenView {
        let view = WindowsXPScreenView()
        view.onPointer = onPointer
        view.onKey = onKey
        return view
    }

    func updateNSView(_ nsView: WindowsXPScreenView, context: Context) {
        nsView.onPointer = onPointer
        nsView.onKey = onKey
        nsView.isInputActive = isActive
        nsView.frameImage = Self.image(from: frame)
        if isActive, nsView.window?.firstResponder !== nsView {
            nsView.window?.makeFirstResponder(nsView)
        }
        nsView.needsDisplay = true
    }

    private static func image(from frame: WindowsXPVncClient.Frame?) -> CGImage? {
        guard let frame, frame.width > 0, frame.height > 0 else { return nil }
        let data = frame.pixels as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: frame.width,
            height: frame.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: frame.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

final class WindowsXPScreenView: NSView {
    var frameImage: CGImage?
    var isInputActive = false
    var onPointer: ((Int, Int, UInt8) -> Void)?
    var onKey: ((Bool, UInt32) -> Void)?
    private var buttons: UInt8 = 0

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let frameImage else { return }
        let fittedRect = imageRect(for: frameImage)
        let image = NSImage(cgImage: frameImage, size: NSSize(width: frameImage.width, height: frameImage.height))
        image.draw(
            in: fittedRect,
            from: NSRect(origin: .zero, size: image.size),
            operation: .copy,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.none]
        )
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        buttons |= 1
        sendPointer(event)
    }

    override func mouseDragged(with event: NSEvent) {
        sendPointer(event)
    }

    override func mouseUp(with event: NSEvent) {
        buttons &= ~1
        sendPointer(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        buttons |= 4
        sendPointer(event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        sendPointer(event)
    }

    override func rightMouseUp(with event: NSEvent) {
        buttons &= ~4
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

    override func mouseMoved(with event: NSEvent) {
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
        sendKey(event, down: true)
    }

    override func keyUp(with event: NSEvent) {
        sendKey(event, down: false)
    }

    override func flagsChanged(with event: NSEvent) {
        guard isInputActive, let keysym = WindowsXPKeysym.from(event: event) else { return }
        let down: Bool
        switch event.keyCode {
        case 56, 60: down = event.modifierFlags.contains(.shift)
        case 59, 62: down = event.modifierFlags.contains(.control)
        case 58, 61: down = event.modifierFlags.contains(.option)
        case 55, 54: down = event.modifierFlags.contains(.command)
        case 57: down = event.modifierFlags.contains(.capsLock)
        default: down = true
        }
        onKey?(down, keysym)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.activeInKeyWindow, .mouseMoved, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    private func sendPointer(_ event: NSEvent) {
        guard isInputActive else { return }
        let point = guestPoint(event)
        onPointer?(point.x, point.y, buttons)
    }

    private func sendKey(_ event: NSEvent, down: Bool) {
        guard isInputActive else { return }
        if event.modifierFlags.contains(.command), ["q", "w", "h", "m"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") {
            return
        }
        guard let keysym = WindowsXPKeysym.from(event: event) else { return }
        onKey?(down, keysym)
    }

    private func guestPoint(_ event: NSEvent) -> (x: Int, y: Int) {
        guard let frameImage else { return (0, 0) }
        let location = convert(event.locationInWindow, from: nil)
        let fittedRect = imageRect(for: frameImage)
        let x = Int(((location.x - fittedRect.minX) / fittedRect.width) * CGFloat(frameImage.width))
        let y = Int(((location.y - fittedRect.minY) / fittedRect.height) * CGFloat(frameImage.height))
        return (
            min(max(x, 0), frameImage.width - 1),
            min(max(y, 0), frameImage.height - 1)
        )
    }

    private func imageRect(for frameImage: CGImage) -> NSRect {
        let imageSize = NSSize(width: frameImage.width, height: frameImage.height)
        let fitted = Self.fit(imageSize, in: bounds.size)
        return NSRect(
            x: (bounds.width - fitted.width) / 2,
            y: (bounds.height - fitted.height) / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    private static func fit(_ image: NSSize, in bounds: NSSize) -> NSSize {
        guard image.width > 0, image.height > 0, bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / image.width, bounds.height / image.height)
        return NSSize(width: image.width * scale, height: image.height * scale)
    }
}
