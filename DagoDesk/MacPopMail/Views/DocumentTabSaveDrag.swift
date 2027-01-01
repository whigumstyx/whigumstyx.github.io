import AppKit
import SwiftUI

/// Which open document a tab save-drag belongs to.
enum DocumentTabSaveKind {
    case word
    case sheet
    case pdf
}

/// White crosshair: a circle crossed by a vertical line and a horizontal line.
enum DocumentTabSaveCursor {
    static let crosshair: NSCursor = {
        let size = NSSize(width: 24, height: 24)
        let image = NSImage(size: size, flipped: false) { rect in
            let path = NSBezierPath()
            let inset: CGFloat = 4
            path.appendOval(in: rect.insetBy(dx: inset, dy: inset))
            path.move(to: NSPoint(x: rect.midX, y: 1))
            path.line(to: NSPoint(x: rect.midX, y: rect.maxY - 1))
            path.move(to: NSPoint(x: 1, y: rect.midY))
            path.line(to: NSPoint(x: rect.maxX - 1, y: rect.midY))
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            NSColor.white.setStroke()
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 12, y: 12))
    }()
}

/// Tracks a drag that starts on a document tab’s green dot.
@MainActor
final class DocumentTabSaveDrag: ObservableObject {
    static let shared = DocumentTabSaveDrag()

    @Published private(set) var isDragging = false
    @Published private(set) var startInWindow = CGPoint.zero
    @Published private(set) var currentInWindow = CGPoint.zero

    private var tabID: UUID?
    private var kind: DocumentTabSaveKind?
    private var lastFolderPath: String?
    private var handlingSave = false
    private var monitor: Any?
    private weak var hostWindow: NSWindow?
    private var lineWindow: NSWindow?
    private var lineView: DocumentTabSaveDragOverlayView?

    private init() {}

    func isActive(tabID: UUID) -> Bool {
        isDragging && self.tabID == tabID
    }

    func begin(tabID: UUID, kind: DocumentTabSaveKind, startInWindow: CGPoint, window: NSWindow?) {
        self.tabID = tabID
        self.kind = kind
        lastFolderPath = nil
        handlingSave = false
        self.startInWindow = startInWindow
        self.currentInWindow = startInWindow
        isDragging = true
        hostWindow = window ?? NSApp.keyWindow ?? NSApp.mainWindow
        selectTab()
        installMonitor()
        showLine()
        DocumentTabSaveCursor.crosshair.set()
        DocumentTabSaveDotRegistry.refresh()
        considerFolder(atScreen: NSEvent.mouseLocation)
    }

    func move(toWindow point: CGPoint) {
        guard isDragging else { return }
        currentInWindow = point
        DocumentTabSaveCursor.crosshair.set()
        refreshLine()
        considerFolder(atScreen: NSEvent.mouseLocation)
    }

    func end() {
        guard isDragging || tabID != nil else { return }
        isDragging = false
        tabID = nil
        kind = nil
        lastFolderPath = nil
        handlingSave = false
        removeMonitor()
        hideLine()
        DocumentTabSaveDotRegistry.refresh()
        NSCursor.arrow.set()
    }

    private func selectTab() {
        guard let tabID, let kind else { return }
        switch kind {
        case .word:
            OfficeDocumentStore.shared.selectWord(tabID)
        case .sheet:
            OfficeDocumentStore.shared.selectSheet(tabID)
        case .pdf:
            PDFTabStore.shared.select(tabID)
        }
    }

    private func installMonitor() {
        removeMonitor()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDragged {
                self.move(toWindow: self.windowPoint(for: event))
            } else if event.type == .leftMouseUp {
                self.end()
            }
            return event
        }
    }

    private func windowPoint(for event: NSEvent) -> CGPoint {
        if event.window != nil {
            return CGPoint(x: event.locationInWindow.x, y: event.locationInWindow.y)
        }
        let window = hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
        guard let window else {
            return CGPoint(x: event.locationInWindow.x, y: event.locationInWindow.y)
        }
        let converted = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return CGPoint(x: converted.x, y: converted.y)
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func showLine() {
        guard let hostWindow else { return }
        if lineWindow == nil {
            let window = NSWindow(
                contentRect: hostWindow.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.transient, .ignoresCycle]
            let view = DocumentTabSaveDragOverlayView(frame: window.contentView?.bounds ?? .zero)
            view.autoresizingMask = [.width, .height]
            window.contentView = view
            lineWindow = window
            lineView = view
        }
        lineView?.hostWindow = hostWindow
        lineWindow?.setFrame(hostWindow.frame, display: true)
        if let lineWindow, lineWindow.parent == nil {
            hostWindow.addChildWindow(lineWindow, ordered: .above)
        }
        lineWindow?.orderFront(nil)
        refreshLine()
    }

    private func refreshLine() {
        lineView?.isDragging = isDragging
        lineView?.startInWindow = startInWindow
        lineView?.currentInWindow = currentInWindow
        lineView?.needsDisplay = true
        if let hostWindow, let lineWindow {
            lineWindow.setFrame(hostWindow.frame, display: false)
        }
    }

    private func hideLine() {
        if let lineWindow {
            hostWindow?.removeChildWindow(lineWindow)
            lineWindow.orderOut(nil)
        }
        lineView?.isDragging = false
        hostWindow = nil
    }

    private func considerFolder(atScreen screen: NSPoint) {
        guard isDragging, !handlingSave, let folder = FilesFolderSaveRegistry.folder(atScreen: screen) else {
            if FilesFolderSaveRegistry.folder(atScreen: screen) == nil {
                lastFolderPath = nil
            }
            return
        }
        let path = folder.standardizedFileURL.path
        guard lastFolderPath != path else { return }
        lastFolderPath = path
        save(into: folder)
    }

    private func save(into folder: URL) {
        guard let tabID, let kind else { return }
        handlingSave = true
        defer { handlingSave = false }
        switch kind {
        case .word:
            let store = OfficeDocumentStore.shared
            store.selectWord(tabID)
            store.wordTabs.first(where: { $0.id == tabID })?.word?.saveIntoFolder(folder)
        case .sheet:
            let store = OfficeDocumentStore.shared
            store.selectSheet(tabID)
            store.sheetTabs.first(where: { $0.id == tabID })?.sheet?.saveIntoFolder(folder)
        case .pdf:
            let store = PDFTabStore.shared
            store.select(tabID)
            store.tabs.first(where: { $0.id == tabID })?.session.saveIntoFolder(folder)
        }
    }
}

/// Folder rows that can receive a tab save-drag.
@MainActor
enum FilesFolderSaveRegistry {
    private static let views = NSHashTable<FilesFolderSaveTargetView>.weakObjects()

    static func register(_ view: FilesFolderSaveTargetView) {
        views.add(view)
    }

    static func unregister(_ view: FilesFolderSaveTargetView) {
        views.remove(view)
    }

    static func folder(atScreen screen: NSPoint) -> URL? {
        var match: (url: URL, area: CGFloat)?
        for view in views.allObjects {
            guard let url = view.folderURL,
                  let window = view.window,
                  window.isVisible,
                  !view.isHiddenOrHasHiddenAncestor else { continue }
            let windowPoint = window.convertPoint(fromScreen: screen)
            let local = view.convert(windowPoint, from: nil)
            guard view.bounds.contains(local) else { continue }
            let area = view.bounds.width * view.bounds.height
            if match == nil || area < match!.area {
                match = (url, area)
            }
        }
        return match?.url
    }
}

/// Green dots that start a save drag.
@MainActor
enum DocumentTabSaveDotRegistry {
    private static let views = NSHashTable<DocumentTabSaveDotView>.weakObjects()

    static func register(_ view: DocumentTabSaveDotView) {
        views.add(view)
    }

    static func unregister(_ view: DocumentTabSaveDotView) {
        views.remove(view)
    }

    static func contains(_ windowPoint: NSPoint, in window: NSWindow) -> Bool {
        views.allObjects.contains { view in
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor else { return false }
            let local = view.convert(windowPoint, from: nil)
            return view.bounds.contains(local)
        }
    }

    static func refresh() {
        for view in views.allObjects {
            view.needsDisplay = true
        }
    }
}

/// Invisible AppKit target that records a Files folder row’s frame.
struct FilesFolderSaveTarget: NSViewRepresentable {
    var folderURL: URL?

    func makeNSView(context: Context) -> FilesFolderSaveTargetView {
        let view = FilesFolderSaveTargetView()
        view.folderURL = folderURL
        return view
    }

    func updateNSView(_ nsView: FilesFolderSaveTargetView, context: Context) {
        nsView.folderURL = folderURL
    }

    static func dismantleNSView(_ nsView: FilesFolderSaveTargetView, coordinator: ()) {
        FilesFolderSaveRegistry.unregister(nsView)
    }
}

final class FilesFolderSaveTargetView: NSView {
    var folderURL: URL? {
        didSet {
            if folderURL == nil {
                FilesFolderSaveRegistry.unregister(self)
            } else {
                FilesFolderSaveRegistry.register(self)
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, folderURL != nil {
            FilesFolderSaveRegistry.register(self)
        } else {
            FilesFolderSaveRegistry.unregister(self)
        }
    }
}

/// Green drag handle on the top-right of a document tab.
struct DocumentTabSaveDot: NSViewRepresentable {
    var tabID: UUID
    var kind: DocumentTabSaveKind

    func makeNSView(context: Context) -> DocumentTabSaveDotView {
        let view = DocumentTabSaveDotView()
        view.tabID = tabID
        view.kind = kind
        return view
    }

    func updateNSView(_ nsView: DocumentTabSaveDotView, context: Context) {
        nsView.tabID = tabID
        nsView.kind = kind
        nsView.needsDisplay = true
    }

    static func dismantleNSView(_ nsView: DocumentTabSaveDotView, coordinator: ()) {
        DocumentTabSaveDotRegistry.unregister(nsView)
    }
}

final class DocumentTabSaveDotView: NSView {
    var tabID = UUID()
    var kind: DocumentTabSaveKind = .word

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 14, height: 14) }

    override func draw(_ dirtyRect: NSRect) {
        let diameter: CGFloat = 8
        let rect = NSRect(
            x: (bounds.width - diameter) / 2,
            y: (bounds.height - diameter) / 2,
            width: diameter,
            height: diameter
        )
        let active = DocumentTabSaveDrag.shared.isActive(tabID: tabID)
        (active ? NSColor.systemRed : NSColor.systemGreen).setFill()
        NSBezierPath(ovalIn: rect).fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: DocumentTabSaveCursor.crosshair)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let start = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        // Start on mouse-down so a SwiftUI refresh cannot drop the later drag events.
        DocumentTabSaveDrag.shared.begin(
            tabID: tabID,
            kind: kind,
            startInWindow: CGPoint(x: start.x, y: start.y),
            window: window
        )
        DocumentTabSaveCursor.crosshair.set()
        _ = event
    }

    override func mouseDragged(with event: NSEvent) {
        DocumentTabSaveDrag.shared.move(
            toWindow: CGPoint(x: event.locationInWindow.x, y: event.locationInWindow.y)
        )
    }

    override func mouseUp(with event: NSEvent) {
        // The shared monitor ends the drag. A SwiftUI refresh can recreate this
        // view and deliver mouse-up here while the button is still down.
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            DocumentTabSaveCursor.crosshair.set()
        }
        _ = event
    }

    override func mouseEntered(with event: NSEvent) {
        DocumentTabSaveCursor.crosshair.set()
    }

    override func mouseExited(with event: NSEvent) {
        if !DocumentTabSaveDrag.shared.isDragging {
            NSCursor.arrow.set()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            DocumentTabSaveDotRegistry.register(self)
        } else {
            DocumentTabSaveDotRegistry.unregister(self)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }
}

/// Line from the green dot to the pointer while a save drag is active.
struct DocumentTabSaveDragOverlay: View {
    @ObservedObject private var drag = DocumentTabSaveDrag.shared

    var body: some View {
        DocumentTabSaveDragOverlayCanvas(
            isDragging: drag.isDragging,
            startInWindow: drag.startInWindow,
            currentInWindow: drag.currentInWindow
        )
        .allowsHitTesting(false)
    }
}

private struct DocumentTabSaveDragOverlayCanvas: NSViewRepresentable {
    var isDragging: Bool
    var startInWindow: CGPoint
    var currentInWindow: CGPoint

    func makeNSView(context: Context) -> DocumentTabSaveDragOverlayView {
        DocumentTabSaveDragOverlayView()
    }

    func updateNSView(_ nsView: DocumentTabSaveDragOverlayView, context: Context) {
        nsView.isDragging = isDragging
        nsView.startInWindow = startInWindow
        nsView.currentInWindow = currentInWindow
        nsView.needsDisplay = true
    }
}

final class DocumentTabSaveDragOverlayView: NSView {
    var isDragging = false
    var startInWindow = CGPoint.zero
    var currentInWindow = CGPoint.zero
    weak var hostWindow: NSWindow?

    override var isFlipped: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard isDragging else { return }
        let host = hostWindow ?? window
        guard let host, let window else { return }
        let startScreen = host.convertPoint(toScreen: NSPoint(x: startInWindow.x, y: startInWindow.y))
        let endScreen = host.convertPoint(toScreen: NSPoint(x: currentInWindow.x, y: currentInWindow.y))
        let start = convert(window.convertPoint(fromScreen: startScreen), from: nil)
        let end = convert(window.convertPoint(fromScreen: endScreen), from: nil)
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        path.lineWidth = 2
        path.lineCapStyle = .round
        NSColor.white.setStroke()
        path.stroke()
    }
}
