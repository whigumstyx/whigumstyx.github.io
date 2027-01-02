import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    /// Switch to the Photo workspace after an image was opened there.
    static let dagoDeskOpenPhotoEditor = Notification.Name("com.whigumstyx.MacPopMail.openPhotoEditor")
}

/// Opens a picture in the Photo workspace.
@MainActor
enum PhotoEditor {
    static func owns(_ window: NSWindow?) -> Bool {
        guard window != nil else { return false }
        return UserDefaults.standard.string(forKey: "dagomail.workspace") == PhotoSession.workspaceToken
    }

    static func open(data: Data, name: String, onApply: ((Data) -> Void)? = nil) {
        guard PhotoImageIO.decode(data) != nil else { return }
        PhotoProjectStore.shared.open(data: data, name: name, onApply: onApply)
        NotificationCenter.default.post(name: .dagoDeskOpenPhotoEditor, object: nil)
    }
}

/// Notices a double-click on the same picture even when the first click changes its view.
@MainActor
enum PhotoEditorDoubleClick {
    private static var lastID: AnyHashable?
    private static var lastTime: TimeInterval = 0

    static func register(_ id: AnyHashable) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if lastID == id, now - lastTime <= NSEvent.doubleClickInterval {
            lastID = nil
            return true
        }
        lastID = id
        lastTime = now
        return false
    }
}

enum PhotoExportFormat: String, CaseIterable, Identifiable {
    case png = "PNG"
    case jpeg = "JPEG"
    case tiff = "TIFF"
    case bmp = "BMP"
    case pdf = "PDF"

    var id: String { rawValue }
    var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .tiff: return .tiff
        case .bmp: return .bmp
        case .pdf: return .pdf
        }
    }
    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .tiff: return "tiff"
        case .bmp: return "bmp"
        case .pdf: return "pdf"
        }
    }
}

// MARK: - Session

@MainActor
final class PhotoSession: ObservableObject, OfficeClosableDocument {
    static var shared: PhotoSession { PhotoProjectStore.shared.active }
    static let workspaceToken = "Photo"

    @Published private(set) var documents: [PhotoDocument] = []
    @Published private(set) var currentID: UUID?
    var editorWasShown = false
    var statusIsError = false
    private var documentObservers: [UUID: AnyCancellable] = [:]
    @Published var tool = PhotoTool.brush {
        didSet {
            guard tool != oldValue else { return }
            current?.applyTransientTransform()
            current?.cancelTransient()
            current?.clearToolOutline()
            current?.handlesPinned = false
            status = ""
        }
    }
    @Published var options = PhotoToolOptions() {
        didSet {
            let name = options.fontName != oldValue.fontName ? options.fontName : nil
            let size = options.fontSize != oldValue.fontSize ? options.fontSize : nil
            let bold = options.bold != oldValue.bold ? options.bold : nil
            let italic = options.italic != oldValue.italic ? options.italic : nil
            let underline = options.underline != oldValue.underline ? options.underline : nil
            let strike = options.strikethrough != oldValue.strikethrough ? options.strikethrough : nil
            if name != nil || size != nil || bold != nil || italic != nil || underline != nil || strike != nil {
                current?.restyleText(fontName: name, fontSize: size, bold: bold, italic: italic,
                                     underline: underline, strikethrough: strike)
            }
        }
    }
    @Published var foreground = PhotoColor.black {
        didSet { if foreground != oldValue { current?.restyleText(color: foreground) } }
    }
    @Published var background = PhotoColor.white
    @Published var status = ""
    @Published var showsNewImage = false {
        didSet { if showsNewImage { current?.finishText() } }
    }
    @Published var showsToolbox = true
    @Published var showsPanels = true
    @Published var layersDropTargeted = false
    @Published var exportFormat = PhotoExportFormat.png
    @Published var exportQuality = 0.9

    var clipboard: (raster: PhotoRaster, x: Int, y: Int, changeCount: Int)?
    private var untitled = 0

    var current: PhotoDocument? { documents.first { $0.id == currentID } }

    var isDirty: Bool { documents.contains { $0.isDirty } }
    var hasUnsavedChanges: Bool { isDirty }
    var hasProjectContent: Bool { !documents.isEmpty }
    var closePromptName: String { current?.name ?? "Untitled Project" }
    var closeSaveError: String? { status.isEmpty ? nil : status }
    var projectTabTitle: String { current?.name ?? "Untitled Project" }

    func prepareForClose() {
        current?.finishText()
        current?.applyTransientTransform()
    }

    func discardUnsavedChanges() {
        for document in documents { document.markSaved() }
    }

    /// Saves the current image. Used by the close prompt and the Save button.
    func save() {
        guard let current else { return }
        _ = save(current)
    }

    func add(_ document: PhotoDocument) {
        current?.finishText()
        current?.closeDialog()
        showsNewImage = false
        documents.append(document)
        observe(document)
        currentID = document.id
        status = ""
    }

    private func observe(_ document: PhotoDocument) {
        documentObservers[document.id] = document.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    func select(_ document: PhotoDocument) {
        guard document.id != currentID else { return }
        current?.closeDialog()
        current?.applyTransientTransform()
        current?.cancelTransient()
        currentID = document.id
        status = ""
    }

    func newImage(width: Int, height: Int, fill: PhotoColor?) {
        guard PhotoRaster.isValidSize(width, height) else { status = "That size is too large."; return }
        untitled += 1
        let raster = fill.map { PhotoRaster(width: width, height: height, fill: $0) } ?? PhotoRaster(width: width, height: height)
        add(PhotoDocument(name: untitled == 1 ? "Untitled" : "Untitled \(untitled)", raster: raster))
    }

    func swapColors() {
        let old = foreground
        foreground = background
        background = old
    }

    func resetColors() {
        foreground = .black
        background = .white
    }

    // MARK: Opening

    func openPanel(asLayer: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = asLayer ? [.image] : [.image, PhotoImageIO.projectType]
        guard panel.runModal() == .OK else { return }
        openMany(panel.urls, asLayer: asLayer)
    }

    func openMany(_ urls: [URL], asLayer: Bool) {
        if asLayer {
            openManyLocal(urls, asLayer: true)
            return
        }
        PhotoProjectStore.shared.openDropped(urls)
    }

    private func openManyLocal(_ urls: [URL], asLayer: Bool) {
        let showBar = TransferStatusController.showsImport(fileCount: urls.count, noticeable: urls.count > 1)
        if showBar {
            TransferStatus.beginImport(
                title: asLayer ? "Importing layers…" : "Importing photos…",
                detail: TransferStatusController.count(urls.count, "file"),
                fraction: 0
            )
        }
        Task { await openManyAsync(urls, asLayer: asLayer, showBar: showBar) }
    }

    private func openManyAsync(_ urls: [URL], asLayer: Bool, showBar: Bool) async {
        var opened = 0
        var failed: [String] = []
        for (index, url) in urls.enumerated() {
            if showBar {
                TransferStatus.step(
                    title: "Importing \(url.lastPathComponent)…",
                    detail: "\(index + 1) of \(urls.count)",
                    done: index,
                    total: urls.count
                )
            }
            let scoped = url.startAccessingSecurityScopedResource()
            let data = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: url)
            }.value
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard let data else {
                failed.append(url.lastPathComponent)
                continue
            }
            if url.pathExtension.lowercased() == PhotoImageIO.projectExtension {
                openLocal(url, asLayer: asLayer)
                opened += 1
            } else if openLocal(data: data, name: url.lastPathComponent, asLayer: asLayer) {
                opened += 1
            } else {
                failed.append(url.lastPathComponent)
            }
            await Task.yield()
        }
        if showBar {
            if failed.isEmpty {
                TransferStatus.succeed("Imported \(TransferStatusController.count(opened, "photo"))")
            } else if opened > 0 {
                TransferStatus.fail("Imported \(opened) with some errors", detail: failed.joined(separator: ", "))
            } else {
                TransferStatus.fail("Couldn’t import photos", detail: failed.joined(separator: ", "))
            }
        }
    }

    func open(_ url: URL, asLayer: Bool = false) {
        if asLayer {
            openLocal(url, asLayer: true)
            return
        }
        PhotoProjectStore.shared.openOrImport(url)
    }

    @discardableResult
    func open(data: Data, name: String, asLayer: Bool = false) -> Bool {
        if asLayer {
            return openLocal(data: data, name: name, asLayer: true)
        }
        return PhotoProjectStore.shared.open(data: data, name: name)
    }

    func openLocal(_ url: URL, asLayer: Bool = false) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            status = "\(url.lastPathComponent) could not be read."
            return
        }
        if url.pathExtension.lowercased() == PhotoImageIO.projectExtension {
            guard let state = PhotoDocument.projectState(data) else {
                status = "\(url.lastPathComponent) could not be opened."
                return
            }
            let document = PhotoDocument(name: url.lastPathComponent, state: state)
            document.projectURL = url
            add(document)
            return
        }
        _ = openLocal(data: data, name: url.lastPathComponent, asLayer: asLayer)
    }

    @discardableResult
    func openLocal(data: Data, name: String, asLayer: Bool = false, onApply: ((Data) -> Void)? = nil) -> Bool {
        guard let raster = PhotoImageIO.decode(data) else {
            status = "\(name) is not a picture that can be opened."
            return false
        }
        if asLayer, let document = current {
            document.insertLayer(raster, name: name)
        } else {
            let document = PhotoDocument(name: name, raster: raster)
            document.onApply = onApply
            add(document)
            let lower = name.lowercased()
            if lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".heic") { exportFormat = .jpeg }
        }
        return true
    }

    // MARK: Saving

    @discardableResult
    func save(_ document: PhotoDocument) -> Bool {
        document.closeDialog()
        document.applyTransientTransform()
        if let url = document.projectURL, writeProject(document, to: url) { return true }
        return saveAs(document)
    }

    @discardableResult
    func saveAs(_ document: PhotoDocument? = nil) -> Bool {
        guard let document = document ?? current else { return false }
        document.closeDialog()
        document.applyTransientTransform()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [PhotoImageIO.projectType]
        panel.nameFieldStringValue = MessagesImageCodec.fileName(document.name, extension: PhotoImageIO.projectExtension)
        panel.canCreateDirectories = true
        panel.message = "Saves every layer so you can keep editing. Use Export for a PNG or JPEG."
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return writeProject(document, to: url)
    }

    private func writeProject(_ document: PhotoDocument, to url: URL) -> Bool {
        guard let data = document.projectData() else {
            status = "The image could not be saved."
            statusIsError = true
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            document.projectURL = url
            document.name = url.lastPathComponent
            document.markSaved()
            status = "Saved \(url.lastPathComponent)."
            statusIsError = false
            NotificationCenter.default.post(name: .dagoMailOfficeFilesChanged, object: nil)
            return true
        } catch {
            status = error.localizedDescription
            statusIsError = true
            return false
        }
    }

    func saveIntoFolder(_ folder: URL) {
        DocumentTabSaveDrag.shared.end()
        guard let document = current else { return }
        let name = MessagesImageCodec.fileName(document.name, extension: PhotoImageIO.projectExtension)
        let destination = folder.appendingPathComponent(name)
        _ = writeProject(document, to: destination)
    }

    /// PNG of the image as it currently looks. Does not write or flatten the `.ddphoto` project.
    func pngFileAsShown() -> (url: URL, displayName: String)? {
        guard let document = current else { return nil }
        let raster = document.flattenedImage()
        guard let data = PhotoImageIO.encode(raster, type: .png) else { return nil }
        let displayName = MessagesImageCodec.fileName(document.name, extension: "png")
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DagoDesk/VideoBinStills", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(displayName)")
            try data.write(to: url, options: .atomic)
            return (url, displayName)
        } catch {
            status = error.localizedDescription
            statusIsError = true
            return nil
        }
    }

    @discardableResult
    func export(_ document: PhotoDocument? = nil) -> Bool {
        guard let document = document ?? current else { return false }
        let format = exportFormat
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.type]
        panel.nameFieldStringValue = MessagesImageCodec.fileName(document.name, extension: format.fileExtension)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        TransferStatus.beginExport(title: "Exporting photo…", detail: url.lastPathComponent, fraction: nil)
        let flattened = document.flattenedImage()
        guard let data = PhotoImageIO.encode(flattened, type: format.type, quality: exportQuality) else {
            status = "The image could not be exported."
            TransferStatus.fail("Couldn’t export photo", detail: url.lastPathComponent)
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            if document.projectURL == nil { document.markSaved() }
            document.closeDialog()
            status = "Exported \(url.lastPathComponent)."
            TransferStatus.succeed("Exported \(url.lastPathComponent)")
            NotificationCenter.default.post(name: .dagoMailOfficeFilesChanged, object: nil)
            return true
        } catch {
            status = error.localizedDescription
            TransferStatus.fail("Couldn’t export photo", detail: error.localizedDescription)
            return false
        }
    }

    /// Sends the flattened image to the PDF workspace as a page.
    func exportToPDF(_ document: PhotoDocument? = nil) {
        guard let document = document ?? current else { return }
        document.closeDialog()
        let name = MessagesImageCodec.fileName(document.name, extension: "pdf")
        TransferStatus.beginExport(title: "Exporting photo to PDF…", detail: document.name, fraction: nil)
        guard let data = PhotoImageIO.pdfData(document.flattenedImage()), PDFOpening.openNewDocument(data, named: name) else {
            status = "The image could not be sent to PDF."
            TransferStatus.fail("Couldn’t export photo to PDF", detail: document.name)
            return
        }
        status = "Sent to PDF."
        TransferStatus.succeed("Exported photo to PDF", detail: name)
    }

    /// Flattens the image to a PDF, asks where to save it, and opens that PDF.
    func saveAsPDF(_ document: PhotoDocument? = nil) {
        writePhotoPDF(document, panelMessage: "Save this image as a PDF")
    }

    /// Prints the flattened image.
    func printPhoto(_ document: PhotoDocument? = nil) {
        guard let document = document ?? current else { return }
        document.closeDialog()
        guard let view = printView(for: document) else {
            status = "The image could not be printed."
            return
        }
        let operation = NSPrintOperation(view: view)
        operation.jobTitle = document.name
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }

    /// Asks where to save the printed image as a PDF, then opens that PDF.
    func printAsPDF(_ document: PhotoDocument? = nil) {
        writePhotoPDF(document, panelMessage: "Print this image as a PDF")
    }

    private func writePhotoPDF(_ document: PhotoDocument?, panelMessage: String) {
        guard let document = document ?? current else { return }
        document.closeDialog()
        let suggested = MessagesImageCodec.fileName(document.name, extension: "pdf")
        let data = PhotoImageIO.pdfData(document.flattenedImage())
        OfficePDFExport.saveAndOpen(suggestedName: suggested, message: panelMessage) { url in
            let wrote = data.map { !$0.isEmpty && (try? $0.write(to: url, options: .atomic)) != nil } ?? false
            status = wrote ? "Saved \(url.lastPathComponent)." : "The image could not be saved as a PDF."
            return wrote
        }
    }

    private func printView(for document: PhotoDocument) -> NSView? {
        let raster = document.flattenedImage()
        guard let cgImage = PhotoImageIO.cgImage(raster) else { return nil }
        let size = NSSize(width: raster.width, height: raster.height)
        let image = NSImage(cgImage: cgImage, size: size)
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    func applyBack() {
        guard let document = current, let onApply = document.onApply else { return }
        document.closeDialog()
        let raster = document.flattenedImage()
        guard let image = PhotoImageIO.cgImage(raster), let encoded = MessagesImageCodec.encode(image) else { return }
        onApply(encoded.data)
        document.markSaved()
        status = "Updated in DagoDesk."
    }

    func close(_ document: PhotoDocument) {
        document.finishText()
        if document.isDirty {
            let alert = NSAlert()
            alert.messageText = "Save changes to \(document.name)?"
            alert.informativeText = "Your changes will be lost if you don’t save them."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Don’t Save")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard save(document) else { return }
            case .alertThirdButtonReturn:
                break
            default:
                return
            }
        }
        guard let index = documents.firstIndex(where: { $0 === document }) else { return }
        documentObservers[document.id] = nil
        documents.remove(at: index)
        if currentID == document.id {
            currentID = documents.isEmpty ? nil : documents[min(index, documents.count - 1)].id
        }
    }

    // MARK: Clipboard

    func paste(asNewImage: Bool = false) {
        let pasteboard = NSPasteboard.general
        var found: (PhotoRaster, Int?, Int?)?
        if let clipboard, clipboard.changeCount == pasteboard.changeCount {
            found = (clipboard.raster, clipboard.x, clipboard.y)
        } else if let data = PhotoPasteboard.images(in: pasteboard).first, let raster = PhotoImageIO.decode(data.data) {
            found = (raster, nil, nil)
        } else if let url = PhotoPasteboard.files(in: pasteboard).first, let data = try? Data(contentsOf: url),
                  let raster = PhotoImageIO.decode(data) {
            found = (raster, nil, nil)
        }
        guard let (raster, x, y) = found else { status = "There is no image on the clipboard."; return }
        if asNewImage || current == nil {
            add(PhotoDocument(name: "Pasted Image", raster: raster))
        } else if let document = current {
            let origin: (Int, Int)?
            if let x, let y, x < document.width, y < document.height { origin = (x, y) } else { origin = nil }
            document.insertLayer(raster, name: "Pasted Layer", at: origin)
        }
    }
}

extension PhotoDocument {
    /// Keeps a rotate or scale that is still being adjusted.
    func applyTransientTransform() {
        finishText()
        if pending != nil { applyTransient() }
    }
}

/// File buttons for the Photo editor, in the same folder-tab row as DagoDocs.
private struct PhotoFileBar: View {
    @ObservedObject private var session = PhotoSession.shared
    @EnvironmentObject private var appearance: AppearanceSettings

    private static let entries = [
        ButtonBarEntry(id: "new", title: "New"),
        ButtonBarEntry(id: "open", title: "Open…"),
        ButtonBarEntry(id: "save", title: "Save"),
        ButtonBarEntry(id: "saveAs", title: "Save As…"),
        ButtonBarEntry(id: "savePDF", title: "Save as PDF"),
        ButtonBarEntry(id: "print", title: "Print"),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF"),
        ButtonBarEntry(id: "export", title: "Export")
    ]

    private var hasImage: Bool { session.current != nil }

    var body: some View {
        HStack(spacing: 10) {
            if let document = session.current {
                Text(document.name)
                    .font(appearance.uiFontHeadline)
                    .lineLimit(1)
                if document.isDirty {
                    Text("Edited")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                ButtonBarItems(
                    bar: "photo.file",
                    entries: Self.entries,
                    spacing: 0,
                    overlap: FolderTabShape.defaultFlare * 2
                ) { id in
                    photoFileButton(id)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .defaultScrollAnchor(.trailing)
            if !session.status.isEmpty {
                Text(session.status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(OfficeFolderTabButtonStyle())
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .lineShadow()
        .customizableButtonBar("photo.file", title: "Photo File Buttons", entries: Self.entries)
    }

    @ViewBuilder
    private func photoFileButton(_ id: String) -> some View {
        switch id {
        case "new":
            Button("New") { session.showsNewImage = true }
        case "open":
            Button("Open…") { session.openPanel() }
        case "save":
            Button("Save") { session.save() }
                .disabled(!hasImage)
        case "saveAs":
            Button("Save As…") { session.saveAs() }
                .disabled(!hasImage)
        case "savePDF":
            Button("Save as PDF") { session.saveAsPDF() }
                .disabled(!hasImage)
        case "print":
            Button("Print") { session.printPhoto() }
                .disabled(!hasImage)
        case "printAsPDF":
            Button("Print as PDF") { session.printAsPDF() }
                .disabled(!hasImage)
        case "export":
            Button("Export") { session.current?.present(.export) }
                .disabled(!hasImage)
        default:
            EmptyView()
        }
    }
}

// MARK: - Workspace

@MainActor
enum PhotoTheme {
    static var chrome: Color { AppearanceSettings.shared.themeTemplate.chromeBackground }
    static var panel: Color { AppearanceSettings.shared.themeTemplate.listBackground }
    static var well: Color { AppearanceSettings.shared.themeTemplate.readerBackground }
    static var raised: Color { AppearanceSettings.shared.themeTemplate.sidebarBackground }
    static var line: Color { AppearanceSettings.shared.themeTemplate.hairline }
    static var accent: Color { AppearanceSettings.shared.mailboxIconColor }
    static var text: Color { Color.primary }
    static var dim: Color { Color.secondary }
}

struct PhotoWorkspaceView: View {
    var isWorkspaceVisible: Bool
    @ObservedObject private var projects = PhotoProjectStore.shared

    var body: some View {
        VStack(spacing: 0) {
            PhotoProjectTabBar(store: projects)
            PhotoWorkspacePane(isWorkspaceVisible: isWorkspaceVisible, session: projects.active)
                .id(projects.selectedID)
        }
    }
}

/// Photo editor for the selected project tab.
private struct PhotoWorkspacePane: View {
    var isWorkspaceVisible: Bool
    @ObservedObject var session: PhotoSession
    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            PhotoMenuBar()
            PhotoFileBar()
            content
        }
        .background(appearance.windowBackground)
        .overlay { dropLayer }
        .onAppear {
            session.editorWasShown = true
            PhotoKeyMonitor.setVisible(isWorkspaceVisible)
        }
        .onChange(of: isWorkspaceVisible) { _, visible in PhotoKeyMonitor.setVisible(visible) }
    }

    @ViewBuilder
    private var dropLayer: some View {
        if isWorkspaceVisible {
            PhotoDropCatcher(onTargeted: noteDropTarget, onDrop: handleDrop)
                .overlay { if dropTargeted && !session.layersDropTargeted { dropHighlight } }
        }
    }

    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(appearance.mailboxIconColor.opacity(0.12))
            )
            .padding(10)
            .allowsHitTesting(false)
    }

    private func noteDropTarget(_ targeted: Bool, _ location: NSPoint?) {
        dropTargeted = targeted
        let onLayers = targeted && location.map { PhotoLayerDropRegion.contains($0) } == true && session.current != nil
        if session.layersDropTargeted != onLayers { session.layersDropTargeted = onLayers }
    }

    private func handleDrop(_ pasteboard: NSPasteboard, _ optionLayer: Bool, _ location: NSPoint) -> Bool {
        let ontoLayers = session.current != nil && PhotoLayerDropRegion.contains(location)
        let asLayer = ontoLayers || optionLayer
        let files = PhotoPasteboard.files(in: pasteboard)
        if !files.isEmpty {
            session.openMany(files, asLayer: asLayer)
            return true
        }
        let images = PhotoPasteboard.images(in: pasteboard)
        for image in images { session.open(data: image.data, name: image.name, asLayer: asLayer) }
        return !images.isEmpty
    }

    private var content: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 900
            HStack(spacing: 0) {
                if session.showsToolbox {
                    PhotoToolbox()
                        .frame(width: narrow ? 168 : 210)
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(appearance.themeTemplate.hairline)
                                .frame(width: 1)
                        }
                }
                center.frame(maxWidth: .infinity, maxHeight: .infinity)
                if session.showsPanels {
                    PhotoDocks()
                        .frame(width: narrow ? 200 : 250)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(appearance.themeTemplate.hairline)
                                .frame(width: 1)
                        }
                }
            }
            .background(appearance.windowBackground)
        }
        .overlay { newImageDialog }
    }

    @ViewBuilder
    private var newImageDialog: some View {
        if session.showsNewImage {
            PhotoDialogFrame(title: "Create a New Image", onClose: { session.showsNewImage = false }) {
                PhotoNewImageForm()
            }
        }
    }

    @ViewBuilder
    private var center: some View {
        if let document = session.current {
            PhotoDocumentArea(document: document, visible: isWorkspaceVisible)
                .id(document.id)
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(PhotoTheme.dim)
            Text("Open an image or drop one here")
                .font(.system(size: 14, weight: .medium))
            HStack(spacing: 8) {
                Button("Open Image…") { session.openPanel() }
                    .buttonStyle(.borderedProminent)
                Button("New Image…") { session.showsNewImage = true }
            }
            .controlSize(.regular)
            if !session.status.isEmpty {
                Text(session.status).foregroundStyle(PhotoTheme.dim)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.themeTemplate.readerBackground)
    }
}

private struct PhotoDocumentArea: View {
    @ObservedObject var document: PhotoDocument
    var visible: Bool
    @ObservedObject private var session = PhotoSession.shared
    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        VStack(spacing: 0) {
            documentTabs
            canvas
            PhotoStatusBar(document: document)
        }
    }

    private var documentTabs: some View {
        HStack(spacing: 0) {
            DocumentTabBar(
                items: session.documents.map { item in
                    DocumentTabItem(
                        id: item.id,
                        title: item.name,
                        systemImage: "photo",
                        dirty: item.isDirty,
                        saved: item.projectURL != nil && !item.isDirty
                    )
                },
                selectedID: document.id,
                onSelect: { id in
                    if let item = session.documents.first(where: { $0.id == id }) {
                        session.select(item)
                    }
                },
                onClose: { id in
                    if let item = session.documents.first(where: { $0.id == id }) {
                        session.close(item)
                    }
                }
            )
            Button { session.exportToPDF(document) } label: {
                Label("Export to PDF", systemImage: "doc.richtext")
            }
            .help("Open this image as a new PDF in the PDF tab")
            .fixedSize()
            .padding(.horizontal, 6)
            if document.onApply != nil {
                Button("Update in DagoDesk") { session.applyBack() }
                    .buttonStyle(.borderedProminent)
                    .help("Put the edited image back where it came from")
                    .fixedSize()
                    .padding(.trailing, 6)
            }
        }
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .lineShadow()
    }

    private var canvas: some View {
        PhotoCanvas(document: document, visible: visible, tool: session.tool, revision: canvasRevision)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 40.0 / 255.0, green: 40.0 / 255.0, blue: 40.0 / 255.0))
            .overlay(alignment: .topTrailing) { dialog }
            .overlay(alignment: .bottom) { transientBar }
    }

    private var canvasRevision: Int {
        var hasher = Hasher()
        hasher.combine(document.revision)
        hasher.combine(document.zoom)
        hasher.combine(document.showRulers)
        hasher.combine(document.showSelection)
        hasher.combine(document.showLayerBounds)
        hasher.combine(document.showGrid)
        hasher.combine(session.options.brushSize)
        return hasher.finalize()
    }

    @ViewBuilder
    private var dialog: some View {
        if let current = document.dialog {
            PhotoDialogView(document: document, dialog: current)
                .id(String(describing: current))
                .padding(28)
        }
    }

    @ViewBuilder
    private var transientBar: some View {
        if document.dialog == nil, document.pending != nil || document.cropRect != nil {
            HStack(spacing: 8) {
                Text(transientText).monospacedDigit()
                Button("Cancel") { document.cancelTransient() }
                Button(document.cropRect != nil ? "Crop" : (document.pending?.isScale == true ? "Scale" : "Rotate")) {
                    document.applyTransient()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(8)
            .background(appearance.themeTemplate.chromeBackground, in: RoundedRectangle(cornerRadius: 6))
            .padding(.bottom, 12)
        }
    }

    private var transientText: String {
        if let rect = document.cropRect { return "\(rect.width) × \(rect.height)" }
        guard let pending = document.pending else { return "" }
        if pending.isScale {
            let layer = document.activeLayer
            let w = Int((Double(layer.raster.width) * pending.scaleX).rounded())
            let h = Int((Double(layer.raster.height) * pending.scaleY).rounded())
            return "\(w) × \(h)"
        }
        return String(format: "%.1f°", pending.rotate)
    }
}

private struct PhotoStatusBar: View {
    @ObservedObject var document: PhotoDocument
    @ObservedObject private var session = PhotoSession.shared
    @EnvironmentObject private var appearance: AppearanceSettings

    var body: some View {
        HStack(spacing: 8) {
            Text("\(document.width) × \(document.height)").monospacedDigit()
            Button { document.setZoom(document.zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(.plain).help("Zoom out")
            Text("\(Int((document.zoom * 100).rounded()))%").monospacedDigit().frame(minWidth: 36)
            Button { document.setZoom(document.zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(.plain).help("Zoom in")
            Button("Fit") { document.fit() }.buttonStyle(.plain)
            Text(message).lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }

    private var message: String { session.status.isEmpty ? session.tool.hint : session.status }
}

struct PhotoProjectTab: Identifiable {
    let id: UUID
    let session: PhotoSession
}

/// Open photo projects. Each tab keeps its own image and edits.
@MainActor
final class PhotoProjectStore: ObservableObject {
    private static var instance: PhotoProjectStore?

    static var shared: PhotoProjectStore {
        if let instance { return instance }
        let store = PhotoProjectStore()
        instance = store
        return store
    }

    static var existing: PhotoProjectStore? { instance }

    @Published private(set) var tabs: [PhotoProjectTab]
    @Published var selectedID: UUID

    var active: PhotoSession {
        tabs.first(where: { $0.id == selectedID })?.session ?? tabs[0].session
    }

    private init() {
        let session = PhotoSession()
        let tab = PhotoProjectTab(id: UUID(), session: session)
        tabs = [tab]
        selectedID = tab.id
    }

    func select(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        guard id != selectedID else { return }
        active.prepareForClose()
        selectedID = id
    }

    /// Always opens a new empty photo project and leaves the current project open.
    func addProject() {
        active.prepareForClose()
        let session = PhotoSession()
        let tab = PhotoProjectTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
    }

    func close(_ id: UUID) {
        guard let closing = tabs.first(where: { $0.id == id })?.session else { return }
        guard OfficeClosePrompt.confirmClose(closing, reveal: { select(id) }) else { return }
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if tabs.isEmpty {
            let session = PhotoSession()
            let tab = PhotoProjectTab(id: UUID(), session: session)
            tabs = [tab]
            selectedID = tab.id
        } else if selectedID == id {
            selectedID = tabs[min(index, tabs.count - 1)].id
        }
    }

    @discardableResult
    func openOrImport(_ url: URL) -> Bool {
        openDropped([url])
    }

    @discardableResult
    func openDropped(_ urls: [URL]) -> Bool {
        var opened = false
        for url in urls {
            opened = openOne(url) || opened
        }
        return opened
    }

    @discardableResult
    func open(data: Data, name: String, onApply: ((Data) -> Void)? = nil) -> Bool {
        if !active.hasProjectContent {
            return active.openLocal(data: data, name: name, onApply: onApply)
        }
        let session = PhotoSession()
        guard session.openLocal(data: data, name: name, onApply: onApply) else { return false }
        let tab = PhotoProjectTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
        return true
    }

    @discardableResult
    private func openOne(_ url: URL) -> Bool {
        if let existing = tab(containing: url) {
            selectedID = existing.id
            return true
        }
        if !active.hasProjectContent {
            active.openLocal(url)
            return active.hasProjectContent
        }
        let session = PhotoSession()
        session.openLocal(url)
        guard session.hasProjectContent else { return false }
        let tab = PhotoProjectTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
        return true
    }

    private func tab(containing url: URL) -> PhotoProjectTab? {
        let path = url.standardizedFileURL
        return tabs.first { tab in
            tab.session.documents.contains { $0.projectURL?.standardizedFileURL == path }
        }
    }
}

/// Blue folder tabs for open photo projects.
struct PhotoProjectTabBar: View {
    @ObservedObject var store: PhotoProjectStore
    @ObservedObject private var active: PhotoSession

    init(store: PhotoProjectStore) {
        self.store = store
        _active = ObservedObject(wrappedValue: store.active)
    }

    var body: some View {
        let _ = active.projectTabTitle
        let _ = active.isDirty
        let _ = active.current?.projectURL
        DocumentTabBar(
            items: store.tabs.map { tab in
                DocumentTabItem(
                    id: tab.id,
                    title: tab.session.projectTabTitle,
                    systemImage: "photo",
                    dirty: tab.session.isDirty,
                    saved: tab.session.current?.projectURL != nil && !tab.session.isDirty
                )
            },
            selectedID: store.selectedID,
            onSelect: { store.select($0) },
            onClose: { store.close($0) },
            onAdd: { store.addProject() },
            addTitle: "Add New Project",
            saveDrag: .photo
        )
    }
}
