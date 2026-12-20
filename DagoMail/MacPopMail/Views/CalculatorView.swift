import AppKit
import SwiftUI
import WebKit

/// Dedicated workspace for the free TI-85 graphing calculator emulator (ti84calcpro.com).
struct CalculatorView: View {
    @EnvironmentObject private var appearance: AppearanceSettings

    static let calculatorURL = URL(string: "https://ti84calcpro.com/ti-85-calculator-online/")!

    @StateObject private var bridge = CalculatorWebBridge()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(appearance.mailboxIconColor)

                Text("TI-85 Calculator")
                    .font(appearance.uiFontHeadline)

                Text("Online emulator")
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
                .buttonStyle(.borderless)
                .disabled(bridge.isLoading)
                .help("Reload calculator")

                Button {
                    NotificationCenter.default.post(
                        name: .dagoMailOpenBrowserURL,
                        object: nil,
                        userInfo: ["url": Self.calculatorURL.absoluteString]
                    )
                } label: {
                    Label("Open in Browser", systemImage: "safari")
                }
                .buttonStyle(.borderless)
                .help("Open this calculator in the Browser workspace")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(appearance.themeTemplate.chromeBackground)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(appearance.themeTemplate.hairline)
                    .frame(height: 1)
            }

            CalculatorWebView(bridge: bridge, url: Self.calculatorURL)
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

    func reload() {
        if let webView, webView.url != nil {
            webView.reload()
        } else {
            webView?.load(URLRequest(url: CalculatorView.calculatorURL))
        }
    }
}

private struct CalculatorWebView: NSViewRepresentable {
    @ObservedObject var bridge: CalculatorWebBridge
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .default()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.setValue(true, forKey: "drawsBackground")
        bridge.webView = webView
        context.coordinator.bridge = bridge
        webView.load(URLRequest(url: url))
        bridge.isLoading = true
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        bridge.webView = webView
        context.coordinator.bridge = bridge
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
            // Keep calculator navigation in this pane; open external links in Browser.
            if navigationAction.navigationType == .linkActivated,
               let destination = navigationAction.request.url,
               let host = destination.host?.lowercased(),
               !host.contains("ti84calcpro.com") {
                NotificationCenter.default.post(
                    name: .dagoMailOpenBrowserURL,
                    object: nil,
                    userInfo: ["url": destination.absoluteString]
                )
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
