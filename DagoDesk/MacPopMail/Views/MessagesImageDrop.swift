import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Turns dropped or pasted files and pictures into Messages attachments.
@MainActor
enum MessagesImageTransfer {
    private static let encodedTypes: [NSPasteboard.PasteboardType] = [UTType.gif, .png, .jpeg, .heic, .heif, .webP]
        .map { NSPasteboard.PasteboardType($0.identifier) }
    private static let otherImageTypes: [NSPasteboard.PasteboardType] = [.tiff, NSPasteboard.PasteboardType(UTType.bmp.identifier)]
    private static let promiseTypes: [NSPasteboard.PasteboardType] = NSFilePromiseReceiver.readableDraggedTypes
        .map { NSPasteboard.PasteboardType($0) }
    private static var receivers: [NSFilePromiseReceiver] = []
    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static let draggedTypes: [NSPasteboard.PasteboardType] =
        EmulatorROMDrop.draggedTypes + encodedTypes + otherImageTypes + promiseTypes + [.html] + MailMessagesDrag.draggedTypes

    private static func isOutgoingDrag(_ pasteboard: NSPasteboard) -> Bool {
        MessagesImageExport.isDragging || MessagesImageExport.isExport(pasteboard)
    }

    private static func imageType(of item: NSPasteboardItem, includeOthers: Bool = true) -> NSPasteboard.PasteboardType? {
        let types = item.types
        if let found = encodedTypes.first(where: { types.contains($0) }) { return found }
        guard includeOthers else { return nil }
        if let found = otherImageTypes.first(where: { types.contains($0) }) { return found }
        return types.first { type in
            guard let ut = UTType(type.rawValue) else { return false }
            return ut.conforms(to: .image)
        }
    }

    static func canDrop(_ pasteboard: NSPasteboard) -> Bool {
        guard !isOutgoingDrag(pasteboard) else { return false }
        if MailMessagesDrag.isMailDrag(pasteboard) { return true }
        let types = Set(pasteboard.types ?? [])
        if types.contains(.fileURL) || types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) { return true }
        if promiseTypes.contains(where: { types.contains($0) }) { return true }
        for item in pasteboard.pasteboardItems ?? [] {
            if imageType(of: item) != nil { return true }
        }
        return !remoteImageURLs(pasteboard).isEmpty
    }

    @discardableResult
    static func drop(_ pasteboard: NSPasteboard, into store: MessagesStore) -> Bool {
        guard canDrop(pasteboard) else { return false }
        if MailMessagesDrag.isMailDrag(pasteboard) {
            return MailMessagesDrag.drop(pasteboard, into: store)
        }
        let files = EmulatorROMDrop.fileURLs(from: pasteboard)
        if !files.isEmpty {
            store.attach(urls: files)
            return true
        }
        let items = pasteboard.pasteboardItems ?? []
        let remote = remoteImageURLs(pasteboard)
        let remoteName = remote.first?.lastPathComponent
        let chat = store.selectedChatID

        let encoded = items.compactMap { item -> Data? in
            guard let type = imageType(of: item, includeOthers: false), let data = item.data(forType: type) else { return nil }
            return MessagesImageCodec.type(of: data) == nil ? nil : data
        }
        if !encoded.isEmpty {
            attach(encoded, name: remoteName, into: store)
            return true
        }

        let fallback = imageData(in: items)
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !promises.isEmpty {
            receive(promises, fallback: fallback, into: store, chat: chat)
            return true
        }
        if !fallback.isEmpty {
            attach(fallback, name: remoteName, into: store)
            return true
        }
        guard !remote.isEmpty else { return false }
        download(remote, into: store, chat: chat)
        return true
    }

    static func canPaste(_ pasteboard: NSPasteboard) -> Bool {
        let files = EmulatorROMDrop.fileURLs(from: pasteboard)
        if !files.isEmpty { return files.contains { MessagesImageCodec.isImage(at: $0) } }
        let hasImage = (pasteboard.pasteboardItems ?? []).contains { imageType(of: $0) != nil }
        guard hasImage else { return false }
        // Text copied from other apps can carry a picture of itself. Only plain pictures paste as pictures.
        let text = (pasteboard.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return true }
        if pasteboard.types?.contains(.rtf) == true { return false }
        return text.hasPrefix("http://") || text.hasPrefix("https://") || text.hasPrefix("data:image/")
    }

    @discardableResult
    static func paste(_ pasteboard: NSPasteboard, into store: MessagesStore) -> Bool {
        guard canPaste(pasteboard) else { return false }
        let files = EmulatorROMDrop.fileURLs(from: pasteboard).filter { MessagesImageCodec.isImage(at: $0) }
        if !files.isEmpty {
            store.attach(urls: files)
            return true
        }
        let images = imageData(in: pasteboard.pasteboardItems ?? [])
        guard !images.isEmpty else { return false }
        attach(images, name: "Pasted Image", into: store)
        return true
    }

    private static func imageData(in items: [NSPasteboardItem]) -> [Data] {
        items.compactMap { item in
            guard let type = imageType(of: item), let data = item.data(forType: type) else { return nil }
            return MessagesImageCodec.type(of: data) == nil ? nil : data
        }
    }

    private static func attach(_ images: [Data], name: String?, into store: MessagesStore) {
        for data in images {
            store.attachImage(data: data, name: name)
        }
    }

    private static func receive(
        _ promises: [NSFilePromiseReceiver],
        fallback: [Data],
        into store: MessagesStore,
        chat: Int64?
    ) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDesk Messages Drops", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            attach(fallback, name: nil, into: store)
            return
        }
        for promise in promises {
            receivers.append(promise)
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promiseQueue) { url, error in
                let data = error == nil ? try? Data(contentsOf: url) : nil
                Task { @MainActor in
                    receivers.removeAll { $0 === promise }
                    guard store.selectedChatID == chat else { return }
                    if let data {
                        if !store.attachImage(data: data, name: url.lastPathComponent) {
                            store.attach(urls: [url])
                        }
                    } else if !fallback.isEmpty {
                        attach(fallback, name: nil, into: store)
                    } else {
                        store.noteStatus("That picture could not be dropped.")
                    }
                }
            }
        }
    }

    private static func download(_ urls: [URL], into store: MessagesStore, chat: Int64?) {
        store.noteStatus("Downloading picture…")
        for url in urls {
            Task { @MainActor in
                do {
                    var request = URLRequest(url: url)
                    request.timeoutInterval = 30
                    let (data, response) = try await URLSession.shared.data(for: request)
                    guard store.selectedChatID == chat else { return }
                    let failed = (response as? HTTPURLResponse).map { !(200...299).contains($0.statusCode) } ?? false
                    guard !failed, data.count <= 50_000_000,
                          store.attachImage(data: data, name: url.lastPathComponent) else {
                        store.noteStatus("That link did not contain a picture.")
                        return
                    }
                    store.noteStatus("Picture attached.")
                } catch {
                    guard store.selectedChatID == chat else { return }
                    store.noteStatus("The picture could not be downloaded.")
                }
            }
        }
    }

    private static func remoteImageURLs(_ pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []
        for item in pasteboard.pasteboardItems ?? [] {
            if let html = item.string(forType: .html), let url = htmlImageURL(html) {
                urls.append(url)
                continue
            }
            if let raw = item.string(forType: .URL), let url = remoteURL(raw), looksLikeImage(url) {
                urls.append(url)
            }
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    private static func htmlImageURL(_ html: String) -> URL? {
        let pattern = "<img[^>]+src\\s*=\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let found = Range(match.range(at: 1), in: html) else { return nil }
        // A selection of page text that happens to include a picture stays text.
        let start = html.range(of: "<!--StartFragment-->") ?? html.range(of: "<body", options: .caseInsensitive)
        let fragment = start.map { String(html[$0.lowerBound...]) } ?? html
        let text = fragment.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).count <= 40 else { return nil }
        let raw = String(html[found]).replacingOccurrences(of: "&amp;", with: "&")
        return remoteURL(raw)
    }

    private static func remoteURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "data" { return trimmed.lowercased().hasPrefix("data:image/") ? url : nil }
        return scheme == "http" || scheme == "https" ? url : nil
    }

    private static func looksLikeImage(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "data" { return true }
        if MessagesImageCodec.isImageExtension(url.pathExtension) { return true }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return query.contains { item in
            ["format", "fm", "ext", "auto", "type"].contains(item.name.lowercased())
                && MessagesImageCodec.isImageExtension(item.value ?? "")
        }
    }
}

/// Covers a Messages conversation while a file or picture is dragged over it.
private struct MessagesImageDropModifier: ViewModifier {
    let store: MessagesStore
    let isEnabled: Bool
    @State private var targeted = false
    @State private var isMail = false

    private let blue = Color(red: 0, green: 122 / 255, blue: 1)

    func body(content: Content) -> some View {
        content
            .overlay {
                if isEnabled {
                    MessagesImageDropCatcher(
                        onTargeted: { isOver in
                            if isOver { isMail = MailMessagesDrag.isMailDrag(NSPasteboard(name: .drag)) }
                            targeted = isOver
                        },
                        onDrop: { MessagesImageTransfer.drop($0, into: store) }
                    )
                }
            }
            .overlay {
                if targeted { highlight }
            }
    }

    private var highlight: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(blue.opacity(0.12))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            Label(
                isMail ? "Drop to copy this email into your reply" : "Drop to attach to your reply",
                systemImage: isMail ? "envelope.badge" : "photo.badge.plus"
            )
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(blue, in: Capsule())
        }
        .padding(4)
        .allowsHitTesting(false)
    }
}

extension View {
    func messagesImageDrop(store: MessagesStore, isEnabled: Bool = true) -> some View {
        modifier(MessagesImageDropModifier(store: store, isEnabled: isEnabled))
    }
}

private struct MessagesImageDropCatcher: NSViewRepresentable {
    var onTargeted: (Bool) -> Void
    var onDrop: (NSPasteboard) -> Bool

    func makeNSView(context: Context) -> MessagesImageDropView {
        let view = MessagesImageDropView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MessagesImageDropView, context: Context) {
        view.onTargeted = onTargeted
        view.onDrop = onDrop
    }
}

@MainActor
private final class MessagesImageDropView: NSView {
    var onTargeted: ((Bool) -> Void)?
    var onDrop: ((NSPasteboard) -> Bool)?
    private var checkedCount = -1
    private var checkedResult = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(MessagesImageTransfer.draggedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(MessagesImageTransfer.draggedTypes)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes(MessagesImageTransfer.draggedTypes)
        EmulatorROMDrop.startWatchingDrags()
    }

    private func accepts(_ pasteboard: NSPasteboard) -> Bool {
        if pasteboard.changeCount != checkedCount {
            checkedCount = pasteboard.changeCount
            checkedResult = MessagesImageTransfer.canDrop(pasteboard)
        }
        return checkedResult && !MessagesImageExport.isDragging
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, EmulatorROMDrop.isDragActive, accepts(NSPasteboard(name: .drag)) else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = accepts(sender.draggingPasteboard)
        onTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        accepts(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false)
        EmulatorROMDrop.noteDragFinished()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        accepts(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        return onDrop?(sender.draggingPasteboard) ?? false
    }
}

// MARK: - Dragging out

/// Copies a thread picture into a temporary file for Finder or another app.
enum MessagesImageExport {
    static let markerType = NSPasteboard.PasteboardType("com.whigumstyx.dagodesk.messages-image-export")
    static var isDragging = false
    private static var lastClickEvent: TimeInterval?

    /// False when this mouse event already counted as a click on the picture.
    static func isNewClick() -> Bool {
        guard let event = NSApp.currentEvent else { return true }
        defer { lastClickEvent = event.timestamp }
        return lastClickEvent != event.timestamp
    }

    static func isExport(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.types?.contains(markerType) == true
    }

    /// Copies a Messages file into a temporary folder under its own name.
    static func temporaryCopy(of source: URL, name: String) -> URL? {
        MessagesStore.beginMessagesFileAccess()
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DagoDesk Messages Exports", isDirectory: true)
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var fileName = (name as NSString).lastPathComponent
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if fileName.isEmpty || fileName == "/" || fileName.hasPrefix(".") { fileName = source.lastPathComponent }
        if (fileName as NSString).pathExtension.isEmpty, !source.pathExtension.isEmpty {
            fileName += "." + source.pathExtension
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(fileName)
            try FileManager.default.copyItem(at: source, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    static func temporaryFile(for item: PlacedImageItem) -> (url: URL, data: Data)? {
        let contents = MessagesThreadImages.shared.contents(of: item)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DagoDesk Messages Exports", isDirectory: true)
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(contents.name)
            try contents.data.write(to: url)
            return (url, contents.data)
        } catch {
            return nil
        }
    }

    static func writer(url: URL, data: Data) -> NSPasteboardItem {
        let writer = NSPasteboardItem()
        writer.setString(url.absoluteString, forType: .fileURL)
        writer.setString("1", forType: markerType)
        if let type = MessagesImageCodec.type(of: data) {
            writer.setData(data, forType: NSPasteboard.PasteboardType(type.identifier))
        }
        return writer
    }

    static func copy(_ item: PlacedImageItem) {
        let contents = MessagesThreadImages.shared.contents(of: item)
        guard let type = MessagesImageCodec.type(of: contents.data) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(contents.data, forType: NSPasteboard.PasteboardType(type.identifier))
    }
}

/// Lies over a thread picture. Dragging it carries the picture out as a file.
struct MessagesImageDragSource: NSViewRepresentable {
    var item: PlacedImageItem
    var toolTip: String
    var onClick: () -> Void

    func makeNSView(context: Context) -> MessagesImageDragSourceView {
        let view = MessagesImageDragSourceView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MessagesImageDragSourceView, context: Context) {
        view.item = item
        view.toolTip = toolTip
        view.onClick = onClick
    }
}

final class MessagesImageDragSourceView: NSView, NSDraggingSource {
    var item: PlacedImageItem?
    var onClick: (() -> Void)?
    private var downPoint: NSPoint?
    private var started = false
    /// True while a picture's export overlay owns the mouse press.
    static var isPressed = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, downPoint != nil, !started { Self.isPressed = false }
        super.viewWillMove(toWindow: newWindow)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Only the left button lands here, so the picture keeps its right-click menu and scrolling.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        switch event.type {
        case .leftMouseDown where !event.modifierFlags.contains(.control),
             .leftMouseDragged,
             .leftMouseUp:
            return super.hitTest(point)
        default:
            return nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        started = false
        Self.isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard !started, let downPoint, let item else { return }
        let point = event.locationInWindow
        guard hypot(point.x - downPoint.x, point.y - downPoint.y) > 4,
              let file = MessagesImageExport.temporaryFile(for: item) else { return }
        started = true
        let writer = MessagesImageExport.writer(url: file.url, data: file.data)
        let dragged = NSDraggingItem(pasteboardWriter: writer)
        let preview = NSImage(data: item.imageData)
        let ratio = CGFloat(item.height / max(item.width, 1))
        let width: CGFloat = 96
        let size = NSSize(width: width, height: max(24, min(160, width * ratio)))
        let local = convert(point, from: nil)
        let frame = NSRect(x: local.x - size.width / 2, y: local.y - size.height / 2, width: size.width, height: size.height)
        dragged.setDraggingFrame(frame, contents: preview)
        MessagesImageExport.isDragging = true
        let session = beginDraggingSession(with: [dragged], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { downPoint = nil; Self.isPressed = false }
        guard downPoint != nil, !started else { return }
        onClick?()
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Inside the app, compose windows attach the picture. Messages itself ignores it.
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MessagesImageExport.isDragging = false
        Self.isPressed = false
        downPoint = nil
        EmulatorROMDrop.noteDragFinished()
    }
}
