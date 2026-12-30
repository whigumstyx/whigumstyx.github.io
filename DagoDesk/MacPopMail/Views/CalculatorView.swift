import AppKit
import SwiftUI
import WebKit

/// Dedicated workspace for the built-in TI-85–style HTML graphing calculator.
struct CalculatorView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings

    @StateObject private var bridge = CalculatorWebBridge()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(appearance.mailboxIconColor)

                Text("TI-85 Calculator")
                    .font(appearance.uiFontHeadline)

                Text("Built-in")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)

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
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(bridge.isLoading)
                .help("Reload calculator")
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

            CalculatorWebView(bridge: bridge, isActive: isWorkspaceVisible)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(appearance.windowBackground)
    }
}

@MainActor
final class CalculatorWebBridge: ObservableObject {
    @Published var isLoading = false
    @Published var pageTitle = "TI-85 Calculator"

    weak var webView: WKWebView?

    static var bundledCalculatorURL: URL? {
        Bundle.main.url(
            forResource: "ti85",
            withExtension: "html",
            subdirectory: "Calculator"
        ) ?? Bundle.main.url(forResource: "ti85", withExtension: "html")
    }

    func loadCalculator(into webView: WKWebView) {
        if let url = Self.bundledCalculatorURL,
           let data = try? Data(contentsOf: url),
           let html = String(data: data, encoding: .utf8) {
            // loadHTMLString + directory baseURL is more reliable for relative assets
            // (ti85.png) than loadFileURL under the app sandbox.
            webView.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
            return
        }
        // Fallback if the resource wasn’t copied into the app bundle.
        let html = """
        <!DOCTYPE html><html><body style="font:16px -apple-system;padding:24px;background:#1c1e22;color:#eee">
        <h1>Calculator resource missing</h1>
        <p>Rebuild the app so <code>Calculator/ti85.html</code> is included in Resources.</p>
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    func reload() {
        guard let webView else { return }
        isLoading = true
        loadCalculator(into: webView)
    }
}

private struct CalculatorWebView: NSViewRepresentable {
    @ObservedObject var bridge: CalculatorWebBridge
    var isActive: Bool = true

    func makeNSView(context: Context) -> WebViewHost {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .nonPersistent()
        DDTextHighlight.prepare(config)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        bridge.webView = webView
        context.coordinator.bridge = bridge
        bridge.isLoading = true
        bridge.loadCalculator(into: webView)
        let host = WebViewHost(webView: webView)
        host.setActive(isActive)
        return host
    }

    func updateNSView(_ host: WebViewHost, context: Context) {
        bridge.webView = host.webView
        context.coordinator.bridge = bridge
        host.setActive(isActive)
    }

    static func dismantleNSView(_ host: WebViewHost, coordinator: Coordinator) {
        host.setActive(false)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var bridge: CalculatorWebBridge

        init(bridge: CalculatorWebBridge) {
            self.bridge = bridge
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            bridge.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            bridge.isLoading = false
            if let title = webView.title, !title.isEmpty {
                bridge.pageTitle = title
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            bridge.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            bridge.isLoading = false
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
            // Keep the local calculator in-pane; send anything else to Browser.
            if destination.isFileURL || destination.scheme == "about" {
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
