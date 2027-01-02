import AppKit
import Darwin
import Foundation

/// Minimal RFB client for the local QEMU VNC server.
final class WindowsXPVncClient: @unchecked Sendable {
    struct Frame {
        var width: Int
        var height: Int
        var pixels: Data
    }

    var onFrame: ((Frame) -> Void)?
    var onDisconnect: ((String?) -> Void)?

    private var socketFD: Int32 = -1
    private var thread: Thread?
    private let lock = NSLock()
    private var running = false
    private var width = 0
    private var height = 0
    private var pixels = Data()
    private var bytesPerPixel = 4
    private var serverBigEndian = false
    private var redShift: UInt8 = 16
    private var greenShift: UInt8 = 8
    private var blueShift: UInt8 = 0
    private var redMax: UInt16 = 255
    private var greenMax: UInt16 = 255
    private var blueMax: UInt16 = 255

    func connect(host: String, port: UInt16, timeout: TimeInterval = 8) {
        disconnect()
        running = true
        let thread = Thread { [weak self] in
            self?.run(host: host, port: port, timeout: timeout)
        }
        thread.name = "WindowsXPVncClient"
        self.thread = thread
        thread.start()
    }

    func disconnect() {
        lock.lock()
        running = false
        let fd = socketFD
        socketFD = -1
        lock.unlock()
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }

    func sendPointer(x: Int, y: Int, buttons: UInt8) {
        var message = Data([5, buttons])
        message.append(contentsOf: u16(UInt16(clamping: x)))
        message.append(contentsOf: u16(UInt16(clamping: y)))
        write(message)
    }

    func sendKey(down: Bool, keysym: UInt32) {
        var message = Data([4, down ? 1 : 0, 0, 0])
        message.append(contentsOf: u32(keysym))
        write(message)
    }

    private func run(host: String, port: UInt16, timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        var fd: Int32 = -1
        while running, Date() < deadline {
            fd = openSocket(host: host, port: port)
            if fd >= 0 { break }
            Thread.sleep(forTimeInterval: 0.15)
        }
        guard running, fd >= 0 else {
            finish("Could not connect to the emulator display.")
            return
        }
        lock.lock()
        socketFD = fd
        lock.unlock()

        do {
            try handshake()
            try setPixelFormat()
            try setEncodings()
            try requestUpdate(incremental: false)
            while isRunning() {
                try readServerMessage()
            }
        } catch {
            if isRunning() {
                finish(error.localizedDescription)
            }
        }
    }

    private func handshake() throws {
        let version = try readExact(12)
        guard let text = String(data: version, encoding: .ascii), text.hasPrefix("RFB ") else {
            throw ClientError.message("The emulator display did not start a VNC session.")
        }
        try writeAll(Data("RFB 003.008\n".utf8))
        let count = try readExact(1)[0]
        if count == 0 {
            let reasonLength = Int(u32Value(try readExact(4)))
            let reason = String(data: try readExact(reasonLength), encoding: .utf8) ?? "VNC security failed."
            throw ClientError.message(reason)
        }
        let types = try readExact(Int(count))
        guard types.contains(1) else {
            throw ClientError.message("The emulator display requires VNC security that DagoDesk does not use.")
        }
        try writeAll(Data([1]))
        let result = u32Value(try readExact(4))
        if result != 0 {
            throw ClientError.message("The emulator display refused the VNC connection.")
        }
        try writeAll(Data([1]))
        let header = try readExact(24)
        width = Int(u16Value(header.subdata(in: 0..<2)))
        height = Int(u16Value(header.subdata(in: 2..<4)))
        applyPixelFormat(header.subdata(in: 4..<20))
        let nameLength = Int(u32Value(header.subdata(in: 20..<24)))
        _ = try readExact(nameLength)
        resetFramebuffer()
        publishFrame()
    }

    private func applyPixelFormat(_ format: Data) {
        bytesPerPixel = max(1, Int(format[0] / 8))
        serverBigEndian = format[2] != 0
        redMax = u16Value(format.subdata(in: 4..<6))
        greenMax = u16Value(format.subdata(in: 6..<8))
        blueMax = u16Value(format.subdata(in: 8..<10))
        redShift = format[10]
        greenShift = format[11]
        blueShift = format[12]
    }

    private func setPixelFormat() throws {
        var message = Data([0, 0, 0, 0])
        // 32-bit little-endian true color, matching the Mac framebuffer.
        message.append(contentsOf: [32, 24, 0, 1])
        message.append(contentsOf: u16(255))
        message.append(contentsOf: u16(255))
        message.append(contentsOf: u16(255))
        message.append(contentsOf: [16, 8, 0, 0, 0, 0])
        try writeAll(message)
        bytesPerPixel = 4
        serverBigEndian = false
        redMax = 255
        greenMax = 255
        blueMax = 255
        redShift = 16
        greenShift = 8
        blueShift = 0
        resetFramebuffer()
    }

    private func setEncodings() throws {
        let encodings: [Int32] = [0, 1, -223]
        var message = Data([2, 0])
        message.append(contentsOf: u16(UInt16(encodings.count)))
        for encoding in encodings {
            message.append(contentsOf: u32(UInt32(bitPattern: encoding)))
        }
        try writeAll(message)
    }

    private func requestUpdate(incremental: Bool) throws {
        var message = Data([3, incremental ? 1 : 0])
        message.append(contentsOf: u16(0))
        message.append(contentsOf: u16(0))
        message.append(contentsOf: u16(UInt16(clamping: width)))
        message.append(contentsOf: u16(UInt16(clamping: height)))
        try writeAll(message)
    }

    private func readServerMessage() throws {
        let type = try readExact(1)[0]
        switch type {
        case 0:
            _ = try readExact(1)
            let rectangles = Int(u16Value(try readExact(2)))
            for _ in 0..<rectangles {
                try readRectangle()
            }
            publishFrame()
            try requestUpdate(incremental: true)
        case 1:
            _ = try readExact(3)
            let colors = Int(u16Value(try readExact(2)))
            _ = try readExact(colors * 6)
        case 2:
            break
        case 3:
            _ = try readExact(3)
            let length = Int(u32Value(try readExact(4)))
            _ = try readExact(length)
        default:
            throw ClientError.message("The emulator display sent an unknown VNC message.")
        }
    }

    private func readRectangle() throws {
        let header = try readExact(12)
        let x = Int(u16Value(header.subdata(in: 0..<2)))
        let y = Int(u16Value(header.subdata(in: 2..<4)))
        let w = Int(u16Value(header.subdata(in: 4..<6)))
        let h = Int(u16Value(header.subdata(in: 6..<8)))
        let encoding = Int32(bitPattern: u32Value(header.subdata(in: 8..<12)))
        switch encoding {
        case 0:
            let raw = try readExact(w * h * bytesPerPixel)
            blitRaw(raw, x: x, y: y, width: w, height: h)
        case 1:
            let source = try readExact(4)
            let sx = Int(u16Value(source.subdata(in: 0..<2)))
            let sy = Int(u16Value(source.subdata(in: 2..<4)))
            copyRect(fromX: sx, fromY: sy, toX: x, toY: y, width: w, height: h)
        case -223:
            width = w
            height = h
            resetFramebuffer()
        default:
            throw ClientError.message("The emulator display used an unsupported VNC encoding.")
        }
    }

    private func blitRaw(_ raw: Data, x: Int, y: Int, width rectWidth: Int, height rectHeight: Int) {
        guard rectWidth > 0, rectHeight > 0 else { return }
        pixels.withUnsafeMutableBytes { dest in
            raw.withUnsafeBytes { src in
                guard let destBase = dest.baseAddress, let srcBase = src.baseAddress else { return }
                for row in 0..<rectHeight {
                    let destY = y + row
                    guard destY >= 0, destY < height else { continue }
                    for column in 0..<rectWidth {
                        let destX = x + column
                        guard destX >= 0, destX < width else { continue }
                        let srcOffset = (row * rectWidth + column) * bytesPerPixel
                        let pixel = decodePixel(srcBase.advanced(by: srcOffset))
                        let destOffset = (destY * width + destX) * 4
                        destBase.storeBytes(of: pixel.0, toByteOffset: destOffset, as: UInt8.self)
                        destBase.storeBytes(of: pixel.1, toByteOffset: destOffset + 1, as: UInt8.self)
                        destBase.storeBytes(of: pixel.2, toByteOffset: destOffset + 2, as: UInt8.self)
                        destBase.storeBytes(of: 255, toByteOffset: destOffset + 3, as: UInt8.self)
                    }
                }
            }
        }
    }

    private func decodePixel(_ pointer: UnsafeRawPointer) -> (UInt8, UInt8, UInt8) {
        var value: UInt32 = 0
        if bytesPerPixel == 4 {
            let raw = pointer.load(as: UInt32.self)
            value = serverBigEndian ? raw.bigEndian : raw.littleEndian
        } else if bytesPerPixel == 2 {
            let raw = pointer.load(as: UInt16.self)
            value = UInt32(serverBigEndian ? raw.bigEndian : raw.littleEndian)
        } else {
            value = UInt32(pointer.load(as: UInt8.self))
        }
        let red = scale((value >> UInt32(redShift)) & UInt32(redMax), max: redMax)
        let green = scale((value >> UInt32(greenShift)) & UInt32(greenMax), max: greenMax)
        let blue = scale((value >> UInt32(blueShift)) & UInt32(blueMax), max: blueMax)
        return (red, green, blue)
    }

    private func scale(_ value: UInt32, max: UInt16) -> UInt8 {
        guard max > 0 else { return 0 }
        return UInt8((value * 255) / UInt32(max))
    }

    private func copyRect(fromX: Int, fromY: Int, toX: Int, toY: Int, width rectWidth: Int, height rectHeight: Int) {
        var snapshot = Data(count: rectWidth * rectHeight * 4)
        pixels.withUnsafeBytes { src in
            snapshot.withUnsafeMutableBytes { dest in
                guard let srcBase = src.baseAddress, let destBase = dest.baseAddress else { return }
                for row in 0..<rectHeight {
                    let srcY = fromY + row
                    guard srcY >= 0, srcY < height else { continue }
                    let srcOffset = (srcY * width + fromX) * 4
                    let destOffset = row * rectWidth * 4
                    destBase.advanced(by: destOffset).copyMemory(from: srcBase.advanced(by: srcOffset), byteCount: rectWidth * 4)
                }
            }
        }
        blitRGBA(snapshot, x: toX, y: toY, width: rectWidth, height: rectHeight)
    }

    private func blitRGBA(_ raw: Data, x: Int, y: Int, width rectWidth: Int, height rectHeight: Int) {
        pixels.withUnsafeMutableBytes { dest in
            raw.withUnsafeBytes { src in
                guard let destBase = dest.baseAddress, let srcBase = src.baseAddress else { return }
                for row in 0..<rectHeight {
                    let destY = y + row
                    guard destY >= 0, destY < height else { continue }
                    let destOffset = (destY * width + x) * 4
                    let srcOffset = row * rectWidth * 4
                    destBase.advanced(by: destOffset).copyMemory(from: srcBase.advanced(by: srcOffset), byteCount: rectWidth * 4)
                }
            }
        }
    }

    private func resetFramebuffer() {
        pixels = Data(count: max(0, width * height * 4))
    }

    private func publishFrame() {
        let frame = Frame(width: width, height: height, pixels: pixels)
        DispatchQueue.main.async { [weak self] in
            self?.onFrame?(frame)
        }
    }

    private func finish(_ message: String?) {
        lock.lock()
        running = false
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onDisconnect?(message)
        }
    }

    private func isRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return running && socketFD >= 0
    }

    private func openSocket(host: String, port: UInt16) -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr(host))
        let connected = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected != 0 {
            Darwin.close(fd)
            return -1
        }
        return fd
    }

    private func readExact(_ count: Int) throws -> Data {
        var data = Data(count: count)
        var remaining = count
        var offset = 0
        while remaining > 0 {
            let fd = currentFD()
            guard fd >= 0 else { throw ClientError.message("The emulator display closed.") }
            let readCount = data.withUnsafeMutableBytes { buffer -> Int in
                Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), remaining)
            }
            if readCount <= 0 {
                throw ClientError.message("The emulator display closed.")
            }
            remaining -= readCount
            offset += readCount
        }
        return data
    }

    private func write(_ data: Data) {
        try? writeAll(data)
    }

    private func writeAll(_ data: Data) throws {
        let fd = currentFD()
        guard fd >= 0 else { throw ClientError.message("The emulator display closed.") }
        try data.withUnsafeBytes { buffer in
            var remaining = data.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), remaining)
                if written <= 0 {
                    throw ClientError.message("The emulator display closed.")
                }
                remaining -= written
                offset += written
            }
        }
    }

    private func currentFD() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return socketFD
    }

    private func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xff)]
    }

    private func u32(_ value: UInt32) -> [UInt8] {
        [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff)
        ]
    }

    private func u16Value(_ data: Data) -> UInt16 {
        data.withUnsafeBytes { $0.load(as: UInt16.self).bigEndian }
    }

    private func u32Value(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
    }

    private enum ClientError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self {
            case .message(let text): return text
            }
        }
    }
}

enum WindowsXPKeysym {
    static func from(event: NSEvent) -> UInt32? {
        if let special = special(event.keyCode) {
            return special
        }
        guard let chars = event.charactersIgnoringModifiers, let scalar = chars.unicodeScalars.first else {
            return nil
        }
        if scalar.value >= 0x20, scalar.value <= 0x7e {
            return scalar.value
        }
        if scalar.value > 0xff {
            return 0x01000000 + scalar.value
        }
        return scalar.value
    }

    private static func special(_ keyCode: UInt16) -> UInt32? {
        switch keyCode {
        case 36: return 0xff0d // Return
        case 48: return 0xff09 // Tab
        case 49: return 0x20 // Space
        case 51: return 0xff08 // Delete
        case 53: return 0xff1b // Escape
        case 117: return 0xffff // Forward delete
        case 123: return 0xff51 // Left
        case 124: return 0xff53 // Right
        case 125: return 0xff54 // Down
        case 126: return 0xff52 // Up
        case 115: return 0xff50 // Home
        case 119: return 0xff57 // End
        case 116: return 0xff55 // Page up
        case 121: return 0xff56 // Page down
        case 122: return 0xffbe // F1
        case 120: return 0xffbf
        case 99: return 0xffc0
        case 118: return 0xffc1
        case 96: return 0xffc2
        case 97: return 0xffc3
        case 98: return 0xffc4
        case 100: return 0xffc5
        case 101: return 0xffc6
        case 109: return 0xffc7
        case 103: return 0xffc8
        case 111: return 0xffc9
        case 105: return 0xffca // F12
        case 56: return 0xffe1 // Shift
        case 60: return 0xffe2
        case 59: return 0xffe3 // Control
        case 62: return 0xffe4
        case 58: return 0xffe9 // Option as Alt
        case 61: return 0xffea
        case 55: return 0xffe7 // Command as Super
        case 54: return 0xffe8
        case 57: return 0xffe5 // Caps lock
        default: return nil
        }
    }
}
