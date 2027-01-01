import AppKit
import CoreText
import SwiftUI
import UniformTypeIdentifiers

/// Word processor and spreadsheet on one top tab, with a file-search column on the right.
struct OfficeWorkspaceView: View {
    var isWorkspaceVisible: Bool = true
    var searchText: String = ""

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var library = OfficeFileLibrary()
    @ObservedObject private var documents = OfficeDocumentStore.shared
    @AppStorage("dagomail.office.selectedEditor") private var selectedRaw = OfficeEditor.word.rawValue
    @AppStorage("dagomail.office.editorTabTitles") private var editorTabTitlesRaw = "{}"
    @State private var renameEditor: OfficeEditor?
    @State private var renameEditorText = ""
    @State private var editorTabWidthEaseReady = false

    private var selected: OfficeEditor {
        OfficeEditor(rawValue: selectedRaw) ?? .word
    }

    var body: some View {
        WorkspacePaneReader {
            officeColumns
        }
        .sheet(item: $renameEditor) { editor in
            editorTabRenameSheet(for: editor)
        }
    }

    private var officeColumns: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                editorTabBar
                OfficeDocumentTabBar(store: documents, editor: selected)
                ZStack {
                    WordProcessorView(
                        isWorkspaceVisible: isWorkspaceVisible && selected == .word,
                        session: documents.activeWord
                    )
                    .id(documents.selectedWordID)
                    .opacity(selected == .word ? 1 : 0)
                    .allowsHitTesting(selected == .word)
                    .accessibilityHidden(selected != .word)
                    SpreadsheetView(
                        isWorkspaceVisible: isWorkspaceVisible && selected == .spreadsheet,
                        session: documents.activeSheet
                    )
                    .id(documents.selectedSheetID)
                    .opacity(selected == .spreadsheet ? 1 : 0)
                    .allowsHitTesting(selected == .spreadsheet)
                    .accessibilityHidden(selected != .spreadsheet)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            filesColumn
        }
        .background(appearance.windowBackground)
        .onAppear {
            FilesSpacePreview.shared.noteDocumentsEditor(selected.rawValue)
            library.show(page: OfficeFilesPage(kind: .documents, editor: selected))
            if !searchText.isEmpty { library.query = searchText }
            library.restoreFolder()
            OfficeSaveFolder.shared.restore()
            if let folder = library.folderURL {
                OfficeSaveFolder.shared.rememberDocumentsFolder(folder)
            }
            openPendingFile()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOfficeFilesChanged)) { _ in
            library.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailDocumentsFileSaved)) { note in
            guard let raw = note.userInfo?["page"] as? String,
                  let page = OfficeFilesPage(rawValue: raw) else { return }
            let url = (note.userInfo?["url"] as? URL)
                ?? (note.userInfo?["path"] as? String).map { URL(fileURLWithPath: $0) }
            guard let url else { return }
            let folder = note.userInfo?["folder"] as? URL
            library.revealSavedFile(url, folder: folder, on: page)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenDocuments)) { _ in
            openPendingFile()
        }
        .onChange(of: searchText) { _, newValue in
            library.query = newValue
        }
        .onChange(of: selectedRaw) { _, _ in
            FilesSpacePreview.shared.noteDocumentsEditor(selected.rawValue)
            library.show(page: OfficeFilesPage(kind: .documents, editor: selected))
            if !searchText.isEmpty { library.query = searchText }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenOfficeFile)) { note in
            guard let raw = note.userInfo?["path"] as? String else { return }
            openFile(URL(fileURLWithPath: raw))
        }
    }

    private var editorTabBar: some View {
        HStack(spacing: 0) {
            OverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2) {
                ForEach(Array(OfficeEditor.allCases.enumerated()), id: \.element.id) { index, editor in
                    editorTab(editor)
                        .tabWidthEase(animateFromZero: editorTabWidthEaseReady)
                        .zIndex(Double(OfficeEditor.allCases.count - index))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.top, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .onAppear {
            DispatchQueue.main.async {
                editorTabWidthEaseReady = true
            }
        }
    }

    /// A little larger than the document tabs, and still smaller than the top workspace tabs.
    private var editorTabFontSize: Double {
        let top = appearance.workspaceTabFontSize
        let bumped = appearance.browserTabFontSize + 2
        return min(bumped, max(11, top - 2))
    }

    private func editorTab(_ editor: OfficeEditor) -> some View {
        let active = selected == editor
        let shape = FolderTabShape()
        let darkChrome = appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
        let outline = Color.white
        let fill: Color = {
            if active {
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            }
            return Color.primary.opacity(0.1 / 3)
        }()

        return Button {
            selectedRaw = editor.rawValue
        } label: {
            HStack(spacing: 7) {
                Image(systemName: editor.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? appearance.mailboxIconColor : Color.secondary)
                Text(editorTabTitle(editor))
                    .font(appearance.font(named: appearance.browserTabFontName, size: editorTabFontSize, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(.leading, FolderTabShape.defaultFlare + 8)
            .padding(.trailing, FolderTabShape.defaultFlare + 12)
            .padding(.vertical, 9)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(fill)
                FolderTabOutline()
                    .stroke(
                        active ? outline : outline.opacity(0.82),
                        style: StrokeStyle(lineWidth: active ? 2.25 : 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .folderTabRightShadow()
        .overlay {
            ImmediateTabClick(stackOrder: editor == .word ? 2 : 1) {
                selectedRaw = editor.rawValue
            }
        }
        .help("\(editorTabTitle(editor)). Right-click to rename.")
        .contextMenu {
            Button("Rename…") {
                beginRenameEditorTab(editor)
            }
            if editorTabHasCustomTitle(editor) {
                Button("Reset Name") {
                    resetEditorTabTitle(editor)
                }
            }
        }
    }

    private var storedEditorTabTitles: [String: String] {
        get {
            guard let data = editorTabTitlesRaw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([String: String].self, from: data)
            else { return [:] }
            return decoded
        }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue),
               let raw = String(data: data, encoding: .utf8) {
                editorTabTitlesRaw = raw
            }
        }
    }

    private func editorTabTitle(_ editor: OfficeEditor) -> String {
        let custom = storedEditorTabTitles[editor.rawValue]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? editor.title : custom
    }

    private func editorTabHasCustomTitle(_ editor: OfficeEditor) -> Bool {
        let custom = storedEditorTabTitles[editor.rawValue]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !custom.isEmpty && custom != editor.title
    }

    private func beginRenameEditorTab(_ editor: OfficeEditor) {
        renameEditorText = editorTabTitle(editor)
        renameEditor = editor
    }

    private func applyEditorTabRename() {
        guard let editor = renameEditor else { return }
        let trimmed = renameEditorText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var titles = storedEditorTabTitles
        if trimmed == editor.title {
            titles.removeValue(forKey: editor.rawValue)
        } else {
            titles[editor.rawValue] = trimmed
        }
        storedEditorTabTitles = titles
        renameEditor = nil
    }

    private func resetEditorTabTitle(_ editor: OfficeEditor) {
        var titles = storedEditorTabTitles
        titles.removeValue(forKey: editor.rawValue)
        storedEditorTabTitles = titles
    }

    private func editorTabRenameSheet(for editor: OfficeEditor) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Tab")
                .font(.headline)
            TextField("Tab name", text: $renameEditorText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(applyEditorTabRename)
            HStack {
                Spacer()
                Button("Cancel") { renameEditor = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: applyEditorTabRename)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.accentColor)
                    .disabled(renameEditorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear {
            if renameEditorText.isEmpty {
                renameEditorText = editorTabTitle(editor)
            }
        }
    }

    private var filesColumn: some View {
        OfficeFilesColumn(
            library: library,
            drop: OfficeFilesDrop(isEnabled: isWorkspaceVisible, takesCalendarEvents: true, onDrop: openDropped),
            onOpen: openFile
        )
    }
}

extension OfficeWorkspaceView {
    private func openFile(_ url: URL) {
        if MessagesCalendarEvents.isCalendarFile(url) {
            OfficeTreeCalendar.show(url)
            return
        }
        let editor = OfficeFileKind.editor(for: url)
        selectedRaw = editor.rawValue
        if editor == .word {
            documents.openWord(url)
        } else {
            documents.openSheet(url)
        }
    }

    private func openPendingFile() {
        guard let pending = OfficeOpenRequest.shared.peek() else { return }
        selectedRaw = pending.editor.rawValue
    }

    private func openDropped(_ providers: [NSItemProvider]) -> Bool {
        // A hidden Documents workspace must not take drops meant for the workspace on screen.
        guard isWorkspaceVisible else { return false }
        let dragging = NSPasteboard(name: .drag)
        if MessagesImageExport.isDragging, MessagesCalendarDrop.isCalendarDrag(dragging) {
            return MessagesCalendarDrop.saveToDocuments(dragging)
        }
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let value = item as? URL {
                url = value
            } else {
                url = nil
            }
            guard let url else { return }
            DispatchQueue.main.async {
                openFile(url)
            }
        }
        return true
    }
}

enum OfficeEditor: String, CaseIterable, Identifiable {
    case word
    case spreadsheet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .word: return "DagoDocs"
        case .spreadsheet: return "DagoDigits"
        }
    }

    var systemImage: String {
        switch self {
        case .word: return "doc.text"
        case .spreadsheet: return "tablecells"
        }
    }
}

enum OfficeFileKind {
    static let wordExtensions: Set<String> = [
        "txt", "text", "md", "markdown", "log", "json", "xml", "rtf", "rtfd",
        "html", "htm", "xhtml", "shtml", "doc", "docx", "docm", "dot", "dotx", "dotm",
        "odt", "ott", "fodt", "webarchive", "wordml", "pages"
    ]
    static let sheetExtensions: Set<String> = [
        "csv", "tsv", "tab", "txtcsv", "dagosheet",
        "xlsx", "xlsm", "xltx", "xltm", "xls",
        "ods", "ots", "fods", "slk", "dif"
    ]

    static func editor(for url: URL) -> OfficeEditor {
        sheetExtensions.contains(url.pathExtension.lowercased()) ? .spreadsheet : .word
    }

    /// File types the Word Save As panel can write.
    static var wordSaveTypes: [UTType] {
        [
            .rtf,
            UTType(filenameExtension: "rtfd"),
            .plainText,
            UTType(filenameExtension: "md"),
            .html,
            UTType(filenameExtension: "docx"),
            UTType(filenameExtension: "doc"),
            UTType(filenameExtension: "odt"),
        ].compactMap { $0 }
    }

    /// File types the Spreadsheet Save As panel can write.
    static var sheetSaveTypes: [UTType] {
        [
            UTType(filenameExtension: "dagosheet"),
            .commaSeparatedText,
            .tabSeparatedText,
            UTType(filenameExtension: "xlsx"),
        ].compactMap { $0 }
    }

    static func saveType(for url: URL, in types: [UTType]) -> UTType? {
        let ext = url.pathExtension.lowercased()
        return types.first { type in
            type.preferredFilenameExtension?.lowercased() == ext
                || type.tags[.filenameExtension]?.contains(where: { $0.lowercased() == ext }) == true
        }
    }

    static func isOfficeFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return wordExtensions.contains(ext) || sheetExtensions.contains(ext)
    }

    static func editor(forAttachment attachment: MailAttachment) -> OfficeEditor? {
        let ext = (attachment.filename as NSString).pathExtension.lowercased()
        if sheetExtensions.contains(ext) { return .spreadsheet }
        if wordExtensions.contains(ext) { return .word }
        let mime = attachment.mimeType.lowercased()
        if mime.contains("spreadsheet") || mime.contains("excel") || mime == "text/csv" || mime.contains("tab-separated") || mime.contains("opendocument.spreadsheet") {
            return .spreadsheet
        }
        if mime.contains("word") || mime.contains("msword") || mime.contains("rtf") || mime == "text/plain" || mime.contains("html") || mime.contains("wordprocessingml") || mime.contains("opendocument.text") || mime.hasPrefix("text/") {
            return .word
        }
        return nil
    }

    static func filename(for attachment: MailAttachment, editor: OfficeEditor) -> String {
        let safe = attachment.filename.replacingOccurrences(of: "/", with: "_")
        let ext = (safe as NSString).pathExtension.lowercased()
        if wordExtensions.contains(ext) || sheetExtensions.contains(ext) { return safe }
        let mime = attachment.mimeType.lowercased()
        let fallback: String
        if editor == .spreadsheet {
            if mime.contains("opendocument.spreadsheet") {
                fallback = "ods"
            } else if mime.contains("sheet") || mime.contains("excel") || safe.lowercased().hasSuffix("xlsx") {
                fallback = "xlsx"
            } else if mime.contains("tab-separated") {
                fallback = "tsv"
            } else {
                fallback = "csv"
            }
        } else if mime.contains("wordprocessingml") {
            fallback = "docx"
        } else if mime.contains("opendocument.text") {
            fallback = "odt"
        } else if mime.contains("msword") || mime.contains("ms-word") {
            fallback = "doc"
        } else if mime.contains("rtf") {
            fallback = "rtf"
        } else if mime.contains("html") {
            fallback = "html"
        } else {
            fallback = "txt"
        }
        return safe + "." + fallback
    }
}

/// Holds a document or spreadsheet until the Documents tab is ready to open it.
@MainActor
final class OfficeOpenRequest {
    static let shared = OfficeOpenRequest()

    private(set) var path: String?
    private(set) var editor: OfficeEditor?

    func peek() -> (path: String, editor: OfficeEditor)? {
        guard let path, let editor else { return nil }
        return (path, editor)
    }

    func take(for editor: OfficeEditor) -> URL? {
        guard self.editor == editor, let path else { return nil }
        self.path = nil
        self.editor = nil
        return URL(fileURLWithPath: path)
    }

    func request(url: URL, editor: OfficeEditor) {
        path = url.path
        self.editor = editor
        UserDefaults.standard.set(editor.rawValue, forKey: "dagomail.office.selectedEditor")
        NotificationCenter.default.post(name: .dagoMailOpenDocuments, object: nil)
        NotificationCenter.default.post(
            name: editor == .word ? .dagoMailOpenWordFile : .dagoMailOpenSheetFile,
            object: nil,
            userInfo: ["path": url.path]
        )
    }
}

/// Opens word-processor and spreadsheet files in the Documents tab.
@MainActor
enum OfficeOpening {
    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard url.isFileURL, OfficeFileKind.isOfficeFile(url) else { return false }
        let editor = OfficeFileKind.editor(for: url)
        OfficeOpenRequest.shared.request(url: url, editor: editor)
        return true
    }

    @discardableResult
    static func open(attachment: MailAttachment) -> Bool {
        guard let editor = OfficeFileKind.editor(forAttachment: attachment),
              let data = attachment.data else { return false }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDeskDocuments", isDirectory: true)
            .appendingPathComponent(attachment.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(OfficeFileKind.filename(for: attachment, editor: editor))
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return false
        }
        return open(url)
    }
}

extension Notification.Name {
    static let dagoMailOpenOfficeFile = Notification.Name("com.whigumstyx.MacPopMail.openOfficeFile")
    static let dagoMailOpenWordFile = Notification.Name("com.whigumstyx.MacPopMail.openWordFile")
    static let dagoMailOpenSheetFile = Notification.Name("com.whigumstyx.MacPopMail.openSheetFile")
    static let dagoMailDeleteSheetRow = Notification.Name("com.whigumstyx.MacPopMail.deleteSheetRow")
    static let dagoMailClearSheetCells = Notification.Name("com.whigumstyx.MacPopMail.clearSheetCells")
    static let dagoMailMoveSheetSelection = Notification.Name("com.whigumstyx.MacPopMail.moveSheetSelection")
    static let dagoMailBeginSheetEdit = Notification.Name("com.whigumstyx.MacPopMail.beginSheetEdit")
    static let dagoMailOfficeFilesChanged = Notification.Name("com.whigumstyx.MacPopMail.officeFilesChanged")
    static let dagoMailDocumentsFileSaved = Notification.Name("com.whigumstyx.MacPopMail.documentsFileSaved")
}

/// Folder Save writes into for PDF, Word, and Spreadsheet.
@MainActor
final class OfficeSaveFolder: ObservableObject {
    static let shared = OfficeSaveFolder()

    @Published private(set) var folderURL: URL?
    @Published private(set) var documentsFolderURL: URL?

    private var accessedURL: URL?
    private var documentsAccessedURL: URL?
    private let bookmarkKey = "dagomail.office.saveFolderBookmark"

    var folderName: String {
        folderURL?.lastPathComponent ?? "No folder chosen"
    }

    var documentsFolderName: String {
        documentsFolderURL?.lastPathComponent ?? folderName
    }

    func restore() {
        guard folderURL == nil else { return }
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return }
        guard !Self.isTemporary(url) else { return }
        rememberFolder(url)
    }

    func rememberFolder(_ url: URL) {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let folder = (exists && isDirectory.boolValue) || url.hasDirectoryPath ? url : url.deletingLastPathComponent()
        if folderURL?.standardizedFileURL == folder.standardizedFileURL { return }
        accessedURL?.stopAccessingSecurityScopedResource()
        if folder.startAccessingSecurityScopedResource() {
            accessedURL = folder
        } else {
            accessedURL = nil
        }
        folderURL = folder
        if let data = try? folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    func rememberFile(_ url: URL) {
        guard !Self.isTemporary(url) else { return }
        rememberFolder(url.deletingLastPathComponent())
    }

    func rememberDocumentsFolder(_ url: URL) {
        rememberFolder(url)
        if documentsFolderURL?.standardizedFileURL == url.standardizedFileURL { return }
        documentsAccessedURL?.stopAccessingSecurityScopedResource()
        if url.startAccessingSecurityScopedResource() {
            documentsAccessedURL = url
        } else {
            documentsAccessedURL = nil
        }
        documentsFolderURL = url
    }

    @discardableResult
    func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder Save should use"
        if let folderURL {
            panel.directoryURL = folderURL
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        rememberFolder(url)
        rememberDocumentsFolder(url)
        return url
    }

    /// Keeps an open file when it already lives in the current folder. Otherwise makes a new file there.
    func saveURL(fileURL: URL?, suggestedName: String, documents: Bool = false) -> URL? {
        let preferred = documents ? (documentsFolderURL ?? folderURL) : folderURL
        guard let folder = preferred ?? fileURL?.deletingLastPathComponent() else { return nil }
        if folderURL == nil, !Self.isTemporary(folder) {
            rememberFolder(folder)
        }
        if let fileURL, contains(fileURL, in: folder) {
            return fileURL
        }
        return uniqueURL(folder: folder, name: suggestedName)
    }

    /// Files copied out of mail or the web sit in the temporary folder, which macOS can empty.
    nonisolated static func isTemporary(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let roots = [temp, "/tmp", "/private/tmp", "/var/folders", "/private/var/folders"]
        return roots.contains { root in
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return path == root || path.hasPrefix(prefix)
        }
    }

    /// Keeps `url` unless it is in the temporary folder. Then asks for a lasting folder and uses a new name there.
    func lastingSaveURL(_ url: URL, suggestedName: String) -> URL? {
        guard Self.isTemporary(url) else { return url }
        guard let folder = chooseFolder(), !Self.isTemporary(folder) else { return nil }
        return uniqueURL(folder: folder, name: suggestedName)
    }

    func prepareSavePanel(_ panel: NSSavePanel, documents: Bool = false) {
        let folder = documents ? (documentsFolderURL ?? folderURL) : folderURL
        if let folder, !Self.isTemporary(folder) {
            panel.directoryURL = folder
        }
    }

    func noteSaved(_ url: URL, documentsPage: OfficeFilesPage? = nil) {
        NotificationCenter.default.post(name: .dagoMailOfficeFilesChanged, object: nil)
        guard let documentsPage, documentsPage == .dagodocs || documentsPage == .dagodigits else { return }
        let folder = Self.savedFolder(for: url)
        NotificationCenter.default.post(
            name: .dagoMailDocumentsFileSaved,
            object: nil,
            userInfo: ["url": url, "folder": folder, "path": url.path, "page": documentsPage.rawValue]
        )
    }

    /// Prefers the Save As panel folder, which can list the directory the file was written into.
    private static func savedFolder(for url: URL) -> URL {
        let parent = url.deletingLastPathComponent()
        if let directory = OfficeSaveAsPanel.lastDirectoryURL,
           directory.standardizedFileURL.path == parent.standardizedFileURL.path {
            return directory
        }
        return parent
    }

    private func contains(_ file: URL, in folder: URL) -> Bool {
        let folderPath = folder.standardizedFileURL.path
        let filePath = file.standardizedFileURL.path
        let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
        return filePath == folderPath || filePath.hasPrefix(prefix)
    }

    private func uniqueURL(folder: URL, name: String) -> URL {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var candidate = folder.appendingPathComponent(name)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            candidate = folder.appendingPathComponent(next)
            index += 1
        }
        return candidate
    }
}

/// Save and Save As controls. Save writes into the folder named here.
struct OfficeSaveArea: View {
    var canSave: Bool = true
    var usesDocumentsFolder: Bool = false
    var save: () -> Void
    var saveAs: () -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var folder = OfficeSaveFolder.shared
    @ObservedObject private var buttonBars = ButtonBarLayout.shared

    private static let saveBarEntries = [
        ButtonBarEntry(id: "folder", title: "Folder…"),
        ButtonBarEntry(id: "save", title: "Save"),
        ButtonBarEntry(id: "saveAs", title: "Save As…")
    ]

    var body: some View {
        HStack(spacing: 10) {
            Text("Save")
                .font(appearance.uiFontCaption.weight(.semibold))
            Text(usesDocumentsFolder ? folder.documentsFolderName : folder.folderName)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help((usesDocumentsFolder ? folder.documentsFolderURL : folder.folderURL)?.path ?? "Choose the folder Save should use")
            if buttonBars.visibleIDs(bar: "saveArea", entries: Self.saveBarEntries).contains("folder") {
                Button("Folder…") { folder.chooseFolder() }
                    .buttonStyle(EmulatorBarButtonStyle())
            }
            Spacer(minLength: 8)
            ButtonBarItems(
                bar: "saveArea",
                entries: Self.saveBarEntries.filter { $0.id != "folder" },
                spacing: 0,
                overlap: FolderTabShape.defaultFlare * 2
            ) { id in
                switch id {
                case "save":
                    Button("Save", action: save)
                        .buttonStyle(OfficeFolderTabButtonStyle())
                        .disabled(!canSave)
                case "saveAs":
                    Button("Save As…", action: saveAs)
                        .buttonStyle(OfficeFolderTabButtonStyle())
                        .disabled(!canSave)
                default:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("saveArea", title: "Save Buttons", entries: Self.saveBarEntries)
    }
}

/// Writes a PDF and opens it in the DagoDesk PDF viewer.
enum OfficePDFExport {
    @MainActor
    static func saveAndOpen(suggestedName: String, message: String = "Save this document as a PDF", write: (URL) -> Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        TransferStatus.beginExport(title: "Exporting PDF…", detail: url.lastPathComponent, fraction: nil)
        let accessed = url.startAccessingSecurityScopedResource()
        let wrote = write(url)
        guard wrote else {
            if accessed { url.stopAccessingSecurityScopedResource() }
            TransferStatus.fail("Couldn’t export PDF", detail: url.lastPathComponent)
            return
        }
        PDFTabStore.shared.open(url: url)
        NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
        if accessed { url.stopAccessingSecurityScopedResource() }
        TransferStatus.succeed("Exported \(url.lastPathComponent)")
    }

    static func writeWordPDF(_ text: NSAttributedString, to url: URL) -> Bool {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let inset: CGFloat = 54
        let textRect = page.insetBy(dx: inset, dy: inset)
        let data = NSMutableData()
        var media = page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { return false }
        let prepared = NSMutableAttributedString(attributedString: text)
        if prepared.length > 0 {
            prepared.enumerateAttribute(.font, in: NSRange(location: 0, length: prepared.length)) { value, range, _ in
                if value == nil {
                    prepared.addAttribute(.font, value: NSFont.systemFont(ofSize: 14), range: range)
                }
            }
        }
        let framesetter = CTFramesetterCreateWithAttributedString(prepared)
        var location = 0
        let length = prepared.length
        if length == 0 {
            context.beginPDFPage(nil)
            context.endPDFPage()
        } else {
            repeat {
                context.beginPDFPage(nil)
                context.saveGState()
                context.textMatrix = .identity
                context.translateBy(x: 0, y: page.height)
                context.scaleBy(x: 1, y: -1)
                let path = CGPath(rect: CGRect(x: textRect.minX, y: page.height - textRect.maxY, width: textRect.width, height: textRect.height), transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
                CTFrameDraw(frame, context)
                let visible = CTFrameGetVisibleStringRange(frame)
                location += max(visible.length, 1)
                context.restoreGState()
                context.endPDFPage()
            } while location < length
        }
        context.closePDF()
        do {
            try (data as Data).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func writeSheetPDF(
        rowCount: Int,
        columnCount: Int,
        display: (Int, Int) -> String,
        bold: (Int, Int) -> Bool,
        to url: URL
    ) -> Bool {
        let page = CGRect(x: 0, y: 0, width: 792, height: 612)
        let margin: CGFloat = 28
        let rowHeight: CGFloat = 18
        let headerHeight: CGFloat = 20
        let rowHeaderWidth: CGFloat = 28
        let usableWidth = page.width - margin * 2 - rowHeaderWidth
        let columnWidth = usableWidth / CGFloat(max(columnCount, 1))
        let rowsPerPage = max(1, Int((page.height - margin * 2 - headerHeight) / rowHeight))
        let data = NSMutableData()
        var media = page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { return false }

        var row = 0
        repeat {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let top = page.height - margin
            drawSheetText(" ", in: CGRect(x: margin, y: top - headerHeight, width: rowHeaderWidth, height: headerHeight), bold: true)
            for column in 0..<columnCount {
                let rect = CGRect(
                    x: margin + rowHeaderWidth + CGFloat(column) * columnWidth,
                    y: top - headerHeight,
                    width: columnWidth,
                    height: headerHeight
                )
                drawSheetText(SpreadsheetSession.columnName(column), in: rect, bold: true)
            }
            let end = min(rowCount, row + rowsPerPage)
            for current in row..<end {
                let y = top - headerHeight - CGFloat(current - row + 1) * rowHeight
                drawSheetText("\(current + 1)", in: CGRect(x: margin, y: y, width: rowHeaderWidth, height: rowHeight), bold: true)
                for column in 0..<columnCount {
                    let rect = CGRect(
                        x: margin + rowHeaderWidth + CGFloat(column) * columnWidth,
                        y: y,
                        width: columnWidth,
                        height: rowHeight
                    )
                    drawSheetText(display(current, column), in: rect, bold: bold(current, column))
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
            row = end
        } while row < rowCount

        context.closePDF()
        do {
            try (data as Data).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func drawSheetText(_ text: String, in rect: CGRect, bold: Bool) {
        let path = NSBezierPath(rect: rect)
        NSColor.black.setStroke()
        path.lineWidth = 0.4
        path.stroke()
        let font = bold ? NSFont.boldSystemFont(ofSize: 8) : NSFont.systemFont(ofSize: 8)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let drawn = (text as NSString).boundingRect(
            with: CGSize(width: rect.width - 4, height: rect.height),
            options: [.usesLineFragmentOrigin],
            attributes: attributes
        )
        let point = CGPoint(x: rect.minX + 2, y: rect.minY + max(1, (rect.height - drawn.height) / 2))
        (text as NSString).draw(at: point, withAttributes: attributes)
    }
}

/// Saves an export and opens it in Word, Spreadsheet, or the PDF viewer.
enum OfficeExport {
    @MainActor
    static func saveAndOpen(
        suggestedName: String,
        contentType: UTType,
        message: String,
        write: (URL) -> Bool
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        TransferStatus.beginExport(title: "Exporting…", detail: url.lastPathComponent, fraction: nil)
        let accessed = url.startAccessingSecurityScopedResource()
        let wrote = write(url)
        guard wrote else {
            if accessed { url.stopAccessingSecurityScopedResource() }
            TransferStatus.fail("Couldn’t export", detail: url.lastPathComponent)
            return
        }
        if contentType == .pdf {
            PDFTabStore.shared.open(url: url)
            NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
        } else {
            _ = OfficeOpening.open(url)
        }
        if accessed { url.stopAccessingSecurityScopedResource() }
        TransferStatus.succeed("Exported \(url.lastPathComponent)")
    }

    static func rows(fromText text: String) -> [[String]] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let value = String(line)
            if value.contains("\t") {
                return value.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            }
            return [value]
        }
    }

    static func csv(from rows: [[String]]) -> String {
        rows.map { row in
            row.map(csvField).joined(separator: ",")
        }.joined(separator: "\n")
    }

    static func documentText(from rows: [[String]]) -> String {
        rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
    }

    static func trimmed(_ rows: [[String]]) -> [[String]] {
        var lastRow = -1
        var lastColumn = -1
        for (rowIndex, row) in rows.enumerated() {
            for (columnIndex, cell) in row.enumerated() where !cell.isEmpty {
                lastRow = max(lastRow, rowIndex)
                lastColumn = max(lastColumn, columnIndex)
            }
        }
        guard lastRow >= 0, lastColumn >= 0 else { return [[""]] }
        return rows.prefix(lastRow + 1).map { row in
            (0...lastColumn).map { column in column < row.count ? row[column] : "" }
        }
    }

    private static func csvField(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}

/// A Word document, spreadsheet, or PDF that can be asked about its unsaved changes before it closes.
@MainActor
protocol OfficeClosableDocument: AnyObject {
    var isDirty: Bool { get }
    var statusIsError: Bool { get set }
    var closePromptName: String { get }
    var closeSaveError: String? { get }
    var hasUnsavedChanges: Bool { get }
    /// True once this document's editor has been on screen. Preloaded editors start false.
    var editorWasShown: Bool { get set }
    func prepareForClose()
    func save()
    func discardUnsavedChanges()
}

/// Asks whether to save a changed document before it closes.
@MainActor
enum OfficeClosePrompt {
    private static var isAsking = false

    /// Returns true when the document may close. Cancel, or a Save that does not finish, keeps it open.
    static func confirmClose(_ document: OfficeClosableDocument, reveal: () -> Void = {}) -> Bool {
        document.prepareForClose()
        guard document.hasUnsavedChanges else { return true }
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        reveal()

        let name = document.closePromptName.isEmpty ? "Untitled" : document.closePromptName
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Do you want to save the changes you made to “\(name)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        let dontSave = alert.addButton(withTitle: "Don’t Save")
        dontSave.keyEquivalent = "d"
        dontSave.keyEquivalentModifierMask = [.command]
        dontSave.hasDestructiveAction = true
        let cancel = alert.addButton(withTitle: "Cancel")
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []

        switch runInFront(alert) {
        case .alertFirstButtonReturn:
            let earlierError = document.statusIsError
            let earlierMessage = document.closeSaveError
            document.statusIsError = false
            bringAppForward()
            document.save()
            if !document.isDirty { return true }
            if !document.statusIsError, earlierError, document.closeSaveError == earlierMessage {
                document.statusIsError = true
                return false
            }
            if document.statusIsError {
                let failure = NSAlert()
                failure.alertStyle = .warning
                failure.messageText = document.closeSaveError ?? "Could not save “\(name)”."
                failure.informativeText = "The document is still open. Try Save As… to choose another place."
                failure.addButton(withTitle: "OK")
                _ = runInFront(failure)
            }
            return false
        case .alertSecondButtonReturn:
            document.discardUnsavedChanges()
            return true
        default:
            return false
        }
    }

    /// Shows an alert on screen, above every DagoDesk window, and gives it the keyboard.
    private static func runInFront(_ alert: NSAlert) -> NSApplication.ModalResponse {
        bringAppForward()
        alert.layout()
        let window = alert.window
        let level = NSWindow.Level(rawValue: frontLevel() + 1)
        window.level = level
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.canHide = false
        centerOnScreen(window)

        // NSAlert places its window when it starts, so place and raise it again inside the modal loop.
        let raise = Timer(
            timeInterval: 0,
            target: OfficeClosePromptRaiser.shared,
            selector: #selector(OfficeClosePromptRaiser.raise(_:)),
            userInfo: OfficeClosePromptRaiser.Request(window: window, level: level),
            repeats: false
        )
        RunLoop.main.add(raise, forMode: .modalPanel)
        RunLoop.main.add(raise, forMode: .common)
        OfficeClosePromptRaiser.shared.requestAttentionIfNeeded()
        let response = alert.runModal()
        raise.invalidate()
        return response
    }

    private static func bringAppForward() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        NSApp.activate()
        _ = NSRunningApplication.current.activate(options: [.activateAllWindows])
        let main = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isMiniaturized && $0.styleMask.contains(.titled) })
        if let main {
            if main.isMiniaturized { main.deminiaturize(nil) }
            if main.isVisible { main.orderFront(nil) }
        }
    }

    /// The highest level DagoDesk uses, and never below the modal panel level of a pending quit.
    private static func frontLevel() -> Int {
        let highest = NSApp.windows.filter { $0.isVisible }.map { $0.level.rawValue }.max() ?? 0
        return min(max(highest, NSWindow.Level.modalPanel.rawValue), NSWindow.Level.statusBar.rawValue)
    }

    static func centerOnScreen(_ window: NSWindow) {
        let host = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0 !== window && $0.canBecomeMain })
        guard let screen = host?.screen ?? NSScreen.main ?? NSScreen.screens.first else {
            window.center()
            return
        }
        let area = screen.visibleFrame
        let size = window.frame.size
        var anchor = area
        if let host, host !== window, host.isVisible {
            let shared = host.frame.intersection(area)
            if !shared.isNull, shared.width >= size.width, shared.height >= size.height { anchor = shared }
        }
        let x = min(max(anchor.midX - size.width / 2, area.minX), max(area.minX, area.maxX - size.width))
        let y = min(max(anchor.midY - size.height / 2, area.minY), max(area.minY, area.maxY - size.height))
        window.setFrameOrigin(CGPoint(x: x, y: y))
    }

    /// Documents the user has seen, from stores that already exist.
    private static func openDocuments() -> [OfficeClosableDocument] {
        var documents: [OfficeClosableDocument] = []
        if let office = OfficeDocumentStore.existing {
            for tab in office.wordTabs {
                if let session = tab.word { documents.append(session) }
            }
            for tab in office.sheetTabs {
                if let session = tab.sheet { documents.append(session) }
            }
        }
        if let pdfs = PDFTabStore.existing {
            for tab in pdfs.tabs { documents.append(tab.session) }
        }
        return documents.filter { $0.editorWasShown }
    }

    /// True when quitting DagoDesk has to ask about at least one unsaved document.
    static func hasDocumentsToReview() -> Bool {
        var found = false
        for document in openDocuments() {
            document.prepareForClose()
            if document.hasUnsavedChanges { found = true }
        }
        return found
    }

    /// Before DagoDesk quits, asks about every open document that has unsaved changes.
    static func confirmQuit() -> Bool {
        for document in openDocuments() where document.hasUnsavedChanges {
            guard confirmClose(document) else { return false }
        }
        return true
    }
}

/// Asks about unsaved documents after AppKit's quit request returns, then answers that request.
@MainActor
final class OfficeQuitReview: NSObject {
    static let shared = OfficeQuitReview()

    private var pending = false
    private var asking = false

    func begin() -> NSApplication.TerminateReply {
        if pending { return .terminateLater }
        guard OfficeClosePrompt.hasDocumentsToReview() else { return .terminateNow }
        pending = true
        asking = false
        // While it waits for the answer, AppKit runs in the modal panel mode.
        perform(
            #selector(review),
            with: nil,
            afterDelay: 0,
            inModes: [.common, .modalPanel, .default, .eventTracking]
        )
        return .terminateLater
    }

    @objc private func review() {
        guard pending, !asking else { return }
        asking = true
        let mayQuit = OfficeClosePrompt.confirmQuit()
        pending = false
        asking = false
        NSApp.reply(toApplicationShouldTerminate: mayQuit)
    }
}

/// Raises the save prompt once its modal loop is running.
@MainActor
private final class OfficeClosePromptRaiser: NSObject {
    @MainActor
    final class Request: NSObject {
        let window: NSWindow
        let level: NSWindow.Level

        init(window: NSWindow, level: NSWindow.Level) {
            self.window = window
            self.level = level
        }
    }

    static let shared = OfficeClosePromptRaiser()

    func requestAttentionIfNeeded() {
        if !NSApp.isActive { _ = NSApp.requestUserAttention(.criticalRequest) }
    }

    @objc func raise(_ timer: Timer) {
        guard let request = timer.userInfo as? Request else { return }
        let window = request.window
        guard NSApp.modalWindow === window else { return }
        window.level = request.level
        window.alphaValue = 1
        OfficeClosePrompt.centerOnScreen(window)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        let later = Timer(timeInterval: 0.2, target: self, selector: #selector(keepInFront(_:)), userInfo: request, repeats: false)
        RunLoop.main.add(later, forMode: .modalPanel)
    }

    @objc private func keepInFront(_ timer: Timer) {
        guard let request = timer.userInfo as? Request else { return }
        let window = request.window
        guard NSApp.modalWindow === window else { return }
        window.level = request.level
        let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(window.frame) }
        if !onScreen { OfficeClosePrompt.centerOnScreen(window) }
        if !NSApp.isActive { NSApp.activate() }
        window.orderFrontRegardless()
        window.makeKey()
    }
}

/// One open PDF and the session that holds it.
struct PDFTab: Identifiable {
    let id: UUID
    let session: PDFViewerSession
}

/// Open PDF tabs. Opening a PDF selects its tab or adds a new one.
@MainActor
final class PDFTabStore: ObservableObject {
    private static var instance: PDFTabStore?

    static var shared: PDFTabStore {
        if let instance { return instance }
        let store = PDFTabStore()
        instance = store
        return store
    }

    /// The store when it already exists. Reading this never creates one.
    static var existing: PDFTabStore? { instance }

    @Published private(set) var tabs: [PDFTab]
    @Published var selectedID: UUID

    var active: PDFViewerSession {
        tabs.first(where: { $0.id == selectedID })?.session ?? tabs[0].session
    }

    private init() {
        let session = PDFViewerSession()
        let tab = PDFTab(id: UUID(), session: session)
        tabs = [tab]
        selectedID = tab.id
    }

    func select(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        if id != selectedID {
            active.prepareForClose()
        }
        selectedID = id
    }

    func addBlank() {
        active.prepareForClose()
        if active.document == nil {
            active.newBlankDocument()
            objectWillChange.send()
            return
        }
        let session = PDFViewerSession()
        session.newBlankDocument()
        let tab = PDFTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
    }

    /// Starts a new unsaved PDF tab and leaves every open PDF as it is.
    func openNewDocument(_ data: Data, named name: String) -> Bool {
        active.prepareForClose()
        active.restoreLastDocumentIfNeeded()
        let base = (name as NSString).deletingPathExtension
        let taken = Set(tabs.map { $0.session.fileName.lowercased() })
        var title = base + ".pdf"
        var number = 2
        while taken.contains(title.lowercased()) {
            title = "\(base) \(number).pdf"
            number += 1
        }
        if active.document == nil {
            guard active.loadNewDocument(data, named: title) else { return false }
            objectWillChange.send()
            return true
        }
        let session = PDFViewerSession()
        guard session.loadNewDocument(data, named: title) else { return false }
        let tab = PDFTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
        return true
    }

    func open(url: URL) {
        active.prepareForClose()
        if let existing = tabs.first(where: { $0.session.fileURL?.standardizedFileURL == url.standardizedFileURL }) {
            selectedID = existing.id
            return
        }
        if active.document == nil {
            active.open(url: url)
            objectWillChange.send()
            return
        }
        let session = PDFViewerSession()
        session.open(url: url)
        let tab = PDFTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
    }

    func openFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a PDF to open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func openDropped(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url else { return }
            DispatchQueue.main.async {
                self.open(url: url)
            }
        }
        return true
    }

    func close(_ id: UUID) {
        guard let closing = tabs.first(where: { $0.id == id })?.session else { return }
        guard OfficeClosePrompt.confirmClose(closing, reveal: { select(id) }) else { return }
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            closing.forgetBookmark()
            let tab = PDFTab(id: UUID(), session: PDFViewerSession())
            tabs = [tab]
            selectedID = tab.id
        } else if selectedID == id {
            selectedID = tabs[min(index, tabs.count - 1)].id
        }
    }
}

/// One open Word document or spreadsheet.
struct OfficeDocumentTab: Identifiable {
    let id: UUID
    let editor: OfficeEditor
    let word: WordProcessorSession?
    let sheet: SpreadsheetSession?
}

/// Open document and spreadsheet tabs.
@MainActor
final class OfficeDocumentStore: ObservableObject {
    private static var instance: OfficeDocumentStore?

    static var shared: OfficeDocumentStore {
        if let instance { return instance }
        let store = OfficeDocumentStore()
        instance = store
        return store
    }

    /// The store when it already exists. Reading this never creates one.
    static var existing: OfficeDocumentStore? { instance }

    @Published private(set) var wordTabs: [OfficeDocumentTab]
    @Published private(set) var sheetTabs: [OfficeDocumentTab]
    @Published var selectedWordID: UUID
    @Published var selectedSheetID: UUID

    var activeWord: WordProcessorSession {
        wordTabs.first(where: { $0.id == selectedWordID })?.word ?? wordTabs[0].word!
    }

    var activeSheet: SpreadsheetSession {
        sheetTabs.first(where: { $0.id == selectedSheetID })?.sheet ?? sheetTabs[0].sheet!
    }

    private init() {
        let word = OfficeDocumentTab(id: UUID(), editor: .word, word: WordProcessorSession(), sheet: nil)
        let sheet = OfficeDocumentTab(id: UUID(), editor: .spreadsheet, word: nil, sheet: SpreadsheetSession())
        wordTabs = [word]
        sheetTabs = [sheet]
        selectedWordID = word.id
        selectedSheetID = sheet.id
    }

    func addWord() {
        activeWord.stashText()
        let tab = OfficeDocumentTab(id: UUID(), editor: .word, word: WordProcessorSession(), sheet: nil)
        wordTabs.append(tab)
        selectedWordID = tab.id
    }

    func addSheet() {
        let tab = OfficeDocumentTab(id: UUID(), editor: .spreadsheet, word: nil, sheet: SpreadsheetSession())
        sheetTabs.append(tab)
        selectedSheetID = tab.id
    }

    func selectWord(_ id: UUID) {
        guard id != selectedWordID else { return }
        activeWord.stashText()
        selectedWordID = id
    }

    func selectSheet(_ id: UUID) {
        selectedSheetID = id
    }

    func openWord(_ url: URL) {
        if let existing = wordTabs.first(where: { $0.word?.fileURL?.standardizedFileURL == url.standardizedFileURL }) {
            selectWord(existing.id)
            return
        }
        if activeWord.fileURL == nil && !activeWord.isDirty {
            activeWord.open(url: url)
            objectWillChange.send()
            return
        }
        addWord()
        activeWord.open(url: url)
        objectWillChange.send()
    }

    func openSheet(_ url: URL) {
        if let existing = sheetTabs.first(where: { $0.sheet?.fileURL?.standardizedFileURL == url.standardizedFileURL }) {
            selectedSheetID = existing.id
            return
        }
        activeSheet.prepareForClose()
        if activeSheet.fileURL == nil && !activeSheet.isDirty {
            activeSheet.open(url: url)
            objectWillChange.send()
            return
        }
        addSheet()
        activeSheet.open(url: url)
        objectWillChange.send()
    }

    func openWordFromPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a document"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openWord(url)
    }

    func openSheetFromPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a spreadsheet"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openSheet(url)
    }

    func openDropped(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            guard let url else { return }
            DispatchQueue.main.async {
                if OfficeFileKind.editor(for: url) == .word {
                    self.openWord(url)
                } else {
                    self.openSheet(url)
                }
            }
        }
        return true
    }

    func closeWord(_ id: UUID) {
        guard let session = wordTabs.first(where: { $0.id == id })?.word else { return }
        guard OfficeClosePrompt.confirmClose(session, reveal: { selectWord(id) }) else { return }
        guard let index = wordTabs.firstIndex(where: { $0.id == id }) else { return }
        session.stashText()
        wordTabs.remove(at: index)
        if wordTabs.isEmpty {
            let tab = OfficeDocumentTab(id: UUID(), editor: .word, word: WordProcessorSession(), sheet: nil)
            wordTabs = [tab]
            selectedWordID = tab.id
        } else if selectedWordID == id {
            selectedWordID = wordTabs[min(index, wordTabs.count - 1)].id
        }
    }

    func closeSheet(_ id: UUID) {
        guard let session = sheetTabs.first(where: { $0.id == id })?.sheet else { return }
        guard OfficeClosePrompt.confirmClose(session, reveal: { selectSheet(id) }) else { return }
        guard let index = sheetTabs.firstIndex(where: { $0.id == id }) else { return }
        sheetTabs.remove(at: index)
        if sheetTabs.isEmpty {
            addSheet()
        } else if selectedSheetID == id {
            selectedSheetID = sheetTabs[min(index, sheetTabs.count - 1)].id
        }
    }
}

/// Blue folder tabs for open PDFs, with Add New Document at the end.
struct PDFDocumentTabBar: View {
    @ObservedObject var tabs: PDFTabStore
    @ObservedObject private var active: PDFViewerSession

    init(tabs: PDFTabStore) {
        self.tabs = tabs
        _active = ObservedObject(wrappedValue: tabs.active)
    }

    var body: some View {
        // Read the active name so a rename refreshes the tab titles.
        let _ = active.fileName
        DocumentTabBar(
            items: tabs.tabs.map { tab in
                DocumentTabItem(
                    id: tab.id,
                    title: tab.session.fileName.isEmpty ? "Untitled PDF" : tab.session.fileName,
                    systemImage: "doc.richtext"
                )
            },
            selectedID: tabs.selectedID,
            onSelect: { tabs.select($0) },
            onClose: { tabs.close($0) },
            onAdd: { tabs.addBlank() }
        )
    }
}

/// Blue folder tabs for the open documents or spreadsheets.
struct OfficeDocumentTabBar: View {
    @ObservedObject var store: OfficeDocumentStore
    var editor: OfficeEditor

    var body: some View {
        let tabs = editor == .word ? store.wordTabs : store.sheetTabs
        let selected = editor == .word ? store.selectedWordID : store.selectedSheetID
        DocumentTabBar(
            items: tabs.map { tab in
                let name = editor == .word ? (tab.word?.fileName ?? "Untitled") : (tab.sheet?.fileName ?? "Untitled")
                return DocumentTabItem(
                    id: tab.id,
                    title: name,
                    systemImage: editor.systemImage
                )
            },
            selectedID: selected,
            onSelect: { id in
                if editor == .word {
                    store.selectWord(id)
                } else {
                    store.selectSheet(id)
                }
            },
            onClose: { id in
                if editor == .word {
                    store.closeWord(id)
                } else {
                    store.closeSheet(id)
                }
            },
            onAdd: {
                if editor == .word {
                    store.addWord()
                } else {
                    store.addSheet()
                }
            }
        )
    }
}

struct DocumentTabItem: Identifiable {
    var id: UUID
    var title: String
    var systemImage: String
    var dirty = false
}

/// Folder tabs in the same blue outline as the Browser page tabs.
struct DocumentTabBar: View {
    var items: [DocumentTabItem]
    var selectedID: UUID?
    var onSelect: (UUID) -> Void
    var onClose: (UUID) -> Void
    var onAdd: (() -> Void)? = nil

    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var tabWidthEaseReady = false
    @State private var collapsingIDs: Set<UUID> = []

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            OverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    documentTab(item, index: index)
                        .tabWidthEase(
                            collapsed: collapsingIDs.contains(item.id),
                            animateFromZero: tabWidthEaseReady
                        )
                        .zIndex(Double(items.count - index))
                }
                if onAdd != nil {
                    addTab
                        .tabWidthEase(animateFromZero: tabWidthEaseReady)
                        .zIndex(0.5)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.top, 8)
        }
        .frame(height: max(44, CGFloat(appearance.browserTabFontSize) + 31))
        .background(appearance.themeTemplate.chromeBackground)
        .onAppear {
            DispatchQueue.main.async {
                tabWidthEaseReady = true
            }
        }
    }

    private func closeEasing(_ id: UUID) {
        guard !collapsingIDs.contains(id) else { return }
        collapsingIDs.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            onClose(id)
            collapsingIDs.remove(id)
        }
    }

    private func documentTab(_ item: DocumentTabItem, index: Int) -> some View {
        let selected = item.id == selectedID
        let shape = FolderTabShape()
        let outline = Color(red: 0, green: 122 / 255, blue: 1)
        let darkChrome = appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
        return HStack(spacing: 6) {
            Button {
                onSelect(item.id)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selected ? appearance.mailboxIconColor : Color.secondary)
                    Text((item.dirty ? "• " : "") + item.title)
                        .font(appearance.browserTabFont(weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                        .lineLimit(1)
                        .frame(maxWidth: 140, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                closeEasing(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close tab")
        }
        .padding(.leading, FolderTabShape.defaultFlare + 6)
        .padding(.trailing, FolderTabShape.defaultFlare + 10)
        .padding(.vertical, 8)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(selected ? Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3) : Color.primary.opacity(0.1 / 3))
                if selected {
                    shape.fill(outline.opacity(darkChrome ? 0.14 / 3 : 0.1 / 3))
                }
                FolderTabOutline()
                    .stroke(
                        selected ? outline : outline.opacity(0.82),
                        style: StrokeStyle(lineWidth: selected ? 2.25 : 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .folderTabRightShadow()
        .folderTabHoverHighlight()
        .help(item.title)
        .overlay {
            ImmediateTabClick(stackOrder: Double(items.count - index)) {
                onSelect(item.id)
            }
            .allowsHitTesting(false)
        }
    }

    private var addTab: some View {
        let shape = FolderTabShape()
        return Button(action: { onAdd?() }) {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text("Add New Document")
                    .font(appearance.browserTabFont)
                    .lineLimit(1)
                    .foregroundStyle(Color.primary.opacity(0.85))
            }
            .padding(.leading, FolderTabShape.defaultFlare + 6)
            .padding(.trailing, FolderTabShape.defaultFlare + 10)
            .padding(.vertical, 8)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(Color.primary.opacity(0.08 / 3))
                shape.stroke(appearance.themeTemplate.hairline.opacity(0.75), lineWidth: 1)
            }
        }
        .folderTabRightShadow()
        .folderTabHoverHighlight()
        .help("Add New Document")
    }
}

/// Light fill while the pointer is over a folder tab.
private struct FolderTabHoverHighlight: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                FolderTabShape()
                    .fill(Color.primary.opacity(hovering ? 0.16 : 0))
                    .allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
    }
}

extension View {
    func folderTabHoverHighlight() -> some View {
        modifier(FolderTabHoverHighlight())
    }
}

/// File-menu control drawn as a document folder tab, with the same hover fill as those tabs.
struct OfficeFolderTabButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        OfficeFolderTabButtonBody(configuration: configuration)
    }
}

private struct OfficeFolderTabButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    private let outline = Color(red: 0, green: 122 / 255, blue: 1)

    var body: some View {
        let shape = FolderTabShape()
        let darkChrome = appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
        configuration.label
            .font(appearance.browserTabFont)
            .foregroundStyle(Color.primary.opacity(0.85))
            .padding(.leading, FolderTabShape.defaultFlare + 8)
            .padding(.trailing, FolderTabShape.defaultFlare + 10)
            .padding(.vertical, 8)
            .background {
                ZStack {
                    shape.fill(appearance.themeTemplate.chromeBackground)
                    shape.fill(Color.primary.opacity(0.1 / 3))
                    if hovering || configuration.isPressed {
                        shape.fill(Color.primary.opacity(0.16))
                    }
                    if hovering || configuration.isPressed {
                        shape.fill(outline.opacity(darkChrome ? 0.14 / 3 : 0.1 / 3))
                    }
                    FolderTabOutline()
                        .stroke(
                            outline.opacity(hovering || configuration.isPressed ? 1 : 0.82),
                            style: StrokeStyle(
                                lineWidth: hovering || configuration.isPressed ? 2.25 : 1.5,
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                }
            }
            .folderTabRightShadow()
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

/// Compact Word and Spreadsheet toolbar button. The background highlights while the pointer is over it.
struct OfficeToolbarButtonStyle: ButtonStyle {
    /// A button that is switched on keeps its hover background.
    var active = false

    func makeBody(configuration: Configuration) -> some View {
        OfficeToolbarButtonBody(configuration: configuration, active: active)
    }
}

private struct OfficeToolbarButtonBody: View {
    let configuration: ButtonStyle.Configuration
    var active: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(hovering || active || configuration.isPressed ? 0.16 : 0))
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .onHover { hovering = $0 }
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
