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

    var fileExtension: String {
        switch self {
        case .webArchive: return "webarchive"
        case .html: return "html"
        }
    }
}

struct SavedWebsiteRecord: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var urlString: String
    /// File name relative to the configured save folder.
    var fileName: String
    var savedAt: Date
    var formatRaw: String

    init(
        id: UUID = UUID(),
        title: String,
        urlString: String,
        fileName: String,
        savedAt: Date = Date(),
        format: SavedWebsiteFormat
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.fileName = fileName
        self.savedAt = savedAt
        self.formatRaw = format.rawValue
    }

    var format: SavedWebsiteFormat {
        SavedWebsiteFormat(rawValue: formatRaw) ?? .webArchive
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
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
    }

    var preferredFormat: SavedWebsiteFormat {
        get { SavedWebsiteFormat(rawValue: preferredFormatRaw) ?? .webArchive }
        set { preferredFormatRaw = newValue.rawValue }
    }

    var hasSaveFolder: Bool { folderBookmark != nil }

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
        guard let folder = resolvedFolderURL(accessing: true) else {
            lastStatusMessage = "Choose a save folder first."
            return
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        let fileURL = folder.appendingPathComponent(record.fileName)
        if FileManager.default.fileExists(atPath: fileURL.path) {
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
        } else {
            NSWorkspace.shared.open(folder)
            lastStatusMessage = "File missing — opened the save folder."
        }
    }

    func remove(_ record: SavedWebsiteRecord, deleteFile: Bool = true) {
        if deleteFile, let folder = resolvedFolderURL(accessing: true) {
            defer { folder.stopAccessingSecurityScopedResource() }
            let fileURL = folder.appendingPathComponent(record.fileName)
            try? FileManager.default.removeItem(at: fileURL)
        }
        records.removeAll { $0.id == record.id }
    }

    /// Ensures a save folder exists (prompts if needed), then writes `data` for the page.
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
        guard let folder = resolvedFolderURL(accessing: true) else {
            lastStatusMessage = "Could not open the save folder."
            return nil
        }
        defer { folder.stopAccessingSecurityScopedResource() }

        let format = format ?? preferredFormat
        let baseName = Self.sanitizedFileBaseName(title: title, urlString: urlString)
        let fileName = uniqueFileName(base: baseName, ext: format.fileExtension, in: folder)
        let fileURL = folder.appendingPathComponent(fileName)
        do {
            try data.write(to: fileURL, options: .atomic)
        } catch {
            lastStatusMessage = "Save failed: \(error.localizedDescription)"
            return nil
        }

        let record = SavedWebsiteRecord(
            title: Self.preferredTitle(title, urlString: urlString),
            urlString: urlString,
            fileName: fileName,
            format: format
        )
        records.insert(record, at: 0)
        lastStatusMessage = "Saved “\(record.displayTitle)” to \(folder.path)"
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
            let chose = await MainActor.run { chooseSaveFolder() }
            guard chose else {
                lastStatusMessage = "Choose a save folder in Settings → Saved websites."
                return nil
            }
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            let format: SavedWebsiteFormat
            let payload: Data
            if preferredFormat == .webArchive {
                // Remote fetch can’t build a true webarchive; fall back to HTML.
                format = .html
                payload = Self.htmlDocument(from: data, response: response, sourceURL: url)
            } else {
                format = .html
                payload = Self.htmlDocument(from: data, response: response, sourceURL: url)
            }
            return savePage(
                title: title.isEmpty ? (url.host ?? "Website") : title,
                urlString: normalized,
                data: payload,
                format: format,
                promptForFolderIfNeeded: false
            )
        } catch {
            lastStatusMessage = "Download failed: \(error.localizedDescription)"
            return nil
        }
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

    private func uniqueFileName(base: String, ext: String, in folder: URL) -> String {
        var candidate = "\(base).\(ext)"
        var index = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = "\(base)-\(index).\(ext)"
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
            // Ensure a base tag so relative links resolve when opened from disk.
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
