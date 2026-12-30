import AppKit
import SwiftUI
import WebKit

/// Dedicated top-tab page for a pinned website (Map-style workspace).
struct WebsiteWorkspaceView: View {
    let site: WebsiteWorkspace
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var bridge = WebsitePageBridge()

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            WebsitePageWebView(bridge: bridge, urlString: site.urlString, isActive: isWorkspaceVisible)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(appearance.windowBackground)
        .onAppear {
            bridge.loadIfNeeded(urlString: site.urlString)
        }
        .onChange(of: site.urlString) { _, newValue in
            bridge.load(urlString: newValue, force: true)
        }
    }

    private var chromeBar: some View {
        HStack(spacing: 10) {
            Button {
                bridge.goBack()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(!bridge.canGoBack)
            .help("Back")

            Image(systemName: "globe")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text(site.displayTitle)
                .font(appearance.uiFontHeadline)
                .lineLimit(1)

            if let url = URL(string: BrowserFavoritesStore.normalizedURLString(site.urlString)) {
                Button {
                    DagoDeskLinkOpening.open(url)
                } label: {
                    Text(site.urlString)
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(appearance.linkColor)
                        .underline(true, color: appearance.linkColor.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help("Open in DagoDesk Browser")
                .onHover { hovering in
                    if hovering {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
            } else {
                Text(site.urlString)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(site.urlString)
            }

            Spacer(minLength: 0)

            if bridge.isLoading {
                ProgressView()
                    .controlSize(.small)
            }

            // While loading: Stop (never disable). Idle: Reload.
            Button {
                bridge.reloadOrStop()
            } label: {
                Label(
                    bridge.isLoading ? "Stop" : "Reload",
                    systemImage: bridge.isLoading ? "xmark" : "arrow.clockwise"
                )
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help(bridge.isLoading ? "Stop loading" : "Reload website")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .lineShadow()
    }
}

@MainActor
final class WebsitePageBridge: ObservableObject {
    @Published var isLoading = false
    @Published var pageTitle = ""
    @Published var canGoBack = false

    weak var webView: WKWebView?
    private var loadedURLString: String?
    private var loadingWatchdog: Task<Void, Never>?

    func loadIfNeeded(urlString: String) {
        guard loadedURLString != urlString || webView?.url == nil else { return }
        load(urlString: urlString, force: false)
    }

    func load(urlString: String, force: Bool) {
        guard let webView else { return }
        if !force, loadedURLString == urlString, webView.url != nil { return }
        let normalized = BrowserFavoritesStore.normalizedURLString(urlString)
        guard let url = URL(string: normalized) else { return }
        loadedURLString = urlString
        setLoading(true)
        webView.load(URLRequest(url: url))
        armLoadingWatchdog()
    }

    func goBack() {
        guard let webView, webView.canGoBack else { return }
        webView.goBack()
        setLoading(true)
        armLoadingWatchdog()
    }

    /// Stop if a load is in progress (or our flag is stuck); otherwise reload.
    func reloadOrStop() {
        guard let webView else { return }
        if webView.isLoading || isLoading {
            webView.stopLoading()
            setLoading(false)
            cancelLoadingWatchdog()
            refreshNavigationState()
            return
        }
        setLoading(true)
        webView.reload()
        armLoadingWatchdog()
    }

    /// Only publish when values change — avoids SwiftUI ↔ NSViewRepresentable feedback loops.
    func refreshNavigationState() {
        guard let webView else {
            setLoading(false)
            if canGoBack { canGoBack = false }
            return
        }
        let back = webView.canGoBack
        let loading = webView.isLoading
        let title = webView.title ?? ""
        if canGoBack != back { canGoBack = back }
        setLoading(loading)
        if !title.isEmpty, pageTitle != title { pageTitle = title }
        if !loading {
            cancelLoadingWatchdog()
        }
    }

    func markLoadFinished() {
        setLoading(false)
        cancelLoadingWatchdog()
        refreshNavigationState()
    }

    private func setLoading(_ value: Bool) {
        if isLoading != value {
            isLoading = value
        }
    }

    /// Some pages leave `isLoading` true forever (long-poll / hung resources).
    /// Clear the spinner so Stop/Reload stays usable.
    private func armLoadingWatchdog() {
        cancelLoadingWatchdog()
        loadingWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.isLoading {
                // Don't stopLoading — page may still be usable; just clear chrome spinner.
                self.setLoading(false)
            }
        }
    }

    private func cancelLoadingWatchdog() {
        loadingWatchdog?.cancel()
        loadingWatchdog = nil
    }
}

private struct WebsitePageWebView: NSViewRepresentable {
    @ObservedObject var bridge: WebsitePageBridge
    let urlString: String
    var isActive: Bool = true

    /// Prefer a Safari-like UA so sites that gate on browser detection keep loading.
    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

    func makeNSView(context: Context) -> WebViewHost {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .default()
        config.preferences.isElementFullscreenEnabled = true
        DDTextHighlight.prepare(config)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.customUserAgent = Self.safariUserAgent
        bridge.webView = webView
        context.coordinator.bridge = bridge
        context.coordinator.observe(webView)
        bridge.load(urlString: urlString, force: true)
        let host = WebViewHost(webView: webView)
        host.setActive(isActive)
        return host
    }

    func updateNSView(_ host: WebViewHost, context: Context) {
        let webView = host.webView
        // Do not re-install KVO or republish state here — that freezes the app.
        if bridge.webView !== webView {
            bridge.webView = webView
            context.coordinator.observe(webView)
        }
        context.coordinator.bridge = bridge
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        host.setActive(isActive)
    }

    static func dismantleNSView(_ host: WebViewHost, coordinator: Coordinator) {
        host.setActive(false)
        coordinator.invalidateObservations()
        host.webView.navigationDelegate = nil
        host.webView.uiDelegate = nil
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var bridge: WebsitePageBridge
        private var observations: [NSKeyValueObservation] = []
        private weak var observedWebView: WKWebView?

        init(bridge: WebsitePageBridge) {
            self.bridge = bridge
        }

        deinit {
            observations.forEach { $0.invalidate() }
        }

        func invalidateObservations() {
            observations.forEach { $0.invalidate() }
            observations = []
            observedWebView = nil
        }

        func observe(_ webView: WKWebView) {
            if observedWebView === webView, !observations.isEmpty { return }
            invalidateObservations()
            observedWebView = webView
            observations = [
                webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                    Task { @MainActor in
                        if view.estimatedProgress >= 1.0, !view.isLoading {
                            self?.bridge.markLoadFinished()
                        } else {
                            self?.bridge.refreshNavigationState()
                        }
                    }
                }
            ]
            bridge.refreshNavigationState()
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            bridge.refreshNavigationState()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            bridge.markLoadFinished()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            bridge.markLoadFinished()
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            bridge.markLoadFinished()
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if navigationResponse.isForMainFrame, PDFOpening.openBrowserResponse(navigationResponse.response) {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            // Cmd-click / middle-button style: open the link in DagoDesk Browser.
            if navigationAction.modifierFlags.contains(.command),
               let url = navigationAction.request.url,
               ["http", "https"].contains((url.scheme ?? "").lowercased()) {
                DagoDeskLinkOpening.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            // target=_blank → DagoDesk Browser (not the system browser).
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                DagoDeskLinkOpening.open(url)
            }
            return nil
        }
    }
}
