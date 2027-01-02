import AppKit
import Darwin
import Foundation

/// Minimal RFB 3.8 client for the local QEMU VNC display.
final class Windows98VNCClient: @unchecked Sendable {
    var onFrame: ((CGImage) -> Void)?
    var onDisconnect: ((String?) -> Void)?

    private let queue = DispatchQueue(label: "dagodesk.windows98.vnc")
    private var fd: Int32 = -1
    private var running = false
    private var width = 0
    private var height = 0
    private var pixels = Data()
    private var incremental = false

    func connect(host: String, port: Int) {
        queue.async { [weak self] in
            self?.connectLocked(host: host, port: port)
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            self?.closeLocked(reason: nil)
        }
    }

    func sendPointer(x: Int, y: Int, buttons: UInt8) {
        queue.async { [weak self] in
            guard let self, self.running else { return }
            var packet = Data([5, buttons])
            packet.append(contentsOf: Self.u16(UInt16(clamping: x)))
            packet.append(contentsOf: Self.u16(UInt16(clamping: y)))
            self.writeAll(packet)
        }
    }

    func sendKey(keysym: UInt32, down: Bool) {
        queue.async { [weak self] in
            guard let self, self.running else { return }
            var packet = Data([4, down ? 1 : 0, 0, 0])
            packet.append(contentsOf: Self.u32(keysym))
            self.writeAll(packet)
        }
    }

    func requestFullFrame() {
        queue.async { [weak self] in
            self?.incremental = false
            self?.requestUpdate()
        }
    }

    private func connectLocked(host: String, port: Int) {
        closeLocked(reason: nil)
        var lastError = "Could not connect to the Windows 98 display."
        for _ in 0..<40 {
            if openSocket(host: host, port: port) {
                do {
                    try handshake()
                    running = true
                    incremental = false
                    requestUpdate()
                    readLoop()
                    return
                } catch {
                    lastError = error.localizedDescription
                    closeLocked(reason: nil)
                }
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        DispatchQueue.main.async { [weak self] in
            self?.onDisconnect?(lastError)
        }
    }

    private func openSocket(host: String, port: Int) -> Bool {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr(host))
        let connected = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddr in
                Darwin.connect(fd, sockAddr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected != 0 {
            close(fd)
            fd = -1
            return false
        }
        var timeout = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        return true
    }

    private func handshake() throws {
        let banner = try readExact(12)
        guard String(data: banner, encoding: .ascii)?.hasPrefix("RFB ") == true else {
            throw Windows98Error.message("The emulator display did not start.")
        }
        writeAll(Data("RFB 003.008\n".utf8))
        let count = try readExact(1)[0]
        if count == 0 {
            let reasonLength = Self.readU32(try readExact(4), at: 0)
            let reason = String(data: try readExact(Int(reasonLength)), encoding: .utf8) ?? "VNC security failed."
            throw Windows98Error.message(reason)
        }
        let types = try readExact(Int(count))
        guard types.contains(1) else {
            throw Windows98Error.message("The emulator display requires a VNC password.")
        }
        writeAll(Data([1]))
        let result = Self.readU32(try readExact(4), at: 0)
        guard result == 0 else {
            throw Windows98Error.message("The emulator display rejected the connection.")
        }
        writeAll(Data([1]))
        let header = try readExact(24)
        width = Int(Self.readU16(header, at: 0))
        height = Int(Self.readU16(header, at: 2))
        let nameLength = Int(Self.readU32(header, at: 20))
        _ = try readExact(nameLength)
        setPixelFormat()
        setEncodings()
        pixels = Data(count: max(width * height * 4, 4))
    }

    private func setPixelFormat() {
        var packet = Data([0, 0, 0, 0])
        packet.append(contentsOf: [32, 24, 0, 1])
        packet.append(contentsOf: Self.u16(255))
        packet.append(contentsOf: Self.u16(255))
        packet.append(contentsOf: Self.u16(255))
        packet.append(contentsOf: [16, 8, 0, 0, 0, 0])
        writeAll(packet)
    }

    private func setEncodings() {
        var packet = Data([2, 0])
        packet.append(contentsOf: Self.u16(3))
        packet.append(contentsOf: Self.i32(0))
        packet.append(contentsOf: Self.i32(1))
        packet.append(contentsOf: Self.i32(-223))
        writeAll(packet)
    }

    private func requestUpdate() {
        guard running, width > 0, height > 0 else { return }
        var packet = Data([3, incremental ? 1 : 0])
        packet.append(contentsOf: Self.u16(0))
        packet.append(contentsOf: Self.u16(0))
        packet.append(contentsOf: Self.u16(UInt16(width)))
        packet.append(contentsOf: Self.u16(UInt16(height)))
        writeAll(packet)
        incremental = true
    }

    private func readLoop() {
        while running {
            do {
                let type = try readExact(1)[0]
                switch type {
                case 0:
                    try readFramebufferUpdate()
                    publishFrame()
                    requestUpdate()
                case 1:
                    _ = try readExact(1)
                    let first = Self.readU16(try readExact(4), at: 2)
                    _ = first
                    let colors = Int(Self.readU16(try readExact(2), at: 0))
                    _ = try readExact(colors * 6)
                case 2:
                    break
                case 3:
                    _ = try readExact(3)
                    let length = Int(Self.readU32(try readExact(4), at: 0))
                    if length > 0 { _ = try readExact(length) }
                default:
                    throw Windows98Error.message("The emulator display sent an unknown message.")
                }
            } catch {
                if running {
                    closeLocked(reason: error.localizedDescription)
                }
                return
            }
        }
    }

    private func readFramebufferUpdate() throws {
        _ = try readExact(1)
        let rectangles = Int(Self.readU16(try readExact(2), at: 0))
        for _ in 0..<rectangles {
            let header = try readExact(12)
            let x = Int(Self.readU16(header, at: 0))
            let y = Int(Self.readU16(header, at: 2))
            let w = Int(Self.readU16(header, at: 4))
            let h = Int(Self.readU16(header, at: 6))
            let encoding = Self.readI32(header, at: 8)
            switch encoding {
            case 0:
                try readRaw(x: x, y: y, w: w, h: h)
            case 1:
                try readCopyRect(x: x, y: y, w: w, h: h)
            case -223:
                width = w
                height = h
                pixels = Data(count: max(width * height * 4, 4))
                incremental = false
            default:
                throw Windows98Error.message("The emulator display used an unsupported update.")
            }
        }
    }

    private func readRaw(x: Int, y: Int, w: Int, h: Int) throws {
        let raw = try readExact(w * h * 4)
        pixels.withUnsafeMutableBytes { destBytes in
            raw.withUnsafeBytes { srcBytes in
                guard let dest = destBytes.bindMemory(to: UInt8.self).baseAddress,
                      let src = srcBytes.bindMemory(to: UInt8.self).baseAddress else { return }
                for row in 0..<h {
                    let destY = y + row
                    guard destY >= 0, destY < height else { continue }
                    for col in 0..<w {
                        let destX = x + col
                        guard destX >= 0, destX < width else { continue }
                        let srcIndex = (row * w + col) * 4
                        let destIndex = (destY * width + destX) * 4
                        dest[destIndex] = src[srcIndex + 2]
                        dest[destIndex + 1] = src[srcIndex + 1]
                        dest[destIndex + 2] = src[srcIndex]
                        dest[destIndex + 3] = 255
                    }
                }
            }
        }
    }

    private func readCopyRect(x: Int, y: Int, w: Int, h: Int) throws {
        let body = try readExact(4)
        let srcX = Int(Self.readU16(body, at: 0))
        let srcY = Int(Self.readU16(body, at: 2))
        var copy = Data(count: w * h * 4)
        pixels.withUnsafeBytes { srcBytes in
            copy.withUnsafeMutableBytes { destBytes in
                guard let src = srcBytes.bindMemory(to: UInt8.self).baseAddress,
                      let dest = destBytes.bindMemory(to: UInt8.self).baseAddress else { return }
                for row in 0..<h {
                    for col in 0..<w {
                        let sx = srcX + col
                        let sy = srcY + row
                        guard sx >= 0, sy >= 0, sx < width, sy < height else { continue }
                        let si = (sy * width + sx) * 4
                        let di = (row * w + col) * 4
                        dest[di] = src[si]
                        dest[di + 1] = src[si + 1]
                        dest[di + 2] = src[si + 2]
                        dest[di + 3] = src[si + 3]
                    }
                }
            }
        }
        copy.withUnsafeBytes { srcBytes in
            pixels.withUnsafeMutableBytes { destBytes in
                guard let src = srcBytes.bindMemory(to: UInt8.self).baseAddress,
                      let dest = destBytes.bindMemory(to: UInt8.self).baseAddress else { return }
                for row in 0..<h {
                    let destY = y + row
                    guard destY >= 0, destY < height else { continue }
                    for col in 0..<w {
                        let destX = x + col
                        guard destX >= 0, destX < width else { continue }
                        let si = (row * w + col) * 4
                        let di = (destY * width + destX) * 4
                        dest[di] = src[si]
                        dest[di + 1] = src[si + 1]
                        dest[di + 2] = src[si + 2]
                        dest[di + 3] = src[si + 3]
                    }
                }
            }
        }
    }

    private func publishFrame() {
        guard width > 0, height > 0 else { return }
        let snapshot = pixels
        let w = width
        let h = height
        guard let image = Self.makeImage(pixels: snapshot, width: w, height: h) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onFrame?(image)
        }
    }

    private func closeLocked(reason: String?) {
        let wasRunning = running || fd >= 0
        running = false
        if fd >= 0 {
            close(fd)
            fd = -1
        }
        if wasRunning, let reason {
            DispatchQueue.main.async { [weak self] in
                self?.onDisconnect?(reason)
            }
        }
    }

    private func readExact(_ count: Int) throws -> Data {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let got = data.withUnsafeMutableBytes { buffer -> Int in
                guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return recv(fd, base + offset, count - offset, 0)
            }
            if got <= 0 {
                throw Windows98Error.message("The emulator display closed.")
            }
            offset += got
        }
        return data
    }

    private func writeAll(_ data: Data) {
        guard fd >= 0 else { return }
        data.withUnsafeBytes { buffer in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            while sent < data.count {
                let n = Darwin.send(fd, base + sent, data.count - sent, 0)
                if n <= 0 { return }
                sent += n
            }
        }
    }

    private static func makeImage(pixels: Data, width: Int, height: Int) -> CGImage? {
        let data = pixels as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    private static func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xff)]
    }

    private static func u32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
    }

    private static func i32(_ value: Int32) -> [UInt8] {
        u32(UInt32(bitPattern: value))
    }

    private static func readU16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
    }

    private static func readU32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset]) << 24 | UInt32(data[offset + 1]) << 16 | UInt32(data[offset + 2]) << 8 | UInt32(data[offset + 3])
    }

    private static func readI32(_ data: Data, at offset: Int) -> Int32 {
        Int32(bitPattern: readU32(data, at: offset))
    }
}

enum Windows98Keymap {
    static func keysym(for event: NSEvent) -> UInt32? {
        if let special = special[event.keyCode] {
            return special
        }
        guard let chars = event.charactersIgnoringModifiers, let scalar = chars.unicodeScalars.first else {
            return nil
        }
        if event.modifierFlags.contains(.shift), scalar.value >= 97, scalar.value <= 122 {
            return scalar.value - 32
        }
        return scalar.value
    }

    private static let special: [UInt16: UInt32] = [
        36: 0xff0d, 48: 0xff09, 49: 0x20, 51: 0xff08, 53: 0xff1b,
        117: 0xffff, 115: 0xff50, 119: 0xff57, 116: 0xff55, 121: 0xff56,
        123: 0xff51, 124: 0xff53, 125: 0xff54, 126: 0xff52,
        122: 0xffbe, 120: 0xffbf, 99: 0xffc0, 118: 0xffc1, 96: 0xffc2, 97: 0xffc3,
        98: 0xffc4, 100: 0xffc5, 101: 0xffc6, 109: 0xffc7, 103: 0xffc8, 111: 0xffc9,
        56: 0xffe1, 60: 0xffe2, 59: 0xffe3, 62: 0xffe4, 58: 0xffe9, 61: 0xffea,
        55: 0xffeb, 54: 0xffec
    ]
}
