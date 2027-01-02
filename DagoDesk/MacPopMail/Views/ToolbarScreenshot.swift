import AppKit
import ScreenCaptureKit
import SwiftUI

/// Window-toolbar Screenshot controls. Sit next to Search: capture, then the save folder.
struct ToolbarScreenshotControls: View {
    @ObservedObject private var controller = ToolbarScreenshotController.shared

    var body: some View {
        HStack(spacing: 6) {
            Button {
                controller.toggleFromToolbar()
            } label: {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(ToolbarScreenshotButtonStyle(active: controller.isSelecting))
            .help("Screenshot — drag to capture an area")
            .accessibilityLabel("Screenshot")
            .accessibilityHint("Drag and release to capture the selected screen area")

            Button {
                controller.chooseSaveFolder()
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(ToolbarScreenshotButtonStyle(active: false))
            .help(controller.folderHelp)
            .accessibilityLabel("Screenshot Folder")
            .accessibilityHint("Choose the folder where screenshot PNGs are saved")
        }
    }
}

/// Same blue border as the other DagoDesk bar buttons, sized for the window toolbar.
private struct ToolbarScreenshotButtonStyle: ButtonStyle {
    var active: Bool

    func makeBody(configuration: Configuration) -> some View {
        ToolbarScreenshotButtonBody(configuration: configuration, active: active)
    }
}

private struct ToolbarScreenshotButtonBody: View {
    let configuration: ButtonStyle.Configuration
    var active: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    private let blue = Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255)
    private let labelBlue = Color(red: 118 / 255, green: 174 / 255, blue: 255 / 255)

    var body: some View {
        configuration.label
            .foregroundStyle(labelBlue)
            .frame(width: 22, height: 22)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(blue.opacity(fillOpacity))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(blue, lineWidth: 2.5)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering = $0 }
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var fillOpacity: Double {
        if active { return hovering || configuration.isPressed ? 0.42 : 0.32 }
        return hovering || configuration.isPressed ? 0.22 : 0
    }
}

/// Owns screenshot mode, the drag overlay, permission, clipboard, folder choice, and the saved PNG.
@MainActor
final class ToolbarScreenshotController: ObservableObject {
    static let shared = ToolbarScreenshotController()

    @Published private(set) var isSelecting = false
    @Published private(set) var lastSavedURL: URL?
    @Published private(set) var saveFolderURL: URL

    var folderHelp: String {
        "Screenshot folder: \(saveFolderURL.path)"
    }

    private var overlay: ScreenshotSelectionOverlay?
    private var escapeMonitor: Any?
    private var accessedFolder: URL?
    private weak var captureWindow: NSWindow?

    private init() {
        saveFolderURL = ScreenshotSaveFolder.resolvedFolder()
        beginAccess(saveFolderURL)
    }

    func toggleFromToolbar() {
        if isSelecting {
            cancelSelection()
            return
        }
        Task { await beginSelection() }
    }

    func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder where screenshot PNGs are saved"
        panel.directoryURL = saveFolderURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rememberFolder(url)
    }

    func beginSelection() async {
        captureWindow = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })
        await reportScreenCaptureAccess()
        showOverlay()
    }

    func cancelSelection() {
        hideOverlay()
        isSelecting = false
        restoreAppCursor()
    }

    func finishSelection(appKitRect: CGRect) {
        hideOverlay()
        isSelecting = false
        restoreAppCursor()
        let rect = appKitRect.standardized
        guard rect.width >= 4, rect.height >= 4 else { return }
        Task { await captureAndKeep(appKitRect: rect) }
    }

    private func rememberFolder(_ url: URL) {
        ScreenshotSaveFolder.remember(url)
        beginAccess(url)
        saveFolderURL = url
    }

    private func beginAccess(_ url: URL) {
        if let previous = accessedFolder, previous != url {
            previous.stopAccessingSecurityScopedResource()
        }
        if url.startAccessingSecurityScopedResource() {
            accessedFolder = url
        } else {
            accessedFolder = nil
        }
    }

    private func showOverlay() {
        hideOverlay()
        let overlay = ScreenshotSelectionOverlay(
            onCancel: { [weak self] in
                self?.cancelSelection()
            },
            onFinish: { [weak self] rect in
                self?.finishSelection(appKitRect: rect)
            }
        )
        overlay.show()
        self.overlay = overlay
        isSelecting = true
        NSCursor.crosshair.set()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.cancelSelection()
            return nil
        }
    }

    private func hideOverlay() {
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        overlay?.close()
        overlay = nil
    }

    private func restoreAppCursor() {
        NSCursor.arrow.set()
        NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
    }

    /// Requests Screen Recording when needed and tells the user the result.
    /// Screenshot mode still starts if permission stays off, using the DagoDesk window pixels.
    private func reportScreenCaptureAccess() async {
        if CGPreflightScreenCaptureAccess() {
            return
        }
        _ = CGRequestScreenCaptureAccess()
        for _ in 0..<8 {
            if CGPreflightScreenCaptureAccess() {
                presentNotice(
                    title: "Screen Recording allowed",
                    text: "DagoDesk can capture the area you drag. If a capture is blank, quit and reopen DagoDesk, then try Screenshot again."
                )
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        presentNotice(
            title: "Screen Recording is off",
            text: "Screen Recording is off, so Screenshot will capture the dragged area of the DagoDesk window. Turn on Screen Recording in System Settings → Privacy & Security → Screen Recording to capture the rest of the screen."
        )
    }

    private func captureAndKeep(appKitRect: CGRect) async {
        // Let the selection overlay leave the screen before the pixels are read.
        try? await Task.sleep(nanoseconds: 80_000_000)
        let image: NSImage?
        if CGPreflightScreenCaptureAccess() {
            image = await ScreenRegionCapture.image(appKitRect: appKitRect)
                ?? ScreenRegionCapture.windowImage(appKitRect: appKitRect, window: captureWindow)
        } else {
            image = ScreenRegionCapture.windowImage(appKitRect: appKitRect, window: captureWindow)
        }
        guard let image else {
            presentNotice(
                title: "Screenshot failed",
                text: "DagoDesk could not capture the selected area."
            )
            return
        }
        guard let png = ScreenRegionCapture.pngData(from: image) else {
            presentNotice(title: "Screenshot failed", text: "DagoDesk could not write the captured image.")
            return
        }
        do {
            beginAccess(saveFolderURL)
            let url = try ScreenRegionCapture.savePNG(png, in: saveFolderURL)
            lastSavedURL = url
            ScreenRegionCapture.copyToClipboard(image: image, png: png)
        } catch {
            presentNotice(
                title: "Screenshot failed",
                text: "The image was captured, but the PNG could not be saved in \(saveFolderURL.path). \(error.localizedDescription)"
            )
        }
    }

    private func presentNotice(title: String, text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

/// Remembers the screenshot PNG folder. Uses Downloads/DagoDesk Screenshots until the user picks another folder.
enum ScreenshotSaveFolder {
    private static let pathKey = "dagodesk.screenshot.folderPath"
    private static let bookmarkKey = "dagodesk.screenshot.folderBookmark"

    static func resolvedFolder() -> URL {
        if let remembered = rememberedFolder() {
            return remembered
        }
        let folder = defaultFolder()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func remember(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: pathKey)
        if let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }

    private static func rememberedFolder() -> URL? {
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                if stale { remember(url) }
                return url
            }
        }
        if let path = UserDefaults.standard.string(forKey: pathKey), !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return url
            }
        }
        return nil
    }

    static func defaultFolder() -> URL {
        let files = FileManager.default
        let downloads = files.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? files.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        return downloads.appendingPathComponent("DagoDesk Screenshots", isDirectory: true)
    }
}

/// Full-screen drag overlay. Shows the selection rectangle until mouse-up or Escape.
@MainActor
private final class ScreenshotSelectionOverlay {
    private var windows: [NSWindow] = []
    private let onCancel: () -> Void
    private let onFinish: (CGRect) -> Void
    private var startScreenPoint: CGPoint?
    private var currentScreenPoint: CGPoint?

    init(onCancel: @escaping () -> Void, onFinish: @escaping (CGRect) -> Void) {
        self.onCancel = onCancel
        self.onFinish = onFinish
    }

    func show() {
        for screen in NSScreen.screens {
            let window = ScreenshotOverlayWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.setFrame(screen.frame, display: true)
            window.isOpaque = false
            window.backgroundColor = NSColor.black.withAlphaComponent(0.28)
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.ignoresMouseEvents = false
            window.hasShadow = false
            window.isReleasedWhenClosed = false
            let view = ScreenshotSelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.overlay = self
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            window.displayIfNeeded()
            windows.append(window)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows.first?.makeKey()
    }

    func close() {
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        startScreenPoint = nil
        currentScreenPoint = nil
    }

    func mouseDown(at screenPoint: CGPoint) {
        startScreenPoint = screenPoint
        currentScreenPoint = screenPoint
        refreshViews()
    }

    func mouseDragged(to screenPoint: CGPoint) {
        currentScreenPoint = screenPoint
        refreshViews()
    }

    func mouseUp(at screenPoint: CGPoint) {
        currentScreenPoint = screenPoint
        guard let start = startScreenPoint else {
            onCancel()
            return
        }
        let rect = CGRect(
            x: min(start.x, screenPoint.x),
            y: min(start.y, screenPoint.y),
            width: abs(screenPoint.x - start.x),
            height: abs(screenPoint.y - start.y)
        )
        onFinish(rect)
    }

    func cancel() {
        onCancel()
    }

    fileprivate func selectionRectInScreen() -> CGRect? {
        guard let start = startScreenPoint, let current = currentScreenPoint else { return nil }
        return CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )
    }

    private func refreshViews() {
        for window in windows {
            window.contentView?.needsDisplay = true
            window.displayIfNeeded()
        }
    }
}

private final class ScreenshotOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class ScreenshotSelectionView: NSView {
    weak var overlay: ScreenshotSelectionOverlay?

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { false }
    override var isOpaque: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        bounds.fill()
        NSColor.black.withAlphaComponent(0.38).setFill()
        bounds.fill()
        guard let overlay, let screenRect = overlay.selectionRectInScreen(), let window else { return }
        let local = convert(window.convertFromScreen(screenRect), from: nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .copy
        NSColor.clear.setFill()
        local.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.08).setFill()
        local.fill()
        NSColor.white.setStroke()
        let path = NSBezierPath(rect: local.insetBy(dx: 1, dy: 1))
        path.lineWidth = 2
        path.stroke()
        NSColor(calibratedRed: 52 / 255, green: 120 / 255, blue: 246 / 255, alpha: 1).setStroke()
        let inner = NSBezierPath(rect: local.insetBy(dx: 3.5, dy: 3.5))
        inner.lineWidth = 2
        inner.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        overlay?.mouseDown(at: NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        overlay?.mouseDragged(to: NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        overlay?.mouseUp(at: NSEvent.mouseLocation)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            overlay?.cancel()
            return
        }
        super.keyDown(with: event)
    }
}

enum ScreenRegionCapture {
    /// Captures the dragged area from the DagoDesk window's own pixels.
    static func windowImage(appKitRect: CGRect, window: NSWindow?) -> NSImage? {
        guard let window else { return nil }
        let clip = appKitRect.standardized.intersection(window.frame)
        guard clip.width >= 1, clip.height >= 1 else { return nil }
        guard let view = window.contentView?.superview ?? window.contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let full = rep.cgImage else { return nil }
        let scaleX = CGFloat(full.width) / max(view.bounds.width, 1)
        let scaleY = CGFloat(full.height) / max(view.bounds.height, 1)
        let viewRect = CGRect(
            x: clip.minX - window.frame.minX,
            y: clip.minY - window.frame.minY,
            width: clip.width,
            height: clip.height
        )
        let pixelRect = CGRect(
            x: viewRect.minX * scaleX,
            y: (view.bounds.height - viewRect.maxY) * scaleY,
            width: max(viewRect.width * scaleX, 1),
            height: max(viewRect.height * scaleY, 1)
        ).integral
        guard pixelRect.width >= 1, pixelRect.height >= 1,
              let cropped = full.cropping(to: pixelRect) else { return nil }
        return NSImage(cgImage: cropped, size: clip.size)
    }

    /// Captures the on-screen pixels inside an AppKit screen rectangle.
    static func image(appKitRect: CGRect) async -> NSImage? {
        let rect = appKitRect.standardized
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return nil
        }
        let pieces = NSScreen.screens.compactMap { screen -> (NSScreen, CGRect)? in
            let clip = rect.intersection(screen.frame)
            guard clip.width >= 1, clip.height >= 1 else { return nil }
            return (screen, clip)
        }
        guard !pieces.isEmpty else { return nil }
        var captures: [(CGRect, CGImage)] = []
        for (screen, clip) in pieces {
            guard let cgImage = await captureDisplayRegion(clip, on: screen, content: content) else { return nil }
            captures.append((clip, cgImage))
        }
        guard let composed = compose(captures, in: rect) else { return nil }
        return NSImage(cgImage: composed, size: rect.size)
    }

    /// ScreenCaptureKit display-local source rects use a top-left origin.
    private static func captureDisplayRegion(_ clip: CGRect, on screen: NSScreen, content: SCShareableContent) async -> CGImage? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { return nil }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = max(screen.backingScaleFactor, 1)
        let source = CGRect(
            x: clip.minX - screen.frame.minX,
            y: screen.frame.maxY - clip.maxY,
            width: clip.width,
            height: clip.height
        )
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = source
        configuration.width = max(1, Int((source.width * scale).rounded()))
        configuration.height = max(1, Int((source.height * scale).rounded()))
        configuration.showsCursor = true
        configuration.captureResolution = .best
        configuration.ignoreShadowsDisplay = true
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    private static func compose(_ captures: [(CGRect, CGImage)], in rect: CGRect) -> CGImage? {
        if captures.count == 1, let only = captures.first, only.0.equalTo(rect) {
            return only.1
        }
        let scale = NSScreen.screens
            .filter { rect.intersects($0.frame) }
            .map(\.backingScaleFactor)
            .max() ?? 1
        let pixelWidth = max(1, Int((rect.width * scale).rounded()))
        let pixelHeight = max(1, Int((rect.height * scale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .none
        for (clip, image) in captures {
            let destination = CGRect(
                x: (clip.minX - rect.minX) * scale,
                y: (clip.minY - rect.minY) * scale,
                width: clip.width * scale,
                height: clip.height * scale
            )
            context.draw(image, in: destination)
        }
        return context.makeImage()
    }

    static func pngData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func savePNG(_ data: Data, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Screenshot \(formatter.string(from: Date())).png"
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func copyToClipboard(image: NSImage, png: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        pasteboard.setData(png, forType: .png)
    }
}
