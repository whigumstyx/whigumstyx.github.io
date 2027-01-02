import Foundation

/// Paths and remembered files for the Windows XP guest. The user supplies the ISO.
enum WindowsXPEmulatorStore {
    static let isoBookmarkKey = "dagodesk.windowsxp.isoBookmark"
    static let isoNameKey = "dagodesk.windowsxp.isoName"
    static let diskReadyKey = "dagodesk.windowsxp.diskCreated"
    static let installedKey = "dagodesk.windowsxp.installed"

    static func supportDirectory() -> URL {
        let folder = DagoDeskStorage.applicationSupportRoot()
            .appendingPathComponent("WindowsXP", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func diskURL() -> URL {
        supportDirectory().appendingPathComponent("windows-xp.img")
    }

    static func storedISOURL() -> URL {
        supportDirectory().appendingPathComponent("install.iso")
    }

    static func diskExists() -> Bool {
        FileManager.default.fileExists(atPath: diskURL().path)
    }

    /// A sparse raw disk stays small until Windows writes to it.
    static func diskLooksInstalled() -> Bool {
        if UserDefaults.standard.bool(forKey: installedKey) { return true }
        guard diskExists() else { return false }
        let values = try? diskURL().resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
        let allocated = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0
        return allocated > 32 * 1024 * 1024
    }

    static func markInstalledIfNeeded() {
        if diskLooksInstalled() {
            UserDefaults.standard.set(true, forKey: installedKey)
        }
    }

    static func rememberedISOName() -> String? {
        if let name = UserDefaults.standard.string(forKey: isoNameKey), !name.isEmpty {
            return name
        }
        if FileManager.default.fileExists(atPath: storedISOURL().path) {
            return storedISOURL().lastPathComponent
        }
        return nil
    }

    static func rememberedISOURL() -> URL? {
        if let data = UserDefaults.standard.data(forKey: isoBookmarkKey) {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                return url
            }
        }
        let copied = storedISOURL()
        return FileManager.default.fileExists(atPath: copied.path) ? copied : nil
    }

    static func rememberISO(_ url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(bookmark, forKey: isoBookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: isoNameKey)

        let destination = storedISOURL()
        if url.standardizedFileURL != destination.standardizedFileURL {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: url, to: destination)
        }
    }

    static func createVirtualDisk(sizeBytes: UInt64 = 8 * 1024 * 1024 * 1024) throws {
        let disk = diskURL()
        if FileManager.default.fileExists(atPath: disk.path) {
            UserDefaults.standard.set(true, forKey: diskReadyKey)
            return
        }
        if let qemuImg = WindowsXPToolLocator.locate()?.qemuImg {
            let process = Process()
            process.executableURL = qemuImg
            process.arguments = ["create", "-f", "raw", disk.path, "\(sizeBytes)"]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0, FileManager.default.fileExists(atPath: disk.path) {
                UserDefaults.standard.set(true, forKey: diskReadyKey)
                return
            }
        }
        FileManager.default.createFile(atPath: disk.path, contents: nil)
        let handle = try FileHandle(forWritingTo: disk)
        try handle.truncate(atOffset: sizeBytes)
        try handle.close()
        UserDefaults.standard.set(true, forKey: diskReadyKey)
    }

    static func isoForLaunch() -> URL? {
        let copied = storedISOURL()
        if FileManager.default.fileExists(atPath: copied.path) {
            return copied
        }
        return rememberedISOURL()
    }
}
