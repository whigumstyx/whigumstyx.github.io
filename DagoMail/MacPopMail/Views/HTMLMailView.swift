import AppKit
import SwiftUI
import WebKit

/// Renders HTML email (including remote and inline data-URI images) in a WKWebView.
struct HTMLMailView: NSViewRepresentable {
    let html: String
    var fontFamilyCSS: String = #"-apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif"#
    var fontSize: Double = 15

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
        let signature = "\(fontFamilyCSS)|\(fontSize)|\(html)"
        // Prefer page zoom for size so inline HTML font-size styles still scale.
        let zoom = max(0.7, min(2.0, fontSize / 15.0))
        if abs(webView.pageZoom - zoom) > 0.01 {
            webView.pageZoom = zoom
        }
        guard context.coordinator.lastSignature != signature else { return }
        context.coordinator.lastSignature = signature
        webView.loadHTMLString(
            Self.wrappedDocument(html, fontFamilyCSS: fontFamilyCSS, fontSize: fontSize),
            baseURL: URL(string: "about:blank")
        )
        webView.pageZoom = zoom
    }

    static func wrappedDocument(_ html: String, fontFamilyCSS: String, fontSize: Double) -> String {
        // Override inline font-family on message markup (`*` + !important beats style="").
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
            font-size: \(fontSize)px !important;
            line-height: 1.45;
            word-wrap: break-word;
            overflow-wrap: anywhere;
          }
          html, body, body *:not(code):not(pre):not(tt):not(kbd):not(samp) {
            font-family: \(fontFamilyCSS) !important;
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
        var lastSignature: String?

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                Self.openInDagoMailBrowser(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        /// http(s) / other browseable schemes → DagoMail Browser new tab; mail/tel stay with the system.
        private static func openInDagoMailBrowser(_ url: URL) {
            let scheme = (url.scheme ?? "").lowercased()
            if scheme == "mailto" || scheme == "tel" || scheme == "sms" {
                NSWorkspace.shared.open(url)
                return
            }
            if scheme == "http" || scheme == "https" || scheme.isEmpty {
                var absolute = url
                if scheme.isEmpty, let https = URL(string: "https://\(url.absoluteString)") {
                    absolute = https
                }
                NotificationCenter.default.post(
                    name: .dagoMailOpenBrowserURL,
                    object: nil,
                    userInfo: ["url": absolute.absoluteString]
                )
                return
            }
            NSWorkspace.shared.open(url)
        }
    }
}
