import AppKit
import SwiftUI
import WebKit

/// Renders HTML email (including remote and inline data-URI images) in a WKWebView.
struct HTMLMailView: NSViewRepresentable {
    let html: String
    var fontCSS: String = "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", sans-serif"

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = false
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastHTML != html || context.coordinator.lastFont != fontCSS else { return }
        context.coordinator.lastHTML = html
        context.coordinator.lastFont = fontCSS
        webView.loadHTMLString(Self.wrappedDocument(html, fontCSS: fontCSS), baseURL: URL(string: "about:blank"))
    }

    static func wrappedDocument(_ html: String, fontCSS: String) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { color-scheme: light dark; }
          html, body {
            margin: 0;
            padding: 0;
            font-family: \(fontCSS);
            font-size: 15px;
            line-height: 1.45;
            word-wrap: break-word;
            overflow-wrap: anywhere;
          }
          img, video { max-width: 100%; height: auto; }
          table { max-width: 100%; }
          a { color: #0a84ff; }
        </style>
        </head>
        <body>\(html)</body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastHTML: String?
        var lastFont: String?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
