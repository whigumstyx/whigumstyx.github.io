import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// File URLs from Finder, the games sidebar, or another app.
enum EmulatorROMDrop {
    static let draggedTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        NSPasteboard.PasteboardType("public.file-url"),
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        .URL
    ]

    /// The drag pasteboard keeps its files after a drop, so only a drag that started since the last press counts.
    private static var idleChangeCount = NSPasteboard(name: .drag).changeCount
    private static var monitor: Any?

    static func startWatchingDrags() {
        guard monitor == nil else { return }
        idleChangeCount = NSPasteboard(name: .drag).changeCount
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            idleChangeCount = NSPasteboard(name: .drag).changeCount
            return event
        }
    }

    static func noteDragFinished() {
        idleChangeCount = NSPasteboard(name: .drag).changeCount
    }

    /// True only while a file is being dragged. Clicks and scrolls always pass through.
    static var isFileDragActive: Bool {
        isDragActive && canAccept(NSPasteboard(name: .drag))
    }

    /// True while any drag that began after the last press is still going.
    static var isDragActive: Bool {
        let pasteboard = NSPasteboard(name: .drag)
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            idleChangeCount = pasteboard.changeCount
            return false
        }
        if let event = NSApp.currentEvent, ProcessInfo.processInfo.systemUptime - event.timestamp < 0.5 {
            switch event.type {
            case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                 .otherMouseDown, .otherMouseUp, .mouseMoved, .scrollWheel,
                 .keyDown, .keyUp, .flagsChanged:
                return false
            default:
                break
            }
        }
        return pasteboard.changeCount != idleChangeCount
    }

    static func canAccept(_ pasteboard: NSPasteboard) -> Bool {
        if !fileURLs(from: pasteboard).isEmpty { return true }
        let types = Set(pasteboard.types ?? [])
        return draggedTypes.contains { types.contains($0) }
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        var urls: [URL] = []
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let read = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] {
            urls.append(contentsOf: read.filter(\.isFileURL))
        }
        if urls.isEmpty,
           let names = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls.append(contentsOf: names.map { URL(fileURLWithPath: $0) })
        }
        if urls.isEmpty {
            for item in pasteboard.pasteboardItems ?? [] {
                let raw = item.string(forType: .fileURL)
                    ?? item.string(forType: NSPasteboard.PasteboardType("public.file-url"))
                    ?? item.string(forType: .URL)
                guard let raw, let url = fileURL(from: raw) else { continue }
                urls.append(url)
            }
        }
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    static func itemProvider(for url: URL) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        provider.registerObject(url as NSURL, visibility: .all)
        provider.registerFileRepresentation(
            forTypeIdentifier: UTType.data.identifier,
            fileOptions: .openInPlace,
            visibility: .all
        ) { completion in
            completion(url, true, nil)
            return nil
        }
        return provider
    }

    private static func fileURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed)
        }
        if let url = URL(string: trimmed), url.isFileURL {
            return url
        }
        let spaced = trimmed.replacingOccurrences(of: " ", with: "%20")
        guard let url = URL(string: spaced), url.isFileURL else { return nil }
        return url
    }
}

/// Covers the emulator so a Finder or games-list file can be dropped. Clicks still reach the screen.
struct EmulatorROMDropCatcher: NSViewRepresentable {
    var isEnabled: Bool
    var onTargeted: (Bool) -> Void
    var onDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> EmulatorROMDropView {
        let view = EmulatorROMDropView()
        view.isEnabled = isEnabled
        view.onTargeted = onTargeted
        view.onDrop = onDrop
        return view
    }

    func updateNSView(_ view: EmulatorROMDropView, context: Context) {
        view.isEnabled = isEnabled
        view.onTargeted = onTargeted
        view.onDrop = onDrop
    }
}

final class EmulatorROMDropView: NSView {
    var isEnabled = true
    var onTargeted: ((Bool) -> Void)?
    var onDrop: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(EmulatorROMDrop.draggedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(EmulatorROMDrop.draggedTypes)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes(EmulatorROMDrop.draggedTypes)
        EmulatorROMDrop.startWatchingDrags()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, !isHidden, EmulatorROMDrop.isFileDragActive else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = isEnabled && EmulatorROMDrop.canAccept(sender.draggingPasteboard)
        onTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        isEnabled && EmulatorROMDrop.canAccept(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false)
        EmulatorROMDrop.noteDragFinished()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isEnabled && EmulatorROMDrop.canAccept(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        guard isEnabled else { return false }
        let urls = EmulatorROMDrop.fileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }
}
