import Darwin
import Foundation

/// Finds Homebrew QEMU and builds the Windows 98 machine. No Windows media is downloaded or bundled.
enum Windows98QEMU {
    static let systemBinaryName = "qemu-system-i386"
    static let imageBinaryName = "qemu-img"
    static let diskSize = "2G"
    static let memoryMegabytes = 256
    static let installedDiskByteThreshold: Int64 = 8_000_000

    struct Tools {
        var system: URL
        var image: URL
        var firmwareDirectory: URL?
    }

    static func locateTools() -> Tools? {
        guard let system = locateBinary(systemBinaryName),
              let image = locateBinary(imageBinaryName) else {
            return nil
        }
        return Tools(system: system, image: image, firmwareDirectory: firmwareDirectory(near: system))
    }

    static func missingToolMessage() -> String {
        "QEMU is not installed. Windows 98 needs \(systemBinaryName). Install it with Homebrew: brew install qemu"
    }

    static func locateBinary(_ name: String) -> URL? {
        var candidates: [URL] = [
            URL(fileURLWithPath: "/opt/homebrew/bin/\(name)"),
            URL(fileURLWithPath: "/usr/local/bin/\(name)"),
            URL(fileURLWithPath: "/opt/homebrew/opt/qemu/bin/\(name)"),
            URL(fileURLWithPath: "/usr/local/opt/qemu/bin/\(name)")
        ]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for folder in path.split(separator: ":") {
                candidates.append(URL(fileURLWithPath: String(folder)).appendingPathComponent(name))
            }
        }
        let files = FileManager.default
        for url in candidates {
            if files.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    static func firmwareDirectory(near binary: URL) -> URL? {
        let resolved = binary.resolvingSymlinksInPath()
        let candidates = [
            resolved.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("share/qemu"),
            URL(fileURLWithPath: "/opt/homebrew/share/qemu"),
            URL(fileURLWithPath: "/usr/local/share/qemu"),
            URL(fileURLWithPath: "/opt/homebrew/opt/qemu/share/qemu")
        ]
        for url in candidates where FileManager.default.fileExists(atPath: url.appendingPathComponent("bios.bin").path)
            || FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    static func createBlankDisk(at disk: URL, using imageTool: URL) throws {
        try FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: disk.path) {
            return
        }
        try run(imageTool, arguments: ["create", "-f", "qcow2", disk.path, diskSize])
    }

    static func convertDisk(from source: URL, to disk: URL, using imageTool: URL) throws {
        try FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: disk.path) {
            try FileManager.default.removeItem(at: disk)
        }
        try run(imageTool, arguments: ["convert", "-O", "qcow2", source.path, disk.path])
    }

    static func diskLooksInstalled(_ disk: URL) -> Bool {
        guard let values = try? disk.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return false
        }
        return Int64(size) >= installedDiskByteThreshold
    }

    static func arguments(
        tools: Tools,
        disk: URL,
        media: URL?,
        mediaKind: Windows98MediaKind?,
        bootFromMedia: Bool,
        vncDisplay: Int,
        qmpPort: Int
    ) -> [String] {
        var args: [String] = [
            "-name", "Windows 98",
            "-machine", "pc,hpet=off",
            "-cpu", "pentium2",
            "-m", "\(memoryMegabytes)",
            "-rtc", "base=localtime",
            "-vga", "cirrus",
            "-usb",
            "-device", "usb-tablet",
            "-netdev", "user,id=win98net",
            "-device", "rtl8139,netdev=win98net",
            "-drive", "file=\(disk.path),format=qcow2,if=ide,index=0,media=disk",
            "-display", "none",
            "-vnc", "127.0.0.1:\(vncDisplay)",
            "-qmp", "tcp:127.0.0.1:\(qmpPort),server,nowait",
            "-k", "en-us",
            "-monitor", "none"
        ]
        if let firmware = tools.firmwareDirectory {
            args.insert(contentsOf: ["-L", firmware.path], at: 0)
        }
        if let media, let mediaKind {
            switch mediaKind {
            case .cdrom:
                args.append(contentsOf: ["-drive", "file=\(media.path),media=cdrom,if=ide,index=2,readonly=on"])
            case .floppy:
                args.append(contentsOf: ["-drive", "file=\(media.path),if=floppy,index=0,format=raw,readonly=on"])
            case .hardDisk:
                break
            }
        }
        if bootFromMedia, let mediaKind {
            switch mediaKind {
            case .cdrom:
                args.append(contentsOf: ["-boot", "order=d"])
            case .floppy:
                args.append(contentsOf: ["-boot", "order=a"])
            case .hardDisk:
                args.append(contentsOf: ["-boot", "order=c"])
            }
        } else {
            args.append(contentsOf: ["-boot", "order=c"])
        }
        return args
    }

    static func pickVNCDisplay() -> Int? {
        for display in 21...89 {
            if tcpPortIsFree(5900 + display) {
                return display
            }
        }
        return nil
    }

    static func pickQMPPort() -> Int? {
        for port in 4446...4499 {
            if tcpPortIsFree(port) {
                return port
            }
        }
        return nil
    }

    static func tcpPortIsFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockAddr in
                bind(fd, sockAddr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return bound == 0
    }

    private static func run(_ tool: URL, arguments: [String]) throws {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let message = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "QEMU disk tool failed."
            throw Windows98Error.message(message)
        }
    }
}

enum Windows98MediaKind: String {
    case cdrom
    case floppy
    case hardDisk
}

enum Windows98Error: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}
