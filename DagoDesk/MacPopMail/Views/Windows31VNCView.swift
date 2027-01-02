import AppKit
import SwiftUI

/// Shows the QEMU screen and sends keyboard and mouse into the guest.
struct Windows31VNCView: NSViewRepresentable {
    var port: UInt16?
    var isActive: Bool

    func makeNSView(context: Context) -> Windows31VNCNSView {
        let view = Windows31VNCNSView()
        view.isActive = isActive
        if let port {
            view.connect(port: port)
        }
        return view
    }

    func updateNSView(_ view: Windows31VNCNSView, context: Context) {
        view.isActive = isActive
        if let port {
            view.connect(port: port)
        } else {
            view.disconnect()
        }
    }

    static func dismantleNSView(_ view: Windows31VNCNSView, coordinator: ()) {
        view.disconnect()
    }
}

final class Windows31VNCNSView: NSView {
    var isActive = true
    private var client: Windows31VNCClient?
    private var image: CGImage?
    private var framebufferSize = CGSize(width: 640, height: 480)
    private var connectedPort: UInt16?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking {
            removeTrackingArea(tracking)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    func connect(port: UInt16) {
        if connectedPort == port, client != nil { return }
        disconnect()
        connectedPort = port
        let client = Windows31VNCClient(port: port)
        client.onFrame = { [weak self] image, size in
            DispatchQueue.main.async {
                self?.image = image
                self?.framebufferSize = size
                self?.needsDisplay = true
            }
        }
        self.client = client
        client.start()
    }

    func disconnect() {
        client?.stop()
        client = nil
        connectedPort = nil
        image = nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let image else { return }
        let dest = fittedRect(for: framebufferSize, in: bounds)
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: image, size: framebufferSize).draw(in: dest)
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

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        sendPointer(event, buttons: 4)
    }

    override func rightMouseDragged(with event: NSEvent) {
        sendPointer(event, buttons: 4)
    }

    override func rightMouseUp(with event: NSEvent) {
        sendPointer(event, buttons: 0)
    }

    override func mouseMoved(with event: NSEvent) {
        sendPointer(event, buttons: 0)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isActive else { return }
        let button: UInt8 = event.scrollingDeltaY > 0 ? 8 : 16
        sendPointer(event, buttons: button)
        sendPointer(event, buttons: 0)
    }

    override func keyDown(with event: NSEvent) {
        guard isActive else { return }
        if let keysym = Windows31VNCClient.keysym(for: event) {
            client?.sendKey(keysym, down: true)
        }
    }

    override func keyUp(with event: NSEvent) {
        guard isActive else { return }
        if let keysym = Windows31VNCClient.keysym(for: event) {
            client?.sendKey(keysym, down: false)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        guard isActive else { return }
        let mapping: [(NSEvent.ModifierFlags, UInt32)] = [
            (.shift, 0xFFE1),
            (.control, 0xFFE3),
            (.option, 0xFFE9),
            (.command, 0xFFE7)
        ]
        for (flag, keysym) in mapping {
            client?.sendKey(keysym, down: event.modifierFlags.contains(flag))
        }
    }

    private func sendPointer(_ event: NSEvent, buttons: UInt8) {
        guard isActive, let client else { return }
        let point = convert(event.locationInWindow, from: nil)
        let dest = fittedRect(for: framebufferSize, in: bounds)
        guard dest.width > 0, dest.height > 0 else { return }
        let x = Int(((point.x - dest.minX) / dest.width) * framebufferSize.width)
        let y = Int(((point.y - dest.minY) / dest.height) * framebufferSize.height)
        client.sendPointer(
            x: max(0, min(Int(framebufferSize.width) - 1, x)),
            y: max(0, min(Int(framebufferSize.height) - 1, y)),
            buttons: buttons
        )
    }

    private func fittedRect(for size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(
            x: bounds.midX - width / 2,
            y: bounds.midY - height / 2,
            width: width,
            height: height
        )
    }
}

/// Minimal RFB client for QEMU's local VNC server.
final class Windows31VNCClient: @unchecked Sendable {
    var onFrame: ((CGImage, CGSize) -> Void)?

    private let port: UInt16
    private var fd: Int32 = -1
    private var running = false
    private let queue = DispatchQueue(label: "dagodesk.windows31.vnc")
    private var width = 640
    private var height = 480
    private var pixels = Data()
    private var bytesPerPixel = 4

    init(port: UInt16) {
        self.port = port
    }

    func start() {
        queue.async { [weak self] in
            self?.run()
        }
    }

    func stop() {
        running = false
        if fd >= 0 {
            close(fd)
            fd = -1
        }
    }

    func sendPointer(x: Int, y: Int, buttons: UInt8) {
        queue.async { [weak self] in
            guard let self, self.fd >= 0 else { return }
            var packet = Data([5, buttons, UInt8(x >> 8), UInt8(x & 0xff), UInt8(y >> 8), UInt8(y & 0xff)])
            self.writeAll(&packet)
        }
    }

    func sendKey(_ keysym: UInt32, down: Bool) {
        queue.async { [weak self] in
            guard let self, self.fd >= 0 else { return }
            var packet = Data([
                4, down ? 1 : 0, 0, 0,
                UInt8((keysym >> 24) & 0xff),
                UInt8((keysym >> 16) & 0xff),
                UInt8((keysym >> 8) & 0xff),
                UInt8(keysym & 0xff)
            ])
            self.writeAll(&packet)
        }
    }

    static func keysym(for event: NSEvent) -> UInt32? {
        switch event.keyCode {
        case 36, 76: return 0xFF0D
        case 48: return 0xFF09
        case 51: return 0xFF08
        case 53: return 0xFF1B
        case 117: return 0xFFFF
        case 123: return 0xFF51
        case 124: return 0xFF53
        case 125: return 0xFF54
        case 126: return 0xFF52
        case 115: return 0xFF50
        case 119: return 0xFF57
        case 116: return 0xFF55
        case 121: return 0xFF56
        case 122: return 0xFFBE
        case 120: return 0xFFBF
        case 99: return 0xFFC0
        case 118: return 0xFFC1
        case 96: return 0xFFC2
        case 97: return 0xFFC3
        case 98: return 0xFFC4
        case 100: return 0xFFC5
        case 101: return 0xFFC6
        case 109: return 0xFFC7
        case 103: return 0xFFC8
        case 111: return 0xFFC9
        default:
            break
        }
        guard let chars = event.charactersIgnoringModifiers, let scalar = chars.unicodeScalars.first else {
            return nil
        }
        return scalar.value
    }

    private func run() {
        running = true
        for _ in 0..<40 {
            if !running { return }
            if connectSocket() { break }
            Thread.sleep(forTimeInterval: 0.15)
        }
        guard fd >= 0, handshake() else {
            stop()
            return
        }
        setPixelFormat()
        setEncodings()
        requestUpdate(incremental: false)
        while running {
            guard let type = readByte() else { break }
            switch type {
            case 0:
                if !readFramebufferUpdate() { running = false }
                requestUpdate(incremental: true)
            case 1:
                skipColourMap()
            case 2:
                break
            case 3:
                skipServerCutText()
            default:
                running = false
            }
        }
        stop()
    }

    private func connectSocket() -> Bool {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            close(fd)
            fd = -1
            return false
        }
        return true
    }

    private func handshake() -> Bool {
        guard let banner = readExact(12), let text = String(data: banner, encoding: .ascii) else { return false }
        writeAllString("RFB 003.008\n")
        if text.contains("003.003") {
            guard let security = readU32(), security == 1 else { return false }
        } else {
            guard let count = readByte(), count > 0, let types = readExact(Int(count)) else { return false }
            guard types.contains(1) else { return false }
            var choice = Data([1])
            writeAll(&choice)
            guard let result = readU32(), result == 0 else { return false }
        }
        var shared = Data([1])
        writeAll(&shared)
        guard let serverWidth = readU16(), let serverHeight = readU16() else { return false }
        width = Int(serverWidth)
        height = Int(serverHeight)
        guard readExact(16) != nil, let nameLength = readU32(), readExact(Int(nameLength)) != nil else { return false }
        pixels = Data(count: width * height * 4)
        return true
    }

    private func setPixelFormat() {
        var packet = Data([
            0, 0, 0, 0,
            32, 24, 0, 1,
            0, 255, 0, 255, 0, 255,
            16, 8, 0,
            0, 0, 0
        ])
        writeAll(&packet)
    }

    private func setEncodings() {
        var packet = Data([2, 0, 0, 1, 0, 0, 0, 0])
        writeAll(&packet)
    }

    private func requestUpdate(incremental: Bool) {
        var packet = Data([
            3, incremental ? 1 : 0,
            0, 0, 0, 0,
            UInt8(width >> 8), UInt8(width & 0xff),
            UInt8(height >> 8), UInt8(height & 0xff)
        ])
        writeAll(&packet)
    }

    private func readFramebufferUpdate() -> Bool {
        guard readByte() != nil, let rectCount = readU16() else { return false }
        for _ in 0..<rectCount {
            guard let x = readU16(), let y = readU16(), let w = readU16(), let h = readU16(), let encoding = readU32() else {
                return false
            }
            if encoding == 0 {
                let count = Int(w) * Int(h) * bytesPerPixel
                guard let data = readExact(count) else { return false }
                blit(data, x: Int(x), y: Int(y), width: Int(w), height: Int(h))
            } else if encoding == 0xFFFF_FF21 {
                width = Int(w)
                height = Int(h)
                pixels = Data(count: width * height * 4)
            } else {
                return false
            }
        }
        publishFrame()
        return true
    }

    private func blit(_ data: Data, x: Int, y: Int, width rectWidth: Int, height rectHeight: Int) {
        data.withUnsafeBytes { source in
            pixels.withUnsafeMutableBytes { dest in
                guard let src = source.baseAddress, let dst = dest.baseAddress else { return }
                for row in 0..<rectHeight {
                    let destY = y + row
                    guard destY >= 0, destY < height else { continue }
                    let destOffset = ((destY * width) + x) * 4
                    let srcOffset = row * rectWidth * 4
                    let copyWidth = min(rectWidth, width - x)
                    guard copyWidth > 0, destOffset >= 0 else { continue }
                    memcpy(dst.advanced(by: destOffset), src.advanced(by: srcOffset), copyWidth * 4)
                }
            }
        }
    }

    private func publishFrame() {
        let size = CGSize(width: width, height: height)
        pixels.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            let data = Data(bytes: base, count: width * height * 4)
            guard let provider = CGDataProvider(data: data as CFData) else { return }
            let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
            if let image {
                onFrame?(image, size)
            }
        }
    }

    private func skipColourMap() {
        guard readByte() != nil, readU16() != nil, let count = readU16() else { return }
        _ = readExact(Int(count) * 6)
    }

    private func skipServerCutText() {
        guard readExact(3) != nil, let length = readU32() else { return }
        _ = readExact(Int(length))
    }

    private func readByte() -> UInt8? {
        readExact(1)?.first
    }

    private func readU16() -> UInt16? {
        guard let data = readExact(2) else { return nil }
        return UInt16(data[0]) << 8 | UInt16(data[1])
    }

    private func readU32() -> UInt32? {
        guard let data = readExact(4) else { return nil }
        return (UInt32(data[0]) << 24) | (UInt32(data[1]) << 16) | (UInt32(data[2]) << 8) | UInt32(data[3])
    }

    private func readExact(_ count: Int) -> Data? {
        guard count >= 0 else { return nil }
        if count == 0 { return Data() }
        var data = Data(count: count)
        var got = 0
        while got < count {
            let n = data.withUnsafeMutableBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return -1 }
                return recv(fd, base.advanced(by: got), count - got, 0)
            }
            if n <= 0 { return nil }
            got += n
        }
        return data
    }

    private func writeAll(_ data: inout Data) {
        data.withUnsafeBytes { buffer in
            guard var pointer = buffer.baseAddress else { return }
            var left = buffer.count
            while left > 0 {
                let n = send(fd, pointer, left, 0)
                if n <= 0 { return }
                pointer = pointer.advanced(by: n)
                left -= n
            }
        }
    }

    private func writeAllString(_ text: String) {
        var data = Data(text.utf8)
        writeAll(&data)
    }
}
