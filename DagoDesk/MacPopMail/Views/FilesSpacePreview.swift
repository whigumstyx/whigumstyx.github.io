import AppKit
import QuickLookThumbnailing
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Spacebar preview for the file selected in a visible Files sidebar.
@MainActor
final class FilesSpacePreview: NSResponder, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = FilesSpacePreview()

    private var libraries: [ObjectIdentifier: WeakLibrary] = [:]
    private var registrationCounts: [ObjectIdentifier: Int] = [:]
    private var lastSelectedID: ObjectIdentifier?
    /// Workspace and Documents editor currently on screen. UserDefaults can lag a tab click.
    private var shownWorkspace = UserDefaults.standard.string(forKey: "dagomail.workspace") ?? ""
    private var shownDocumentsEditor = UserDefaults.standard.string(forKey: "dagomail.office.selectedEditor") ?? OfficeEditor.word.rawValue
    private var shownEmulatorSystem = UserDefaults.standard.string(forKey: "dagomail.emulator.selectedSystem") ?? EmulatorSystem.atari.rawValue
    /// True after a Files-sidebar file click, until the user clicks into a text field, document, or web page.
    private var previewReserved = false
    private var mouseMonitor: Any?
    private var previewURL: URL?
    private var previewItem: FilePreviewItem?
    private var fileAccess: FilePreviewAccess?
    private var folderAccess: FilePreviewAccess?
    private var fallbackWindow: NSPanel?
    private var fallbackImageView: NSImageView?

    private struct WeakLibrary {
        weak var library: OfficeFileLibrary?
    }

    private override init() {
        super.init()
    }

    required init?(coder: NSCoder) {
        nil
    }

    /// Keeps the tree's library available while that Files sidebar is on screen.
    func register(_ library: OfficeFileLibrary) {
        let id = ObjectIdentifier(library)
        libraries[id] = WeakLibrary(library: library)
        registrationCounts[id, default: 0] += 1
    }

    func unregister(_ library: OfficeFileLibrary) {
        let id = ObjectIdentifier(library)
        let remaining = (registrationCounts[id] ?? 1) - 1
        if remaining > 0 {
            registrationCounts[id] = remaining
            return
        }
        registrationCounts[id] = nil
        libraries[id] = nil
        if lastSelectedID == id { lastSelectedID = nil }
    }

    func noteSelection(_ library: OfficeFileLibrary) {
        let id = ObjectIdentifier(library)
        if libraries[id] == nil {
            libraries[id] = WeakLibrary(library: library)
            registrationCounts[id] = max(registrationCounts[id] ?? 0, 1)
        }
        lastSelectedID = id
        previewReserved = true
        installMouseMonitor()
    }

    /// The workspace the user is looking at, which can be ahead of the saved defaults.
    func noteWorkspace(_ raw: String) {
        shownWorkspace = raw
    }

    func noteDocumentsEditor(_ raw: String) {
        shownDocumentsEditor = raw
    }

    func noteEmulatorSystem(_ raw: String) {
        shownEmulatorSystem = raw
    }

    var currentWorkspace: String {
        shownWorkspace.isEmpty ? (UserDefaults.standard.string(forKey: "dagomail.workspace") ?? "") : shownWorkspace
    }

    /// A click in a text field, document, or web page gives the spacebar back to typing.
    func noteMouseDown(_ event: NSEvent) {
        guard previewReserved, let window = event.window, let content = window.contentView else { return }
        let point = event.locationInWindow
        guard var hit = content.hitTest(point) else { return }
        while true {
            let name = String(describing: type(of: hit))
            if hit is NSTextView || hit is NSTextField || hit is WKWebView || name.contains("WKWebView") || name.contains("WebView") {
                previewReserved = false
                return
            }
            guard let parent = hit.superview else { return }
            hit = parent
        }
    }

    private func installMouseMonitor() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                FilesSpacePreview.shared.noteMouseDown(event)
            }
            return event
        }
    }

    var sidebarReservedSpace: Bool { previewReserved }

    var isPreviewOpen: Bool {
        if fallbackWindow?.isVisible == true { return true }
        return QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible
    }

    /// Lets the spacebar preview a file the user just selected in a Files sidebar.
    static func resignTypingFocus() {
        guard let window = NSApp.keyWindow else { return }
        var responder: NSResponder? = window.firstResponder
        while let current = responder {
            let name = String(describing: type(of: current))
            if current is NSTextView || current is NSTextField || current is WKWebView || name.contains("WKWebView") || name.contains("WebView") {
                window.makeFirstResponder(window.contentView)
                return
            }
            responder = current.nextResponder
        }
    }

    /// Space closes an open preview, or opens one for the selected file on this page.
    /// Returns true when the spacebar was used for preview.
    @discardableResult
    func handleSpacebar() -> Bool {
        if isPreviewOpen {
            closePreview()
            return true
        }
        guard let selection = visibleSelectedFile() else { return false }
        openPreview(for: selection.file, library: selection.library)
        return true
    }

    func closePreview() {
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        }
        fallbackWindow?.orderOut(nil)
        fallbackWindow = nil
        fallbackImageView = nil
        previewURL = nil
        previewItem = nil
        fileAccess = nil
        folderAccess = nil
    }

    private func visibleSelectedFile() -> (library: OfficeFileLibrary, file: OfficeLibraryFile)? {
        let pages = Set(visiblePages())
        guard !pages.isEmpty else { return nil }
        var matches: [(OfficeFileLibrary, OfficeLibraryFile)] = []
        for entry in libraries.values {
            guard let library = entry.library else { continue }
            guard pages.contains(library.page), Self.sidebarIsVisible(library.page) else { continue }
            guard let file = library.selectedFile else { continue }
            matches.append((library, file))
        }
        if let lastSelectedID, let match = matches.first(where: { ObjectIdentifier($0.0) == lastSelectedID }) {
            return (match.0, match.1)
        }
        return matches.first.map { ($0.0, $0.1) }
    }

    private func openPreview(for file: OfficeLibraryFile, library: OfficeFileLibrary) {
        closePreview()
        holdAccess(to: file.url, folder: library.folderURL)
        previewURL = file.url
        previewItem = FilePreviewItem(url: file.url, title: file.name)
        if Self.quickLookCanShow(file.url, kind: library.kind) {
            showQuickLook()
        } else {
            showFallback(file: file)
        }
    }

    /// Starts the security-scoped grant from the Files folder bookmark so Quick Look can read the file.
    private func holdAccess(to file: URL, folder: URL?) {
        fileAccess = FilePreviewAccess(file)
        if let folder {
            folderAccess = FilePreviewAccess(folder)
        } else {
            folderAccess = FilePreviewAccess(file.deletingLastPathComponent())
        }
    }

    private func showQuickLook() {
        attachToMainWindow()
        guard let panel = QLPreviewPanel.shared() else {
            if let url = previewURL {
                showFallback(file: OfficeLibraryFile(url: url, name: url.lastPathComponent, detail: "", icon: "doc"))
            }
            return
        }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    private func showFallback(file: OfficeLibraryFile) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.title = file.name
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.center()

        let imageView = NSImageView()
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.image = NSWorkspace.shared.icon(forFile: file.url.path)
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: file.name)
        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        let detail = file.detail.isEmpty ? file.url.pathExtension.uppercased() : file.detail
        let detailLabel = NSTextField(labelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 12)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [imageView, nameLabel, detailLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 220),
            imageView.heightAnchor.constraint(equalToConstant: 220),
            nameLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -48),
            detailLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -48)
        ])
        panel.contentView = content
        fallbackWindow = panel
        fallbackImageView = imageView
        panel.makeKeyAndOrderFront(nil)
        loadThumbnail(for: file.url)
    }

    private func loadThumbnail(for url: URL) {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 220, height: 220),
            scale: scale,
            representationTypes: .all
        )
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
            guard let image = representation?.nsImage else { return }
            DispatchQueue.main.async {
                self?.fallbackImageView?.image = image
            }
        }
    }

    private func attachToMainWindow() {
        guard let window = NSApp.mainWindow ?? NSApp.keyWindow else { return }
        if window.nextResponder !== self {
            nextResponder = window.nextResponder
            window.nextResponder = self
        }
    }

    /// Pages whose Files sidebars belong to the workspace the user is looking at.
    private func visiblePages() -> [OfficeFilesPage] {
        switch currentWorkspace {
        case "Documents":
            return [shownDocumentsEditor == OfficeEditor.spreadsheet.rawValue ? .dagodigits : .dagodocs]
        case "Photo":
            return [.photo, .imageDownloads]
        case "PDF":
            return [.pdf]
        case "Video":
            return [.video, .videoDownloads]
        case "Audio":
            return [.audio, .audioDownloads]
        case "Altirra":
            let system = EmulatorSystem(rawValue: shownEmulatorSystem) ?? .atari
            return [system.filesPage]
        default:
            return []
        }
    }

    private static func sidebarIsVisible(_ page: OfficeFilesPage) -> Bool {
        page.seedLegacySettings()
        if let download = page.downloadKind {
            if UserDefaults.standard.object(forKey: download.sidebarOpenKey) == nil {
                return download.sidebarStartsOpen
            }
            return UserDefaults.standard.bool(forKey: download.sidebarOpenKey)
        }
        if page.kind.isGameLibrary { return true }
        if UserDefaults.standard.object(forKey: page.columnExpandedKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: page.columnExpandedKey)
    }

    /// Types Finder Quick Look already draws. Other files use the simple preview window.
    private static func quickLookCanShow(_ url: URL, kind: OfficeFilesKind) -> Bool {
        if kind.isGameLibrary { return false }
        let ext = url.pathExtension.lowercased()
        if ext == "dagosheet" { return false }
        guard let type = UTType(filenameExtension: ext) ?? UTType(url.pathExtension) else {
            return OfficeTreeFormats.lists(url) || ext == "pdf"
        }
        if type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .audiovisualContent) {
            return true
        }
        if type.conforms(to: .text) || type.conforms(to: .rtf) || type.conforms(to: .html) {
            return true
        }
        if type.conforms(to: .spreadsheet) || type.conforms(to: .presentation) {
            return true
        }
        let office: Set<String> = [
            "doc", "dot", "docx", "docm", "dotx", "dotm", "wordml",
            "odt", "ott", "rtf", "rtfd", "webarchive",
            "xls", "xlsx", "xlsm", "xltx", "xltm", "ods", "ots", "fods",
            "csv", "tsv", "tab", "md", "markdown", "txt", "text"
        ]
        return office.contains(ext)
    }

    // MARK: - QLPreviewPanel

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { previewItem != nil }
    }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            if panel.dataSource === self {
                panel.dataSource = nil
                panel.delegate = nil
            }
        }
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewItem == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { previewItem }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        MainActor.assumeIsolated {
            guard event.type == .keyDown, event.keyCode == 49, !event.isARepeat else { return false }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            guard flags.isEmpty else { return false }
            closePreview()
            return true
        }
    }
}

/// One file Quick Look can read. The URL stays security-scoped for as long as the preview is open.
private final class FilePreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    let previewItemTitle: String?

    init(url: URL, title: String) {
        previewItemURL = url
        previewItemTitle = title
    }
}

/// Holds a sandbox grant while the preview panel reads the file or its folder.
private final class FilePreviewAccess {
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
