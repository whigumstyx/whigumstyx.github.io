import AppKit
import Foundation

/// Minimal RFB 3.8 client used to show the QEMU screen inside DagoDesk.
final class UbuntuVNCClient: @unchecked Sendable {
    var onFrame: ((CGImage) -> Void)?
    var onStatus: ((String) -> Void)?

    private let queue = DispatchQueue(label: "dagodesk.ubuntu.vnc")
    private var input: InputStream?
    private var output: OutputStream?
    private var running = false
    private var width = 0
    private var height = 0
    private var pixels = Data()
    private var bytesPerPixel = 4

    func connect(port: UInt16) {
        queue.async { [weak self] in
            self?.run(port: port)
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            self?.running = false
            self?.input?.close()
            self?.output?.close()
            self?.input = nil
            self?.output = nil
        }
    }

    func sendPointer(x: Int, y: Int, buttons: UInt8) {
        queue.async { [weak self] in
            guard let self, self.running else { return }
            var packet = Data([5, buttons])
            packet.append(contentsOf: Self.u16(UInt16(clamping: x)))
            packet.append(contentsOf: Self.u16(UInt16(clamping: y)))
            self.write(packet)
        }
    }

    func sendKey(keysym: UInt32, down: Bool) {
        queue.async { [weak self] in
            guard let self, self.running else { return }
            var packet = Data([4, down ? 1 : 0, 0, 0])
            packet.append(contentsOf: Self.u32(keysym))
            self.write(packet)
        }
    }

    private func run(port: UInt16) {
        running = true
        var tries = 0
        while running && tries < 50 {
            if open(port: port) { break }
            tries += 1
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard running, input != nil else {
            onStatus?("Could not connect to the QEMU display.")
            return
        }
        do {
            try handshake()
            onStatus?("Display connected")
            while running {
                try readServerMessage()
            }
        } catch {
            if running {
                onStatus?("The emulator display closed.")
            }
        }
        running = false
        input?.close()
        output?.close()
    }

    private func open(port: UInt16) -> Bool {
        var readStream: Unmanaged<CFReadStream>?
        var writeStream: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(nil, "127.0.0.1" as CFString, UInt32(port), &readStream, &writeStream)
        guard let read = readStream?.takeRetainedValue(), let write = writeStream?.takeRetainedValue() else {
            return false
        }
        input = read
        output = write
        input?.open()
        output?.open()
        var waited = 0
        while waited < 20 {
            if input?.streamStatus == .open && output?.streamStatus == .open {
                return true
            }
            if input?.streamStatus == .error || output?.streamStatus == .error {
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
            waited += 1
        }
        input?.close()
        output?.close()
        input = nil
        output = nil
        return false
    }

    private func handshake() throws {
        let version = try readExact(12)
        guard String(data: version, encoding: .ascii)?.hasPrefix("RFB ") == true else {
            throw UbuntuQEMURuntimeError.launchFailed("QEMU did not start a VNC display.")
        }
        write(Data("RFB 003.008\n".utf8))
        let count = try readExact(1)[0]
        if count == 0 {
            throw UbuntuQEMURuntimeError.launchFailed("QEMU refused the VNC connection.")
        }
        let types = try readExact(Int(count))
        guard types.contains(1) else {
            throw UbuntuQEMURuntimeError.launchFailed("QEMU VNC requires a password this view does not use.")
        }
        write(Data([1]))
        let result = try readU32()
        guard result == 0 else {
            throw UbuntuQEMURuntimeError.launchFailed("QEMU VNC authentication failed.")
        }
        write(Data([1]))
        width = Int(try readU16())
        height = Int(try readU16())
        _ = try readExact(16)
        let nameLength = Int(try readU32())
        _ = try readExact(nameLength)
        setPixelFormat()
        setEncodings()
        pixels = Data(count: width * height * 4)
        requestUpdate(incremental: false)
    }

    private func setPixelFormat() {
        var packet = Data([0, 0, 0, 0])
        packet.append(contentsOf: [
            32, 24, 0, 1,
            0, 255, 0, 255, 0, 255,
            16, 8, 0,
            0, 0, 0
        ])
        write(packet)
        bytesPerPixel = 4
    }

    private func setEncodings() {
        var packet = Data([2, 0])
        packet.append(contentsOf: Self.u16(3))
        packet.append(contentsOf: Self.s32(0))
        packet.append(contentsOf: Self.s32(1))
        packet.append(contentsOf: Self.s32(-223))
        write(packet)
    }

    private func requestUpdate(incremental: Bool) {
        var packet = Data([3, incremental ? 1 : 0])
        packet.append(contentsOf: Self.u16(0))
        packet.append(contentsOf: Self.u16(0))
        packet.append(contentsOf: Self.u16(UInt16(clamping: width)))
        packet.append(contentsOf: Self.u16(UInt16(clamping: height)))
        write(packet)
    }

    private func readServerMessage() throws {
        let type = try readExact(1)[0]
        switch type {
        case 0:
            _ = try readExact(1)
            let rectangles = Int(try readU16())
            for _ in 0..<rectangles {
                try readRectangle()
            }
            publishFrame()
            requestUpdate(incremental: true)
        case 1:
            _ = try readExact(1)
            let colors = Int(try readU16())
            _ = try readExact(colors * 6)
        case 2:
            break
        case 3:
            _ = try readExact(3)
            let length = Int(try readU32())
            _ = try readExact(length)
        default:
            throw UbuntuQEMURuntimeError.launchFailed("Unexpected VNC message \(type).")
        }
    }

    private func readRectangle() throws {
        let x = Int(try readU16())
        let y = Int(try readU16())
        let w = Int(try readU16())
        let h = Int(try readU16())
        let encoding = try readS32()
        switch encoding {
        case 0:
            let raw = try readExact(w * h * bytesPerPixel)
            blit(raw, x: x, y: y, w: w, h: h)
        case 1:
            let srcX = Int(try readU16())
            let srcY = Int(try readU16())
            copyRect(fromX: srcX, fromY: srcY, toX: x, toY: y, w: w, h: h)
        case -223:
            width = w
            height = h
            pixels = Data(count: width * height * 4)
        default:
            throw UbuntuQEMURuntimeError.launchFailed("Unsupported VNC encoding \(encoding).")
        }
    }

    private func blit(_ raw: Data, x: Int, y: Int, w: Int, h: Int) {
        pixels.withUnsafeMutableBytes { dest in
            raw.withUnsafeBytes { src in
                guard let destBase = dest.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = src.bindMemory(to: UInt8.self).baseAddress else { return }
                for row in 0..<h {
                    let destOffset = ((y + row) * width + x) * 4
                    let srcOffset = row * w * 4
                    destBase.advanced(by: destOffset).update(from: srcBase.advanced(by: srcOffset), count: w * 4)
                }
            }
        }
    }

    private func copyRect(fromX: Int, fromY: Int, toX: Int, toY: Int, w: Int, h: Int) {
        var snapshot = Data(count: w * h * 4)
        snapshot.withUnsafeMutableBytes { dest in
            pixels.withUnsafeBytes { src in
                guard let destBase = dest.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = src.bindMemory(to: UInt8.self).baseAddress else { return }
                for row in 0..<h {
                    let srcOffset = ((fromY + row) * width + fromX) * 4
                    destBase.advanced(by: row * w * 4).update(from: srcBase.advanced(by: srcOffset), count: w * 4)
                }
            }
        }
        blit(snapshot, x: toX, y: toY, w: w, h: h)
    }

    private func publishFrame() {
        guard width > 0, height > 0 else { return }
        let data = pixels
        let imageWidth = width
        let imageHeight = height
        guard let provider = CGDataProvider(data: data as CFData) else { return }
        let image = CGImage(
            width: imageWidth,
            height: imageHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: imageWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
        if let image {
            DispatchQueue.main.async { [weak self] in
                self?.onFrame?(image)
            }
        }
    }

    private func readExact(_ count: Int) throws -> Data {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let read: Int = data.withUnsafeMutableBytes { buffer in
                guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return input?.read(base.advanced(by: offset), maxLength: count - offset) ?? -1
            }
            if read <= 0 {
                throw UbuntuQEMURuntimeError.launchFailed("The QEMU display connection ended.")
            }
            offset += read
        }
        return data
    }

    private func readU16() throws -> UInt16 {
        let data = try readExact(2)
        return UInt16(data[0]) << 8 | UInt16(data[1])
    }

    private func readU32() throws -> UInt32 {
        let data = try readExact(4)
        return UInt32(data[0]) << 24 | UInt32(data[1]) << 16 | UInt32(data[2]) << 8 | UInt32(data[3])
    }

    private func readS32() throws -> Int32 {
        Int32(bitPattern: try readU32())
    }

    private func write(_ data: Data) {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let written = output?.write(base.advanced(by: offset), maxLength: data.count - offset) ?? -1
                if written <= 0 { return }
                offset += written
            }
        }
    }

    private static func u16(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xff)]
    }

    private static func u32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
    }

    private static func s32(_ value: Int32) -> [UInt8] {
        u32(UInt32(bitPattern: value))
    }
}

enum UbuntuVNCKeysyms {
    static func keysym(for event: NSEvent) -> UInt32? {
        switch event.keyCode {
        case 36: return 0xff0d
        case 48: return 0xff09
        case 51: return 0xff08
        case 53: return 0xff1b
        case 123: return 0xff51
        case 124: return 0xff53
        case 125: return 0xff54
        case 126: return 0xff52
        case 117: return 0xffff
        case 115: return 0xff50
        case 119: return 0xff57
        case 116: return 0xff55
        case 121: return 0xff56
        case 122: return 0xffbe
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
        default:
            break
        }
        if event.modifierFlags.contains(.control), let chars = event.charactersIgnoringModifiers?.unicodeScalars.first {
            return UInt32(chars.value)
        }
        if let chars = event.characters?.unicodeScalars.first {
            return UInt32(chars.value)
        }
        return nil
    }
}
