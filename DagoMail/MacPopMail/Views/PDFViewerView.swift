import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Markup tools for the PDF tab. Select leaves the page ready for reading and form fields.
enum PDFEditTool: String, CaseIterable, Identifiable {
    case select
    case highlight
    case underline
    case strike
    case text
    case note
    case draw

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .highlight: return "Highlight"
        case .underline: return "Underline"
        case .strike: return "Strike"
        case .text: return "Text"
        case .note: return "Note"
        case .draw: return "Draw"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .strike: return "strikethrough"
        case .text: return "textformat"
        case .note: return "note.text"
        case .draw: return "pencil.tip"
        }
    }
}

/// PDF workspace: open a file, read it, mark it up, fill forms, and save the edits.
struct PDFViewerView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var session = PDFViewerSession.shared
    @State private var dropTargeted = false
    @State private var pendingText = ""
    @State private var showTextSheet = false
    @State private var confirmDeletePage = false
    @State private var pageDropTarget: Int?
    @State private var pageDropAtEnd = false

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            Divider().overlay(appearance.themeTemplate.hairline)
            toolBar
            Divider().overlay(appearance.themeTemplate.hairline)
            HStack(spacing: 0) {
                if session.document != nil {
                    pageSidebar
                    Divider().overlay(appearance.themeTemplate.hairline)
                }
                ZStack {
                    if session.document == nil {
                        emptyState
                    } else {
                        PDFKitView(session: session, isActive: isWorkspaceVisible)
                    }
                    if dropTargeted {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [7, 4]))
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(appearance.windowBackground)
        .onAppear { session.restoreLastDocumentIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification)) { notification in
            session.noteFormEdit(from: notification.object)
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            session.openDroppedProviders(providers)
        }
        .sheet(isPresented: $showTextSheet) {
            textSheet
        }
        .confirmationDialog(
            "Delete this page?",
            isPresented: $confirmDeletePage,
            titleVisibility: .visible
        ) {
            Button("Delete Page", role: .destructive) {
                session.deleteCurrentPage()
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: session.wantsTextEntry) { _, wants in
            if wants {
                pendingText = ""
                showTextSheet = true
                session.wantsTextEntry = false
            }
        }
    }

    private var chromeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text(session.fileName.isEmpty ? "PDF" : session.fileName)
                .font(appearance.uiFontHeadline)
                .lineLimit(1)

            if session.isDirty {
                Text("Edited")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button("Open…") { session.openFromPanel() }
                .buttonStyle(.borderless)

            Button("Save") { session.save() }
                .buttonStyle(.borderless)
                .disabled(session.document == nil || session.fileURL == nil)

            Button("Save As…") { session.saveAs() }
                .buttonStyle(.borderless)
                .disabled(session.document == nil)

            Button {
                session.goToPreviousPage()
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(!session.canGoToPreviousPage)
            .help("Previous page")

            Text(session.pageLabel)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 64)

            Button {
                session.goToNextPage()
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(!session.canGoToNextPage)
            .help("Next page")

            Button {
                session.zoomOut()
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .buttonStyle(.borderless)
            .disabled(session.document == nil)
            .help("Zoom out")

            Button {
                session.zoomIn()
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .buttonStyle(.borderless)
            .disabled(session.document == nil)
            .help("Zoom in")

            Button("Fit") { session.fitPage() }
                .buttonStyle(.borderless)
                .disabled(session.document == nil)
                .help("Fit the page in the window")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var toolBar: some View {
        HStack(spacing: 8) {
            ForEach(PDFEditTool.allCases) { tool in
                Button {
                    session.tool = tool
                } label: {
                    Label(tool.title, systemImage: tool.systemImage)
                        .font(appearance.uiFontCaption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            session.tool == tool
                                ? appearance.mailboxIconColor.opacity(0.22)
                                : Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .disabled(session.document == nil)
                .help(toolHelp(tool))
            }

            Spacer(minLength: 8)

            Button("Rotate") { session.rotateCurrentPage() }
                .buttonStyle(.borderless)
                .disabled(session.document == nil)
                .help("Rotate the current page")

            Button("Delete Page") { confirmDeletePage = true }
                .buttonStyle(.borderless)
                .disabled(!session.canDeletePage)
                .help("Delete the current page")

            if let status = session.statusMessage {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(session.statusIsError ? Color.red : Color.secondary)
                    .lineLimit(1)
                    .help(status)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 36, weight: .regular))
                .foregroundStyle(appearance.mailboxIconColor)
            Text("Open a PDF to read and edit it")
                .font(appearance.uiFontHeadline)
            Text("Drop a PDF here, or choose Open. The page sidebar shows each page. Drag a page in that sidebar to change its place, or click it to open that page. You can also highlight text, add a note or text, draw, fill form fields, rotate or delete a page, then save.")
                .font(appearance.uiFont)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            Button("Open PDF…") { session.openFromPanel() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var textSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.tool == .note ? "Note" : "Text")
                .font(appearance.uiFontHeadline)
            TextField(session.tool == .note ? "Note" : "Text", text: $pendingText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...6)
            HStack {
                Spacer()
                Button("Cancel") {
                    showTextSheet = false
                    session.cancelPendingPlacement()
                }
                .keyboardShortcut(.cancelAction)
                Button("Add") {
                    session.placePendingText(pendingText)
                    showTextSheet = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(pendingText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private var pageSidebar: some View {
        VStack(spacing: 0) {
            Text("Pages")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 4)

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(0..<session.pageCount, id: \.self) { index in
                        pageThumbnail(index)
                    }
                    Color.clear
                        .frame(height: 28)
                        .overlay {
                            if pageDropAtEnd {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(appearance.mailboxIconColor, lineWidth: 2)
                            }
                        }
                        .onDrop(of: [.plainText, .text], isTargeted: $pageDropAtEnd) { providers in
                            handlePageDrop(providers, before: session.pageCount)
                        }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .frame(width: 132)
        .frame(maxHeight: .infinity)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private func pageThumbnail(_ index: Int) -> some View {
        let selected = index == session.pageIndex
        let targeted = pageDropTarget == index
        return Button {
            session.goToPage(index)
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image = session.thumbnail(forPageAt: index) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    }
                }
                .frame(width: 96, height: 124)
                .background(Color.white)
                .overlay {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(
                            targeted || selected ? appearance.mailboxIconColor : Color.primary.opacity(0.25),
                            lineWidth: targeted || selected ? 2 : 1
                        )
                }

                Text("\(index + 1)")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Page \(index + 1). Drag to move this page.")
        .onDrag {
            NSItemProvider(object: Self.pageDragPayload(index) as NSString)
        }
        .onDrop(of: [.plainText, .text], isTargeted: Binding(
            get: { pageDropTarget == index },
            set: { targeted in
                if targeted {
                    pageDropTarget = index
                    pageDropAtEnd = false
                } else if pageDropTarget == index {
                    pageDropTarget = nil
                }
            }
        )) { providers in
            handlePageDrop(providers, before: index)
        }
    }

    private static let pageDragPrefix = "dagomail.pdf.page:"

    private static func pageDragPayload(_ index: Int) -> String {
        pageDragPrefix + String(index)
    }

    private func handlePageDrop(_ providers: [NSItemProvider], before target: Int) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String, raw.hasPrefix(Self.pageDragPrefix),
                  let from = Int(raw.dropFirst(Self.pageDragPrefix.count)) else { return }
            DispatchQueue.main.async {
                session.movePage(from: from, before: target)
            }
        }
        return true
    }

    private func toolHelp(_ tool: PDFEditTool) -> String {
        switch tool {
        case .select: return "Select text and fill in form fields"
        case .highlight: return "Select text to highlight it"
        case .underline: return "Select text to underline it"
        case .strike: return "Select text to strike it through"
        case .text: return "Click the page to add text"
        case .note: return "Click the page to add a note"
        case .draw: return "Drag on the page to draw"
        }
    }
}

@MainActor
/// Opens PDFs from mail, links, and the Browser in the PDF workspace.
enum PDFOpening {
    static func looksLikePDF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf" || url.path.lowercased().hasSuffix(".pdf")
    }

    static func isPDFFile(_ url: URL) -> Bool {
        if looksLikePDF(url) { return true }
        guard url.isFileURL, let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let prefix = (try? handle.read(upToCount: 5)) ?? Data()
        return prefix.starts(with: Array("%PDF".utf8))
    }

    static func isPDFAttachment(_ attachment: MailAttachment) -> Bool {
        if attachment.filename.lowercased().hasSuffix(".pdf") { return true }
        if attachment.mimeType.lowercased().contains("pdf") { return true }
        if let data = attachment.data, data.starts(with: Array("%PDF".utf8)) { return true }
        return false
    }

    /// Opens a local PDF, or downloads a remote PDF, then switches to the PDF tab.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        if url.isFileURL {
            guard isPDFFile(url) else { return false }
            reveal(url)
            return true
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https", looksLikePDF(url) else { return false }
        downloadAndReveal(url)
        return true
    }

    /// Opens a mail PDF from its bytes so the PDF tab shows the original file name.
    @discardableResult
    static func open(attachment: MailAttachment) -> Bool {
        guard isPDFAttachment(attachment), let data = attachment.data else { return false }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoMailPDFs", isDirectory: true)
            .appendingPathComponent(attachment.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = attachment.filename.replacingOccurrences(of: "/", with: "_")
        let name = safeName.lowercased().hasSuffix(".pdf") ? safeName : safeName + ".pdf"
        let url = dir.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return false
        }
        reveal(url)
        return true
    }

    /// Browser responses use the MIME type, so a PDF still opens when the address has no .pdf ending.
    static func openBrowserResponse(_ response: URLResponse) -> Bool {
        guard let url = response.url else { return false }
        let mime = (response.mimeType ?? "").lowercased()
        let pdfResponse = mime == "application/pdf" || mime == "application/x-pdf" || looksLikePDF(url)
        guard pdfResponse else { return false }
        if url.isFileURL {
            return open(url)
        }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "http" || scheme == "https" else { return false }
        downloadAndReveal(url)
        return true
    }

    private static func reveal(_ url: URL) {
        let work = {
            PDFViewerSession.shared.open(url: url)
            NotificationCenter.default.post(name: .dagoMailOpenPDF, object: nil)
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private static func downloadAndReveal(_ url: URL) {
        Task {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                let mime = (response as? HTTPURLResponse)?.mimeType?.lowercased() ?? ""
                let isPDF = data.starts(with: Array("%PDF".utf8)) || mime.contains("pdf")
                guard isPDF else {
                    await MainActor.run {
                        NotificationCenter.default.post(
                            name: .dagoMailOpenBrowserURL,
                            object: nil,
                            userInfo: ["url": url.absoluteString]
                        )
                    }
                    return
                }
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("DagoMailPDFs", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let base = url.deletingPathExtension().lastPathComponent
                let name = (base.isEmpty ? "Document" : base) + ".pdf"
                let file = dir.appendingPathComponent(name)
                try data.write(to: file, options: .atomic)
                await MainActor.run {
                    reveal(file)
                }
            } catch {
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .dagoMailOpenBrowserURL,
                        object: nil,
                        userInfo: ["url": url.absoluteString]
                    )
                }
            }
        }
    }
}

final class PDFViewerSession: ObservableObject {
    static let shared = PDFViewerSession()

    @Published var document: PDFDocument?
    @Published var fileName = ""
    @Published var fileURL: URL?
    @Published var tool: PDFEditTool = .select
    @Published var pageIndex = 0
    @Published var pageCount = 0
    /// Bumps when pages are added, removed, rotated, or reordered so thumbnails redraw.
    @Published var pageRevision = 0
    @Published var isDirty = false
    @Published var statusMessage: String?
    @Published var statusIsError = false
    @Published var wantsTextEntry = false

    weak var pdfView: PDFView?

    private var pendingPage: PDFPage?
    private var pendingPoint: CGPoint?
    private var accessedURL: URL?
    private var thumbnailCache: [Int: NSImage] = [:]
    private var thumbnailCacheRevision = -1
    private let bookmarkKey = "dagomail.pdf.bookmark"

    var pageLabel: String {
        guard pageCount > 0 else { return "No PDF" }
        return "\(pageIndex + 1) of \(pageCount)"
    }

    var canGoToPreviousPage: Bool { document != nil && pageIndex > 0 }
    var canGoToNextPage: Bool { document != nil && pageIndex + 1 < pageCount }
    var canDeletePage: Bool { document != nil && pageCount > 1 }

    func restoreLastDocumentIfNeeded() {
        guard document == nil else { return }
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return }
        open(url: url)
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

    func openDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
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
            guard let url, url.pathExtension.lowercased() == "pdf" else { return }
            DispatchQueue.main.async {
                self.open(url: url)
            }
        }
        return true
    }

    func open(url: URL) {
        if isDirty {
            save()
        }
        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        guard let loaded = PDFDocument(url: url) else {
            if accessed { url.stopAccessingSecurityScopedResource() }
            setStatus("Could not open \(url.lastPathComponent).", error: true)
            return
        }
        if accessed {
            accessedURL = url
        }
        document = loaded
        fileURL = url
        fileName = url.lastPathComponent
        pageCount = loaded.pageCount
        pageIndex = 0
        pageRevision += 1
        thumbnailCache.removeAll()
        isDirty = false
        tool = .select
        pdfView?.document = loaded
        pdfView?.autoScales = true
        rememberBookmark(for: url)
        setStatus(nil, error: false)
        refreshPageIndex()
    }

    func save() {
        guard let document, let fileURL else {
            saveAs()
            return
        }
        write(document, to: fileURL)
    }

    func saveAs() {
        guard let document else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = fileName.isEmpty ? "Document.pdf" : fileName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        write(document, to: url)
        if fileURL != url {
            stopAccessing()
            if url.startAccessingSecurityScopedResource() {
                accessedURL = url
            }
            fileURL = url
            fileName = url.lastPathComponent
            rememberBookmark(for: url)
        }
    }

    func find(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let document, !trimmed.isEmpty else { return }
        let matches = document.findString(trimmed, withOptions: [.caseInsensitive])
        guard let first = matches.first else {
            pdfView?.highlightedSelections = nil
            setStatus("No matches for “\(trimmed)”.", error: false)
            return
        }
        pdfView?.highlightedSelections = matches
        pdfView?.setCurrentSelection(first, animate: true)
        pdfView?.scrollSelectionToVisible(nil)
        refreshPageIndex()
        setStatus(matches.count == 1 ? "1 match" : "\(matches.count) matches", error: false)
    }

    func goToPage(_ index: Int) {
        guard let document, let page = document.page(at: index) else { return }
        pdfView?.go(to: page)
        refreshPageIndex()
    }

    func thumbnail(forPageAt index: Int) -> NSImage? {
        if thumbnailCacheRevision != pageRevision {
            thumbnailCache.removeAll()
            thumbnailCacheRevision = pageRevision
        }
        if let cached = thumbnailCache[index] { return cached }
        guard let page = document?.page(at: index) else { return nil }
        let image = page.thumbnail(of: CGSize(width: 192, height: 248), for: .cropBox)
        thumbnailCache[index] = image
        return image
    }

    /// Moves a page so it lands in front of `target`. `target == pageCount` moves it to the end.
    func movePage(from source: Int, before target: Int) {
        guard let document else { return }
        guard source >= 0, source < document.pageCount else { return }
        guard target >= 0, target <= document.pageCount else { return }
        guard source != target, source + 1 != target else { return }
        guard let page = document.page(at: source) else { return }
        document.removePage(at: source)
        let destination = target > source ? target - 1 : target
        document.insert(page, at: min(destination, document.pageCount))
        pageCount = document.pageCount
        pageRevision += 1
        thumbnailCache.removeAll()
        if let moved = document.page(at: min(destination, document.pageCount - 1)) {
            pdfView?.go(to: moved)
        }
        pdfView?.layoutDocumentView()
        refreshPageIndex()
        markDirtyAndSave()
        setStatus("Moved page \(source + 1).", error: false)
    }

    func goToPreviousPage() {
        pdfView?.goToPreviousPage(nil)
        refreshPageIndex()
    }

    func goToNextPage() {
        pdfView?.goToNextPage(nil)
        refreshPageIndex()
    }

    func zoomIn() {
        guard let pdfView else { return }
        pdfView.autoScales = false
        pdfView.scaleFactor = min(pdfView.scaleFactor * 1.2, pdfView.maxScaleFactor)
    }

    func zoomOut() {
        guard let pdfView else { return }
        pdfView.autoScales = false
        pdfView.scaleFactor = max(pdfView.scaleFactor / 1.2, pdfView.minScaleFactor)
    }

    func fitPage() {
        pdfView?.autoScales = true
    }

    func rotateCurrentPage() {
        guard let page = currentPage else { return }
        page.rotation = (page.rotation + 90) % 360
        pageRevision += 1
        thumbnailCache.removeAll()
        pdfView?.layoutDocumentView()
        markDirtyAndSave()
        setStatus("Rotated page \(pageIndex + 1).", error: false)
    }

    func deleteCurrentPage() {
        guard let document, canDeletePage else { return }
        let index = pageIndex
        document.removePage(at: index)
        pageCount = document.pageCount
        pageRevision += 1
        thumbnailCache.removeAll()
        let next = min(index, max(0, pageCount - 1))
        if let page = document.page(at: next) {
            pdfView?.go(to: page)
        }
        refreshPageIndex()
        markDirtyAndSave()
        setStatus("Deleted a page.", error: false)
    }

    func applyMarkupFromSelection() {
        guard tool == .highlight || tool == .underline || tool == .strike else { return }
        guard let pdfView, let selection = pdfView.currentSelection else {
            setStatus("Select text, then choose \(tool.title).", error: false)
            return
        }
        let lines = selection.selectionsByLine()
        guard !lines.isEmpty else {
            setStatus("Select text, then choose \(tool.title).", error: false)
            return
        }
        for line in lines {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard bounds.width > 1, bounds.height > 1 else { continue }
                let subtype: PDFAnnotationSubtype
                let color: NSColor
                switch tool {
                case .underline:
                    subtype = .underline
                    color = NSColor.systemBlue
                case .strike:
                    subtype = .strikeOut
                    color = NSColor.systemRed
                default:
                    subtype = .highlight
                    color = NSColor.systemYellow.withAlphaComponent(0.45)
                }
                let annotation = PDFAnnotation(bounds: bounds, forType: subtype, withProperties: nil)
                annotation.color = color
                page.addAnnotation(annotation)
            }
        }
        pdfView.clearSelection()
        markDirtyAndSave()
        setStatus("\(tool.title) added.", error: false)
    }

    func beginPlacement(at viewPoint: CGPoint) {
        guard tool == .text || tool == .note, let pdfView, let page = pdfView.page(for: viewPoint, nearest: true) else { return }
        pendingPage = page
        pendingPoint = pdfView.convert(viewPoint, to: page)
        wantsTextEntry = true
    }

    func placePendingText(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let page = pendingPage, let point = pendingPoint else {
            cancelPendingPlacement()
            return
        }
        if tool == .note {
            let bounds = CGRect(x: point.x, y: point.y - 18, width: 22, height: 22)
            let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
            annotation.contents = text
            annotation.color = NSColor.systemYellow
            page.addAnnotation(annotation)
        } else {
            let bounds = CGRect(x: point.x, y: point.y - 20, width: 220, height: 28)
            let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            annotation.contents = text
            annotation.font = NSFont.systemFont(ofSize: 14)
            annotation.fontColor = .black
            annotation.color = .clear
            page.addAnnotation(annotation)
        }
        cancelPendingPlacement()
        markDirtyAndSave()
        setStatus(tool == .note ? "Note added." : "Text added.", error: false)
    }

    func cancelPendingPlacement() {
        pendingPage = nil
        pendingPoint = nil
    }

    func addInk(path: NSBezierPath, bounds: CGRect, on page: PDFPage) {
        let annotation = PDFAnnotation(bounds: bounds.insetBy(dx: -4, dy: -4), forType: .ink, withProperties: nil)
        annotation.color = NSColor.systemBlue
        annotation.border = PDFBorder()
        annotation.border?.lineWidth = 2
        annotation.add(path)
        page.addAnnotation(annotation)
        markDirtyAndSave()
        setStatus("Drawing added.", error: false)
    }

    /// Form fields edit in place. Mark the document edited when one of those fields finishes.
    func noteFormEdit(from object: Any?) {
        guard let pdfView, let view = object as? NSView else { return }
        guard view === pdfView || view.isDescendant(of: pdfView) else { return }
        isDirty = true
        if fileURL != nil {
            save()
        }
    }

    func refreshPageIndex() {
        guard let pdfView, let document, let page = pdfView.currentPage else {
            pageIndex = 0
            pageCount = document?.pageCount ?? 0
            return
        }
        pageCount = document.pageCount
        pageIndex = document.index(for: page)
    }

    private var currentPage: PDFPage? {
        if let page = pdfView?.currentPage { return page }
        return document?.page(at: pageIndex)
    }

    private func write(_ document: PDFDocument, to url: URL) {
        let alreadyHolding = accessedURL?.standardizedFileURL == url.standardizedFileURL
        let started = alreadyHolding ? false : url.startAccessingSecurityScopedResource()
        let wrote = document.write(to: url)
        if started { url.stopAccessingSecurityScopedResource() }
        if wrote {
            isDirty = false
            setStatus("Saved \(url.lastPathComponent).", error: false)
        } else {
            isDirty = true
            setStatus("Could not save \(url.lastPathComponent).", error: true)
        }
    }

    private func markDirtyAndSave() {
        isDirty = true
        if fileURL != nil {
            save()
        }
    }

    private func rememberBookmark(for url: URL) {
        guard let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    private func stopAccessing() {
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = nil
    }

    private func setStatus(_ message: String?, error: Bool) {
        statusMessage = message
        statusIsError = error
    }
}

private struct PDFKitView: NSViewRepresentable {
    @ObservedObject var session: PDFViewerSession
    var isActive: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    func makeNSView(context: Context) -> EditingPDFView {
        let view = EditingPDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        view.backgroundColor = .windowBackgroundColor
        view.session = session
        session.pdfView = view
        view.document = session.document
        context.coordinator.observe(view)
        return view
    }

    func updateNSView(_ view: EditingPDFView, context: Context) {
        view.session = session
        context.coordinator.session = session
        session.pdfView = view
        if view.document !== session.document {
            view.document = session.document
        }
        if view.isHidden == isActive {
            view.isHidden = !isActive
        }
    }

    static func dismantleNSView(_ view: EditingPDFView, coordinator: Coordinator) {
        coordinator.stop()
        if view.session?.pdfView === view {
            view.session?.pdfView = nil
        }
    }

    final class Coordinator {
        var session: PDFViewerSession
        private var observer: NSObjectProtocol?

        init(session: PDFViewerSession) {
            self.session = session
        }

        func observe(_ view: PDFView) {
            stop()
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: view,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.session.refreshPageIndex()
                }
            }
        }

        func stop() {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
        }
    }
}

/// PDF view that applies the current markup tool to clicks, selections, and drags.
private final class EditingPDFView: PDFView {
    weak var session: PDFViewerSession?
    private var inkPage: PDFPage?
    private var inkPoints: [CGPoint] = []

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch session?.tool {
        case .text, .note:
            session?.beginPlacement(at: point)
        case .draw:
            inkPage = page(for: point, nearest: true)
            if let inkPage {
                inkPoints = [convert(point, to: inkPage)]
            }
        default:
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard session?.tool == .draw, let inkPage else {
            super.mouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        inkPoints.append(convert(point, to: inkPage))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        switch session?.tool {
        case .draw:
            finishInk()
        case .text, .note:
            break
        case .highlight, .underline, .strike:
            super.mouseUp(with: event)
            session?.applyMarkupFromSelection()
        default:
            super.mouseUp(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard session?.tool == .draw, inkPoints.count > 1, let inkPage else { return }
        let path = NSBezierPath()
        path.lineWidth = 2
        NSColor.systemBlue.setStroke()
        let start = convert(inkPoints[0], from: inkPage)
        path.move(to: start)
        for point in inkPoints.dropFirst() {
            path.line(to: convert(point, from: inkPage))
        }
        path.stroke()
    }

    private func finishInk() {
        defer {
            inkPage = nil
            inkPoints = []
            needsDisplay = true
        }
        guard let inkPage, inkPoints.count > 1 else { return }
        let path = NSBezierPath()
        path.move(to: inkPoints[0])
        for point in inkPoints.dropFirst() {
            path.line(to: point)
        }
        var bounds = CGRect(origin: inkPoints[0], size: .zero)
        for point in inkPoints {
            bounds = bounds.union(CGRect(origin: point, size: .zero))
        }
        session?.addInk(path: path, bounds: bounds, on: inkPage)
    }
}
