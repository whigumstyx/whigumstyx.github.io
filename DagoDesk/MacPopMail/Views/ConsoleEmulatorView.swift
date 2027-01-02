import AppKit
import SwiftUI
import WebKit

/// One console tab. Games and any needed BIOS come from files the user already has.
struct ConsoleEmulatorView: View {
    let system: EmulatorSystem
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session: ConsoleSession
    @StateObject private var library: OfficeFileLibrary
    @State private var uploadDropTargeted = false
    @State private var confirmCloseGame = false
    @State private var fillsScreen = false
    @State private var enteredWindowFullScreen = false
    @State private var showsGamepadMapping = false

    init(system: EmulatorSystem, isWorkspaceVisible: Bool = true) {
        self.system = system
        self.isWorkspaceVisible = isWorkspaceVisible
        _session = StateObject(wrappedValue: ConsoleSession(system: system))
        _library = StateObject(wrappedValue: OfficeFileLibrary(kind: system.filesKind, page: system.filesPage))
    }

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
                    Text("Drop the game to open it")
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
            library.restoreFolder()
            library.refresh()
        }
        .modifier(EmulatorGamepadConnection(
            system: system.gamepadSystem,
            isActive: isWorkspaceVisible,
            showsMapping: $showsGamepadMapping
        ) { [weak session] action, down in
            session?.sendGamepad(action, down: down)
        })
        .onChange(of: isWorkspaceVisible) { _, visible in
            session.setPaused(!visible)
            if visible {
                library.refresh()
                session.refreshBIOSState()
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
            Text("This closes the \(system.title) game and returns to the start screen.")
        }
    }

    private var emulatorColumn: some View {
        VStack(spacing: 0) {
            if !fillsScreen {
                ViewThatFits(in: .horizontal) {
                    emulatorBar(showsHint: true)
                    emulatorBar(showsHint: false)
                }
                .customizableButtonBar("\(system.rawValue).buttons", title: "\(system.title) Buttons", entries: buttonEntries)
                .padding(.leading, 28)
                .padding(.trailing, 14)
                .padding(.vertical, 8)
                .background(appearance.themeTemplate.chromeBackground)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(appearance.themeTemplate.hairline)
                        .frame(height: 1)
                }
                .lineShadow()
            }

            if !fillsScreen {
                uploadArea
            }

            if let message = session.errorMessage {
                Text(message)
                    .font(appearance.uiFont)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
            } else if system.requiresBIOS && !session.biosReady {
                VStack(spacing: 12) {
                    Text(system.biosPrompt)
                        .font(appearance.uiFont)
                        .multilineTextAlignment(.center)
                    Button("Choose BIOS…") {
                        session.chooseBIOS()
                    }
                    .buttonStyle(EmulatorBarButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            } else {
                ConsoleWebView(session: session, isActive: isWorkspaceVisible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, fillsScreen ? 0 : 36)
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

    private func emulatorBar(showsHint: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "gamecontroller")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)
            Text(system.title)
                .font(appearance.font(named: appearance.uiFontName, size: appearance.uiFontSize + 5, weight: .semibold))
                .lineLimit(1)
            if showsHint {
                Text(system == .playStation
                     ? "Arrows move · X cross · Z circle · Enter starts · P pauses"
                     : "Arrows move · X A · Z B · Enter starts · P pauses")
                    .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 8)
            if session.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
            ButtonBarItems(bar: "\(system.rawValue).buttons", entries: buttonEntries, spacing: 8) { id in
                barButton(id)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var buttonEntries: [ButtonBarEntry] {
        var entries = [
            ButtonBarEntry(id: "controller", title: "Controller"),
            ButtonBarEntry(id: "close", title: "Close Game"),
            ButtonBarEntry(id: "reload", title: "Reload"),
            ButtonBarEntry(id: "fullScreen", title: "Full Screen")
        ]
        if system.acceptsBIOS {
            entries.insert(ButtonBarEntry(id: "bios", title: "BIOS"), at: 0)
        }
        return entries
    }

    @ViewBuilder
    private func barButton(_ id: String) -> some View {
        switch id {
        case "bios":
            Button("Choose BIOS…") { session.chooseBIOS() }
                .buttonStyle(EmulatorBarButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
                .help(system.biosPrompt)
        case "controller":
            EmulatorGamepadButton { showsGamepadMapping = true }
                .fixedSize(horizontal: true, vertical: false)
        case "close":
            Button("Close Game") { confirmCloseGame = true }
                .buttonStyle(EmulatorBarButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!session.hasGame || session.isLoading)
                .help("Close the current game and return to the \(system.title) start screen")
        case "reload":
            Button { session.reload() } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .fixedSize(horizontal: true, vertical: false)
            .disabled(session.pageURL == nil)
            .help("Reload the \(system.title) emulator")
        case "fullScreen":
            Button("Full Screen") { enterFullScreen() }
                .buttonStyle(EmulatorBarButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
                .help("Fill the screen with the \(system.title) emulator")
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

    private var uploadArea: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.romStatus ?? session.idleStatus)
                    .font(appearance.uiFont)
                    .lineLimit(3)
                Text("\(system.title) games from any folder. BIOS files stay on this Mac.")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if system.acceptsBIOS {
                Button("Choose BIOS…") { session.chooseBIOS() }
                    .buttonStyle(EmulatorBarButtonStyle())
            }
            Button("Upload Game…") {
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
        .help("Upload a \(system.title) game, or drop one onto this area")
        .lineShadow()
    }
}

@MainActor
final class ConsoleSession: ObservableObject {
    let system: EmulatorSystem
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var pageURL: URL?
    @Published private(set) var romStatus: String?
    @Published var screenDropTargeted = false
    @Published private(set) var hasGame = false
    @Published private(set) var biosReady = true

    weak var webView: WKWebView?
    private let server = AltirraLocalServer()
    private var pendingROM: URL?
    private var loadedROM: URL?
    private var pageReady = false
    private var paused = false
    private let romFolder: URL
    private var romCopy: URL
    private var romServeName = "game.bin"

    init(system: EmulatorSystem) {
        self.system = system
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DagoDeskConsole/\(system.rawValue)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        romFolder = folder
        romCopy = folder.appendingPathComponent("game.bin")
        biosReady = ConsoleBIOSStore.isReady(system)
    }

    private var romPath: String {
        "/rom/\(romServeName)"
    }

    private var biosPath: String {
        guard let bios = ConsoleBIOSStore.servedBIOS(for: system) else { return "/bios" }
        return "/bios/\(bios.lastPathComponent)"
    }

    private var hasUserBIOS: Bool {
        ConsoleBIOSStore.servedBIOS(for: system) != nil
    }

    private var pageQueryItems: [URLQueryItem] {
        [
            URLQueryItem(name: "system", value: system.rawValue),
            URLQueryItem(name: "core", value: system.emulatorCore),
            URLQueryItem(name: "title", value: system.title),
            URLQueryItem(name: "bios", value: (system.requiresBIOS || hasUserBIOS) ? "1" : "0"),
            URLQueryItem(name: "biosReady", value: (system.requiresBIOS ? biosReady : true) ? "1" : "0"),
            URLQueryItem(name: "biosPrompt", value: system.biosPrompt),
            URLQueryItem(name: "biosPath", value: biosPath)
        ]
    }

    var idleStatus: String {
        if system.requiresBIOS && !biosReady {
            return system.biosPrompt
        }
        return "Drop a game onto the screen, or upload one here."
    }

    func refreshBIOSState() {
        biosReady = ConsoleBIOSStore.isReady(system)
        publishServedFiles()
        if pageReady {
            reload()
        }
    }

    func start() {
        guard pageURL == nil, errorMessage == nil else { return }
        guard let root = Self.bundledRoot else {
            errorMessage = "The console emulator files are missing from this build. Rebuild DagoDesk so Resources/Consoles is copied into the app."
            return
        }
        isLoading = true
        publishServedFiles()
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
                    components.queryItems = self.pageQueryItems
                    self.pageURL = components.url
                    if let webView = self.webView, let url = self.pageURL {
                        webView.load(URLRequest(url: url))
                    }
                case .failure(let error):
                    self.isLoading = false
                    self.errorMessage = "The \(self.system.title) emulator could not start its local server. \(error.localizedDescription)"
                }
            }
        }
    }

    func reload() {
        pageReady = false
        isLoading = true
        hasGame = false
        publishServedFiles()
        guard let webView, let current = pageURL, var components = URLComponents(url: current, resolvingAgainstBaseURL: false) else {
            pageURL = nil
            start()
            return
        }
        components.queryItems = pageQueryItems
        if let url = components.url {
            pageURL = url
            webView.load(URLRequest(url: url))
        }
    }

    func closeGame() {
        pendingROM = nil
        loadedROM = nil
        hasGame = false
        romStatus = "Closed the game. Drop or upload a \(system.title) game to play."
        reload()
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
            openPreparedROM(pendingROM)
        } else if let loadedROM {
            openPreparedROM(loadedROM)
        } else {
            applyPause()
        }
    }

    func chooseROM() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a \(system.title) game"
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openROM(at: url)
    }

    func chooseBIOS() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = system == .intellivision
        panel.message = system.biosPrompt
        panel.prompt = "Choose"
        guard panel.runModal() == .OK else { return }
        do {
            try ConsoleBIOSStore.save(urls: panel.urls, for: system)
            biosReady = ConsoleBIOSStore.isReady(system)
            romStatus = biosReady
                ? (system == .playStation
                   ? "BIOS ready. Drop or upload a PlayStation disc image."
                   : "BIOS ready. Drop or upload a \(system.title) game.")
                : system.biosPrompt
            refreshBIOSState()
        } catch {
            romStatus = "Could not keep that BIOS file."
        }
    }

    func openDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let typeID = provider.hasItemConformingToTypeIdentifier("public.file-url") ? "public.file-url" : "public.url"
        provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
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
                guard let url, url.isFileURL else {
                    self.romStatus = "That drop did not include a file."
                    return
                }
                self.openROM(at: url)
            }
        }
        return true
    }

    func openROM(at url: URL) {
        if system.requiresBIOS && !ConsoleBIOSStore.isReady(system) {
            biosReady = false
            romStatus = system.biosPrompt
            return
        }
        TransferStatus.beginImport(title: "Importing \(system.title) game…", detail: url.lastPathComponent, fraction: nil)
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let ext = url.pathExtension.lowercased()
            if !system.gameExtensions.contains(ext) {
                romStatus = "\(url.lastPathComponent) is not a \(system.title) game."
                TransferStatus.fail("Couldn’t import \(system.title) game", detail: romStatus ?? "")
                return
            }
            let serveName: String
            let destination: URL
            if system == .playStation {
                let packed = try packPlayStationDisc(at: url)
                serveName = packed.serveName
                destination = packed.file
            } else {
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                let size = values.fileSize ?? 0
                guard size > 0, size <= system.maxGameBytes else {
                    romStatus = "\(url.lastPathComponent) is too large to open."
                    TransferStatus.fail("Couldn’t import \(system.title) game", detail: romStatus ?? "")
                    return
                }
                serveName = Self.serveName(for: url)
                destination = romFolder.appendingPathComponent(serveName)
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                try FileManager.default.copyItem(at: url, to: destination)
            }
            if FileManager.default.fileExists(atPath: romCopy.path), romCopy != destination {
                try? FileManager.default.removeItem(at: romCopy)
            }
            romCopy = destination
            romServeName = serveName
            publishServedFiles()
            openPreparedROM(url)
            TransferStatus.succeed("Opened \(url.lastPathComponent)")
        } catch PlayStationDiscError.tooLarge {
            romStatus = "\(url.lastPathComponent) is too large to open."
            TransferStatus.fail("Couldn’t import \(system.title) game", detail: romStatus ?? "")
        } catch PlayStationDiscError.missingTrack {
            romStatus = "\(url.lastPathComponent) needs the disc files named in its cue sheet, in the same folder."
            TransferStatus.fail("Couldn’t import \(system.title) game", detail: romStatus ?? "")
        } catch {
            romStatus = "Could not read \(url.lastPathComponent)."
            TransferStatus.fail("Couldn’t import \(system.title) game", detail: romStatus ?? "")
        }
    }

    /// Cue sheets name sibling track files. The sandbox grants the chosen file, so a cue may need its folder.
    private func packPlayStationDisc(at url: URL) throws -> (serveName: String, file: URL) {
        let parent = url.deletingLastPathComponent()
        let parentAccess = parent.startAccessingSecurityScopedResource()
        defer { if parentAccess { parent.stopAccessingSecurityScopedResource() } }
        do {
            return try PlayStationDisc.packedGame(from: url, into: romFolder, maxBytes: system.maxGameBytes)
        } catch {
            guard url.pathExtension.lowercased() == "cue" else {
                throw error
            }
            guard let folder = choosePlayStationDiscFolder(for: url) else { throw error }
            let folderAccess = folder.startAccessingSecurityScopedResource()
            defer { if folderAccess { folder.stopAccessingSecurityScopedResource() } }
            let relocated = folder.appendingPathComponent(url.lastPathComponent)
            let source = FileManager.default.fileExists(atPath: relocated.path) ? relocated : url
            return try PlayStationDisc.packedGame(from: source, into: romFolder, maxBytes: system.maxGameBytes)
        }
    }

    private func choosePlayStationDiscFolder(for url: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the folder that holds \(url.lastPathComponent) and its disc files."
        panel.directoryURL = url.deletingLastPathComponent()
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func openPreparedROM(_ url: URL) {
        guard pageReady, let webView else {
            pendingROM = url
            romStatus = "Opening \(url.lastPathComponent) when the emulator is ready…"
            return
        }
        if hasGame {
            pendingROM = url
            loadedROM = url
            reload()
            return
        }
        romStatus = "Opening \(url.lastPathComponent)…"
        webView.callAsyncJavaScript(
            "return window.dagoDeskOpenConsole(name, romPath, biosPath)",
            arguments: [
                "name": url.lastPathComponent,
                "romPath": romPath,
                "biosPath": biosPath
            ],
            in: nil,
            in: .page
        ) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let value):
                    let text = (value as? String) ?? "Opened \(url.lastPathComponent)"
                    self.romStatus = text
                    self.hasGame = text.hasPrefix("Opened ")
                    if self.hasGame {
                        self.loadedROM = url
                        self.applyPause()
                    }
                case .failure(let error):
                    self.romStatus = "Could not open \(url.lastPathComponent). \(error.localizedDescription)"
                }
            }
        }
    }

    private func applyPause() {
        guard pageReady, let webView, hasGame else { return }
        webView.callAsyncJavaScript(
            "return window.dagoDeskSetConsolePaused(paused)",
            arguments: ["paused": paused],
            in: nil,
            in: .page
        ) { _ in }
    }

    private func publishServedFiles() {
        var extras: [String: URL] = [:]
        if FileManager.default.fileExists(atPath: romCopy.path) {
            extras["/rom"] = romCopy
            extras[romPath] = romCopy
        }
        if let bios = ConsoleBIOSStore.servedBIOS(for: system) {
            extras["/bios"] = bios
            extras[biosPath] = bios
        }
        server.extraFiles = extras
    }

    /// Keep the original extension so the emulator core can recognize the game.
    private static func serveName(for url: URL) -> String {
        let raw = url.lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let cleaned = String(raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "._"))
        return trimmed.isEmpty ? "game.bin" : trimmed
    }

    private static var bundledRoot: URL? {
        let candidates = [
            Bundle.main.url(forResource: "Consoles", withExtension: nil),
            Bundle.main.resourceURL?.appendingPathComponent("Consoles", isDirectory: true)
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

private struct ConsoleWebView: NSViewRepresentable {
    @ObservedObject var session: ConsoleSession
    var isActive: Bool = true

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()
        DDTextHighlight.prepare(config)
        EmulatorGamepad.prepare(config)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        session.webView = webView
        context.coordinator.session = session
        if let url = session.pageURL {
            session.isLoading = true
            webView.load(URLRequest(url: url))
        }
        session.setPaused(!isActive)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        session.webView = webView
        context.coordinator.session = session
        if isActive {
            session.setPaused(false)
        } else {
            session.setPaused(true)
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
        var session: ConsoleSession

        init(session: ConsoleSession) {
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
                session.errorMessage = "The \(session.system.title) emulator could not load. \(error.localizedDescription)"
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            Task { @MainActor in
                session.isLoading = false
                session.errorMessage = "The \(session.system.title) emulator could not load. \(error.localizedDescription)"
            }
        }
    }
}
