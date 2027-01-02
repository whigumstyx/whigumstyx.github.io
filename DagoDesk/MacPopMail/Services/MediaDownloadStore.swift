import AppKit
import Foundation
import UniformTypeIdentifiers

/// Whether a download is saved as audio, video, or an image.
enum MediaDownloadKind: String, CaseIterable, Identifiable {
    case audio
    case video
    case image

    var id: String { rawValue }

    /// Audio and video appear on the Download tab. Images use the Photo Image Downloads column.
    static var downloadTabCases: [MediaDownloadKind] { [.audio, .video] }

    var title: String {
        switch self {
        case .audio: return "Audio"
        case .video: return "Video"
        case .image: return "Image"
        }
    }

    var folderBookmarkKey: String { "dagodesk.download.\(rawValue).folderBookmark" }
    var folderPathKey: String { "dagodesk.download.\(rawValue).folderPath" }
    var sidebarOpenKey: String { "dagodesk.download.sidebar.\(rawValue).open" }
    var sidebarWidthKey: String { "dagodesk.download.sidebar.\(rawValue).width" }
    var sidebarSelectedKey: String { "dagodesk.download.sidebar.\(rawValue).selected" }
    var sidebarTitleKey: String { "dagodesk.download.sidebar.\(rawValue).title" }

    var defaultFolderName: String {
        switch self {
        case .audio: return "DagoDesk Audio"
        case .video: return "DagoDesk Video"
        case .image: return "DagoDesk Images"
        }
    }

    /// Audio, video, and image each start with their own left sidebar. All start open so a new download is visible.
    var sidebarStartsOpen: Bool { true }

    var fileExtensions: Set<String> {
        switch self {
        case .audio, .video:
            return [
                "mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "flac", "ogg", "opus", "wma",
                "mp4", "m4v", "mov", "avi", "mkv", "webm", "mpeg", "mpg"
            ]
        case .image:
            return ["png", "jpg", "jpeg", "gif", "tif", "tiff", "bmp", "heic", "heif", "webp", "ico", "ddphoto"]
        }
    }

    func lists(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if fileExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        switch self {
        case .audio, .video:
            return type.conforms(to: .audio)
                || type.conforms(to: .movie)
                || type.conforms(to: .audiovisualContent)
        case .image:
            return type.conforms(to: .image)
        }
    }
}

/// One finished download, kept in the short recent list.
struct MediaDownloadRecord: Codable, Identifiable, Hashable {
    var id: UUID
    var kind: String
    var source: String
    var fileName: String
    var path: String
    var finishedAt: Date
    var error: String?

    var fileURL: URL { URL(fileURLWithPath: path) }
    var succeeded: Bool { error == nil }
}

/// Remembered audio, video, and image download folders, recent downloads, and the files in each folder.
@MainActor
final class MediaDownloadStore: ObservableObject {
    static let shared = MediaDownloadStore()

    @Published private(set) var audioFolder: URL
    @Published private(set) var videoFolder: URL
    @Published private(set) var imageFolder: URL
    @Published private(set) var audioFiles: [URL] = []
    @Published private(set) var videoFiles: [URL] = []
    @Published private(set) var imageFiles: [URL] = []
    @Published private(set) var recents: [MediaDownloadRecord] = []
    @Published private(set) var folderError: String?

    private var accessed: [MediaDownloadKind: URL] = [:]
    private let recentsKey = "dagodesk.download.recents"
    private let recentsLimit = 12

    private init() {
        audioFolder = URL(fileURLWithPath: NSTemporaryDirectory())
        videoFolder = URL(fileURLWithPath: NSTemporaryDirectory())
        imageFolder = URL(fileURLWithPath: NSTemporaryDirectory())
        restoreFolders()
        recents = loadRecents()
        refreshListings()
    }

    func folder(for kind: MediaDownloadKind) -> URL {
        switch kind {
        case .audio: return audioFolder
        case .video: return videoFolder
        case .image: return imageFolder
        }
    }

    func files(for kind: MediaDownloadKind) -> [URL] {
        switch kind {
        case .audio: return audioFiles
        case .video: return videoFiles
        case .image: return imageFiles
        }
    }

    func restoreFolders() {
        audioFolder = restoreFolder(for: .audio)
        videoFolder = restoreFolder(for: .video)
        imageFolder = restoreFolder(for: .image)
        refreshListings()
    }

    func chooseFolder(for kind: MediaDownloadKind) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder(for: kind)
        panel.prompt = "Choose"
        panel.message = "Choose the folder for downloaded \(kind.title.lowercased()) files"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        remember(url, for: kind)
        setFolder(url, for: kind)
        refreshListings()
    }

    /// Holds security-scoped access while a download writes into the remembered folder.
    func accessFolder(for kind: MediaDownloadKind) -> URL {
        let url = folder(for: kind)
        _ = url.startAccessingSecurityScopedResource()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func uniqueDestination(in folder: URL, preferredName: String) -> URL {
        let cleaned = Self.sanitizedFileName(preferredName)
        let base = (cleaned as NSString).deletingPathExtension
        let ext = (cleaned as NSString).pathExtension
        var candidate = folder.appendingPathComponent(cleaned)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = folder.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    func recordSuccess(kind: MediaDownloadKind, source: String, file: URL) {
        let record = MediaDownloadRecord(
            id: UUID(),
            kind: kind.rawValue,
            source: source,
            fileName: file.lastPathComponent,
            path: file.path,
            finishedAt: Date(),
            error: nil
        )
        prepend(record)
        refreshListings()
        NotificationCenter.default.post(name: .dagoDeskMediaDownloadsChanged, object: nil)
    }

    func recordFailure(kind: MediaDownloadKind, source: String, message: String) {
        let record = MediaDownloadRecord(
            id: UUID(),
            kind: kind.rawValue,
            source: source,
            fileName: "",
            path: "",
            finishedAt: Date(),
            error: message
        )
        prepend(record)
    }

    func refreshListings() {
        audioFiles = listing(in: audioFolder, kind: .audio)
        videoFiles = listing(in: videoFolder, kind: .video)
        imageFiles = listing(in: imageFolder, kind: .image)
    }

    private func prepend(_ record: MediaDownloadRecord) {
        recents.insert(record, at: 0)
        if recents.count > recentsLimit {
            recents = Array(recents.prefix(recentsLimit))
        }
        saveRecents()
    }

    private func restoreFolder(for kind: MediaDownloadKind) -> URL {
        if let data = UserDefaults.standard.data(forKey: kind.folderBookmarkKey) {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                beginAccess(url, for: kind)
                if stale { remember(url, for: kind) }
                return url
            }
        }
        if let path = UserDefaults.standard.string(forKey: kind.folderPathKey), !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) {
                beginAccess(url, for: kind)
                return url
            }
        }
        let created = makeDefaultFolder(for: kind)
        remember(created, for: kind)
        beginAccess(created, for: kind)
        return created
    }

    private func makeDefaultFolder(for kind: MediaDownloadKind) -> URL {
        let files = FileManager.default
        let preferredParent: URL?
        switch kind {
        case .audio:
            preferredParent = files.urls(for: .musicDirectory, in: .userDomainMask).first
        case .video:
            preferredParent = files.urls(for: .moviesDirectory, in: .userDomainMask).first
        case .image:
            preferredParent = files.urls(for: .picturesDirectory, in: .userDomainMask).first
        }
        if let preferredParent {
            let folder = preferredParent.appendingPathComponent(kind.defaultFolderName, isDirectory: true)
            if (try? files.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
               files.isWritableFile(atPath: folder.path) {
                return folder
            }
        }
        let downloads = files.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads", isDirectory: true)
        let folder = downloads.appendingPathComponent(kind.defaultFolderName, isDirectory: true)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func remember(_ url: URL, for kind: MediaDownloadKind) {
        UserDefaults.standard.set(url.path, forKey: kind.folderPathKey)
        if let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(data, forKey: kind.folderBookmarkKey)
        }
    }

    private func setFolder(_ url: URL, for kind: MediaDownloadKind) {
        beginAccess(url, for: kind)
        switch kind {
        case .audio: audioFolder = url
        case .video: videoFolder = url
        case .image: imageFolder = url
        }
        folderError = nil
    }

    private func beginAccess(_ url: URL, for kind: MediaDownloadKind) {
        if let previous = accessed[kind], previous != url {
            previous.stopAccessingSecurityScopedResource()
        }
        if url.startAccessingSecurityScopedResource() {
            accessed[kind] = url
        } else {
            accessed[kind] = nil
        }
    }

    private func listing(in folder: URL, kind: MediaDownloadKind) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isHiddenKey, .contentModificationDateKey]
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return items.filter { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true, values?.isHidden != true else { return false }
            return kind.lists(url)
        }
        .sorted { lhs, rhs in
            let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if left != right { return left > right }
            return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
        }
    }

    private func loadRecents() -> [MediaDownloadRecord] {
        guard let data = UserDefaults.standard.data(forKey: recentsKey),
              let decoded = try? JSONDecoder().decode([MediaDownloadRecord].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveRecents() {
        if let data = try? JSONEncoder().encode(recents) {
            UserDefaults.standard.set(data, forKey: recentsKey)
        }
    }

    nonisolated static func sanitizedFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = trimmed.components(separatedBy: invalid).joined(separator: "-")
        let collapsed = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let name = collapsed.isEmpty ? "download" : collapsed
        return String(name.prefix(180))
    }
}
