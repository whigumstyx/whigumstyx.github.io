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

    var body: some View {
        HStack(spacing: 0) {
            GameLibrarySidebar(library: library) { url in
                session.openROM(at: url)
            }
            emulatorColumn
        }
        .background(appearance.windowBackground)
        .onAppear {
            session.start()
            library.refresh()
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            session.setPaused(!visible)
            if visible { library.refresh() }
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

                Button("Close Game") {
                    confirmCloseGame = true
                }
                .buttonStyle(.borderless)
                .disabled(!session.hasGame || session.isLoading)
                .help("Close the current game and return to the Nintendo start screen")

                Button {
                    session.reload()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(session.pageURL == nil)
                .help("Reload the Nintendo emulator")
            }
            .padding(.leading, 28)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .background(appearance.themeTemplate.chromeBackground)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(appearance.themeTemplate.hairline)
                    .frame(height: 1)
            }

            romUploadArea

            if let message = session.errorMessage {
                Text(message)
                    .font(appearance.uiFont)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
            } else {
                NESWebView(session: session, isActive: isWorkspaceVisible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, 36)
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
                Text("Nintendo .nes files")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Upload ROM…") {
                session.chooseROM()
            }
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
        .onDrop(of: [.fileURL], isTargeted: $uploadDropTargeted) { providers in
            session.openDroppedProviders(providers)
        }
        .help("Upload a Nintendo ROM, or drop one onto this area")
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
            errorMessage = "The Nintendo emulator files are missing from this build. Rebuild DagoMail so Resources/NES is copied into the app."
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
                case .success:
                    self.romStatus = "Closed the game. Drop or upload a Nintendo ROM to play."
                case .failure(let error):
                    self.romStatus = "Could not close the game. \(error.localizedDescription)"
                }
            }
        }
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
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) else {
            romStatus = "Drop a Nintendo ROM onto the screen or the upload area."
            return false
        }
        provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let value = item as? URL {
                url = value
            } else if let value = item as? NSURL {
                url = value as URL
            } else {
                url = nil
            }
            Task { @MainActor in
                guard let url else {
                    self.romStatus = "That drop did not include a file."
                    return
                }
                self.openROM(at: url)
            }
        }
        return true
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
        ) { _, _ in }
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

private final class NESDropWebView: WKWebView {
    var onDropROMs: (([URL]) -> Void)?
    var onDropTargeted: ((Bool) -> Void)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = !fileURLs(from: sender).isEmpty
        onDropTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        fileURLs(from: sender).isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDropTargeted?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropTargeted?(false)
        let urls = fileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropROMs?(urls)
        return true
    }

    private func fileURLs(from sender: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}

private struct NESWebView: NSViewRepresentable {
    @ObservedObject var session: NESSession
    var isActive: Bool = true

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()

        let webView = NESDropWebView(frame: .zero, configuration: config)
        webView.onDropROMs = { [weak session] urls in
            for url in urls {
                session?.openROM(at: url)
            }
        }
        webView.onDropTargeted = { [weak session] targeted in
            session?.screenDropTargeted = targeted
        }
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.isHidden = !isActive
        session.webView = webView
        context.coordinator.session = session
        if let url = session.pageURL {
            session.isLoading = true
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        session.webView = webView
        context.coordinator.session = session
        if let dropView = webView as? NESDropWebView {
            dropView.onDropROMs = { [weak session] urls in
                for url in urls {
                    session?.openROM(at: url)
                }
            }
            dropView.onDropTargeted = { [weak session] targeted in
                session?.screenDropTargeted = targeted
            }
        }
        if webView.isHidden == isActive {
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
