import CryptoKit
import Foundation

struct UbuntuPersistedState: Codable, Equatable {
    var isoFileName: String?
    var isoOriginalPath: String?
    var diskReady: Bool
    var installed: Bool
    var firmwareVarsReady: Bool
}

/// Remembers the Ubuntu ISO, virtual disk, and install state in Application Support.
final class UbuntuISOStore {
    static let shared = UbuntuISOStore()

    private let defaultsKey = "dagodesk.ubuntu.state"

    var root: URL { UbuntuQEMURuntime.ubuntuRoot() }

    var diskURL: URL { root.appendingPathComponent("ubuntu-disk.qcow2") }
    var firmwareVarsURL: URL { root.appendingPathComponent("efi-vars.fd") }
    var isoFolder: URL {
        let folder = root.appendingPathComponent("ISO", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func load() -> UbuntuPersistedState {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let state = try? JSONDecoder().decode(UbuntuPersistedState.self, from: data) {
            return reconciled(state)
        }
        let sidecar = root.appendingPathComponent("state.json")
        if let data = try? Data(contentsOf: sidecar),
           let state = try? JSONDecoder().decode(UbuntuPersistedState.self, from: data) {
            return reconciled(state)
        }
        return reconciled(UbuntuPersistedState(isoFileName: nil, isoOriginalPath: nil, diskReady: false, installed: false, firmwareVarsReady: false))
    }

    func save(_ state: UbuntuPersistedState) {
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        let sidecar = root.appendingPathComponent("state.json")
        try? JSONEncoder().encode(state).write(to: sidecar, options: .atomic)
    }

    func isoURL(from state: UbuntuPersistedState) -> URL? {
        guard let name = state.isoFileName else { return nil }
        let url = isoFolder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func rememberISO(copiedFrom source: URL) throws -> UbuntuPersistedState {
        let accessed = source.startAccessingSecurityScopedResource()
        defer {
            if accessed { source.stopAccessingSecurityScopedResource() }
        }
        let destination = isoFolder.appendingPathComponent(source.lastPathComponent)
        if source.standardizedFileURL != destination.standardizedFileURL {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: source, to: destination)
        }
        var state = load()
        state.isoFileName = destination.lastPathComponent
        state.isoOriginalPath = source.path
        save(state)
        return state
    }

    func ensureDisk(using qemu: UbuntuQEMUInstallation) throws {
        if FileManager.default.fileExists(atPath: diskURL.path) {
            var state = load()
            state.diskReady = true
            save(state)
            return
        }
        let output = UbuntuQEMURuntime.runTool(qemu.imgBinary.path, arguments: [
            "create", "-f", "qcow2", diskURL.path, "40G"
        ])
        guard FileManager.default.fileExists(atPath: diskURL.path) else {
            throw UbuntuQEMURuntimeError.launchFailed(output ?? "Could not create the Ubuntu virtual disk.")
        }
        var state = load()
        state.diskReady = true
        save(state)
    }

    func ensureFirmwareVars(from qemu: UbuntuQEMUInstallation) throws {
        if FileManager.default.fileExists(atPath: firmwareVarsURL.path) {
            var state = load()
            state.firmwareVarsReady = true
            save(state)
            return
        }
        try FileManager.default.copyItem(at: qemu.firmwareVarsTemplate, to: firmwareVarsURL)
        var state = load()
        state.firmwareVarsReady = true
        save(state)
    }

    func markInstalledIfDiskGrew() {
        var state = load()
        guard !state.installed else { return }
        let size = (try? FileManager.default.attributesOfItem(atPath: diskURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        if size > 1_500_000_000 {
            state.installed = true
            save(state)
        }
    }

    func setInstalled(_ installed: Bool) {
        var state = load()
        state.installed = installed
        save(state)
    }

    func allocatedDiskBytes() -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: diskURL.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    func verifyOfficialChecksum(of file: URL, expected: String) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        if digest != expected.lowercased() {
            throw UbuntuQEMURuntimeError.launchFailed("The downloaded Ubuntu ISO did not match Canonical’s SHA-256 checksum.")
        }
    }

    private func reconciled(_ state: UbuntuPersistedState) -> UbuntuPersistedState {
        var next = state
        next.diskReady = FileManager.default.fileExists(atPath: diskURL.path)
        next.firmwareVarsReady = FileManager.default.fileExists(atPath: firmwareVarsURL.path)
        if let name = next.isoFileName {
            let url = isoFolder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                next.isoFileName = nil
            }
        }
        if next.installed && !next.diskReady {
            next.installed = false
        }
        return next
    }
}

enum UbuntuOfficialISO {
    static let allowedHosts: Set<String> = [
        "ubuntu.com",
        "www.ubuntu.com",
        "releases.ubuntu.com",
        "cdimage.ubuntu.com"
    ]

    static func isOfficial(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return allowedHosts.contains(host)
    }
}
