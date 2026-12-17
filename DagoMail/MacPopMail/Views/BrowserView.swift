import AppKit
import SwiftUI
import WebKit

/// Built-in web browser workspace (own top tab).
struct BrowserView: View {
    @EnvironmentObject private var appearance: AppearanceSettings

    @AppStorage("dagomail.browser.url") private var savedURL = "https://www.duckduckgo.com"
    @StateObject private var bridge = BrowserBridge()
    @State private var addressText = ""
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            navigationBar
            Divider()
            BrowserWebView(bridge: bridge, initialURL: savedURL)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(appearance.themeTemplate.readerBackground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if addressText.isEmpty {
                addressText = savedURL
            }
        }
        .onChange(of: bridge.pageURL) { _, url in
            guard let url else { return }
            let absolute = url.absoluteString
            addressText = absolute
            savedURL = absolute
        }
    }

    private var navigationBar: some View {
        HStack(spacing: 8) {
            Button {
                bridge.goBack()
            } label: {
                Image(systemName: "chevron.backward")
                    .frame(width: 28, height: 28)
            }
            .disabled(!bridge.canGoBack)
            .help("Back")

            Button {
                bridge.goForward()
            } label: {
                Image(systemName: "chevron.forward")
                    .frame(width: 28, height: 28)
            }
            .disabled(!bridge.canGoForward)
            .help("Forward")

            Button {
                bridge.reload()
            } label: {
                Image(systemName: bridge.isLoading ? "xmark" : "arrow.clockwise")
                    .frame(width: 28, height: 28)
            }
            .help(bridge.isLoading ? "Stop" : "Reload")

            Button {
                navigate(to: "https://www.duckduckgo.com")
            } label: {
                Image(systemName: "house")
                    .frame(width: 28, height: 28)
            }
            .help("Home")

            HStack(spacing: 6) {
                Image(systemName: bridge.isSecure ? "lock.fill" : "globe")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12, weight: .semibold))
                TextField("Search or enter address", text: $addressText)
                    .textFieldStyle(.plain)
                    .focused($addressFocused)
                    .onSubmit { submitAddress() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: appearance.themeTemplate == .tron ? 2 : 8, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: appearance.themeTemplate == .tron ? 2 : 8, style: .continuous)
                    .strokeBorder(appearance.themeTemplate.hairline, lineWidth: 1)
            )

            Button("Go") { submitAddress() }
                .disabled(addressText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if bridge.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, 2)
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private func submitAddress() {
        navigate(to: addressText)
        addressFocused = false
    }

    private func navigate(to raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let url = Self.resolveURL(from: trimmed)
        addressText = url.absoluteString
        savedURL = url.absoluteString
        bridge.load(url)
    }

    /// Accepts full URLs, hostnames, or search queries.
    static func resolveURL(from input: String) -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme != nil, url.host != nil {
            return url
        }
        if trimmed.contains(".") && !trimmed.contains(" "),
           let url = URL(string: "https://\(trimmed)") {
            return url
        }
        var components = URLComponents(string: "https://duckduckgo.com/")!
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        return components.url ?? URL(string: "https://www.duckduckgo.com")!
    }
}

@MainActor
final class BrowserBridge: ObservableObject {
    weak var webView: WKWebView?

    @Published var pageURL: URL?
    @Published var pageTitle: String = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var isSecure = false

    func load(_ url: URL) {
        webView?.load(URLRequest(url: url))
    }

    func goBack() {
        webView?.goBack()
    }

    func goForward() {
        webView?.goForward()
    }

    func reload() {
        guard let webView else { return }
        if webView.isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }

    func refreshNavigationState() {
        guard let webView else { return }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        pageURL = webView.url
        pageTitle = webView.title ?? ""
        isSecure = webView.hasOnlySecureContent
    }
}

private struct BrowserWebView: NSViewRepresentable {
    @ObservedObject var bridge: BrowserBridge
    let initialURL: String

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.setValue(true, forKey: "drawsBackground")

        context.coordinator.observe(webView)
        bridge.webView = webView

        if let url = URL(string: initialURL) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        bridge.webView = webView
        context.coordinator.bridge = bridge
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var bridge: BrowserBridge
        private var observations: [NSKeyValueObservation] = []

        init(bridge: BrowserBridge) {
            self.bridge = bridge
        }

        func observe(_ webView: WKWebView) {
            observations = [
                webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.hasOnlySecureContent, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                }
            ]
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            bridge.refreshNavigationState()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            bridge.refreshNavigationState()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            bridge.refreshNavigationState()
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            // Open target=_blank in the same viewer.
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }
    }
}
