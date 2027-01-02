import AppKit
import Foundation
import UniformTypeIdentifiers

/// Remembers the user-supplied Windows 98 media and the virtual disk in Application Support.
@MainActor
final class Windows98DiskStore: ObservableObject {
    static let mediaBookmarkKey = "dagodesk.windows98.mediaBookmark"
    static let mediaNameKey = "dagodesk.windows98.mediaName"
    static let mediaKindKey = "dagodesk.windows98.mediaKind"
    static let originalMediaPathKey = "dagodesk.windows98.originalMediaPath"

    @Published private(set) var mediaName: String?
    @Published private(set) var mediaKind: Windows98MediaKind?
    @Published private(set) var storedMediaURL: URL?
    @Published private(set) var diskURL: URL
    @Published private(set) var statusMessage: String?

    private var accessedOriginal: URL?

    init() {
        diskURL = Self.diskFileURL()
        restore()
    }

    var folderURL: URL {
        Self.folderURL()
    }

    var hasDisk: Bool {
        FileManager.default.fileExists(atPath: diskURL.path)
    }

    var diskLooksInstalled: Bool {
        hasDisk && Windows98QEMU.diskLooksInstalled(diskURL)
    }

    var hasMedia: Bool {
        if let storedMediaURL, FileManager.default.fileExists(atPath: storedMediaURL.path) {
            return true
        }
        return false
    }

    var missingMediaMessage: String {
        "No Windows 98 install media chosen. Choose a Windows 98 install ISO or disk image you already have. DagoDesk does not download Windows, and it does not include a product key."
    }

    var noDiskPrompt: String {
        "Start needs a Windows 98 disk. Choose a Windows 98 install ISO or disk image you already have so DagoDesk can create a virtual disk in its application support folder."
    }

    func restore() {
        diskURL = Self.diskFileURL()
        mediaName = UserDefaults.standard.string(forKey: Self.mediaNameKey)
        if let raw = UserDefaults.standard.string(forKey: Self.mediaKindKey) {
            mediaKind = Windows98MediaKind(rawValue: raw)
        }
        if let stored = Self.existingStoredMedia() {
            storedMediaURL = stored
        }
        restoreOriginalBookmark()
        refreshStatus()
    }

    func chooseMedia() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Self.mediaTypes
        panel.allowsOtherFileTypes = true
        panel.prompt = "Choose"
        panel.message = "Choose a Windows 98 install ISO or disk image you already have. DagoDesk does not download Windows."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try importMedia(from: url)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func importMedia(from url: URL) throws {
        stopAccessingOriginal()
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let kind = try Self.classify(url)
        let stored = folderURL.appendingPathComponent("media-\(url.lastPathComponent)")
        if FileManager.default.fileExists(atPath: stored.path) {
            try FileManager.default.removeItem(at: stored)
        }
        try FileManager.default.copyItem(at: url, to: stored)
        storedMediaURL = stored
        mediaName = url.lastPathComponent
        mediaKind = kind
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.mediaNameKey)
        UserDefaults.standard.set(kind.rawValue, forKey: Self.mediaKindKey)
        UserDefaults.standard.set(url.path, forKey: Self.originalMediaPathKey)
        if let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: Self.mediaBookmarkKey)
        }
        if kind == .hardDisk {
            guard let tools = Windows98QEMU.locateTools() else {
                throw Windows98Error.message(Windows98QEMU.missingToolMessage())
            }
            try Windows98QEMU.convertDisk(from: stored, to: diskURL, using: tools.image)
        } else if !hasDisk {
            try createDiskIfNeeded()
        }
        refreshStatus()
    }

    func createDiskIfNeeded() throws {
        guard let tools = Windows98QEMU.locateTools() else {
            throw Windows98Error.message(Windows98QEMU.missingToolMessage())
        }
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        try Windows98QEMU.createBlankDisk(at: diskURL, using: tools.image)
        diskURL = Self.diskFileURL()
        refreshStatus()
    }

    func refreshStatus() {
        if !hasDisk && !hasMedia {
            statusMessage = missingMediaMessage
        } else if !hasDisk {
            statusMessage = "Install media is ready. Start creates the virtual disk and boots the installer."
        } else if diskLooksInstalled {
            statusMessage = "Windows 98 disk is ready. Start boots the installed disk."
        } else if hasMedia {
            statusMessage = "Virtual disk is ready. Start boots the install media so Windows 98 can be installed onto that disk."
        } else {
            statusMessage = "A virtual disk is present. Choose install media if Windows 98 is not installed yet."
        }
    }

    private func restoreOriginalBookmark() {
        guard let data = UserDefaults.standard.data(forKey: Self.mediaBookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return }
        if url.startAccessingSecurityScopedResource() {
            accessedOriginal = url
        }
        if storedMediaURL == nil, FileManager.default.fileExists(atPath: url.path) {
            storedMediaURL = url
        }
    }

    private func stopAccessingOriginal() {
        accessedOriginal?.stopAccessingSecurityScopedResource()
        accessedOriginal = nil
    }

    static func folderURL() -> URL {
        DagoDeskStorage.applicationSupportRoot().appendingPathComponent("Windows98", isDirectory: true)
    }

    static func diskFileURL() -> URL {
        folderURL().appendingPathComponent("Windows98.qcow2")
    }

    static func existingStoredMedia() -> URL? {
        let folder = folderURL()
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.first { $0.lastPathComponent.hasPrefix("media-") }
    }

    /// Disk images and install media this emulator can open. Nothing is downloaded.
    static let mediaExtensions: Set<String> = [
        "iso", "img", "ima", "cue", "cdr", "toast",
        "qcow2", "qcow", "vhd", "vhdx", "vmdk", "vfd", "flp"
    ]

    static func classify(_ url: URL) throws -> Windows98MediaKind {
        let ext = url.pathExtension.lowercased()
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        if ["iso", "cdr", "toast", "cue"].contains(ext) {
            return .cdrom
        }
        if ["ima", "vfd", "flp"].contains(ext) || (ext == "img" && size > 0 && size <= 2_949_120) {
            return .floppy
        }
        if ["qcow2", "qcow", "vhd", "vhdx", "vmdk"].contains(ext) {
            return .hardDisk
        }
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if size > 32_768 {
                try? handle.seek(toOffset: 0x8001)
                if let marker = try? handle.read(upToCount: 5), String(data: marker, encoding: .ascii) == "CD001" {
                    return .cdrom
                }
            }
            try? handle.seek(toOffset: 0)
            if let magic = try? handle.read(upToCount: 4), magic == Data([0x51, 0x46, 0x49, 0xfb]) {
                return .hardDisk
            }
        }
        if ext == "img" {
            return size > 2_949_120 ? .cdrom : .floppy
        }
        throw Windows98Error.message("Choose a Windows 98 ISO, floppy image, or disk image.")
    }

    private static var mediaTypes: [UTType] {
        var types: [UTType] = [.diskImage, .data]
        for ext in ["iso", "img", "ima", "cue", "qcow2", "vhd", "vmdk"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        return types
    }
}
