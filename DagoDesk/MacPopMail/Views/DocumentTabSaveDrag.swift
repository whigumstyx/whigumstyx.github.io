import AppKit
import SwiftUI

/// Which open document a tab save-drag belongs to.
enum DocumentTabSaveKind {
    case word
    case sheet
    case pdf
    case video
    case audio
    case photo
    /// One Audio timeline track. `tabID` is that track’s id.
    case audioTrack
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
    /// Folder row under the pointer while a save drag is hovering. Nil once the pointer leaves every folder.
    @Published private(set) var hoveredFolderPath: String?
    /// True while a Photo green-dot drag or an Audio track drag is over the top Video workspace tab.
    @Published private(set) var hoveredVideoTab = false

    private var tabID: UUID?
    private var kind: DocumentTabSaveKind?
    private var handlingSave = false
    private var monitor: Any?
    private weak var hostWindow: NSWindow?
    private var lineWindow: NSWindow?
    private var lineView: DocumentTabSaveDragOverlayView?

    private init() {}

    func isActive(tabID: UUID) -> Bool {
        isDragging && self.tabID == tabID
    }

    func isHovering(_ folder: URL) -> Bool {
        guard isDragging, let hoveredFolderPath else { return false }
        return hoveredFolderPath == folder.standardizedFileURL.path
    }

    func begin(tabID: UUID, kind: DocumentTabSaveKind, startInWindow: CGPoint, window: NSWindow?) {
        self.tabID = tabID
        self.kind = kind
        hoveredFolderPath = nil
        hoveredVideoTab = false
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
        updateHoverTargets(atScreen: NSEvent.mouseLocation)
    }

    func move(toWindow point: CGPoint) {
        guard isDragging else { return }
        currentInWindow = point
        DocumentTabSaveCursor.crosshair.set()
        refreshLine()
        updateHoverTargets(atScreen: NSEvent.mouseLocation)
    }

    func end() {
        guard isDragging || tabID != nil else { return }
        let screen = NSEvent.mouseLocation
        let dropOnVideo = isDragging && !handlingSave && (kind == .photo || kind == .audioTrack)
            && VideoWorkspaceTabDropRegistry.contains(screen)
        let dropFolder = (isDragging && !handlingSave && !dropOnVideo)
            ? FilesFolderSaveRegistry.folder(atScreen: screen)
            : nil
        let savedTabID = tabID
        let savedKind = kind
        isDragging = false
        tabID = nil
        kind = nil
        hoveredFolderPath = nil
        hoveredVideoTab = false
        handlingSave = false
        removeMonitor()
        hideLine()
        DocumentTabSaveDotRegistry.refresh()
        NSCursor.arrow.set()
        if dropOnVideo, let savedTabID, savedKind == .photo {
            addPhotoPNGToVideoBin(tabID: savedTabID)
        } else if dropOnVideo, let savedTabID, savedKind == .audioTrack {
            placeTrackInVideoBin(trackID: savedTabID)
        } else if let dropFolder, let savedTabID, let savedKind {
            save(into: dropFolder, tabID: savedTabID, kind: savedKind)
        }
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
        case .video:
            VideoProjectStore.shared.select(tabID)
        case .audio:
            AudioProjectStore.shared.select(tabID)
        case .photo:
            PhotoProjectStore.shared.select(tabID)
        case .audioTrack:
            break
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
        lineView?.setDragging(isDragging)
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
        lineView?.setDragging(false)
        hostWindow = nil
    }

    private func updateHoverTargets(atScreen screen: NSPoint) {
        guard isDragging else {
            if hoveredFolderPath != nil { hoveredFolderPath = nil }
            if hoveredVideoTab { hoveredVideoTab = false }
            return
        }
        let overVideo = (kind == .photo || kind == .audioTrack) && VideoWorkspaceTabDropRegistry.contains(screen)
        if hoveredVideoTab != overVideo {
            hoveredVideoTab = overVideo
        }
        let path = overVideo ? nil : FilesFolderSaveRegistry.folder(atScreen: screen)?.standardizedFileURL.path
        if hoveredFolderPath != path {
            hoveredFolderPath = path
        }
    }

    /// Writes the photo as it currently looks and puts that PNG in the Video Project Bin.
    private func addPhotoPNGToVideoBin(tabID: UUID) {
        handlingSave = true
        defer { handlingSave = false }
        let store = PhotoProjectStore.shared
        store.select(tabID)
        guard let tab = store.tabs.first(where: { $0.id == tabID }) else { return }
        guard let png = tab.session.pngFileAsShown() else {
            tab.session.status = "Open an image before adding it to the Video bin."
            tab.session.statusIsError = true
            return
        }
        VideoProjectStore.shared.active.addPhotoPNG(png.url, displayName: png.displayName)
        tab.session.status = "Added \(png.url.lastPathComponent) to the Video Project Bin."
        tab.session.statusIsError = false
    }

    private func placeTrackInVideoBin(trackID: UUID) {
        handlingSave = true
        defer { handlingSave = false }
        guard let session = AudioProjectStore.shared.session(containingTrack: trackID) else { return }
        session.placeTrackInVideoBin(trackID)
    }

    private func save(into folder: URL, tabID: UUID, kind: DocumentTabSaveKind) {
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
        case .video:
            let store = VideoProjectStore.shared
            store.select(tabID)
            store.tabs.first(where: { $0.id == tabID })?.session.saveIntoFolder(folder)
        case .audio:
            let store = AudioProjectStore.shared
            store.select(tabID)
            store.tabs.first(where: { $0.id == tabID })?.session.saveIntoFolder(folder)
        case .photo:
            let store = PhotoProjectStore.shared
            store.select(tabID)
            store.tabs.first(where: { $0.id == tabID })?.session.saveIntoFolder(folder)
        case .audioTrack:
            AudioProjectStore.shared.session(containingTrack: tabID)?.saveTrackIntoFolder(tabID, folder: folder)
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

/// The top Video workspace tab, so a Photo green-dot drag or an Audio track drag can land there.
@MainActor
enum VideoWorkspaceTabDropRegistry {
    private static let views = NSHashTable<VideoWorkspaceTabDropTargetView>.weakObjects()

    static func register(_ view: VideoWorkspaceTabDropTargetView) {
        views.add(view)
    }

    static func unregister(_ view: VideoWorkspaceTabDropTargetView) {
        views.remove(view)
    }

    static func contains(_ screen: NSPoint) -> Bool {
        views.allObjects.contains { view in
            guard let window = view.window,
                  window.isVisible,
                  !view.isHiddenOrHasHiddenAncestor else { return false }
            let windowPoint = window.convertPoint(fromScreen: screen)
            let local = view.convert(windowPoint, from: nil)
            return view.bounds.contains(local)
        }
    }
}

/// Invisible AppKit target that records the Video top tab’s frame.
struct VideoWorkspaceTabDropTarget: NSViewRepresentable {
    func makeNSView(context: Context) -> VideoWorkspaceTabDropTargetView {
        VideoWorkspaceTabDropTargetView()
    }

    func updateNSView(_ nsView: VideoWorkspaceTabDropTargetView, context: Context) {}

    static func dismantleNSView(_ nsView: VideoWorkspaceTabDropTargetView, coordinator: ()) {
        VideoWorkspaceTabDropRegistry.unregister(nsView)
    }
}

final class VideoWorkspaceTabDropTargetView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            VideoWorkspaceTabDropRegistry.register(self)
        } else {
            VideoWorkspaceTabDropRegistry.unregister(self)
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

/// Shimmering green line from the green dot to the pointer while a save drag is active.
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
        nsView.setDragging(isDragging)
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

    private var shimmerPhase: CGFloat = 0
    private var shimmerTimer: Timer?

    override var isFlipped: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    deinit {
        shimmerTimer?.invalidate()
    }

    func setDragging(_ dragging: Bool) {
        isDragging = dragging
        if dragging {
            startShimmer()
        } else {
            stopShimmer()
        }
        needsDisplay = true
    }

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
        path.lineWidth = 2.5
        path.lineCapStyle = .round
        NSColor(calibratedRed: 0.05, green: 0.78, blue: 0.28, alpha: 1).setStroke()
        path.stroke()
        drawShimmer(from: start, to: end)
    }

    /// A bright band travels along the green line while the drag is active.
    private func drawShimmer(from start: NSPoint, to end: NSPoint) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 2 else { return }
        let steps = max(16, Int(length / 5))
        let band: CGFloat = 0.18
        for index in 0..<steps {
            let t0 = CGFloat(index) / CGFloat(steps)
            let t1 = CGFloat(index + 1) / CGFloat(steps)
            var distance = abs(((t0 + t1) / 2) - shimmerPhase)
            distance = min(distance, 1 - distance)
            let glow = max(0, 1 - distance / band)
            guard glow > 0.04 else { continue }
            let shine = NSBezierPath()
            shine.move(to: NSPoint(x: start.x + dx * t0, y: start.y + dy * t0))
            shine.line(to: NSPoint(x: start.x + dx * t1, y: start.y + dy * t1))
            shine.lineWidth = 3.4
            shine.lineCapStyle = .round
            NSColor(
                calibratedRed: 0.45 + 0.45 * glow,
                green: 1,
                blue: 0.42 + 0.38 * glow,
                alpha: 0.35 + 0.65 * glow
            ).setStroke()
            shine.stroke()
        }
    }

    private func startShimmer() {
        guard shimmerTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            guard let self, self.isDragging else { return }
            self.shimmerPhase += 0.04
            if self.shimmerPhase >= 1 { self.shimmerPhase -= 1 }
            self.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        shimmerTimer = timer
    }

    private func stopShimmer() {
        shimmerTimer?.invalidate()
        shimmerTimer = nil
        shimmerPhase = 0
    }
}
