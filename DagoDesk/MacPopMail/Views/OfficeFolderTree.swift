import AppKit
import SwiftUI

/// The formats the Documents Files tree lists: those DagoDocs or DagoDigits has a reader for.
enum OfficeTreeFormats {
    static let word: Set<String> = [
        "txt", "text", "md", "markdown", "rtf", "rtfd",
        "html", "htm", "xhtml", "shtml", "webarchive",
        "doc", "dot", "docx", "docm", "dotx", "dotm", "wordml",
        "odt", "ott"
    ]
    static let sheet: Set<String> = [
        "csv", "tsv", "tab", "dagosheet",
        "xlsx", "xlsm", "xltx", "xltm", "xls",
        "ods", "ots", "fods", "slk", "dif"
    ]

    static func lists(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        // Calendar events dropped on Documents are saved into this folder.
        return word.contains(ext) || sheet.contains(ext) || MessagesCalendarEvents.isCalendarFile(url)
    }
}

struct OfficeLibraryFile: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let name: String
    let detail: String
    let icon: String
    var isCalendar = false
}

struct OfficeLibraryFolder: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    var name: String { url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent }
    /// True when the folder holds a subfolder or a file this tree lists.
    var hasChildren = true
}

struct OfficeFolderContents {
    var folders: [OfficeLibraryFolder] = []
    var files: [OfficeLibraryFile] = []
    var unreadable = false

    var isEmpty: Bool { folders.isEmpty && files.isEmpty }
}

/// One visible line of the Files tree.
struct OfficeTreeRow: Identifiable {
    enum Kind {
        case folder(OfficeLibraryFolder, expanded: Bool, hasChildren: Bool)
        case file(OfficeLibraryFile)
        case note(String)
    }

    let id: String
    let depth: Int
    let kind: Kind
}

/// Holds the sandbox grant for the chosen folder while the tree or a background read uses it.
private final class OfficeFolderAccess: @unchecked Sendable {
    let url: URL
    private let started: Bool

    init(_ url: URL) {
        self.url = url
        started = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if started { url.stopAccessingSecurityScopedResource() }
    }
}

private struct OfficeTreeSearch {
    var contents: [String: OfficeFolderContents] = [:]
    var count = 0
    var truncated = false
}

/// Reads folders off the main thread.
private enum OfficeTreeScanner {
    private static let kindKeys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isPackageKey, .isSymbolicLinkKey]
    private static let detailKeys: Set<URLResourceKey> = [.fileSizeKey, .creationDateKey, .contentModificationDateKey]
    private static let searchEntryLimit = 25_000
    private static let searchMatchLimit = 500

    private enum Entry {
        case folder(URL)
        case file(URL)
    }

    private struct Formatters {
        let size: ByteCountFormatter = {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            return formatter
        }()
        let dates: DateFormatter = {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .none
            return formatter
        }()
    }

    private static func entries(in folder: URL) -> [URL]? {
        try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: kindKeys, options: [.skipsHiddenFiles])
    }

    /// Symbolic links are skipped so the tree stays inside the folder the user granted.
    private static func classify(_ url: URL, _ kind: OfficeFilesKind) -> Entry? {
        guard let values = try? url.resourceValues(forKeys: Set(kindKeys)), values.isSymbolicLink != true else { return nil }
        if kind.lists(url) {
            return values.isRegularFile == true || values.isDirectory == true ? .file(url) : nil
        }
        guard values.isDirectory == true, values.isPackage != true else { return nil }
        return .folder(url)
    }

    private static func file(_ url: URL, _ kind: OfficeFilesKind, _ formatters: Formatters) -> OfficeLibraryFile {
        let values = try? url.resourceValues(forKeys: detailKeys)
        var parts = [url.pathExtension.uppercased()]
        if let size = values?.fileSize ?? packageSize(url) {
            parts.append(formatters.size.string(fromByteCount: Int64(size)))
        }
        if let created = values?.creationDate {
            parts.append("Created \(formatters.dates.string(from: created))")
        }
        if let updated = values?.contentModificationDate {
            parts.append("Updated \(formatters.dates.string(from: updated))")
        }
        return OfficeLibraryFile(
            url: url,
            name: url.lastPathComponent,
            detail: parts.joined(separator: "  "),
            icon: kind.icon(for: url),
            isCalendar: kind == .documents && MessagesCalendarEvents.isCalendarFile(url)
        )
    }

    /// Packages such as `.rtfd` have no size of their own, so add up the files inside.
    private static func packageSize(_ url: URL) -> Int? {
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return nil }
        var total = 0
        for case let child as URL in walker {
            total += (try? child.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        return total
    }

    private static func sorted(_ contents: OfficeFolderContents) -> OfficeFolderContents {
        var result = contents
        result.folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        result.files.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return result
    }

    /// One file the app can already read, used when the folder itself cannot be listed.
    static func listedFile(_ url: URL, kind: OfficeFilesKind) -> OfficeLibraryFile {
        file(url, kind, Formatters())
    }

    static func read(_ folder: URL, kind: OfficeFilesKind) -> OfficeFolderContents {
        guard let urls = entries(in: folder) else { return OfficeFolderContents(unreadable: true) }
        let formatters = Formatters()
        var contents = OfficeFolderContents()
        for url in urls {
            switch classify(url, kind) {
            case .folder(let child):
                contents.folders.append(OfficeLibraryFolder(url: child, hasChildren: hasListedChildren(child, kind: kind)))
            case .file(let child): contents.files.append(file(child, kind, formatters))
            case nil: continue
            }
        }
        return sorted(contents)
    }

    /// Unreadable folders keep the disclosure arrow so they can still be opened.
    private static func hasListedChildren(_ folder: URL, kind: OfficeFilesKind) -> Bool {
        guard let urls = entries(in: folder) else { return true }
        for url in urls {
            if classify(url, kind) != nil { return true }
        }
        return false
    }

    /// Walks the chosen folder breadth first and keeps the folders that lead to matching files.
    static func search(_ root: URL, kind: OfficeFilesKind, for query: String) -> OfficeTreeSearch {
        let formatters = Formatters()
        var result = OfficeTreeSearch()
        var parents: [String: URL] = [:]
        var queue: [URL] = [root]
        var next = 0
        var visited = 0
        result.contents[root.path] = OfficeFolderContents()

        walk: while next < queue.count {
            if Task.isCancelled { return result }
            let folder = queue[next]
            next += 1
            guard let urls = entries(in: folder) else { continue }
            for url in urls {
                visited += 1
                if visited > searchEntryLimit {
                    result.truncated = true
                    break walk
                }
                switch classify(url, kind) {
                case .folder(let child):
                    parents[child.path] = folder
                    queue.append(child)
                case .file(let child):
                    guard child.lastPathComponent.localizedCaseInsensitiveContains(query) else { continue }
                    if result.count == searchMatchLimit {
                        result.truncated = true
                        break walk
                    }
                    link(folder, parents: parents, into: &result.contents)
                    result.contents[folder.path, default: OfficeFolderContents()].files.append(file(child, kind, formatters))
                    result.count += 1
                case nil:
                    continue
                }
            }
        }
        result.contents = result.contents.mapValues(sorted)
        return result
    }

    private static func link(_ folder: URL, parents: [String: URL], into contents: inout [String: OfficeFolderContents]) {
        guard contents[folder.path] == nil, let parent = parents[folder.path] else { return }
        contents[folder.path] = OfficeFolderContents()
        link(parent, parents: parents, into: &contents)
        contents[parent.path, default: OfficeFolderContents()].folders.append(OfficeLibraryFolder(url: folder, hasChildren: true))
    }
}

/// Remembers a folder and shows the compatible documents inside it as a tree.
@MainActor
final class OfficeFileLibrary: ObservableObject {
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            if !restoringSettings {
                UserDefaults.standard.set(query, forKey: page.searchKey)
            }
            startSearch()
        }
    }
    @Published var editor: OfficeEditor = .word
    @Published private(set) var page: OfficeFilesPage
    @Published private(set) var folderURL: URL?
    @Published private(set) var rows: [OfficeTreeRow] = []
    @Published private(set) var status: String?
    @Published private(set) var selection: String?
    @Published private(set) var calendarEvent: MessageCalendarEvent?
    /// True when Back can return this Documents Files page to the folder shown before a save.
    @Published private(set) var canGoBack = false
    /// True when Forward can return this Documents Files page to the folder left by Back.
    @Published private(set) var canGoForward = false

    let kind: OfficeFilesKind
    private var access: OfficeFolderAccess?
    /// Earlier folders stay readable, since open documents and clips may still use files in them.
    private var earlierAccess: [OfficeFolderAccess] = []
    private var contents: [String: OfficeFolderContents] = [:]
    private var expanded: [String: URL] = [:]
    private var loading: Set<String> = []
    private var generation = 0
    private var searchTask: Task<Void, Never>?
    private var searchResults: OfficeTreeSearch?
    private var searchCollapsed: Set<String> = []
    private var searching = false
    /// Folder each Documents Files page was showing before a save jumped to the saved directory.
    private var previousFolderByPage: [OfficeFilesPage: URL] = [:]
    /// Folder each Documents Files page left when Back returned to the previous directory.
    private var nextFolderByPage: [OfficeFilesPage: URL] = [:]
    /// Save-panel grants for the file and the folder it was written into, kept so the tree can list that folder.
    private var savedAccess: [OfficeFolderAccess] = []
    /// The file just saved, shown when macOS lets the app read the file but not list its folder.
    private var revealedSavedFile: URL?

    private static let folderBookmarkKey = "dagomail.office.searchFolderBookmark"
    private var restoringSettings = false
    private var bookmarkKey: String { page.folderBookmarkKey }

    init(kind: OfficeFilesKind = .documents, page: OfficeFilesPage? = nil) {
        self.kind = kind
        let resolved = page ?? OfficeFilesPage(kind: kind)
        self.page = resolved
        resolved.seedLegacySettings()
        restoringSettings = true
        query = UserDefaults.standard.string(forKey: resolved.searchKey) ?? ""
        restoringSettings = false
    }

    var folderName: String {
        folderURL?.lastPathComponent ?? "No folder chosen"
    }

    private var noFolderStatus: String { "Choose a folder to search for \(kind.noun)." }

    /// This page's own folder, or the earlier shared Documents folder until one is saved here.
    private var savedBookmark: Data? {
        page.seedLegacySettings()
        return UserDefaults.standard.data(forKey: bookmarkKey)
            ?? page.legacyFolderBookmarkKey.flatMap { UserDefaults.standard.data(forKey: $0) }
    }

    /// The folder a calendar event is saved into: DagoDocs, or the earlier shared Documents folder.
    static func documentsFolder() -> URL? {
        let defaults = UserDefaults.standard
        let data = defaults.data(forKey: OfficeFilesPage.dagodocs.folderBookmarkKey)
            ?? defaults.data(forKey: folderBookmarkKey)
        guard let data else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    static func rememberDocumentsFolder(_ url: URL) {
        if let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: folderBookmarkKey)
            if UserDefaults.standard.data(forKey: OfficeFilesPage.dagodocs.folderBookmarkKey) == nil {
                UserDefaults.standard.set(data, forKey: OfficeFilesPage.dagodocs.folderBookmarkKey)
            }
        }
        OfficeSaveFolder.shared.rememberDocumentsFolder(url)
    }

    /// Saves this page's Files sidebar and restores the other page's folder, search, and open folders.
    func show(page next: OfficeFilesPage) {
        guard next != page else { return }
        if folderURL != nil { saveExpandedFolders() }
        UserDefaults.standard.set(query, forKey: page.searchKey)
        page = next
        editor = next == .dagodigits ? .spreadsheet : .word
        folderURL = nil
        access = nil
        contents = [:]
        expanded = [:]
        loading = []
        selection = nil
        calendarEvent = nil
        searchResults = nil
        rows = []
        restoringSettings = true
        query = UserDefaults.standard.string(forKey: next.searchKey) ?? ""
        restoringSettings = false
        restoreFolder()
        if folderURL == nil {
            status = noFolderStatus
        }
        refreshBackState()
    }

    /// Loads the folder a DagoDocs or DagoDigits file was saved in, and remembers the folder that was showing.
    func revealSavedFile(_ fileURL: URL, folder savedFolder: URL? = nil, on savedPage: OfficeFilesPage) {
        guard savedPage == .dagodocs || savedPage == .dagodigits else { return }
        // Keep the Save or Save As URL. A path-only URL does not carry the sandbox grant.
        let scopedFile = Self.securityScopedURL(fileURL)
        let folder = Self.securityScopedURL(savedFolder ?? scopedFile.deletingLastPathComponent())
        revealedSavedFile = scopedFile
        holdSavedAccess(scopedFile)
        holdSavedAccess(folder)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }

        let current = page == savedPage ? folderURL : savedFolderURL(for: savedPage)
        if current?.standardizedFileURL == folder.standardizedFileURL {
            if page == savedPage { refresh() }
            return
        }
        if let current {
            previousFolderByPage[savedPage] = current
        } else {
            previousFolderByPage[savedPage] = nil
        }
        nextFolderByPage[savedPage] = nil
        if let data = try? folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: savedPage.folderBookmarkKey)
        }
        if page == savedPage {
            openFolder(folder, restoringExpanded: false)
        }
        refreshBackState()
    }

    /// Resolves a security-scoped bookmark when the URL itself does not already carry one.
    private static func securityScopedURL(_ url: URL) -> URL {
        if url.startAccessingSecurityScopedResource() {
            url.stopAccessingSecurityScopedResource()
            return url
        }
        guard let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return url
        }
        var stale = false
        return (try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)) ?? url
    }

    /// Starts the security-scoped grant from Save or Save As so the Files column can read that folder.
    private func holdSavedAccess(_ url: URL) {
        savedAccess.append(OfficeFolderAccess(url))
        if savedAccess.count > 12 {
            savedAccess.removeFirst(savedAccess.count - 12)
        }
    }

    /// Returns this Documents Files page to the folder that was showing before the last save jump.
    func goBackToPreviousFolder() {
        guard page == .dagodocs || page == .dagodigits else { return }
        guard let previous = previousFolderByPage[page] else { return }
        nextFolderByPage[page] = folderURL
        previousFolderByPage[page] = nil
        if let data = try? previous.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
        openFolder(previous, restoringExpanded: true)
        refreshBackState()
    }

    /// Returns this Documents Files page to the folder that Back just left.
    func goForwardToNextFolder() {
        guard page == .dagodocs || page == .dagodigits else { return }
        guard let next = nextFolderByPage[page] else { return }
        previousFolderByPage[page] = folderURL
        nextFolderByPage[page] = nil
        if let data = try? next.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
        openFolder(next, restoringExpanded: true)
        refreshBackState()
    }

    /// When the saved folder cannot be listed, still show the file Save or Save As just wrote.
    private func contentsShowingSavedFile(_ contents: OfficeFolderContents, folderPath: String) -> OfficeFolderContents {
        guard contents.unreadable,
              let saved = revealedSavedFile,
              saved.deletingLastPathComponent().standardizedFileURL.path == folderPath,
              kind.lists(saved) else { return contents }
        return OfficeFolderContents(files: [OfficeTreeScanner.listedFile(saved, kind: kind)])
    }

    private func savedFolderURL(for page: OfficeFilesPage) -> URL? {
        page.seedLegacySettings()
        let data = UserDefaults.standard.data(forKey: page.folderBookmarkKey)
            ?? page.legacyFolderBookmarkKey.flatMap { UserDefaults.standard.data(forKey: $0) }
        guard let data else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
    }

    private func refreshBackState() {
        let documentsPage = page == .dagodocs || page == .dagodigits
        canGoBack = documentsPage && previousFolderByPage[page] != nil
        canGoForward = documentsPage && nextFolderByPage[page] != nil
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var selectedFile: OfficeLibraryFile? {
        guard let selection else { return nil }
        for row in rows where row.id == selection {
            if case .file(let file) = row.kind { return file }
        }
        return nil
    }

    /// Opens the remembered download folder for Audio Downloads or Video Downloads.
    func restoreDownloadFolder() {
        guard let downloadKind = page.downloadKind else {
            restoreFolder()
            return
        }
        let url = MediaDownloadStore.shared.folder(for: downloadKind)
        if folderURL?.standardizedFileURL == url.standardizedFileURL {
            refresh()
            return
        }
        openFolder(url, restoringExpanded: folderURL == nil)
    }

    func restoreFolder() {
        if page.downloadKind != nil {
            restoreDownloadFolder()
            return
        }
        guard folderURL == nil else { return }
        guard let data = savedBookmark else {
            status = noFolderStatus
            return
        }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            status = noFolderStatus
            return
        }
        openFolder(url, restoringExpanded: true)
        if stale, UserDefaults.standard.data(forKey: bookmarkKey) != nil,
           let fresh = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
    }

    func chooseFolder() {
        if let downloadKind = page.downloadKind {
            MediaDownloadStore.shared.chooseFolder(for: downloadKind)
            restoreDownloadFolder()
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if kind.isGameLibrary {
            panel.canCreateDirectories = false
        }
        panel.message = "Choose the folder that holds your \(kind.noun)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
        if page == .dagodocs || page == .dagodigits {
            previousFolderByPage[page] = nil
            nextFolderByPage[page] = nil
            revealedSavedFile = nil
        }
        openFolder(url, restoringExpanded: false)
        refreshBackState()
    }

    private func openFolder(_ url: URL, restoringExpanded: Bool) {
        if let access { earlierAccess.append(access) }
        access = OfficeFolderAccess(url)
        folderURL = url
        contents = [:]
        expanded = restoringExpanded ? restoredExpandedFolders(root: url) : [url.path: url]
        loading = []
        selection = nil
        calendarEvent = nil
        searchResults = nil
        if kind == .documents { OfficeSaveFolder.shared.rememberDocumentsFolder(url) }
        saveExpandedFolders()
        refresh()
    }

    private func restoredExpandedFolders(root: URL) -> [String: URL] {
        var open = [root.path: root]
        let saved = UserDefaults.standard.stringArray(forKey: page.expandedFoldersKey) ?? []
        let rootPath = root.path
        for path in saved {
            guard path == rootPath || path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else { continue }
            open[path] = URL(fileURLWithPath: path, isDirectory: true)
        }
        return open
    }

    private func saveExpandedFolders() {
        UserDefaults.standard.set(Array(expanded.keys).sorted(), forKey: page.expandedFoldersKey)
    }

    /// Reads the chosen folder and every expanded subfolder again.
    func refresh() {
        if folderURL == nil, savedBookmark != nil {
            restoreFolder()
            if folderURL != nil { return }
        }
        guard let access else {
            rows = []
            status = noFolderStatus
            return
        }
        generation += 1
        let token = generation
        let kind = self.kind
        let folders = Array(expanded.values)
        contents = contents.filter { expanded[$0.key] != nil }
        loading = Set(folders.map(\.path))
        rebuild()
        Task.detached(priority: .userInitiated) {
            var found: [String: OfficeFolderContents] = [:]
            for folder in folders {
                found[folder.path] = OfficeTreeScanner.read(folder, kind: kind)
            }
            let result = found
            await MainActor.run {
                withExtendedLifetime(access) {}
                guard self.generation == token else { return }
                for (path, value) in result {
                    self.contents[path] = self.contentsShowingSavedFile(value, folderPath: path)
                    self.loading.remove(path)
                }
                self.rebuild()
            }
        }
        if !trimmedQuery.isEmpty { startSearch() }
        if let selection {
            let url = URL(fileURLWithPath: selection)
            if kind == .documents, MessagesCalendarEvents.isCalendarFile(url) { loadCalendarEvent(url) }
        }
    }

    func select(_ file: OfficeLibraryFile) {
        FilesSpacePreview.shared.noteSelection(self)
        // Clicking a Files row should take the spacebar, even if a formula bar or document still holds the keyboard.
        FilesSpacePreview.resignTypingFocus()
        guard selection != file.id else { return }
        selection = file.id
        calendarEvent = nil
        if file.isCalendar { loadCalendarEvent(file.url) }
    }

    private func loadCalendarEvent(_ url: URL) {
        guard let access else { return }
        Task.detached(priority: .userInitiated) {
            let event = MessagesCalendarEvents.event(at: url, name: url.lastPathComponent, declared: true)
            await MainActor.run {
                withExtendedLifetime(access) {}
                guard self.selection == url.path else { return }
                self.calendarEvent = event
            }
        }
    }

    func toggle(_ folder: OfficeLibraryFolder) {
        selection = folder.id
        calendarEvent = nil
        if !trimmedQuery.isEmpty {
            if searchCollapsed.remove(folder.id) == nil { searchCollapsed.insert(folder.id) }
            rebuild()
            return
        }
        if expanded.removeValue(forKey: folder.id) != nil {
            saveExpandedFolders()
            rebuild()
            return
        }
        expanded[folder.id] = folder.url
        saveExpandedFolders()
        load(folder.url)
    }

    private func load(_ folder: URL) {
        guard let access else { return }
        let path = folder.path
        let token = generation
        let kind = self.kind
        loading.insert(path)
        rebuild()
        Task.detached(priority: .userInitiated) {
            let found = OfficeTreeScanner.read(folder, kind: kind)
            await MainActor.run {
                withExtendedLifetime(access) {}
                guard self.generation == token else { return }
                self.contents[path] = found
                self.loading.remove(path)
                self.rebuild()
            }
        }
    }

    private func startSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchCollapsed = []
        let text = trimmedQuery
        guard !text.isEmpty, let access else {
            searching = false
            searchResults = nil
            rebuild()
            return
        }
        searching = true
        let kind = self.kind
        if searchResults == nil { searchResults = loadedMatches(text) }
        rebuild()
        searchTask = Task.detached(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let found = OfficeTreeScanner.search(access.url, kind: kind, for: text)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled, self.trimmedQuery == text, self.access === access else { return }
                self.searchResults = found
                self.searching = false
                self.rebuild()
            }
        }
    }

    /// Matches among the folders already read, shown until the full search finishes.
    private func loadedMatches(_ text: String) -> OfficeTreeSearch {
        var result = OfficeTreeSearch()
        guard let root = folderURL else { return result }
        func collect(_ folder: URL) -> Bool {
            guard let loaded = contents[folder.path] else { return false }
            var kept = OfficeFolderContents()
            kept.files = loaded.files.filter { $0.name.localizedCaseInsensitiveContains(text) }
            kept.folders = loaded.folders.filter { collect($0.url) }
            result.count += kept.files.count
            guard !kept.isEmpty || folder.path == root.path else { return false }
            result.contents[folder.path] = kept
            return true
        }
        _ = collect(root)
        return result
    }

    private func rebuild() {
        guard let root = folderURL else {
            rows = []
            status = noFolderStatus
            return
        }
        let inSearch = !trimmedQuery.isEmpty
        let source = inSearch ? (searchResults?.contents ?? [:]) : contents
        var built: [OfficeTreeRow] = []
        var shown = 0

        func addChildren(of folder: OfficeLibraryFolder, depth: Int) {
            func note(_ text: String) {
                built.append(OfficeTreeRow(id: folder.id + "\u{0}note", depth: depth, kind: .note(text)))
            }
            guard let children = source[folder.id] else {
                if !inSearch { note("Loading…") }
                return
            }
            if children.unreadable {
                note("Can't read this folder")
                return
            }
            if children.isEmpty {
                if !inSearch {
                    note(kind.isGameLibrary ? "No games" : "No compatible files")
                }
                return
            }
            for child in children.folders {
                let open = inSearch ? !searchCollapsed.contains(child.id) : expanded[child.id] != nil
                let known = source[child.id]
                let hasChildren: Bool
                if let known {
                    hasChildren = known.unreadable || !known.isEmpty
                } else {
                    hasChildren = child.hasChildren
                }
                built.append(OfficeTreeRow(id: child.id, depth: depth, kind: .folder(child, expanded: open, hasChildren: hasChildren)))
                if open { addChildren(of: child, depth: depth + 1) }
            }
            for file in children.files {
                built.append(OfficeTreeRow(id: file.id, depth: depth, kind: .file(file)))
            }
            shown += children.files.count
        }

        addChildren(of: OfficeLibraryFolder(url: root), depth: 0)
        rows = built
        status = statusText(root: root, shown: shown)
    }

    private func statusText(root: URL, shown: Int) -> String {
        if !trimmedQuery.isEmpty {
            if searching { return "Searching \(root.lastPathComponent)…" }
            let count = searchResults?.count ?? 0
            let limited = searchResults?.truncated == true
            if count == 0 { return limited ? "No matching files in the part searched." : "No matching files." }
            let label = "\(count) matching file\(count == 1 ? "" : "s")"
            return limited ? "\(label) (search limited)" : label
        }
        guard let top = contents[root.path] else { return "Reading \(root.lastPathComponent)…" }
        if top.unreadable { return "Can't read \(root.lastPathComponent). Choose the folder again." }
        if top.isEmpty { return "No \(kind.noun) in \(root.lastPathComponent)." }
        return "\(shown) file\(shown == 1 ? "" : "s") shown"
    }
}

/// The vertical folder tree in the Documents Files column.
struct OfficeFolderTreeView: View {
    @ObservedObject var library: OfficeFileLibrary
    var onOpen: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Keep the scroll view inside the column. An unbounded height makes
            // LazyVStack build every file row when the page is shown.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(library.rows) { row in
                        OfficeTreeRowView(row: row, library: library, page: library.page, selected: library.selection == row.id, onOpen: onOpen)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            OfficeTreeFooter(file: library.selectedFile, event: library.calendarEvent, status: library.status, page: library.page)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { FilesSpacePreview.shared.register(library) }
        .onDisappear { FilesSpacePreview.shared.unregister(library) }
    }
}

private enum OfficeTreeMetrics {
    static let folderGlyphHeight: CGFloat = 16
    /// Matches `MailFolderGlyph`, which keeps the email artwork's arrow space.
    static var folderGlyphWidth: CGFloat { folderGlyphHeight * 2.25 }
    static let iconWidth: CGFloat = 18

    static func indent(_ depth: Int) -> CGFloat {
        CGFloat(min(depth, 8)) * 14
    }
}

private struct OfficeTreeRowView: View {
    let row: OfficeTreeRow
    let library: OfficeFileLibrary
    let page: OfficeFilesPage
    let selected: Bool
    var onOpen: (URL) -> Void

    var body: some View {
        switch row.kind {
        case .folder(let folder, let expanded, let hasChildren):
            OfficeTreeFolderRow(folder: folder, depth: row.depth, expanded: expanded, hasChildren: hasChildren, selected: selected, page: page) {
                library.toggle(folder)
            }
        case .file(let file):
            OfficeTreeFileRow(
                file: file,
                depth: row.depth,
                selected: selected,
                page: page,
                dragsFileURL: library.kind != .documents,
                dragsROM: library.kind.isGameLibrary
            ) {
                library.select(file)
            } onOpen: {
                library.select(file)
                onOpen(file.url)
            }
        case .note(let text):
            OfficeTreeNoteRow(text: text, depth: row.depth, page: page)
        }
    }
}

/// Shared layout and highlight for folder and file rows.
private struct OfficeTreeRowChrome<Content: View>: View {
    let depth: Int
    let selected: Bool
    let page: OfficeFilesPage
    @ViewBuilder var content: () -> Content

    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var hovering = false

    private var fill: Color {
        if selected { return appearance.themeTemplate.listRowSelection }
        return hovering ? appearance.mailboxIconColor.opacity(0.16) : Color.clear
    }

    var body: some View {
        HStack(spacing: 5) {
            content()
            Spacer(minLength: 0)
        }
        .font(appearance.filesListFont(page))
        .foregroundStyle(selected && appearance.themeTemplate == .macMail ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
        .padding(.leading, 4 + OfficeTreeMetrics.indent(depth))
        .padding(.trailing, 6)
        .padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(fill))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

private struct OfficeTreeFolderRow: View {
    let folder: OfficeLibraryFolder
    let depth: Int
    let expanded: Bool
    let hasChildren: Bool
    let selected: Bool
    let page: OfficeFilesPage
    var onToggle: () -> Void

    @ObservedObject private var saveDrag = DocumentTabSaveDrag.shared

    var body: some View {
        OfficeTreeRowChrome(depth: depth, selected: selected || saveDrag.isHovering(folder.url), page: page) {
            MailFolderGlyph(
                isOpen: expanded,
                showsDisclosure: hasChildren,
                height: OfficeTreeMetrics.folderGlyphHeight
            )
            Text(folder.name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .onTapGesture {
            if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount > 1 { return }
            onToggle()
        }
        // SwiftUI `.help` never appears on these rows: hover tracking, tap
        // gestures, and `.accessibilityElement(children: .ignore)` replace the
        // tooltip. An AppKit toolTip overlay shows the full folder name.
        .fileSystemNameTooltip(folder.name)
        .background(FilesFolderSaveTarget(folderURL: folder.url).frame(maxWidth: .infinity, maxHeight: .infinity))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(folder.name)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onToggle() }
    }
}

private struct OfficeTreeFileRow: View {
    let file: OfficeLibraryFile
    let depth: Int
    let selected: Bool
    let page: OfficeFilesPage
    /// The media editors' drop targets need the file's own URL, which a contents-only provider doesn't give them.
    var dragsFileURL = false
    /// Emulator drops read the ROM through the games drag provider.
    var dragsROM = false
    var onSelect: () -> Void
    var onOpen: () -> Void

    @EnvironmentObject private var appearance: AppearanceSettings

    private var iconColor: Color {
        selected && appearance.themeTemplate == .macMail ? .white : appearance.mailboxIconColor
    }

    var body: some View {
        OfficeTreeRowChrome(depth: depth, selected: selected, page: page) {
            HStack(spacing: 0) {
                Color.clear.frame(width: OfficeTreeMetrics.folderGlyphWidth * 0.28, height: 1)
                Image(systemName: file.icon)
                    .foregroundStyle(iconColor)
                    .frame(width: OfficeTreeMetrics.iconWidth)
            }
            .frame(width: OfficeTreeMetrics.folderGlyphWidth, alignment: .leading)
            Text(file.name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .onTapGesture(count: 2) { onOpen() }
        .simultaneousGesture(TapGesture().onEnded { onSelect() })
        .onDrag {
            if dragsROM { return EmulatorROMDrop.itemProvider(for: file.url) }
            if dragsFileURL { return NSItemProvider(object: file.url as NSURL) }
            return NSItemProvider(contentsOf: file.url) ?? NSItemProvider()
        }
        .contextMenu {
            if file.isCalendar {
                Button("Show in Calendar") { onOpen() }
                Button("Open with Default App") { NSWorkspace.shared.open(file.url) }
            } else {
                Button("Open") { onOpen() }
            }
        }
        // Same tooltip gap as folder rows, and `.onDrag` also swallows `.help`.
        .fileSystemNameTooltip(file.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(file.name)
        .accessibilityValue(file.detail)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect() }
        .accessibilityAction(named: "Open") { onOpen() }
    }
}

/// Shows the full file or folder name on hover. The overlay ignores clicks so
/// selection, double-click, and drag keep working.
private struct FileSystemNameTooltip: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> TooltipView {
        let view = TooltipView()
        view.text = text
        return view
    }

    func updateNSView(_ view: TooltipView, context: Context) {
        view.text = text
    }

    final class TooltipView: NSView {
        var text = "" {
            didSet {
                if text != oldValue { refreshToolTip() }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            refreshToolTip()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            refreshToolTip()
        }

        private func refreshToolTip() {
            removeAllToolTips()
            guard !text.isEmpty, bounds.width > 1, bounds.height > 1 else { return }
            addToolTip(bounds, owner: self, userData: nil)
        }

        /// Atari and Nintendo stay mounted together. The hidden sidebar is
        /// transparent and ignores clicks, but an AppKit tooltip would still
        /// show unless this check requires the row under the pointer.
        @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
            isShowingOnScreen ? text : ""
        }

        private var isShowingOnScreen: Bool {
            guard window != nil, !isHiddenOrHasHiddenAncestor, bounds.width > 1, bounds.height > 1 else { return false }
            var node: NSView? = self
            while let current = node {
                if current.isHidden || current.alphaValue < 0.05 { return false }
                node = current.superview
            }
            guard let window, let content = window.contentView else { return false }
            let probe = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
            guard let hit = content.hitTest(probe) else { return false }
            guard let host = enclosingHostingView else { return true }
            return hit === host || hit.isDescendant(of: host)
        }

        private var enclosingHostingView: NSView? {
            var node: NSView? = superview
            while let current = node {
                if String(describing: type(of: current)).contains("HostingView") { return current }
                node = current.superview
            }
            return nil
        }
    }
}

private extension View {
    func fileSystemNameTooltip(_ name: String) -> some View {
        overlay(FileSystemNameTooltip(text: name))
            .help(name)
    }
}

private struct OfficeTreeNoteRow: View {
    let text: String
    let depth: Int
    let page: OfficeFilesPage

    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        Text(text)
            .font(appearance.filesListFont(page, delta: -2))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.leading, 9 + OfficeTreeMetrics.indent(depth) + OfficeTreeMetrics.folderGlyphWidth)
            .padding(.vertical, 2)
    }
}

/// Details of the selected file and the tree's status.
private struct OfficeTreeFooter: View {
    let file: OfficeLibraryFile?
    let event: MessageCalendarEvent?
    let status: String?
    let page: OfficeFilesPage

    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let file, let event, file.isCalendar {
                OfficeTreeEventPreview(file: file, event: event, page: page)
            }
            if let file {
                Text(file.detail)
                    .font(appearance.filesListFont(page, delta: -2))
                    .lineLimit(2)
                    .help(file.detail)
            }
            if let status {
                Text(status)
                    .font(appearance.filesListFont(page, delta: -1))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
    }
}

/// Shows a calendar file from the Files tree in DagoDesk Calendar.
@MainActor
enum OfficeTreeCalendar {
    static func show(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let event = MessagesCalendarEvents.event(at: url, name: url.lastPathComponent, declared: true) else {
            NSWorkspace.shared.open(url)
            return
        }
        if MessagesCalendarDrop.importEvent(event.ics) {
            NotificationCenter.default.post(name: .dagoMailOpenCalendar, object: nil)
        } else {
            NSWorkspace.shared.open(url)
        }
    }
}

/// The event inside the selected calendar file.
private struct OfficeTreeEventPreview: View {
    let file: OfficeLibraryFile
    let event: MessageCalendarEvent
    let page: OfficeFilesPage

    @EnvironmentObject private var appearance: AppearanceSettings

    private var when: String {
        let day = event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
        let time = event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened)
        let more = event.eventCount > 1 ? " · +\(event.eventCount - 1) more" : ""
        return "\(day) · \(time)\(more)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(event.title)
                .font(appearance.filesListFont(page, delta: -1, weight: .semibold))
                .lineLimit(1)
            Text(when)
                .font(appearance.filesListFont(page, delta: -2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button("Add to Calendar") { OfficeTreeCalendar.show(file.url) }
                .buttonStyle(.link)
                .font(appearance.filesListFont(page, delta: -2))
                .help("Add this event to DagoDesk Calendar and show it")
        }
        .padding(.bottom, 3)
    }
}
