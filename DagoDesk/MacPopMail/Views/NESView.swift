import AppKit
import SwiftUI
import WebKit

/// Nintendo NES workspace backed by the bundled JSNES emulator.
struct NESView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = NESSession()
    @StateObject private var library = GameLibraryStore(system: .nintendo)
    @State private var uploadDropTargeted = false
    @State private var confirmCloseGame = false
    @State private var fillsScreen = false
    @State private var enteredWindowFullScreen = false
    @State private var showsGamepadMapping = false

    var body: some View {
        HStack(spacing: 0) {
            if !fillsScreen {
                GameLibrarySidebar(library: library) { url in
                    session.openROM(at: url)
                }
            }
            emulatorColumn
        }
        .background(appearance.windowBackground)
        .overlay {
            EmulatorROMDropCatcher(
                isEnabled: isWorkspaceVisible,
                onTargeted: { session.screenDropTargeted = $0 },
                onDrop: { urls in
                    guard let url = urls.first else { return }
                    session.openROM(at: url)
                }
            )
        }
        .overlay {
            if session.screenDropTargeted {
                ZStack {
                    Color.black.opacity(0.45)
                    Text("Drop the ROM to open it")
                        .font(appearance.uiFontHeadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.55))
                }
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            session.start()
            library.refresh()
        }
        .modifier(EmulatorGamepadConnection(
            system: .nintendo,
            isActive: isWorkspaceVisible,
            showsMapping: $showsGamepadMapping
        ) { [weak session] action, down in
            session?.sendGamepad(action, down: down)
        })
        .onChange(of: isWorkspaceVisible) { _, visible in
            session.setPaused(!visible)
            if visible {
                library.refresh()
            } else if fillsScreen {
                leaveFullScreen()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            if fillsScreen {
                fillsScreen = false
                enteredWindowFullScreen = false
            }
        }
        .confirmationDialog("Close the current game?", isPresented: $confirmCloseGame, titleVisibility: .visible) {
            Button("Close Game", role: .destructive) {
                session.closeGame()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This closes the Nintendo ROM and returns to the start screen.")
        }
    }

    private var emulatorColumn: some View {
        VStack(spacing: 0) {
            if !fillsScreen {
            HStack(spacing: 10) {
                Image(systemName: "gamecontroller")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(appearance.mailboxIconColor)

                Text("Nintendo")
                    .font(appearance.font(named: appearance.uiFontName, size: appearance.uiFontSize + 5, weight: .semibold))

                Text("NES")
                    .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                    .foregroundStyle(.secondary)

                Text("Arrows move · X A · Z B · Enter starts · Right Ctrl selects · P pauses")
                    .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 0)

                if session.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }

                ButtonBarItems(bar: "nintendo.buttons", entries: Self.nintendoButtonEntries, spacing: 8) { id in
                    nintendoBarButton(id)
                }
            }
            .customizableButtonBar("nintendo.buttons", title: "Nintendo Buttons", entries: Self.nintendoButtonEntries)
            .padding(.leading, 28)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .background(appearance.themeTemplate.chromeBackground)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(appearance.themeTemplate.hairline)
                    .frame(height: 1)
            }

            }

            if !fillsScreen {
                romUploadArea
            }

            if let message = session.errorMessage {
                Text(message)
                    .font(appearance.uiFont)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
            } else {
                NESWebView(session: session, isActive: isWorkspaceVisible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, fillsScreen ? 0 : 36)
                    .overlay {
                        NESFileDropCatcher(
                            onTargeted: { session.screenDropTargeted = $0 },
                            onDrop: { urls in
                                guard let url = urls.first else { return }
                                session.openROM(at: url)
                            }
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .overlay {
                        if session.screenDropTargeted {
                            ZStack {
                                Color.black.opacity(0.45)
                                Text("Drop the ROM to open it")
                                    .font(appearance.uiFontHeadline)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(Color.black.opacity(0.55))
                            }
                            .allowsHitTesting(false)
                        }
                    }
            }
        }
        .background(appearance.windowBackground)
        .overlay(alignment: .topTrailing) {
            if fillsScreen {
                Button("Exit Full Screen") {
                    leaveFullScreen()
                }
                .buttonStyle(EmulatorBarButtonStyle())
                .padding(12)
                .help("Leave full screen")
            }
        }
    }

    private static let nintendoButtonEntries = [
        ButtonBarEntry(id: "controller", title: "Controller"),
        ButtonBarEntry(id: "close", title: "Close Game"),
        ButtonBarEntry(id: "reload", title: "Reload"),
        ButtonBarEntry(id: "fullScreen", title: "Full Screen")
    ]

    @ViewBuilder
    private func nintendoBarButton(_ id: String) -> some View {
        switch id {
        case "controller":
            EmulatorGamepadButton { showsGamepadMapping = true }
        case "close":
            Button("Close Game") { confirmCloseGame = true }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.pageURL == nil || session.isLoading)
                .help("Close the current game and return to the Nintendo start screen")
        case "reload":
            Button { session.reload() } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.pageURL == nil)
            .help("Reload the Nintendo emulator")
        case "fullScreen":
            Button("Full Screen") { enterFullScreen() }
                .buttonStyle(EmulatorBarButtonStyle())
                .help("Fill the screen with the Nintendo emulator")
        default:
            EmptyView()
        }
    }

    private func enterFullScreen() {
        fillsScreen = true
        enteredWindowFullScreen = EmulatorFullScreen.enterWindow()
    }

    private func leaveFullScreen() {
        fillsScreen = false
        if enteredWindowFullScreen {
            EmulatorFullScreen.leaveWindow()
        }
        enteredWindowFullScreen = false
    }

    private var romUploadArea: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.romStatus ?? "Drop a ROM onto the screen, or upload one here.")
                    .font(appearance.uiFont)
                    .lineLimit(3)
                Text("Nintendo ROM files from any folder")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Upload ROM…") {
                session.chooseROM()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.pageURL == nil)
        }
        .padding(.leading, 28)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .background(uploadDropTargeted ? appearance.mailboxIconColor.opacity(0.16) : appearance.themeTemplate.chromeBackground)
        .overlay {
            RoundedRectangle(cornerRadius: 0)
                .stroke(uploadDropTargeted ? appearance.mailboxIconColor : appearance.themeTemplate.hairline, lineWidth: uploadDropTargeted ? 2 : 1)
        }
        .onDrop(of: [.fileURL, .url], isTargeted: $uploadDropTargeted) { providers in
            session.openDroppedProviders(providers)
        }
        .overlay {
            NESFileDropCatcher(
                onTargeted: { uploadDropTargeted = $0 },
                onDrop: { urls in
                    guard let url = urls.first else { return }
                    session.openROM(at: url)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .help("Upload a Nintendo ROM, or drop one onto this area")
    }
}

/// Takes a Finder or games-list drag before the emulator page can refuse it. Clicks still reach the screen.
private struct NESFileDropCatcher: NSViewRepresentable {
    var onTargeted: (Bool) -> Void
    var onDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> NESFileDropView {
        let view = NESFileDropView()
        view.onTargeted = onTargeted
        view.onDrop = onDrop
        return view
    }

    func updateNSView(_ view: NESFileDropView, context: Context) {
        view.onTargeted = onTargeted
        view.onDrop = onDrop
    }
}

private final class NESFileDropView: NSView {
    var onTargeted: ((Bool) -> Void)?
    var onDrop: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(NESLocalFileDrop.draggedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(NESLocalFileDrop.draggedTypes)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsCurrentDrag else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = NESLocalFileDrop.canAccept(sender.draggingPasteboard)
        onTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        NESLocalFileDrop.canAccept(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        NESLocalFileDrop.canAccept(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        let urls = NESLocalFileDrop.fileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private var acceptsCurrentDrag: Bool {
        NESFileDrag.isActive
    }
}

/// A Finder or games-list drag is underway. Ordinary clicks and keys are left for the emulator.
private enum NESFileDrag {
    static var isActive: Bool {
        guard NESLocalFileDrop.canAccept(NSPasteboard(name: .drag)) else { return false }
        guard let type = NSApp.currentEvent?.type else {
            return NSEvent.pressedMouseButtons != 0
        }
        switch type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
             .otherMouseDown, .otherMouseUp, .mouseMoved, .scrollWheel,
             .keyDown, .keyUp, .flagsChanged:
            return false
        default:
            return true
        }
    }
}

@MainActor
final class NESSession: ObservableObject {
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var pageURL: URL?
    @Published private(set) var romStatus: String?
    @Published var screenDropTargeted = false
    @Published private(set) var hasGame = false

    weak var webView: WKWebView?
    private let server = AltirraLocalServer()
    private var pendingROM: (name: String, data: Data)?
    private var loadedROM: (name: String, data: Data)?
    private var pageReady = false
    private var paused = false

    func start() {
        guard pageURL == nil, errorMessage == nil else { return }
        guard let root = Self.bundledRoot else {
            errorMessage = "The Nintendo emulator files are missing from this build. Rebuild DagoDesk so Resources/NES is copied into the app."
            return
        }
        isLoading = true
        server.start(root: root) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let port):
                    var components = URLComponents()
                    components.scheme = "http"
                    components.host = "127.0.0.1"
                    components.port = Int(port)
                    components.path = "/index.html"
                    self.pageURL = components.url
                    if let webView = self.webView, let url = self.pageURL {
                        webView.load(URLRequest(url: url))
                    }
                case .failure(let error):
                    self.isLoading = false
                    self.errorMessage = "The Nintendo emulator could not start its local server. \(error.localizedDescription)"
                }
            }
        }
    }

    func reload() {
        guard let webView, let pageURL else { return }
        pageReady = false
        isLoading = true
        webView.load(URLRequest(url: pageURL))
    }

    /// Stops the current ROM and returns to the Nintendo start screen.
    func closeGame() {
        guard pageReady, let webView else {
            romStatus = "The emulator is not ready yet."
            return
        }
        pendingROM = nil
        loadedROM = nil
        hasGame = false
        romStatus = "Closing the game…"
        webView.callAsyncJavaScript(
            "return window.dagoMailCloseNES()",
            arguments: [:],
            in: nil,
            in: .page
        ) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let value):
                    let text = (value as? String) ?? ""
                    if text == "Closed" {
                        self.reload()
                        self.romStatus = "Closed the game. Drop or upload a Nintendo ROM to play."
                    } else {
                        self.romStatus = text.isEmpty ? "Could not close the game." : text
                    }
                case .failure(let error):
                    self.romStatus = "Could not close the game. \(error.localizedDescription)"
                }
            }
        }
    }

    func sendGamepad(_ action: String, down: Bool) {
        guard pageReady, hasGame, let webView else { return }
        webView.evaluateJavaScript("window.dagoDeskGamepad && window.dagoDeskGamepad('\(action)', \(down))")
    }

    func setPaused(_ shouldPause: Bool) {
        paused = shouldPause
        applyPause()
    }

    func notePageLoading() {
        pageReady = false
    }

    func notePageReady() {
        pageReady = true
        isLoading = false
        if let pendingROM {
            self.pendingROM = nil
            openROM(named: pendingROM.name, data: pendingROM.data)
        } else if let loadedROM {
            openROM(named: loadedROM.name, data: loadedROM.data)
        } else {
            applyPause()
        }
    }

    func chooseROM() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Nintendo ROM"
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openROM(at: url)
    }

    func openDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        let typeID: String
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) {
            typeID = "public.file-url"
            loadDroppedProvider(provider, typeID: typeID)
            return true
        }
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier("public.url") }) {
            typeID = "public.url"
            loadDroppedProvider(provider, typeID: typeID)
            return true
        }
        romStatus = "Drop a Nintendo ROM onto the screen or the upload area."
        return false
    }

    private func loadDroppedProvider(_ provider: NSItemProvider, typeID: String) {
        provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
            let url = Self.fileURL(fromDroppedItem: item)
            Task { @MainActor in
                guard let url else {
                    self.romStatus = "That drop did not include a file."
                    return
                }
                self.openROM(at: url)
            }
        }
    }

    nonisolated private static func fileURL(fromDroppedItem item: NSSecureCoding?) -> URL? {
        if let data = item as? Data {
            if let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                return url
            }
            if let string = String(data: data, encoding: .utf8) {
                return fileURL(fromPathOrString: string)
            }
            return nil
        }
        if let url = item as? URL {
            return url.isFileURL ? url : nil
        }
        if let url = item as? NSURL {
            let value = url as URL
            return value.isFileURL ? value : nil
        }
        if let string = item as? String {
            return fileURL(fromPathOrString: string)
        }
        return nil
    }

    nonisolated private static func fileURL(fromPathOrString string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed)
        }
        guard let url = URL(string: trimmed), url.isFileURL else { return nil }
        return url
    }

    func openROM(at url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 8 * 1024 * 1024 else {
                romStatus = "\(url.lastPathComponent) is too large to open."
                return
            }
            guard Self.isNESROM(data) else {
                romStatus = "\(url.lastPathComponent) is not a Nintendo ROM."
                return
            }
            openROM(named: url.lastPathComponent, data: data)
        } catch {
            romStatus = "Could not read \(url.lastPathComponent)."
        }
    }

    private func openROM(named name: String, data: Data) {
        guard pageReady, let webView else {
            pendingROM = (name, data)
            romStatus = "Opening \(name) when the emulator is ready…"
            return
        }
        romStatus = "Opening \(name)…"
        let payload = data.base64EncodedString()
        webView.callAsyncJavaScript(
            "return window.dagoMailOpenNES(name, base64)",
            arguments: ["name": name, "base64": payload],
            in: nil,
            in: .page
        ) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let value):
                    let text = (value as? String) ?? "Opened \(name)"
                    self.romStatus = text
                    self.hasGame = text.hasPrefix("Opened ")
                    if self.hasGame {
                        self.loadedROM = (name, data)
                        self.applyPause()
                        self.fitScreen()
                    }
                case .failure(let error):
                    self.romStatus = "Could not open \(name). \(error.localizedDescription)"
                }
            }
        }
    }

    private func applyPause() {
        guard pageReady, let webView, hasGame else { return }
        webView.callAsyncJavaScript(
            "return window.dagoMailSetNESPaused(paused)",
            arguments: ["paused": paused],
            in: nil,
            in: .page
        ) { _ in }
    }

    private func fitScreen() {
        webView?.evaluateJavaScript("window.dagoMailFitNES && window.dagoMailFitNES()")
    }

    private static func isNESROM(_ data: Data) -> Bool {
        data.count >= 4 && data[0] == 0x4E && data[1] == 0x45 && data[2] == 0x53 && data[3] == 0x1A
    }

    private static var bundledRoot: URL? {
        let candidates = [
            Bundle.main.url(forResource: "NES", withExtension: nil),
            Bundle.main.resourceURL?.appendingPathComponent("NES", isDirectory: true)
        ]
        for url in candidates {
            guard let url else { continue }
            let index = url.appendingPathComponent("index.html")
            if FileManager.default.fileExists(atPath: index.path) {
                return url
            }
        }
        return nil
    }
}

/// Local file URLs from Finder, the games sidebar, or another app.
private enum NESLocalFileDrop {
    static let draggedTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        NSPasteboard.PasteboardType("public.file-url"),
        NSPasteboard.PasteboardType("NSFilenamesPboardType"),
        .URL
    ]

    static func canAccept(_ pasteboard: NSPasteboard) -> Bool {
        if !fileURLs(from: pasteboard).isEmpty { return true }
        let types = Set(pasteboard.types ?? [])
        return draggedTypes.contains { types.contains($0) }
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        EmulatorROMDrop.fileURLs(from: pasteboard)
    }
}

/// The emulator screen accepts a Nintendo ROM from Finder or the games list.
private final class NESDropWebView: WKWebView {
    var onDropROMs: (([URL]) -> Void)?
    var onDropTargeted: ((Bool) -> Void)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes(NESLocalFileDrop.draggedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(NESLocalFileDrop.draggedTypes)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if NESFileDrag.isActive { return nil }
        return super.hitTest(point)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes(NESLocalFileDrop.draggedTypes)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = NESLocalFileDrop.canAccept(sender.draggingPasteboard)
        onDropTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        NESLocalFileDrop.canAccept(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDropTargeted?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        NESLocalFileDrop.canAccept(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargeted?(false)
        let urls = NESLocalFileDrop.fileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDropROMs?(urls)
        return true
    }
}

/// Holds the emulator screen. During a file drag, this view takes the drop so the web view cannot swallow it.
private final class NESDropHostView: NSView {
    let webView: NESDropWebView
    var onDropROMs: (([URL]) -> Void)?
    var onDropTargeted: ((Bool) -> Void)?

    init(webView: NESDropWebView) {
        self.webView = webView
        super.init(frame: .zero)
        webView.frame = bounds
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
        registerForDraggedTypes(NESLocalFileDrop.draggedTypes)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        webView.frame = bounds
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if NESFileDrag.isActive { return self }
        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = NESLocalFileDrop.canAccept(sender.draggingPasteboard)
        onDropTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        NESLocalFileDrop.canAccept(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDropTargeted?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        NESLocalFileDrop.canAccept(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargeted?(false)
        let urls = NESLocalFileDrop.fileURLs(from: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDropROMs?(urls)
        return true
    }
}

private struct NESWebView: NSViewRepresentable {
    @ObservedObject var session: NESSession
    var isActive: Bool = true

    func makeNSView(context: Context) -> NESDropHostView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()
        DDTextHighlight.prepare(config)
        EmulatorGamepad.prepare(config)

        let webView = NESDropWebView(frame: .zero, configuration: config)
        let host = NESDropHostView(webView: webView)
        host.onDropROMs = { [weak session] urls in
            guard let url = urls.first else { return }
            session?.openROM(at: url)
        }
        host.onDropTargeted = { [weak session] targeted in
            session?.screenDropTargeted = targeted
        }
        webView.onDropROMs = { [weak session] urls in
            guard let url = urls.first else { return }
            session?.openROM(at: url)
        }
        webView.onDropTargeted = { [weak session] targeted in
            session?.screenDropTargeted = targeted
        }
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        host.isHidden = !isActive
        webView.isHidden = !isActive
        session.webView = webView
        context.coordinator.session = session
        if let url = session.pageURL {
            session.isLoading = true
            webView.load(URLRequest(url: url))
        }
        return host
    }

    func updateNSView(_ host: NESDropHostView, context: Context) {
        let webView = host.webView
        session.webView = webView
        context.coordinator.session = session
        host.onDropROMs = { [weak session] urls in
            guard let url = urls.first else { return }
            session?.openROM(at: url)
        }
        host.onDropTargeted = { [weak session] targeted in
            session?.screenDropTargeted = targeted
        }
        webView.onDropROMs = { [weak session] urls in
            guard let url = urls.first else { return }
            session?.openROM(at: url)
        }
        webView.onDropTargeted = { [weak session] targeted in
            session?.screenDropTargeted = targeted
        }
        if host.isHidden == isActive {
            host.isHidden = !isActive
            webView.isHidden = !isActive
            session.setPaused(!isActive)
            if isActive {
                DispatchQueue.main.async {
                    webView.window?.makeFirstResponder(webView)
                    webView.evaluateJavaScript("window.dagoMailFitNES && window.dagoMailFitNES()")
                }
            }
        }
        if webView.url == nil, let url = session.pageURL, !session.isLoading {
            session.isLoading = true
            webView.load(URLRequest(url: url))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var session: NESSession

        init(session: NESSession) {
            self.session = session
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                session.notePageLoading()
                session.isLoading = true
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                session.notePageReady()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                session.isLoading = false
                session.errorMessage = "The Nintendo emulator could not load. \(error.localizedDescription)"
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                session.isLoading = false
                session.errorMessage = "The Nintendo emulator could not load. \(error.localizedDescription)"
            }
        }
    }
}
