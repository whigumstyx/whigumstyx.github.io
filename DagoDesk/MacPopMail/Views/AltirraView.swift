import AppKit
import Network
import SwiftUI
import WebKit

/// Atari 800XL workspace backed by the bundled AltirraSDL WebAssembly build.
struct AltirraView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = AltirraSession()
    @StateObject private var library = OfficeFileLibrary(kind: .atari, page: .atariGames)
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
                dropHighlight("Drop the ROM to open it")
            }
        }
        .onAppear {
            session.start()
            library.restoreFolder()
            library.refresh()
        }
        .modifier(EmulatorGamepadConnection(
            system: .atari,
            isActive: isWorkspaceVisible,
            showsMapping: $showsGamepadMapping
        ) { [weak session] action, down in
            session?.sendGamepad(action, down: down)
        })
        .onChange(of: isWorkspaceVisible) { _, visible in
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
            Text("This removes the cartridge, disk, and cassette, then returns to the Atari start screen.")
        }
    }

    private var emulatorColumn: some View {
        VStack(spacing: 0) {
            if !fillsScreen {
            HStack(spacing: 10) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(appearance.mailboxIconColor)

                Text("Altirra")
                    .font(appearance.font(named: appearance.uiFontName, size: appearance.uiFontSize + 5, weight: .semibold))

                Text("Atari 800XL")
                    .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                    .foregroundStyle(.secondary)

                Text("Arrows move · Space fires · P pauses")
                    .font(appearance.font(named: appearance.uiFontName, size: max(10, appearance.uiFontSize - 2) + 4))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 0)

                if session.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }

                ButtonBarItems(bar: "atari.buttons", entries: Self.atariButtonEntries, spacing: 8) { id in
                    atariBarButton(id)
                }
            }
            .customizableButtonBar("atari.buttons", title: "Atari Buttons", entries: Self.atariButtonEntries)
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
                romUploadArea
            }

            if let message = session.errorMessage {
                Text(message)
                    .font(appearance.uiFont)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
            } else {
                AltirraWebView(session: session, isActive: isWorkspaceVisible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, fillsScreen ? 0 : 36)
                    .overlay {
                        if session.screenDropTargeted {
                            dropHighlight("Drop the ROM to open it")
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

    private static let atariButtonEntries = [
        ButtonBarEntry(id: "controller", title: "Controller"),
        ButtonBarEntry(id: "crt", title: "CRT"),
        ButtonBarEntry(id: "close", title: "Close Game"),
        ButtonBarEntry(id: "reload", title: "Reload"),
        ButtonBarEntry(id: "fullScreen", title: "Full Screen")
    ]

    @ViewBuilder
    private func atariBarButton(_ id: String) -> some View {
        switch id {
        case "controller":
            EmulatorGamepadButton { showsGamepadMapping = true }
        case "crt":
            Button(session.crtEnabled ? "CRT On" : "CRT") {
                session.setCRTEnabled(!session.crtEnabled)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.pageURL == nil)
            .help(session.crtEnabled ? "Turn off the rounded CRT look" : "Turn on the rounded CRT look")
        case "close":
            Button("Close Game") { confirmCloseGame = true }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(session.pageURL == nil || session.isLoading)
                .help("Close the current game and return to the Atari start screen")
        case "reload":
            Button { session.reload() } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.pageURL == nil)
            .help("Reload the Atari 800XL")
        case "fullScreen":
            Button("Full Screen") { enterFullScreen() }
                .buttonStyle(EmulatorBarButtonStyle())
                .help("Fill the screen with the Atari emulator")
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
                Text("Cartridge, disk, cassette, or program files")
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
        .onDrop(of: [.fileURL], isTargeted: $uploadDropTargeted) { providers in
            session.openDroppedProviders(providers)
        }
        .help("Upload a ROM, or drop one onto this area")
        .lineShadow()
    }

    private func dropHighlight(_ text: String) -> some View {
        ZStack {
            Color.black.opacity(0.45)
            Text(text)
                .font(appearance.uiFontHeadline)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.55))
        }
        .allowsHitTesting(false)
    }
}

@MainActor
final class AltirraSession: ObservableObject {
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var pageURL: URL?
    @Published private(set) var romStatus: String?
    @Published var screenDropTargeted = false
    @Published private(set) var crtEnabled = UserDefaults.standard.bool(forKey: crtDefaultsKey)

    weak var webView: WKWebView?
    private static let crtDefaultsKey = "dagomail.atari.crt"
    private let server = AltirraLocalServer()
    private var pendingROM: (name: String, data: Data)?
    private var pageReady = false

    func start() {
        guard pageURL == nil, errorMessage == nil else { return }
        guard let root = Self.bundledRoot else {
            errorMessage = "The Altirra files are missing from this build. Rebuild DagoDesk so Resources/Altirra is copied into the app."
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
                    components.queryItems = [
                        URLQueryItem(name: "hardware", value: "800xl"),
                        URLQueryItem(name: "memsize", value: "64K"),
                        URLQueryItem(name: "crt", value: self.crtEnabled ? "1" : "0")
                    ]
                    if !self.crtEnabled {
                        components.queryItems?.append(URLQueryItem(name: "filter", value: "point"))
                    }
                    self.pageURL = components.url
                    if let webView = self.webView, let url = self.pageURL {
                        webView.load(URLRequest(url: url))
                    }
                case .failure(let error):
                    self.isLoading = false
                    self.errorMessage = "Altirra could not start its local server. \(error.localizedDescription)"
                }
            }
        }
    }

    /// Turns the rounded CRT picture on or off without restarting the game.
    func setCRTEnabled(_ enabled: Bool) {
        guard crtEnabled != enabled else { return }
        crtEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.crtDefaultsKey)
        refreshPageURLCRT()
        applyScreenLook()
    }

    func sendGamepad(_ action: String, down: Bool) {
        guard pageReady, let webView else { return }
        webView.evaluateJavaScript("window.dagoDeskGamepad && window.dagoDeskGamepad('\(action)', \(down))")
    }

    func reload() {
        guard let webView, let pageURL else { return }
        pageReady = false
        isLoading = true
        webView.load(URLRequest(url: pageURL))
    }

    /// Unmounts the current cartridge, disks, and cassette, then reloads the bare Atari start screen.
    func closeGame() {
        guard pageReady, let webView else {
            romStatus = "The emulator is not ready yet."
            return
        }
        pendingROM = nil
        romStatus = "Closing the game…"
        webView.callAsyncJavaScript(
            "return await window.dagoMailCloseGame()",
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
                        self.romStatus = "Closed the game. The Atari is back at the start screen."
                    } else {
                        self.romStatus = text.isEmpty ? "Could not close the game." : text
                    }
                case .failure(let error):
                    self.romStatus = "Could not close the game. \(error.localizedDescription)"
                }
            }
        }
    }

    func notePageLoading() {
        pageReady = false
    }

    private(set) var shown = true

    /// Starts or stops the emulator's main loop and audio along with the view.
    func setShown(_ visible: Bool) {
        shown = visible
        guard pageReady, let webView else { return }
        // The page skips a resume unless it was paused, so calling this twice is harmless.
        let script = visible
            ? "window.dagoDeskResumeAltirra && window.dagoDeskResumeAltirra();"
            : "window.dagoDeskAltirraPause && window.dagoDeskAltirraPause();"
        webView.evaluateJavaScript(script)
    }

    func notePageReady() {
        pageReady = false
        installROMBridge { [weak self] in
            guard let self else { return }
            self.applyScreenLook()
            self.pageReady = true
            // The page stops its loop while hidden; a shown page must be running.
            self.setShown(self.shown)
            if let pendingROM = self.pendingROM {
                self.pendingROM = nil
                self.openROM(named: pendingROM.name, data: pendingROM.data)
            }
        }
    }

    func chooseROM() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose an Atari disk, cartridge, cassette, or program"
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openROM(at: url)
    }

    func openDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) else {
            romStatus = "Drop a ROM file onto the screen or the upload area."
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
        TransferStatus.beginImport(title: "Importing Atari game…", detail: url.lastPathComponent, fraction: nil)
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 64 * 1024 * 1024 else {
                romStatus = "\(url.lastPathComponent) is too large to open."
                TransferStatus.fail("Couldn’t import Atari game", detail: romStatus ?? "")
                return
            }
            switch Self.classify(url, data: data) {
            case .trainer:
                romStatus = "\(url.lastPathComponent) is a cheat file, not the game. Open the disk, cartridge, or program file instead, such as a .atr, .rom, .bin, .car, or .xex file."
                TransferStatus.fail("Couldn’t import Atari game", detail: romStatus ?? "")
            case .unsupported:
                romStatus = "\(url.lastPathComponent) is not an Atari disk, cartridge, cassette, or program."
                TransferStatus.fail("Couldn’t import Atari game", detail: romStatus ?? "")
            case .boot(let name):
                openROM(named: name, data: data)
                TransferStatus.succeed("Opened \(name)")
            }
        } catch {
            romStatus = "Could not read \(url.lastPathComponent)."
            TransferStatus.fail("Couldn’t import Atari game", detail: romStatus ?? "")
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
            "return await window.dagoMailOpenROM(name, base64)",
            arguments: ["name": name, "base64": payload],
            in: nil,
            in: .page
        ) { [weak self] result in
            Task { @MainActor in
                switch result {
                case .success(let value):
                    let text = (value as? String) ?? "Opened \(name)"
                    self?.romStatus = text
                case .failure(let error):
                    self?.romStatus = "Could not open \(name). \(error.localizedDescription)"
                }
            }
        }
    }

    private func installROMBridge(completion: @escaping () -> Void) {
        guard let webView else {
            completion()
            return
        }
        webView.evaluateJavaScript(Self.leftMarginScript) { _, _ in
            webView.evaluateJavaScript(Self.screenLookScript) { _, _ in
                self.applyScreenLook()
                webView.evaluateJavaScript(Self.romBridgeScript) { _, _ in
                    webView.evaluateJavaScript(Self.closeGameScript) { _, _ in
                        webView.evaluateJavaScript(Self.consoleKeysScript) { _, _ in
                            webView.evaluateJavaScript(Self.playKeysScript) { _, _ in
                                Task { @MainActor in
                                    completion()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private enum AtariLoad {
        case boot(String)
        case trainer
        case unsupported
    }

    /// Recognizes a game from its contents, so a renamed file still opens.
    /// A .a8t file is an Atari800Win cheat file unless the bytes are a game image.
    private static func classify(_ url: URL, data: Data) -> AtariLoad {
        if data.starts(with: [0x41, 0x38, 0x54, 0x01]) {
            return .trainer
        }
        let stem = url.deletingPathExtension().lastPathComponent
        if let detected = detectedExtension(data) {
            return .boot(stem + "." + detected)
        }
        let ext = url.pathExtension.lowercased()
        let known: Set<String> = [
            "xex", "com", "exe", "obx", "atr", "atx", "xfd", "pro", "dcm",
            "cas", "wav", "car", "cart", "a52", "hyb", "rom", "bin", "zip"
        ]
        if known.contains(ext) {
            return .boot(url.lastPathComponent)
        }
        if cartridgeSizes.contains(data.count) {
            return .boot(stem + ".rom")
        }
        return .unsupported
    }

    private static let cartridgeSizes: Set<Int> = [
        2_048, 4_096, 8_192, 16_384, 32_768, 40_960, 65_536,
        131_072, 262_144, 524_288, 1_048_576
    ]

    private static func detectedExtension(_ data: Data) -> String? {
        if data.starts(with: [0x96, 0x02]) { return "atr" }
        if data.starts(with: Array("AT8X".utf8)) { return "atx" }
        if data.starts(with: Array("CART".utf8)) { return "car" }
        if data.starts(with: Array("FUJI".utf8)) { return "cas" }
        if data.starts(with: [0xFF, 0xFF]) { return "xex" }
        if data.starts(with: [0x50, 0x4B]) { return "zip" }
        if data.count >= 12, data.starts(with: Array("RIFF".utf8)), data[8..<12].elementsEqual(Array("WAVE".utf8)) {
            return "wav"
        }
        if data.count >= 16, data[2] == 0x50, data[3] == 0x32 || data[3] == 0x33 {
            return "pro"
        }
        return nil
    }

    /// Writes the dropped or uploaded file into the emulator and boots it.
    private static let romBridgeScript = """
    window.dagoMailOpenROM = async function(name, base64) {
      const safe = String(name || 'rom').replace(/[^A-Za-z0-9._-]+/g, '_');
      const dot = safe.lastIndexOf('.');
      const ext = dot >= 0 ? safe.slice(dot + 1).toLowerCase() : '';
      const folders = {
        xex: 'games', com: 'games', exe: 'games', obx: 'games',
        atr: 'disks', atx: 'disks', xfd: 'disks', pro: 'disks', dcm: 'disks',
        cas: 'cassettes', wav: 'cassettes',
        car: 'cartridges', cart: 'cartridges', a52: 'cartridges', hyb: 'cartridges',
        rom: 'cartridges', bin: 'cartridges',
        zip: 'archives'
      };
      const folder = folders[ext];
      if (!folder) return safe + ' is not an Atari ROM.';
      const start = Date.now();
      while (!(window.Module && Module.FS && Module._ATWasmOnFileUploaded)) {
        if (Date.now() - start > 20000) return 'The emulator is not ready yet.';
        await new Promise((resolve) => setTimeout(resolve, 150));
      }
      const binary = atob(base64);
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
      const dir = '/home/web_user/' + folder;
      try { Module.FS.mkdirTree(dir); } catch (e) {}
      const path = dir + '/' + safe;
      Module.FS.writeFile(path, bytes);
      const len = Module.lengthBytesUTF8(path) + 1;
      const cstr = Module._malloc(len);
      Module.stringToUTF8(path, cstr, len);
      Module._ATWasmOnFileUploaded(cstr, 1);
      Module._free(cstr);
      return 'Opened ' + safe;
    };
    """

    /// Clears mounted media so the next launch boots the bare Atari start screen.
    private static let closeGameScript = """
    window.dagoMailCloseGame = async function() {
      const start = Date.now();
      while (!(window.Module && Module.FS)) {
        if (Date.now() - start > 8000) return 'The emulator is not ready yet.';
        await new Promise((resolve) => setTimeout(resolve, 100));
      }
      const path = '/home/web_user/.config/altirra/settings.ini';
      let text = '';
      try { text = Module.FS.readFile(path, { encoding: 'utf8' }); } catch (e) { text = ''; }
      if (text) {
        const lines = text.split(/\\r?\\n/);
        const out = [];
        let skipping = false;
        for (const line of lines) {
          if (line.charAt(0) === '[') {
            skipping = /Mounted Images/i.test(line);
            out.push(line);
            continue;
          }
          if (!skipping) out.push(line);
        }
        try { Module.FS.mkdirTree('/home/web_user/.config/altirra'); } catch (e) {}
        Module.FS.writeFile(path, out.join('\\n'));
      }
      await new Promise((resolve) => {
        try {
          if (Module.FS && typeof Module.FS.syncfs === 'function') {
            Module.FS.syncfs(false, function() { resolve(); });
            return;
          }
        } catch (e) {}
        resolve();
      });
      return 'Closed';
    };
    """

    /// START, SELECT, and OPTION stay held while the button is down, and a quick click lasts long enough for the Atari to notice.
    private static let consoleKeysScript = """
    (function() {
      if (window.dagoMailConsoleKeys) return;
      window.dagoMailConsoleKeys = true;
      var bits = { 'btn-c-start': 1, 'btn-c-select': 2, 'btn-c-option': 4 };
      function setSwitch(bit, down) {
        if (!(window.Module && Module._ATWasmConsoleSwitch)) return;
        try { Module._ATWasmConsoleSwitch(bit, down ? 1 : 0); } catch (e) {}
      }
      Object.keys(bits).forEach(function(id) {
        var el = document.getElementById(id);
        if (!el) return;
        var bit = bits[id];
        var held = false;
        var pressedAt = 0;
        var releaseTimer = 0;
        function press(event) {
          if (event.button != null && event.button !== 0) return;
          event.preventDefault();
          if (releaseTimer) { clearTimeout(releaseTimer); releaseTimer = 0; }
          held = true;
          pressedAt = Date.now();
          setSwitch(bit, true);
          try { el.setPointerCapture(event.pointerId); } catch (e) {}
        }
        function release() {
          if (!held) return;
          held = false;
          var wait = Math.max(0, 320 - (Date.now() - pressedAt));
          releaseTimer = setTimeout(function() {
            releaseTimer = 0;
            setSwitch(bit, false);
          }, wait);
          try { document.getElementById('canvas').focus({ preventScroll: true }); } catch (e) {}
        }
        el.addEventListener('pointerdown', press);
        el.addEventListener('pointerup', release);
        el.addEventListener('pointercancel', release);
        el.addEventListener('click', function(event) {
          event.preventDefault();
          event.stopImmediatePropagation();
        }, true);
      });
      window.addEventListener('blur', function() {
        setSwitch(1, false);
        setSwitch(2, false);
        setSwitch(4, false);
      });
    })();
    """

    /// Applies the saved Atari screen look: flat by default, or the rounded CRT look when CRT is on.
    private static let screenLookScript = """
    (function() {
      if (window.dagoMailAltirraSetCRT) return;
      window.dagoMailAltirraCRT = false;
      function apply() {
        if (!window.Module || !Module._ATWasmSetCRTEnabled) return false;
        var on = !!window.dagoMailAltirraCRT;
        try { Module._ATWasmSetCRTEnabled(on ? 1 : 0); } catch (e) {}
        if (!on && Module._ATWasmSetDisplayFilter) {
          try { Module._ATWasmSetDisplayFilter(0); } catch (e) {}
        }
        return true;
      }
      window.dagoMailAltirraSetCRT = function(on) {
        window.dagoMailAltirraCRT = !!on;
        apply();
      };
      var tries = 0;
      var readyTries = 0;
      var timer = setInterval(function() {
        tries += 1;
        if (apply()) readyTries += 1;
        if (readyTries > 16 || tries > 80) clearInterval(timer);
      }, 250);
    })();
    """

    private func applyScreenLook() {
        guard let webView else { return }
        let enabled = crtEnabled ? "true" : "false"
        webView.evaluateJavaScript("window.dagoMailAltirraSetCRT && window.dagoMailAltirraSetCRT(\(enabled))")
    }

    private func refreshPageURLCRT() {
        guard let pageURL, var components = URLComponents(url: pageURL, resolvingAgainstBaseURL: false) else { return }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "crt" || $0.name == "filter" }
        items.append(URLQueryItem(name: "crt", value: crtEnabled ? "1" : "0"))
        if !crtEnabled {
            items.append(URLQueryItem(name: "filter", value: "point"))
        }
        components.queryItems = items
        self.pageURL = components.url
    }

    /// Keeps the emulator page off the left edge of the window.
    /// The bundled Altirra page fills the web view, so the margin is added after load.
    private static let leftMarginScript = """
    (function() {
      if (window.dagoMailAltirraLeftMargin) return;
      window.dagoMailAltirraLeftMargin = true;
      var style = document.createElement('style');
      style.textContent = 'html, body { padding-left: 28px !important; box-sizing: border-box !important; }';
      (document.head || document.documentElement).appendChild(style);
    })();
    """

    /// Space holds the joystick fire button. P pauses or resumes the emulator.
    private static let playKeysScript = """
    (function() {
      if (window.dagoMailAltirraKeys) return;
      window.dagoMailAltirraKeys = true;
      var fireHeld = false;
      function modalOpen() {
        return !!document.querySelector('#fw-backdrop.open, #fm-backdrop.open, #help-backdrop.open, #url-backdrop.open, #wipe-backdrop.open, #move-backdrop.open');
      }
      function typing() {
        var el = document.activeElement;
        if (!el) return false;
        var tag = (el.tagName || '').toLowerCase();
        if (tag === 'textarea' || el.isContentEditable) return true;
        if (tag === 'input') {
          var type = (el.type || '').toLowerCase();
          return ['button', 'submit', 'checkbox', 'radio', 'range', 'color', 'file', 'image', 'reset'].indexOf(type) < 0;
        }
        return false;
      }
      var padDirections = 0;
      var padFire = false;
      function sendJoystick() {
        if (window.Module && Module._ATWasmSetJoystick) {
          try { Module._ATWasmSetJoystick(padDirections, (fireHeld || padFire) ? 1 : 0); } catch (e) {}
        }
      }
      function setFire(down) {
        if (fireHeld === down) return;
        fireHeld = down;
        sendJoystick();
      }
      var directionBits = { left: 1, right: 2, up: 4, down: 8 };
      var consoleBits = { start: 1, select: 2, option: 4 };
      var consolePressedAt = {};
      var consoleRelease = {};
      function setConsole(bit, down) {
        if (!(window.Module && Module._ATWasmConsoleSwitch)) return;
        try { Module._ATWasmConsoleSwitch(bit, down ? 1 : 0); } catch (e) {}
      }
      window.dagoDeskGamepad = function(action, down) {
        if (directionBits[action]) {
          if (down) padDirections |= directionBits[action];
          else padDirections &= ~directionBits[action];
          sendJoystick();
        } else if (action === 'fire') {
          padFire = !!down;
          sendJoystick();
        } else if (consoleBits[action]) {
          var bit = consoleBits[action];
          if (consoleRelease[bit]) { clearTimeout(consoleRelease[bit]); consoleRelease[bit] = 0; }
          if (down) {
            consolePressedAt[bit] = Date.now();
            setConsole(bit, true);
          } else {
            var wait = Math.max(0, 120 - (Date.now() - (consolePressedAt[bit] || 0)));
            consoleRelease[bit] = setTimeout(function() {
              consoleRelease[bit] = 0;
              setConsole(bit, false);
            }, wait);
          }
        } else if (action === 'pause' && down) {
          if (window.Module && Module._ATWasmTogglePause) {
            try { Module._ATWasmTogglePause(); } catch (err) {}
          }
        }
      };
      window.addEventListener('keydown', function(e) {
        if (e.code === 'Space' && fireHeld) {
          e.preventDefault();
          e.stopImmediatePropagation();
          return;
        }
        if (modalOpen() || typing()) return;
        if (e.metaKey || e.ctrlKey || e.altKey) return;
        if (e.code === 'Space') {
          e.preventDefault();
          e.stopImmediatePropagation();
          if (!e.repeat) setFire(true);
          return;
        }
        if (e.code === 'KeyP' && !e.repeat) {
          e.preventDefault();
          e.stopImmediatePropagation();
          if (window.Module && Module._ATWasmTogglePause) {
            try { Module._ATWasmTogglePause(); } catch (err) {}
          }
        }
      }, true);
      window.addEventListener('keyup', function(e) {
        if (e.code === 'Space' && fireHeld) {
          e.preventDefault();
          e.stopImmediatePropagation();
          setFire(false);
          return;
        }
        if (e.code === 'KeyP' && !modalOpen() && !typing() && !e.metaKey && !e.ctrlKey && !e.altKey) {
          e.preventDefault();
          e.stopImmediatePropagation();
        }
      }, true);
      window.addEventListener('blur', function() { setFire(false); });
    })();
    """

    private static var bundledRoot: URL? {
        let candidates = [
            Bundle.main.url(forResource: "Altirra", withExtension: nil),
            Bundle.main.resourceURL?.appendingPathComponent("Altirra", isDirectory: true)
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

/// Serves the bundled AltirraSDL files on 127.0.0.1 so the web view can load WebAssembly.
final class AltirraLocalServer {
    private var listener: NWListener?
    private var root: URL?
    /// Extra paths, such as a user-chosen game or BIOS, served beside the bundled emulator files.
    var extraFiles: [String: URL] = [:]
    private let queue = DispatchQueue(label: "com.whigumstyx.dagomail.altirra")

    func start(root: URL, completion: @escaping (Result<UInt16, Error>) -> Void) {
        if let listener, listener.port != nil {
            completion(.success(listener.port!.rawValue))
            return
        }
        self.root = root
        do {
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .loopback
            let listener = try NWListener(using: parameters, on: .any)
            listener.newConnectionHandler = { [weak self] connection in
                self?.serve(connection)
            }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let port = listener.port {
                        completion(.success(port.rawValue))
                    } else {
                        completion(.failure(AltirraServerError.missingPort))
                    }
                case .failed(let error):
                    completion(.failure(error))
                default:
                    break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            completion(.failure(error))
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var next = buffer
            if let data { next.append(data) }
            if let range = next.range(of: Data("\r\n\r\n".utf8)) {
                let header = String(data: next.subdata(in: next.startIndex..<range.lowerBound), encoding: .utf8) ?? ""
                self.respond(connection, header: header)
                return
            }
            if error != nil || isComplete || next.count > 16_384 {
                connection.cancel()
                return
            }
            self.receive(connection, buffer: next)
        }
    }

    private func respond(_ connection: NWConnection, header: String) {
        let lines = header.split(separator: "\r\n", omittingEmptySubsequences: false)
        let request = lines.first?.split(separator: " ") ?? []
        let method = request.first.map(String.init) ?? ""
        let rawPath = request.dropFirst().first.map(String.init) ?? "/"
        guard method == "GET" || method == "HEAD" else {
            send(connection, status: "405 Method Not Allowed", type: "text/plain", body: Data("Method not allowed".utf8), headOnly: false)
            return
        }
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        if let extra = extraFiles[path], let body = try? Data(contentsOf: extra) {
            send(connection, status: "200 OK", type: mimeType(for: extra), body: body, headOnly: method == "HEAD", filename: extra.lastPathComponent)
            return
        }
        guard let fileURL = fileURL(for: rawPath), let body = try? Data(contentsOf: fileURL) else {
            send(connection, status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8), headOnly: method == "HEAD")
            return
        }
        send(connection, status: "200 OK", type: mimeType(for: fileURL), body: body, headOnly: method == "HEAD")
    }

    private func fileURL(for rawPath: String) -> URL? {
        guard let root else { return nil }
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        let decoded = path.removingPercentEncoding ?? path
        var relative = decoded
        if relative == "/" { relative = "/index.html" }
        guard relative.hasPrefix("/"), !relative.contains("..") else { return nil }
        let file = root.appendingPathComponent(String(relative.dropFirst()))
        let rootPath = root.standardizedFileURL.path
        let filePath = file.standardizedFileURL.path
        guard filePath == rootPath || filePath.hasPrefix(rootPath + "/") else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: filePath, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        return file
    }

    private func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "wasm": return "application/wasm"
        case "json": return "application/json"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    private func send(_ connection: NWConnection, status: String, type: String, body: Data, headOnly: Bool, filename: String? = nil) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(type)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        if let filename, !filename.isEmpty {
            let safe = filename.replacingOccurrences(of: "\"", with: "")
            header += "Content-Disposition: inline; filename=\"\(safe)\"\r\n"
        }
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        if !headOnly { payload.append(body) }
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

/// WKWebView does not always deliver Finder file drops to the page, so the screen accepts the ROM itself.
private final class AltirraDropWebView: WKWebView {
    var onDropROMs: (([URL]) -> Void)?
    var onDropTargeted: ((Bool) -> Void)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes(EmulatorROMDrop.draggedTypes)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(EmulatorROMDrop.draggedTypes)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes(EmulatorROMDrop.draggedTypes)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = EmulatorROMDrop.canAccept(sender.draggingPasteboard)
        onDropTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        EmulatorROMDrop.canAccept(sender.draggingPasteboard) ? .copy : []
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
        EmulatorROMDrop.fileURLs(from: sender.draggingPasteboard)
    }
}

private enum AltirraServerError: LocalizedError {
    case missingPort

    var errorDescription: String? {
        "The local Altirra server started without a port."
    }
}

private struct AltirraWebView: NSViewRepresentable {
    @ObservedObject var session: AltirraSession
    var isActive: Bool = true

    func makeNSView(context: Context) -> WebViewHost {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()
        DDTextHighlight.prepare(config)
        EmulatorGamepad.prepare(config)

        let webView = AltirraDropWebView(frame: .zero, configuration: config)
        webView.onDropROMs = { [weak session] urls in
            for url in urls {
                session?.openROM(at: url)
            }
        }
        webView.onDropTargeted = { [weak session] targeted in
            session?.screenDropTargeted = targeted
        }
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        session.webView = webView
        context.coordinator.session = session
        if let url = session.pageURL {
            session.isLoading = true
            webView.load(URLRequest(url: url))
        }
        let host = WebViewHost(webView: webView)
        host.setActive(isActive)
        session.setShown(isActive)
        return host
    }

    func updateNSView(_ host: WebViewHost, context: Context) {
        let webView = host.webView
        session.webView = webView
        context.coordinator.session = session
        if let dropView = webView as? AltirraDropWebView {
            dropView.onDropROMs = { [weak session] urls in
                for url in urls {
                    session?.openROM(at: url)
                }
            }
            dropView.onDropTargeted = { [weak session] targeted in
                session?.screenDropTargeted = targeted
            }
        }
        if host.isActive != isActive {
            host.setActive(isActive)
            session.setShown(isActive)
            if isActive {
                DispatchQueue.main.async {
                    webView.window?.makeFirstResponder(webView)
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

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var session: AltirraSession

        init(session: AltirraSession) {
            self.session = session
        }

        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let alert = NSAlert()
            alert.messageText = "Altirra"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.runModal()
            completionHandler()
        }

        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let alert = NSAlert()
            alert.messageText = "Altirra"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            completionHandler(alert.runModal() == .alertFirstButtonReturn)
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
            let alert = NSAlert()
            alert.messageText = "Altirra"
            alert.informativeText = prompt
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            field.stringValue = defaultText ?? ""
            alert.accessoryView = field
            if alert.runModal() == .alertFirstButtonReturn {
                completionHandler(field.stringValue)
            } else {
                completionHandler(nil)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            session.isLoading = true
            session.notePageLoading()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            session.isLoading = false
            session.notePageReady()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            session.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            session.isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let destination = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if destination.host == "127.0.0.1" || destination.scheme == "about" {
                decisionHandler(.allow)
                return
            }
            if navigationAction.navigationType == .linkActivated {
                DagoDeskLinkOpening.open(destination)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.cancel)
        }
    }
}
