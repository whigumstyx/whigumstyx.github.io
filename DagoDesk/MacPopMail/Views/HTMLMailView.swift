import AppKit
import SwiftUI
import WebKit

/// Renders HTML email (including remote and inline data-URI images) in a WKWebView.
struct HTMLMailView: NSViewRepresentable {
    let html: String
    var fontFamilyCSS: String = #"-apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif"#
    var fontSize: Double = 15
    /// AppKit hiding keeps a covered mail page from compositing on every tab switch.
    var isActive: Bool = true

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> WebViewHost {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = MailHTMLWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsBackForwardNavigationGestures = false
        // Selection is cached for the right-click menu only — do not auto-open Map.
        let host = WebViewHost(webView: webView)
        host.setActive(isActive)
        return host
    }

    func updateNSView(_ host: WebViewHost, context: Context) {
        guard let webView = host.webView as? MailHTMLWebView else { return }
        host.setActive(isActive)
        // Prefer page zoom for size so inline HTML font-size styles still scale.
        let zoom = max(0.7, min(2.0, fontSize / 15.0))
        if abs(webView.pageZoom - zoom) > 0.01 {
            webView.pageZoom = zoom
        }
        // Compare the body directly so a redraw does not copy the whole HTML into a signature.
        guard context.coordinator.lastHTML != html
            || context.coordinator.lastFontFamilyCSS != fontFamilyCSS
            || context.coordinator.lastFontSize != fontSize else { return }
        context.coordinator.lastHTML = html
        context.coordinator.lastFontFamilyCSS = fontFamilyCSS
        context.coordinator.lastFontSize = fontSize
        webView.loadHTMLString(
            Self.wrappedDocument(html, fontFamilyCSS: fontFamilyCSS, fontSize: fontSize),
            baseURL: URL(string: "about:blank")
        )
        webView.pageZoom = zoom
    }

    static func wrappedDocument(_ html: String, fontFamilyCSS: String, fontSize: Double) -> String {
        // Override inline font-family on message markup (`*` + !important beats style="").
        // break-word wraps long lines without shrinking table cells to one letter.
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
            overflow-wrap: break-word;
          }
          html, body, body *:not(code):not(pre):not(tt):not(kbd):not(samp) {
            font-family: \(fontFamilyCSS) !important;
          }
          img, video { max-width: 100%; height: auto; }
          table { max-width: 100%; }
          pre { white-space: pre-wrap; overflow-wrap: break-word; }
          a { color: #0a84ff; }
          ::selection { background: #1a6bf2; color: #ffffff; border-radius: 4px; }
        </style>
        </head>
        <body>\(html)</body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastHTML: String?
        var lastFontFamilyCSS: String?
        var lastFontSize: Double?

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

        /// http(s) → DagoDesk Browser; maps → Map; mailto/tel/file → system.
        private static func openLink(_ url: URL) {
            DagoDeskLinkOpening.open(url)
        }
    }
}

/// WKWebView that caches text selection for the right-click Search / Map menu.
final class MailHTMLWebView: WKWebView {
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
        // Do not evaluate JavaScript here — it can throw during menu presentation.
        insertSelectionSearchMenus(into: menu)
    }

    private func insertSelectionSearchMenus(into menu: NSMenu) {
        let text = cachedSelection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let kind = MapSessionController.selectionKind(for: text) else { return }
        if menu.items.contains(where: {
            $0.action == #selector(searchCompanyWebsiteMenuAction(_:))
                || $0.action == #selector(findOnMapMenuAction(_:))
                || $0.action == #selector(openWebsiteMenuAction(_:))
                || $0.action == #selector(saveWebsiteMenuAction(_:))
        }) {
            return
        }

        func insert(_ item: NSMenuItem, at index: inout Int) {
            let at = max(0, min(index, menu.numberOfItems))
            menu.insertItem(item, at: at)
            index = at + 1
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
            insert(web, at: &insertAt)

            let map = NSMenuItem(
                title: kind == .phone ? "Find Address on Map" : "Show on Map",
                action: #selector(findOnMapMenuAction(_:)),
                keyEquivalent: ""
            )
            map.target = self
            map.representedObject = text
            insert(map, at: &insertAt)

        case .website:
            let open = NSMenuItem(
                title: "Open Website",
                action: #selector(openWebsiteMenuAction(_:)),
                keyEquivalent: ""
            )
            open.target = self
            open.representedObject = text
            insert(open, at: &insertAt)

            let save = NSMenuItem(
                title: "Save Website…",
                action: #selector(saveWebsiteMenuAction(_:)),
                keyEquivalent: ""
            )
            save.target = self
            save.representedObject = text
            insert(save, at: &insertAt)

            let map = NSMenuItem(
                title: "Find on Map",
                action: #selector(findOnMapMenuAction(_:)),
                keyEquivalent: ""
            )
            map.target = self
            map.representedObject = text
            insert(map, at: &insertAt)
        }

        insert(NSMenuItem.separator(), at: &insertAt)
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

    @objc private func saveWebsiteMenuAction(_ sender: NSMenuItem) {
        let text = (sender.representedObject as? String) ?? cachedSelection
        Task { @MainActor in
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let lower = trimmed.lowercased()
            let absolute = (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
                ? trimmed
                : "https://\(trimmed)"
            _ = await SavedWebsitesStore.shared.saveRemotePage(
                title: URL(string: absolute)?.host ?? "Website",
                urlString: absolute
            )
        }
    }

    private func reportSelectionSoon() {
        DispatchQueue.main.async { [weak self] in
            self?.evaluateJavaScript(
                "(function(){try{return String(window.getSelection().toString()||'').trim()}catch(e){return ''}})()"
            ) { [weak self] result, _ in
                guard let text = result as? String else { return }
                self?.cachedSelection = text.isEmpty ? "" : text
            }
        }
    }
}
