import Darwin
import Foundation

/// Locates QEMU on this Mac, matching the Ubuntu architecture this machine can boot.
enum UbuntuGuestArchitecture: String, Codable {
    case arm64
    case x86_64

    static var current: UbuntuGuestArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x86_64
        #endif
    }

    var qemuSystemName: String {
        switch self {
        case .arm64: return "qemu-system-aarch64"
        case .x86_64: return "qemu-system-x86_64"
        }
    }

    var ubuntuISOFileName: String {
        switch self {
        case .arm64: return "ubuntu-26.04.1-desktop-arm64.iso"
        case .x86_64: return "ubuntu-26.04.1-desktop-amd64.iso"
        }
    }

    var ubuntuISOURL: URL {
        switch self {
        case .arm64:
            // ubuntu.com's ARM desktop button points here. releases.ubuntu.com only publishes AMD64 desktop images.
            return URL(string: "https://cdimage.ubuntu.com/ubuntu/releases/26.04/release/ubuntu-26.04.1-desktop-arm64.iso")!
        case .x86_64:
            return URL(string: "https://releases.ubuntu.com/26.04.1/ubuntu-26.04.1-desktop-amd64.iso")!
        }
    }

    var ubuntuISOSHA256: String {
        switch self {
        case .arm64: return "c54d196489d3c867975fb3bbb72ca52ec2e137456e305481f81096304e4d2517"
        case .x86_64: return "601e30fbf5d97759367c632e2c33630665039b7e2158fd068403da3ccf1bda1f"
        }
    }

    var displayName: String {
        switch self {
        case .arm64: return "ARM64"
        case .x86_64: return "Intel 64-bit"
        }
    }
}

struct UbuntuQEMUInstallation {
    var systemBinary: URL
    var imgBinary: URL
    var dataDirectory: URL
    var firmwareCode: URL
    var firmwareVarsTemplate: URL
    var usedHypervisor: Bool
    var stagedForSandbox: Bool
}

enum UbuntuQEMURuntimeError: LocalizedError {
    case missingQEMU
    case missingFirmware
    case stagingFailed(String)
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingQEMU:
            return "QEMU is not installed. Install it with Homebrew: brew install qemu"
        case .missingFirmware:
            return "QEMU is installed, but its UEFI firmware files are missing. Reinstall QEMU with Homebrew: brew install qemu"
        case .stagingFailed(let detail):
            return "DagoDesk could not prepare QEMU for the sandboxed app. \(detail)"
        case .launchFailed(let detail):
            return detail
        }
    }
}

enum UbuntuQEMURuntime {
    private static let locateLock = NSLock()

    static var isSandboxed: Bool {
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil {
            return true
        }
        return FileManager.default.homeDirectoryForCurrentUser.path.contains("/Library/Containers/")
    }

    static var hypervisorAvailable: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let result = sysctlbyname("kern.hv_support", &value, &size, nil, 0)
        return result == 0 && value == 1
    }

    static func ubuntuRoot() -> URL {
        let root = DagoDeskStorage.applicationSupportRoot().appendingPathComponent("Ubuntu", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func locate() throws -> UbuntuQEMUInstallation {
        locateLock.lock()
        defer { locateLock.unlock() }
        let arch = UbuntuGuestArchitecture.current
        if let staged = stagedInstallation(arch: arch), stagedLibrariesReady(staged) {
            return staged
        }
        guard let found = findHomebrewOrPath(arch: arch) else {
            throw UbuntuQEMURuntimeError.missingQEMU
        }
        // DagoDesk is sandboxed, so QEMU is copied into Application Support and launched from there.
        return try stage(found, arch: arch)
    }

    static func stagedRoot() -> URL {
        ubuntuRoot().appendingPathComponent("QEMUReady", isDirectory: true)
    }

    private static func stagedLibrariesReady(_ staged: UbuntuQEMUInstallation) -> Bool {
        let lib = staged.systemBinary.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib")
        let libs = (try? FileManager.default.contentsOfDirectory(atPath: lib.path)) ?? []
        guard !libs.isEmpty else { return false }
        return dylibs(of: staged.systemBinary).contains { $0.hasPrefix("@loader_path/") }
    }

    static func findHomebrewOrPath(arch: UbuntuGuestArchitecture) -> UbuntuQEMUInstallation? {
        let names = arch.qemuSystemName
        var candidates: [URL] = []
        let prefixes = [
            "/opt/homebrew",
            "/usr/local",
            "/opt/homebrew/opt/qemu",
            "/usr/local/opt/qemu"
        ]
        for prefix in prefixes {
            candidates.append(URL(fileURLWithPath: prefix).appendingPathComponent("bin/\(names)"))
        }
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for folder in path.split(separator: ":") {
                candidates.append(URL(fileURLWithPath: String(folder)).appendingPathComponent(names))
            }
        }
        for binary in candidates {
            if FileManager.default.fileExists(atPath: binary.path),
               let install = installation(systemBinary: binary, arch: arch, staged: false) {
                return install
            }
        }
        return nil
    }

    private static func stagedInstallation(arch: UbuntuGuestArchitecture) -> UbuntuQEMUInstallation? {
        let binary = stagedRoot().appendingPathComponent("bin/\(arch.qemuSystemName)")
        guard FileManager.default.fileExists(atPath: binary.path) else { return nil }
        return installation(systemBinary: binary, arch: arch, staged: true)
    }

    private static func installation(systemBinary: URL, arch: UbuntuGuestArchitecture, staged: Bool) -> UbuntuQEMUInstallation? {
        let binDir = systemBinary.deletingLastPathComponent()
        let img = binDir.appendingPathComponent("qemu-img")
        guard FileManager.default.fileExists(atPath: img.path) else { return nil }
        let dataCandidates = [
            binDir.deletingLastPathComponent().appendingPathComponent("share/qemu", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/share/qemu", isDirectory: true),
            URL(fileURLWithPath: "/usr/local/share/qemu", isDirectory: true),
            URL(fileURLWithPath: "/opt/homebrew/opt/qemu/share/qemu", isDirectory: true)
        ]
        guard let data = dataCandidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            return nil
        }
        guard let firmware = firmwareFiles(in: data, arch: arch) else { return nil }
        return UbuntuQEMUInstallation(
            systemBinary: systemBinary,
            imgBinary: img,
            dataDirectory: data,
            firmwareCode: firmware.code,
            firmwareVarsTemplate: firmware.vars,
            usedHypervisor: hypervisorAvailable,
            stagedForSandbox: staged
        )
    }

    private static func firmwareFiles(in data: URL, arch: UbuntuGuestArchitecture) -> (code: URL, vars: URL)? {
        let files = (try? FileManager.default.contentsOfDirectory(at: data, includingPropertiesForKeys: nil)) ?? []
        let names = files.map(\.lastPathComponent)
        let codeNames: [String]
        let varsNames: [String]
        switch arch {
        case .arm64:
            codeNames = ["edk2-aarch64-code.fd", "QEMU_EFI.fd", "edk2-arm-code.fd"]
            varsNames = ["edk2-arm-vars.fd", "edk2-aarch64-vars.fd", "QEMU_VARS.fd"]
        case .x86_64:
            codeNames = ["edk2-x86_64-code.fd", "OVMF_CODE.fd", "OVMF_CODE_4M.fd"]
            varsNames = ["edk2-i386-vars.fd", "OVMF_VARS.fd", "OVMF_VARS_4M.fd", "edk2-x86_64-vars.fd"]
        }
        guard let codeName = codeNames.first(where: { names.contains($0) }) else { return nil }
        let varsName = varsNames.first(where: { names.contains($0) }) ?? codeName
        return (data.appendingPathComponent(codeName), data.appendingPathComponent(varsName))
    }

    private static func canExecute(_ url: URL) -> Bool {
        let process = Process()
        process.executableURL = url
        process.arguments = ["--version"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return false
        }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            return false
        }
        return process.terminationStatus == 0
    }

    /// Copies QEMU and its libraries into Application Support so the sandboxed app can launch them.
    private static func stage(_ source: UbuntuQEMUInstallation, arch: UbuntuGuestArchitecture) throws -> UbuntuQEMUInstallation {
        let root = stagedRoot()
        if filesExist(root) {
            try? FileManager.default.removeItem(at: root)
        }
        let binDir = root.appendingPathComponent("bin", isDirectory: true)
        let libDir = root.appendingPathComponent("lib", isDirectory: true)
        let shareDir = root.appendingPathComponent("share/qemu", isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: binDir, withIntermediateDirectories: true)
        try files.createDirectory(at: libDir, withIntermediateDirectories: true)
        try files.createDirectory(at: shareDir, withIntermediateDirectories: true)

        let stagedSystem = binDir.appendingPathComponent(arch.qemuSystemName)
        let stagedImg = binDir.appendingPathComponent("qemu-img")
        try copyReplacing(source.systemBinary, to: stagedSystem)
        try copyReplacing(source.imgBinary, to: stagedImg)
        try copyDirectoryContents(source.dataDirectory, to: shareDir)

        var copied: [String: URL] = [:]
        let systemLibs = dylibs(of: stagedSystem).filter { !$0.hasPrefix("/usr/lib/") && !$0.hasPrefix("/System/") }
        guard !systemLibs.isEmpty else {
            throw UbuntuQEMURuntimeError.stagingFailed("Could not read the QEMU library list.")
        }
        try relocateDependencies(of: stagedSystem, libDir: libDir, copied: &copied)
        try relocateDependencies(of: stagedImg, libDir: libDir, copied: &copied)
        try signMachO(in: root)
        stripQuarantine(in: root)

        guard let staged = installation(systemBinary: stagedSystem, arch: arch, staged: true) else {
            throw UbuntuQEMURuntimeError.stagingFailed("The copied QEMU files are incomplete.")
        }
        guard stagedLibrariesReady(staged) else {
            throw UbuntuQEMURuntimeError.stagingFailed("The copied QEMU libraries are incomplete.")
        }
        return staged
    }

    private static func filesExist(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private static func copyReplacing(_ source: URL, to destination: URL) throws {
        let files = FileManager.default
        let resolved = source.resolvingSymlinksInPath()
        if files.fileExists(atPath: destination.path) {
            try files.removeItem(at: destination)
        }
        // Write a new file so macOS does not keep the Homebrew quarantine flag.
        let data = try Data(contentsOf: resolved)
        try data.write(to: destination, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        stripQuarantine(destination)
    }

    private static func copyDirectoryContents(_ source: URL, to destination: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        let items = try files.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        for item in items {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            var isDirectory: ObjCBool = false
            files.fileExists(atPath: item.path, isDirectory: &isDirectory)
            if isDirectory.boolValue {
                try copyDirectoryContents(item, to: target)
            } else {
                if files.fileExists(atPath: target.path) {
                    try files.removeItem(at: target)
                }
                let data = try Data(contentsOf: item)
                try data.write(to: target, options: .atomic)
            }
        }
    }

    private static func relocateDependencies(of binary: URL, libDir: URL, copied: inout [String: URL]) throws {
        for dependency in dylibs(of: binary) {
            if dependency.hasPrefix("/usr/lib/") || dependency.hasPrefix("/System/") {
                continue
            }
            guard let resolved = resolveDylib(dependency, loader: binary) else {
                throw UbuntuQEMURuntimeError.stagingFailed("Missing QEMU library \(dependency).")
            }
            let name = resolved.lastPathComponent
            if copied[name] == nil {
                let dest = libDir.appendingPathComponent(name)
                try copyReplacing(resolved, to: dest)
                copied[name] = dest
                try relocateDependencies(of: dest, libDir: libDir, copied: &copied)
                try changeDylibID(dest, to: "@loader_path/\(name)")
            }
            let relative = binary.deletingLastPathComponent().lastPathComponent == "bin"
                ? "@loader_path/../lib/\(name)"
                : "@loader_path/\(name)"
            try changeLoadPath(binary, from: dependency, to: relative)
        }
    }

    private static func dylibs(of binary: URL) -> [String] {
        let parsed = machODylibs(of: binary)
        if !parsed.isEmpty { return parsed }
        guard let output = runTool("/usr/bin/otool", arguments: ["-L", binary.path]) else { return [] }
        var result: [String] = []
        for line in output.split(separator: "\n").dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let path = trimmed.split(separator: " ").first else { continue }
            result.append(String(path))
        }
        return result
    }

    /// Reads LC_LOAD_DYLIB names without launching otool, which the sandboxed app may not be able to run.
    private static func machODylibs(of binary: URL) -> [String] {
        guard let data = try? Data(contentsOf: binary, options: [.mappedIfSafe]), data.count > 32 else { return [] }
        let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
        let swap = magic == 0xCFFAEDFE || magic == 0xCEFAEDFE
        let is64 = magic == 0xFEEDFACF || magic == 0xCFFAEDFE
        guard magic == 0xFEEDFACF || magic == 0xCFFAEDFE || magic == 0xFEEDFACE || magic == 0xCEFAEDFE else { return [] }
        func u32(_ offset: Int) -> UInt32 {
            let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            return swap ? value.byteSwapped : value
        }
        let ncmds = Int(u32(16))
        var offset = is64 ? 32 : 28
        var names: [String] = []
        for _ in 0..<ncmds {
            guard offset + 8 <= data.count else { break }
            let cmd = u32(offset)
            let size = Int(u32(offset + 4))
            guard size >= 8, offset + size <= data.count else { break }
            // LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LOAD_UPWARD_DYLIB
            if cmd == 0xC || cmd == 0x18 || cmd == 0x1F || cmd == 0x23 || cmd == 0x80000018 || cmd == 0x8000001F {
                let nameOffset = Int(u32(offset + 8))
                let start = offset + nameOffset
                if start < offset + size, start < data.count {
                    let slice = data[start..<(offset + size)]
                    if let end = slice.firstIndex(of: 0),
                       let name = String(data: slice[..<end], encoding: .utf8),
                       !name.isEmpty {
                        names.append(name)
                    }
                }
            }
            offset += size
        }
        return names
    }

    private static func resolveDylib(_ name: String, loader: URL) -> URL? {
        if name.hasPrefix("/") {
            let url = URL(fileURLWithPath: name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        let loaderDir = loader.deletingLastPathComponent()
        if name.hasPrefix("@loader_path/") {
            let url = loaderDir.appendingPathComponent(String(name.dropFirst("@loader_path/".count)))
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        if name.hasPrefix("@executable_path/") {
            let url = loaderDir.appendingPathComponent(String(name.dropFirst("@executable_path/".count)))
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        let fileName = URL(fileURLWithPath: name.replacingOccurrences(of: "@rpath/", with: "")).lastPathComponent
        let search = [
            loaderDir,
            loaderDir.appendingPathComponent(".."),
            URL(fileURLWithPath: "/opt/homebrew/lib"),
            URL(fileURLWithPath: "/usr/local/lib"),
            URL(fileURLWithPath: "/opt/homebrew/opt/qemu/lib")
        ]
        for folder in search {
            let url = folder.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path) {
                return url.standardizedFileURL
            }
        }
        if let brewLibs = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "/opt/homebrew/opt"), includingPropertiesForKeys: nil) {
            for formula in brewLibs {
                let url = formula.appendingPathComponent("lib/\(fileName)")
                if FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            }
        }
        return nil
    }

    private static func changeDylibID(_ binary: URL, to id: String) throws {
        try replaceMachODylib(in: binary, matching: nil, replacement: id, idCommand: true)
    }

    private static func changeLoadPath(_ binary: URL, from: String, to: String) throws {
        try replaceMachODylib(in: binary, matching: from, replacement: to, idCommand: false)
    }

    /// Rewrites a dylib name in place. The sandboxed app cannot rely on install_name_tool.
    private static func replaceMachODylib(in binary: URL, matching old: String?, replacement: String, idCommand: Bool) throws {
        var data = try Data(contentsOf: binary)
        guard data.count > 32 else {
            throw UbuntuQEMURuntimeError.stagingFailed("Could not rewrite \(binary.lastPathComponent).")
        }
        let magic = data.withUnsafeBytes { $0.load(as: UInt32.self) }
        let swap = magic == 0xCFFAEDFE || magic == 0xCEFAEDFE
        let is64 = magic == 0xFEEDFACF || magic == 0xCFFAEDFE
        guard magic == 0xFEEDFACF || magic == 0xCFFAEDFE || magic == 0xFEEDFACE || magic == 0xCEFAEDFE else {
            throw UbuntuQEMURuntimeError.stagingFailed("Could not rewrite \(binary.lastPathComponent).")
        }
        func u32(_ offset: Int) -> UInt32 {
            let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            return swap ? value.byteSwapped : value
        }
        let ncmds = Int(u32(16))
        var offset = is64 ? 32 : 28
        var replaced = false
        let newBytes = Array(replacement.utf8) + [0]
        for _ in 0..<ncmds {
            guard offset + 8 <= data.count else { break }
            let cmd = u32(offset)
            let size = Int(u32(offset + 4))
            guard size >= 8, offset + size <= data.count else { break }
            let isID = cmd == 0xD
            let isLoad = cmd == 0xC || cmd == 0x18 || cmd == 0x1F || cmd == 0x23 || cmd == 0x80000018 || cmd == 0x8000001F
            if (idCommand && isID) || (!idCommand && isLoad) {
                let nameOffset = Int(u32(offset + 8))
                let start = offset + nameOffset
                if start < offset + size {
                    let slice = data[start..<(offset + size)]
                    let current: String
                    if let end = slice.firstIndex(of: 0) {
                        current = String(data: slice[..<end], encoding: .utf8) ?? ""
                    } else {
                        current = ""
                    }
                    if old == nil || current == old {
                        let slot = offset + size - start
                        guard newBytes.count <= slot else {
                            throw UbuntuQEMURuntimeError.stagingFailed("The rewritten library path is too long for \(binary.lastPathComponent).")
                        }
                        data.replaceSubrange(start..<(offset + size), with: newBytes + Array(repeating: 0, count: slot - newBytes.count))
                        replaced = true
                        if !idCommand { break }
                    }
                }
            }
            offset += size
        }
        guard replaced else {
            throw UbuntuQEMURuntimeError.stagingFailed("Could not rewrite a library path in \(binary.lastPathComponent).")
        }
        try data.write(to: binary, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
    }

    private static func stripQuarantine(in root: URL) {
        stripQuarantine(root)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in enumerator {
            stripQuarantine(url)
        }
    }

    private static func stripQuarantine(_ url: URL) {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return }
            _ = removexattr(path, "com.apple.quarantine", 0)
        }
        _ = runTool("/usr/bin/xattr", arguments: ["-d", "com.apple.quarantine", url.path])
    }

    private static func signMachO(in root: URL) throws {
        let folders = [
            root.appendingPathComponent("bin", isDirectory: true),
            root.appendingPathComponent("lib", isDirectory: true)
        ]
        for folder in folders {
            let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in items {
                _ = runTool("/usr/bin/codesign", arguments: ["--force", "--sign", "-", "--timestamp=none", url.path])
            }
        }
    }

    @discardableResult
    static func runTool(_ launchPath: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            guard process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
