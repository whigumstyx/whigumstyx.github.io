import AppKit
import Combine
import Foundation
import WebKit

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
    case category

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "Name"
        case .dateCopied: return "Date"
        case .category: return "Category"
        }
    }
}

struct SavedWebsiteCategory: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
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
    /// Optional category assigned after the page is saved.
    var categoryID: UUID?

    init(
        id: UUID = UUID(),
        title: String,
        urlString: String,
        folderName: String,
        fileName: String,
        savedAt: Date = Date(),
        format: SavedWebsiteFormat,
        categoryID: UUID? = nil
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.folderName = folderName
        self.fileName = fileName
        self.savedAt = savedAt
        self.formatRaw = format.rawValue
        self.categoryID = categoryID
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, urlString, folderName, fileName, savedAt, formatRaw, categoryID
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
        categoryID = try c.decodeIfPresent(UUID.self, forKey: .categoryID)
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

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(urlString, forKey: .urlString)
        try c.encode(folderName, forKey: .folderName)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(savedAt, forKey: .savedAt)
        try c.encode(formatRaw, forKey: .formatRaw)
        try c.encodeIfPresent(categoryID, forKey: .categoryID)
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

/// A website save that is still running. Its record takes the place of the saved card.
struct PendingSavedWebsite: Identifiable, Hashable {
    /// Provisional record used for sorting and for sizing the placeholder.
    let record: SavedWebsiteRecord

    var id: UUID { record.id }
    var displayTitle: String { record.displayTitle }
}

enum SavedWebsiteListItem: Identifiable {
    case saved(SavedWebsiteRecord)
    case saving(PendingSavedWebsite)

    var id: UUID {
        switch self {
        case .saved(let record): return record.id
        case .saving(let pending): return pending.id
        }
    }
}

/// Saves web pages into a user-chosen local folder (security-scoped bookmark).
@MainActor
final class SavedWebsitesStore: ObservableObject {
    static let shared = SavedWebsitesStore()

    @Published private(set) var records: [SavedWebsiteRecord] {
        didSet { persistRecords() }
    }

    @Published private(set) var categories: [SavedWebsiteCategory] {
        didSet { persistCategories() }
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
    /// Progress text while a whole website is being saved.
    @Published private(set) var siteSaveProgress: String?
    private var siteMirror: WebsiteMirror?
    /// Website saves that are still running, oldest first.
    @Published private(set) var pendingSaves: [PendingSavedWebsite] = []

    private var folderBookmark: Data? {
        didSet {
            UserDefaults.standard.set(folderBookmark, forKey: Keys.bookmark)
            refreshFolderDisplayPath()
        }
    }

    private enum Keys {
        static let records = "dagomail.savedWebsites.records"
        static let categories = "dagomail.savedWebsites.categories"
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

    var sortedCategories: [SavedWebsiteCategory] {
        categories.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var sortedRecords: [SavedWebsiteRecord] {
        sorted(records)
    }

    /// Saved websites plus running saves, each placed where its card will appear.
    var sortedListItems: [SavedWebsiteListItem] {
        guard !pendingSaves.isEmpty else { return sortedRecords.map { .saved($0) } }
        let pendingByID = Dictionary(uniqueKeysWithValues: pendingSaves.map { ($0.id, $0) })
        let combined = pendingSaves.map(\.record) + records
        return sorted(combined).map { record in
            if let pending = pendingByID[record.id] { return .saving(pending) }
            return .saved(record)
        }
    }

    private func sorted(_ records: [SavedWebsiteRecord]) -> [SavedWebsiteRecord] {
        switch sort {
        case .name:
            return records.sorted {
                $0.displayTitle.localizedCaseInsensitiveCompare($1.displayTitle) == .orderedAscending
            }
        case .dateCopied:
            return records.sorted { $0.savedAt > $1.savedAt }
        case .category:
            return records.sorted { lhs, rhs in
                let left = categorySortKey(for: lhs.categoryID)
                let right = categorySortKey(for: rhs.categoryID)
                let byCategory = left.localizedCaseInsensitiveCompare(right)
                if byCategory != .orderedSame {
                    return byCategory == .orderedAscending
                }
                return lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle) == .orderedAscending
            }
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.records),
           let decoded = try? JSONDecoder().decode([SavedWebsiteRecord].self, from: data) {
            records = decoded
        } else {
            records = []
        }
        if let data = UserDefaults.standard.data(forKey: Keys.categories),
           let decoded = try? JSONDecoder().decode([SavedWebsiteCategory].self, from: data) {
            categories = decoded
        } else {
            categories = []
        }
        preferredFormatRaw =
            UserDefaults.standard.string(forKey: Keys.format)
            ?? SavedWebsiteFormat.webArchive.rawValue
        sortRaw =
            UserDefaults.standard.string(forKey: Keys.sort)
            ?? SavedWebsiteSort.dateCopied.rawValue
        folderBookmark = UserDefaults.standard.data(forKey: Keys.bookmark)
        refreshFolderDisplayPath()
        pruneOrphanCategoryAssignments()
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
        let location = resolvedFolderURL(accessing: false).map { root in
            pageDirectoryURL(for: record, in: root) ?? contentFileURL(for: record, in: root)
        }
        BrowserSessionController.shared.closeTabs(forSavedWebsite: record, location: location)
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

    /// Display name for a record’s category, or “Uncategorized”.
    func categoryName(for categoryID: UUID?) -> String {
        guard let categoryID,
              let match = categories.first(where: { $0.id == categoryID }) else {
            return "Uncategorized"
        }
        return match.name
    }

    @discardableResult
    func addCategory(named name: String) -> SavedWebsiteCategory? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastStatusMessage = "Enter a category name."
            return nil
        }
        if categories.contains(where: {
            $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            lastStatusMessage = "“\(trimmed)” already exists."
            return nil
        }
        let created = SavedWebsiteCategory(name: trimmed)
        categories.append(created)
        categories.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        lastStatusMessage = "Created category “\(trimmed)”."
        return created
    }

    func renameCategory(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return }
        if categories.contains(where: {
            $0.id != id && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            lastStatusMessage = "“\(trimmed)” already exists."
            return
        }
        categories[index].name = trimmed
        categories.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func deleteCategory(_ id: UUID) {
        categories.removeAll { $0.id == id }
        records = records.map { record in
            var next = record
            if next.categoryID == id {
                next.categoryID = nil
            }
            return next
        }
        lastStatusMessage = "Category removed."
    }

    func setCategory(for recordID: UUID, categoryID: UUID?) {
        guard let index = records.firstIndex(where: { $0.id == recordID }) else { return }
        if let categoryID {
            guard categories.contains(where: { $0.id == categoryID }) else { return }
        }
        records[index].categoryID = categoryID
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

    /// Shows a placeholder for a running save. Call `endPendingSave(_:)` when it ends.
    func beginPendingSave(title: String, urlString: String, folderName: String? = nil) -> UUID {
        let displayTitle = Self.preferredTitle(title, urlString: urlString)
        let format = preferredFormat
        let record = SavedWebsiteRecord(
            title: displayTitle,
            urlString: urlString,
            folderName: folderName ?? Self.sanitizedFileBaseName(title: displayTitle, urlString: urlString),
            fileName: format.pageFileName,
            format: format
        )
        pendingSaves.append(PendingSavedWebsite(record: record))
        return record.id
    }

    func endPendingSave(_ id: UUID?) {
        guard let id, pendingSaves.contains(where: { $0.id == id }) else { return }
        pendingSaves.removeAll { $0.id == id }
    }

    /// Replaces a placeholder with the finished card in the same spot.
    private func insertRecord(_ record: SavedWebsiteRecord, replacing pendingID: UUID?) -> SavedWebsiteRecord {
        var record = record
        if let pendingID, let pending = pendingSaves.first(where: { $0.id == pendingID }) {
            record.id = pending.id
            record.savedAt = pending.record.savedAt
            endPendingSave(pendingID)
        }
        records.insert(record, at: 0)
        return record
    }

    /// Ensures a save folder exists (prompts if needed), then writes `data` into a page-named folder.
    @discardableResult
    func savePage(
        title: String,
        urlString: String,
        data: Data,
        format: SavedWebsiteFormat? = nil,
        promptForFolderIfNeeded: Bool = true,
        pendingID: UUID? = nil
    ) -> SavedWebsiteRecord? {
        if !hasSaveFolder {
            guard promptForFolderIfNeeded, chooseSaveFolder() else {
                lastStatusMessage = "Choose a save folder in Settings → Saved websites."
                return nil
            }
        }
        guard let root = resolvedFolderURL(accessing: true) else {
            lastStatusMessage = "Could not open the save folder."
            TransferStatus.fail("Couldn’t save website", detail: "Could not open the save folder.")
            return nil
        }
        defer { root.stopAccessingSecurityScopedResource() }

        TransferStatus.beginExport(title: "Saving website…", detail: Self.preferredTitle(title, urlString: urlString), fraction: nil)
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
            TransferStatus.fail("Couldn’t save website", detail: error.localizedDescription)
            return nil
        }

        let record = insertRecord(
            SavedWebsiteRecord(
                title: displayTitle,
                urlString: urlString,
                folderName: folderName,
                fileName: pageFileName,
                format: format
            ),
            replacing: pendingID
        )
        lastStatusMessage = "Saved “\(record.displayTitle)” to \(pageFolder.path)"
        TransferStatus.succeed("Saved “\(record.displayTitle)”")
        return record
    }

    /// Fetches a remote page as HTML when no live web view is available.
    func saveRemotePage(title: String, urlString: String, pendingID: UUID? = nil) async -> SavedWebsiteRecord? {
        defer { endPendingSave(pendingID) }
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

        let saveTitle = title.isEmpty ? (url.host ?? "Website") : title
        let id = pendingID ?? beginPendingSave(title: saveTitle, urlString: normalized)
        defer { endPendingSave(id) }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            let payload = Self.htmlDocument(from: data, response: response, sourceURL: url)
            return savePage(
                title: saveTitle,
                urlString: normalized,
                data: payload,
                format: .html,
                promptForFolderIfNeeded: false,
                pendingID: id
            )
        } catch {
            lastStatusMessage = "Download failed: \(error.localizedDescription)"
            return nil
        }
    }

    /// Copies the pages linked on the same website into one saved folder.
    func saveEntireWebsite(title: String, urlString: String) {
        guard siteSaveProgress == nil else { return }
        let normalized = BrowserFavoritesStore.normalizedURLString(urlString)
        guard let url = URL(string: normalized), url.scheme == "http" || url.scheme == "https",
              let host = url.host else {
            lastStatusMessage = "Not a valid website URL."
            return
        }

        let alert = NSAlert()
        alert.messageText = "Save the entire website \(host)?"
        alert.informativeText = "DagoDesk copies this page and the other pages linked on the same website, along with their images and styles. Up to \(WebsiteMirror.pageLimit) pages are saved. You can stop at any time and keep what was saved."
        alert.addButton(withTitle: "Save Website")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if !hasSaveFolder {
            guard chooseSaveFolder() else {
                lastStatusMessage = "Choose a save folder in Settings → Saved websites."
                return
            }
        }

        siteSaveProgress = "Saving website…"
        TransferStatus.beginExport(
            title: "Saving website…",
            detail: host,
            fraction: nil,
            cancel: { SavedWebsitesStore.shared.stopSavingEntireWebsite() }
        )
        let pendingID = beginPendingSave(
            title: "\(Self.preferredTitle(title, urlString: normalized)) (Entire Website)",
            urlString: normalized,
            folderName: Self.sanitizedFileBaseName(title: "\(host)-site", urlString: normalized)
        )
        Task {
            defer {
                endPendingSave(pendingID)
                siteMirror = nil
                siteSaveProgress = nil
            }
            let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            do {
                let mirror = try WebsiteMirror(cookies: cookies) { message in
                    Task { @MainActor in
                        let store = SavedWebsitesStore.shared
                        if store.siteSaveProgress != nil { store.siteSaveProgress = message }
                        store.showWebsiteSaveProgress(message)
                    }
                }
                siteMirror = mirror
                let result = try await Task.detached(priority: .userInitiated) {
                    try await mirror.run(from: url)
                }.value
                defer { try? FileManager.default.removeItem(at: result.folder) }
                installSite(result, title: title, urlString: normalized, host: host, pendingID: pendingID)
            } catch {
                lastStatusMessage = "Save failed: \(error.localizedDescription)"
                TransferStatus.fail("Couldn’t save website", detail: error.localizedDescription)
            }
        }
    }

    func stopSavingEntireWebsite() {
        siteMirror?.stop()
        if siteSaveProgress != nil { siteSaveProgress = "Finishing saved website…" }
    }

    private func installSite(
        _ result: WebsiteMirror.Result,
        title: String,
        urlString: String,
        host: String,
        pendingID: UUID
    ) {
        guard let root = resolvedFolderURL(accessing: true) else {
            lastStatusMessage = "Could not open the save folder."
            TransferStatus.fail("Couldn’t save website", detail: "Could not open the save folder.")
            return
        }
        defer { root.stopAccessingSecurityScopedResource() }

        let displayTitle = "\(Self.preferredTitle(title, urlString: urlString)) (Entire Website)"
        let folderName = uniqueFolderName(
            base: Self.sanitizedFileBaseName(title: "\(host)-site", urlString: urlString),
            in: root
        )
        let siteFolder = root.appendingPathComponent(folderName, isDirectory: true)
        let meta: [String: String] = [
            "title": displayTitle,
            "url": urlString,
            "format": SavedWebsiteFormat.html.rawValue,
            "pages": String(result.pageCount)
        ]
        if let metaData = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted]) {
            try? metaData.write(to: result.folder.appendingPathComponent("info.json"), options: .atomic)
        }
        do {
            try FileManager.default.moveItem(at: result.folder, to: siteFolder)
        } catch {
            lastStatusMessage = "Save failed: \(error.localizedDescription)"
            TransferStatus.fail("Couldn’t save website", detail: error.localizedDescription)
            return
        }

        _ = insertRecord(
            SavedWebsiteRecord(
                title: displayTitle,
                urlString: urlString,
                folderName: folderName,
                fileName: SavedWebsiteFormat.html.pageFileName,
                format: .html
            ),
            replacing: pendingID
        )
        let pages = result.pageCount == 1 ? "1 page" : "\(result.pageCount) pages"
        var message = "Saved \(pages) from \(host)."
        if result.stopped {
            message += " Stopped early."
        } else if result.reachedLimit {
            message += " Reached the save limit."
        }
        lastStatusMessage = message
        TransferStatus.succeed(message)
    }

    fileprivate func showWebsiteSaveProgress(_ message: String) {
        let pages = Self.pageCount(in: message)
        TransferStatusController.shared.show(
            title: "Saving website…",
            detail: message,
            fraction: pages.map { TransferStatusController.fraction(done: $0, total: WebsiteMirror.pageLimit) } ?? nil
        )
    }

    private static func pageCount(in message: String) -> Int? {
        if let match = message.range(of: #"\d+ pages?"#, options: .regularExpression) {
            return Int(message[match].filter(\.isNumber))
        }
        if message.contains("page 1") { return 1 }
        return nil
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

    private func persistCategories() {
        if let data = try? JSONEncoder().encode(categories) {
            UserDefaults.standard.set(data, forKey: Keys.categories)
        }
    }

    private func pruneOrphanCategoryAssignments() {
        let known = Set(categories.map(\.id))
        var changed = false
        for index in records.indices {
            if let id = records[index].categoryID, !known.contains(id) {
                records[index].categoryID = nil
                changed = true
            }
        }
        if changed {
            persistRecords()
        }
    }

    /// Uncategorized sorts after named categories.
    private func categorySortKey(for categoryID: UUID?) -> String {
        guard let categoryID,
              let match = categories.first(where: { $0.id == categoryID }) else {
            return "\u{FFFF}"
        }
        return match.name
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
