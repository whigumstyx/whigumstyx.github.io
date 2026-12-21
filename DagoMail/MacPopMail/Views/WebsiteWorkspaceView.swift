import AppKit
import SwiftUI
import WebKit

/// Dedicated top-tab page for a pinned website (Map-style workspace).
struct WebsiteWorkspaceView: View {
    let site: WebsiteWorkspace

    @EnvironmentObject private var appearance: AppearanceSettings
    @StateObject private var bridge = WebsitePageBridge()

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            WebsitePageWebView(bridge: bridge, urlString: site.urlString)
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
            .buttonStyle(.borderless)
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
                    NSWorkspace.shared.open(url)
                } label: {
                    Text(site.urlString)
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(appearance.linkColor)
                        .underline(true, color: appearance.linkColor.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help("Open \(site.urlString)")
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

            Button {
                bridge.reload()
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(bridge.isLoading)
            .help("Reload website")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }
}

@MainActor
final class WebsitePageBridge: ObservableObject {
    @Published var isLoading = false
    @Published var pageTitle = ""
    @Published var canGoBack = false

    weak var webView: WKWebView?
    private var loadedURLString: String?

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
        isLoading = true
        webView.load(URLRequest(url: url))
    }

    func goBack() {
        guard let webView, webView.canGoBack else { return }
        webView.goBack()
    }

    func reload() {
        guard let webView else { return }
        isLoading = true
        webView.reload()
    }

    func refreshNavigationState() {
        guard let webView else {
            canGoBack = false
            isLoading = false
            return
        }
        canGoBack = webView.canGoBack
        isLoading = webView.isLoading
        pageTitle = webView.title ?? pageTitle
    }
}

private struct WebsitePageWebView: NSViewRepresentable {
    @ObservedObject var bridge: WebsitePageBridge
    let urlString: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        bridge.webView = webView
        context.coordinator.bridge = bridge
        context.coordinator.observe(webView)
        bridge.load(urlString: urlString, force: true)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        bridge.webView = webView
        context.coordinator.bridge = bridge
        context.coordinator.observe(webView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var bridge: WebsitePageBridge
        private var observations: [NSKeyValueObservation] = []

        init(bridge: WebsitePageBridge) {
            self.bridge = bridge
        }

        deinit {
            observations.forEach { $0.invalidate() }
        }

        func observe(_ webView: WKWebView) {
            observations.forEach { $0.invalidate() }
            observations = [
                webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                }
            ]
            bridge.refreshNavigationState()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            bridge.refreshNavigationState()
            bridge.pageTitle = webView.title ?? ""
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            bridge.refreshNavigationState()
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            bridge.refreshNavigationState()
        }
    }
}
