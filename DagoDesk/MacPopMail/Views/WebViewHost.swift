import AppKit
import WebKit

/// Holds a web view and attaches it only while its page is shown.
/// An attached web view keeps WebKit's display link running even while it is hidden or covered,
/// and resizing a hidden attached web view wakes the app many times a second.
class WebViewHost: NSView {
    let webView: WKWebView
    private(set) var isActive = false

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        webView.autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) {
        nil
    }

    func setActive(_ active: Bool) {
        isActive = active
        if active {
            if webView.superview !== self {
                webView.frame = bounds
                addSubview(webView)
            }
        } else if webView.superview === self {
            webView.removeFromSuperview()
        }
    }

    override func layout() {
        super.layout()
        if webView.superview === self {
            webView.frame = bounds
        }
    }
}
