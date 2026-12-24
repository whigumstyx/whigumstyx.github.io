import AppKit
import Network
import SwiftUI
import WebKit

/// Atari 800XL workspace backed by the bundled AltirraSDL WebAssembly build.
struct AltirraView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var session = AltirraSession()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(appearance.mailboxIconColor)

                Text("Altirra")
                    .font(appearance.uiFontHeadline)

                Text("Atari 800XL")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 0)

                if session.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }

                Button {
                    session.reload()
                } label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(session.pageURL == nil)
                .help("Reload the Atari 800XL")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(appearance.themeTemplate.chromeBackground)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(appearance.themeTemplate.hairline)
                    .frame(height: 1)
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
            }
        }
        .background(appearance.windowBackground)
        .onAppear { session.start() }
    }
}

@MainActor
final class AltirraSession: ObservableObject {
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published private(set) var pageURL: URL?

    weak var webView: WKWebView?
    private let server = AltirraLocalServer()

    func start() {
        guard pageURL == nil, errorMessage == nil else { return }
        guard let root = Self.bundledRoot else {
            errorMessage = "The Altirra files are missing from this build. Rebuild DagoMail so Resources/Altirra is copied into the app."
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
                        URLQueryItem(name: "memsize", value: "64K")
                    ]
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

    func reload() {
        guard let webView, let pageURL else { return }
        isLoading = true
        webView.load(URLRequest(url: pageURL))
    }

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
        case "wasm": return "application/wasm"
        case "json": return "application/json"
        case "txt": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }

    private func send(_ connection: NWConnection, status: String, type: String, body: Data, headOnly: Bool) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(type)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        if !headOnly { payload.append(body) }
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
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

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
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
        if webView.isHidden == isActive {
            webView.isHidden = !isActive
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
        var session: AltirraSession

        init(session: AltirraSession) {
            self.session = session
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            session.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            session.isLoading = false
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
                DagoMailLinkOpening.open(destination)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.cancel)
        }
    }
}
