import AppKit
import Combine
import Foundation

enum SavedWebsiteFormat: String, CaseIterable, Identifiable {
    case webArchive = "webArchive"
    case html = "html"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .webArchive: return "Web Archive (.webarchive)"
        case .html: return "HTML (.html)"
        }
    }

    var pageFileName: String {
        switch self {
        case .webArchive: return "page.webarchive"
        case .html: return "index.html"
        }
    }
}

enum SavedWebsiteSort: String, CaseIterable, Identifiable {
    case name
    case dateCopied

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "Name"
        case .dateCopied: return "Date copied"
        }
    }
}

struct SavedWebsiteRecord: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var urlString: String
    /// Folder name relative to the configured save root (named after the page).
    var folderName: String
    /// File name inside `folderName` (e.g. `index.html` / `page.webarchive`).
    /// Legacy flat saves may store a bare file name with empty `folderName`.
    var fileName: String
    var savedAt: Date
    var formatRaw: String

    init(
        id: UUID = UUID(),
        title: String,
        urlString: String,
        folderName: String,
        fileName: String,
        savedAt: Date = Date(),
        format: SavedWebsiteFormat
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.folderName = folderName
        self.fileName = fileName
        self.savedAt = savedAt
        self.formatRaw = format.rawValue
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, urlString, folderName, fileName, savedAt, formatRaw
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        urlString = try c.decode(String.self, forKey: .urlString)
        fileName = try c.decode(String.self, forKey: .fileName)
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date()
        formatRaw = try c.decodeIfPresent(String.self, forKey: .formatRaw)
            ?? SavedWebsiteFormat.webArchive.rawValue
        // Legacy: single file at the save-root (`DuckDuckGo.html`) with no folder.
        if let folder = try c.decodeIfPresent(String.self, forKey: .folderName), !folder.isEmpty {
            folderName = folder
        } else if fileName.contains("/") {
            let parts = fileName.split(separator: "/", maxSplits: 1).map(String.init)
            folderName = parts.first ?? ""
            if parts.count > 1 {
                fileName = parts[1]
            }
        } else {
            folderName = ""
        }
    }

    var format: SavedWebsiteFormat {
        SavedWebsiteFormat(rawValue: formatRaw) ?? .webArchive
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if !folderName.isEmpty { return folderName }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
        return fileName
    }

    /// Relative path shown next to Open (the page folder, or legacy file name).
    var folderDisplayName: String {
        if !folderName.isEmpty { return folderName }
        return fileName
    }
}

/// Saves web pages into a user-chosen local folder (security-scoped bookmark).
@MainActor
final class SavedWebsitesStore: ObservableObject {
    static let shared = SavedWebsitesStore()

    @Published private(set) var records: [SavedWebsiteRecord] {
        didSet { persistRecords() }
    }

    @Published var preferredFormatRaw: String {
        didSet {
            UserDefaults.standard.set(preferredFormatRaw, forKey: Keys.format)
        }
    }

    @Published var sortRaw: String {
        didSet {
            UserDefaults.standard.set(sortRaw, forKey: Keys.sort)
        }
    }

    @Published private(set) var folderDisplayPath: String = ""
    @Published var lastStatusMessage: String?

    private var folderBookmark: Data? {
        didSet {
            UserDefaults.standard.set(folderBookmark, forKey: Keys.bookmark)
            refreshFolderDisplayPath()
        }
    }

    private enum Keys {
        static let records = "dagomail.savedWebsites.records"
        static let bookmark = "dagomail.savedWebsites.folderBookmark"
        static let format = "dagomail.savedWebsites.format"
        static let sort = "dagomail.savedWebsites.sort"
    }

    var preferredFormat: SavedWebsiteFormat {
        get { SavedWebsiteFormat(rawValue: preferredFormatRaw) ?? .webArchive }
        set { preferredFormatRaw = newValue.rawValue }
    }

    var sort: SavedWebsiteSort {
        get { SavedWebsiteSort(rawValue: sortRaw) ?? .dateCopied }
        set { sortRaw = newValue.rawValue }
    }

    var hasSaveFolder: Bool { folderBookmark != nil }

    var sortedRecords: [SavedWebsiteRecord] {
        switch sort {
        case .name:
            return records.sorted {
                $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending
            }
        case .dateCopied:
            return records.sorted { $0.savedAt > $1.savedAt }
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.records),
           let decoded = try? JSONDecoder().decode([SavedWebsiteRecord].self, from: data) {
            records = decoded
        } else {
            records = []
        }
        preferredFormatRaw =
            UserDefaults.standard.string(forKey: Keys.format)
            ?? SavedWebsiteFormat.webArchive.rawValue
        sortRaw =
            UserDefaults.standard.string(forKey: Keys.sort)
            ?? SavedWebsiteSort.dateCopied.rawValue
        folderBookmark = UserDefaults.standard.data(forKey: Keys.bookmark)
        refreshFolderDisplayPath()
    }

    /// Opens a folder picker and stores a security-scoped bookmark.
    @discardableResult
    func chooseSaveFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose a folder for saved websites."
        let result = panel.runModal()
        guard result == .OK, let url = panel.url else { return false }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            folderBookmark = bookmark
            lastStatusMessage = "Save folder set to \(url.path)"
            return true
        } catch {
            lastStatusMessage = "Could not remember folder: \(error.localizedDescription)"
            return false
        }
    }

    func clearSaveFolder() {
        folderBookmark = nil
        folderDisplayPath = ""
        lastStatusMessage = "Save folder cleared."
    }

    func revealSaveFolder() {
        guard let url = resolvedFolderURL(accessing: true) else {
            lastStatusMessage = "Choose a save folder first."
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        NSWorkspace.shared.open(url)
    }

    func reveal(_ record: SavedWebsiteRecord) {
        guard let root = resolvedFolderURL(accessing: true) else {
            lastStatusMessage = "Choose a save folder first."
            return
        }
        defer { root.stopAccessingSecurityScopedResource() }
        let target = pageDirectoryURL(for: record, in: root) ?? contentFileURL(for: record, in: root)
        if FileManager.default.fileExists(atPath: target.path) {
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } else {
            NSWorkspace.shared.open(root)
            lastStatusMessage = "File missing — opened the save folder."
        }
    }

    func remove(_ record: SavedWebsiteRecord, deleteFile: Bool = true) {
        if deleteFile, let root = resolvedFolderURL(accessing: true) {
            defer { root.stopAccessingSecurityScopedResource() }
            if let dir = pageDirectoryURL(for: record, in: root),
               !record.folderName.isEmpty {
                try? FileManager.default.removeItem(at: dir)
            } else {
                let fileURL = contentFileURL(for: record, in: root)
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
        records.removeAll { $0.id == record.id }
    }

    /// File URL for the saved page content, plus the directory WKWebView may read.
    /// Keeps security-scoped access alive until the next open or `stopAccessingSavedFolder()`.
    func localOpenURLs(for record: SavedWebsiteRecord) -> (fileURL: URL, readAccessURL: URL)? {
        stopAccessingSavedFolder()
        guard let root = resolvedFolderURL(accessing: true) else { return nil }
        let fileURL = contentFileURL(for: record, in: root)
        let readAccess: URL
        if let dir = pageDirectoryURL(for: record, in: root), !record.folderName.isEmpty {
            readAccess = dir
        } else {
            readAccess = root
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            root.stopAccessingSecurityScopedResource()
            lastStatusMessage = "Saved page file is missing."
            return nil
        }
        heldAccessRoot = root
        return (fileURL, readAccess)
    }

    private var heldAccessRoot: URL?

    func stopAccessingSavedFolder() {
        heldAccessRoot?.stopAccessingSecurityScopedResource()
        heldAccessRoot = nil
    }

    /// Ensures a save folder exists (prompts if needed), then writes `data` into a page-named folder.
    @discardableResult
    func savePage(
        title: String,
        urlString: String,
        data: Data,
        format: SavedWebsiteFormat? = nil,
        promptForFolderIfNeeded: Bool = true
    ) -> SavedWebsiteRecord? {
        if !hasSaveFolder {
            guard promptForFolderIfNeeded, chooseSaveFolder() else {
                lastStatusMessage = "Choose a save folder in Settings → Saved websites."
                return nil
            }
        }
        guard let root = resolvedFolderURL(accessing: true) else {
            lastStatusMessage = "Could not open the save folder."
            return nil
        }
        defer { root.stopAccessingSecurityScopedResource() }

        let format = format ?? preferredFormat
        let displayTitle = Self.preferredTitle(title, urlString: urlString)
        let folderName = uniqueFolderName(
            base: Self.sanitizedFileBaseName(title: displayTitle, urlString: urlString),
            in: root
        )
        let pageFolder = root.appendingPathComponent(folderName, isDirectory: true)
        let pageFileName = format.pageFileName
        let fileURL = pageFolder.appendingPathComponent(pageFileName)
        do {
            try FileManager.default.createDirectory(at: pageFolder, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            // Sidecar metadata so the list can recover after a reinstall.
            let meta: [String: String] = [
                "title": displayTitle,
                "url": urlString,
                "format": format.rawValue
            ]
            if let metaData = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]) {
                try? metaData.write(to: pageFolder.appendingPathComponent("info.json"), options: .atomic)
            }
        } catch {
            lastStatusMessage = "Save failed: \(error.localizedDescription)"
            return nil
        }

        let record = SavedWebsiteRecord(
            title: displayTitle,
            urlString: urlString,
            folderName: folderName,
            fileName: pageFileName,
            format: format
        )
        records.insert(record, at: 0)
        lastStatusMessage = "Saved “\(record.displayTitle)” to \(pageFolder.path)"
        return record
    }

    /// Fetches a remote page as HTML when no live web view is available.
    func saveRemotePage(title: String, urlString: String) async -> SavedWebsiteRecord? {
        let normalized = BrowserFavoritesStore.normalizedURLString(urlString)
        guard let url = URL(string: normalized), url.scheme == "http" || url.scheme == "https" else {
            lastStatusMessage = "Not a valid website URL."
            return nil
        }
        if !hasSaveFolder {
            let chose = chooseSaveFolder()
            guard chose else {
                lastStatusMessage = "Choose a save folder in Settings → Saved websites."
                return nil
            }
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            let payload = Self.htmlDocument(from: data, response: response, sourceURL: url)
            return savePage(
                title: title.isEmpty ? (url.host ?? "Website") : title,
                urlString: normalized,
                data: payload,
                format: .html,
                promptForFolderIfNeeded: false
            )
        } catch {
            lastStatusMessage = "Download failed: \(error.localizedDescription)"
            return nil
        }
    }

    private func pageDirectoryURL(for record: SavedWebsiteRecord, in root: URL) -> URL? {
        guard !record.folderName.isEmpty else { return nil }
        return root.appendingPathComponent(record.folderName, isDirectory: true)
    }

    private func contentFileURL(for record: SavedWebsiteRecord, in root: URL) -> URL {
        if let dir = pageDirectoryURL(for: record, in: root) {
            return dir.appendingPathComponent(record.fileName)
        }
        return root.appendingPathComponent(record.fileName)
    }

    private func resolvedFolderURL(accessing: Bool) -> URL? {
        guard let bookmark = folderBookmark else { return nil }
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            if isStale {
                if let refreshed = try? url.bookmarkData(
                    options: [.withSecurityScope],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                ) {
                    folderBookmark = refreshed
                }
            }
            if accessing {
                guard url.startAccessingSecurityScopedResource() else { return nil }
            }
            return url
        } catch {
            return nil
        }
    }

    private func refreshFolderDisplayPath() {
        guard let url = resolvedFolderURL(accessing: true) else {
            folderDisplayPath = ""
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        folderDisplayPath = url.path
    }

    private func persistRecords() {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: Keys.records)
        }
    }

    private func uniqueFolderName(base: String, in root: URL) -> String {
        var candidate = base
        var index = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(candidate).path) {
            candidate = "\(base)-\(index)"
            index += 1
        }
        return candidate
    }

    nonisolated static func preferredTitle(_ title: String, urlString: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
        return "Website"
    }

    nonisolated static func sanitizedFileBaseName(title: String, urlString: String) -> String {
        let raw = preferredTitle(title, urlString: urlString)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let cleaned = String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
            .trimmingCharacters(in: CharacterSet(charactersIn: "- "))
            .replacingOccurrences(of: " ", with: "-")
        let clipped = String(cleaned.prefix(48))
        return clipped.isEmpty ? "website" : clipped
    }

    nonisolated static func htmlDocument(from data: Data, response: URLResponse, sourceURL: URL) -> Data {
        let encoding: String.Encoding = {
            if let text = response.textEncodingName {
                let cf = CFStringConvertIANACharSetNameToEncoding(text as CFString)
                if cf != kCFStringEncodingInvalidId {
                    return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                }
            }
            return .utf8
        }()
        if let html = String(data: data, encoding: encoding) ?? String(data: data, encoding: .utf8) {
            if html.localizedCaseInsensitiveContains("<base") {
                return Data(html.utf8)
            }
            let baseTag = "<base href=\"\(sourceURL.absoluteString)\">"
            if let range = html.range(of: "<head>", options: .caseInsensitive) {
                var next = html
                next.replaceSubrange(range, with: "<head>\n\(baseTag)")
                return Data(next.utf8)
            }
            return Data("<!DOCTYPE html><html><head>\(baseTag)</head><body>\(html)</body></html>".utf8)
        }
        return data
    }
}
