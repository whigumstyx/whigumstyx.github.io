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

    func makeNSView(context: Context) -> MailHTMLWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = MailHTMLWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = false
        webView.onSelectionEnded = { [weak coordinator = context.coordinator] text in
            coordinator?.handlePossibleAddressSelection(text)
        }
        return webView
    }

    func updateNSView(_ webView: MailHTMLWebView, context: Context) {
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
        /// Avoid re-opening the same selection while the user adjusts it.
        private var lastOpenedSelection = ""

        func handlePossibleAddressSelection(_ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard MapSessionController.looksLikePostalAddress(trimmed) else { return }
            let normalized = MapSessionController.normalizedQuery(trimmed)
            guard normalized != lastOpenedSelection else { return }
            lastOpenedSelection = normalized
            Task { @MainActor in
                MapSessionController.shared.revealAddress(normalized)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url {
                Self.openLink(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        /// http(s) / other browseable schemes → DagoMail Browser; maps URLs → Map tab; mail/tel stay with the system.
        private static func openLink(_ url: URL) {
            let scheme = (url.scheme ?? "").lowercased()
            if scheme == "mailto" || scheme == "tel" || scheme == "sms" {
                NSWorkspace.shared.open(url)
                return
            }
            if let mapQuery = MapSessionController.addressQuery(fromMapURL: url) {
                Task { @MainActor in
                    MapSessionController.shared.revealAddress(mapQuery)
                }
                return
            }
            if scheme == "maps" {
                if let q = MapSessionController.addressQuery(fromMapURL: url) {
                    Task { @MainActor in
                        MapSessionController.shared.revealAddress(q)
                    }
                }
                return
            }
            if scheme == "http" || scheme == "https" || scheme.isEmpty {
                var absolute = url
                if scheme.isEmpty, let https = URL(string: "https://\(url.absoluteString)") {
                    absolute = https
                }
                if let mapQuery = MapSessionController.addressQuery(fromMapURL: absolute) {
                    Task { @MainActor in
                        MapSessionController.shared.revealAddress(mapQuery)
                    }
                    return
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

/// WKWebView that reports text selection after mouse-up / key-up so postal addresses can open the Map tab.
final class MailHTMLWebView: WKWebView {
    var onSelectionEnded: ((String) -> Void)?
    /// Last non-empty selection (used by the context menu; JS read is async).
    private var cachedSelection = ""

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        reportSelectionSoon()
    }

    override func keyUp(with event: NSEvent) {
        super.keyUp(with: event)
        if event.modifierFlags.contains(.shift)
            || event.keyCode == 123 || event.keyCode == 124
            || event.keyCode == 125 || event.keyCode == 126 {
            reportSelectionSoon()
        }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        insertSelectionSearchMenus(into: menu)
    }

    private func insertSelectionSearchMenus(into menu: NSMenu) {
        let text = cachedSelection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let kind = MapSessionController.selectionKind(for: text) else { return }
        if menu.items.contains(where: {
            $0.action == #selector(searchCompanyWebsiteMenuAction(_:))
                || $0.action == #selector(findOnMapMenuAction(_:))
                || $0.action == #selector(openWebsiteMenuAction(_:))
        }) {
            return
        }

        var insertAt = 0
        switch kind {
        case .address, .phone:
            let web = NSMenuItem(
                title: "Search for Company Website",
                action: #selector(searchCompanyWebsiteMenuAction(_:)),
                keyEquivalent: ""
            )
            web.target = self
            web.representedObject = text
            menu.insertItem(web, at: insertAt)
            insertAt += 1

            let map = NSMenuItem(
                title: kind == .phone ? "Find Address on Map" : "Show on Map",
                action: #selector(findOnMapMenuAction(_:)),
                keyEquivalent: ""
            )
            map.target = self
            map.representedObject = text
            menu.insertItem(map, at: insertAt)
            insertAt += 1

        case .website:
            let open = NSMenuItem(
                title: "Open Website",
                action: #selector(openWebsiteMenuAction(_:)),
                keyEquivalent: ""
            )
            open.target = self
            open.representedObject = text
            menu.insertItem(open, at: insertAt)
            insertAt += 1

            let map = NSMenuItem(
                title: "Find on Map",
                action: #selector(findOnMapMenuAction(_:)),
                keyEquivalent: ""
            )
            map.target = self
            map.representedObject = text
            menu.insertItem(map, at: insertAt)
            insertAt += 1
        }

        menu.insertItem(.separator(), at: insertAt)
    }

    @objc private func searchCompanyWebsiteMenuAction(_ sender: NSMenuItem) {
        let text = (sender.representedObject as? String) ?? cachedSelection
        Task { @MainActor in
            MapSessionController.shared.searchForCompanyWebsite(text)
        }
    }

    @objc private func findOnMapMenuAction(_ sender: NSMenuItem) {
        let text = (sender.representedObject as? String) ?? cachedSelection
        Task { @MainActor in
            MapSessionController.shared.findOnMap(text)
        }
    }

    @objc private func openWebsiteMenuAction(_ sender: NSMenuItem) {
        let text = (sender.representedObject as? String) ?? cachedSelection
        Task { @MainActor in
            MapSessionController.shared.openWebsiteSelection(text)
        }
    }

    private func reportSelectionSoon() {
        DispatchQueue.main.async { [weak self] in
            self?.evaluateJavaScript(
                "(function(){try{return String(window.getSelection().toString()||'').trim()}catch(e){return ''}})()"
            ) { [weak self] result, _ in
                guard let text = result as? String else { return }
                if !text.isEmpty {
                    self?.cachedSelection = text
                    self?.onSelectionEnded?(text)
                } else {
                    self?.cachedSelection = ""
                }
            }
        }
    }
}
