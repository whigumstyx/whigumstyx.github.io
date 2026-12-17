import AppKit
import Foundation
import WebKit

/// Clears Browser WKWebView HTTP caches and navigation history.
@MainActor
enum BrowserPrivacy {
    /// Disk + memory HTTP caches used by the built-in Browser.
    static var cacheDataTypes: Set<String> {
        [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache
        ]
    }

    static func clearCaches() async {
        let store = WKWebsiteDataStore.default()
        let types = cacheDataTypes
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }

    static func clearNavigationHistory() {
        BrowserSessionController.shared.clearNavigationHistory()
        BrowserVisitHistoryStore.shared.clearAll()
    }

    /// Menu / Settings entry point with a blocking confirmation. Returns whether the user cleared.
    @discardableResult
    static func confirmClearHistoryFromMenu() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Clear browsing history?"
        alert.informativeText = "Removes Back/Forward history and address autofill visits for every Browser tab. Open tabs and favorites stay. Cookies are kept."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        clearNavigationHistory()
        NotificationCenter.default.post(name: .dagoMailClearBrowserHistory, object: "done")
        return true
    }

    /// Menu / Settings entry point with a blocking confirmation. Returns whether the user confirmed.
    @discardableResult
    static func confirmClearCacheFromMenu() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Clear browser cache?"
        alert.informativeText = "Clears temporary website files (disk and memory cache). Open tabs and favorites stay."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear Cache")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        Task { @MainActor in
            await clearCaches()
            NotificationCenter.default.post(name: .dagoMailClearBrowserCache, object: "done")
        }
        return true
    }

    static func requestClearHistory() {
        NotificationCenter.default.post(name: .dagoMailClearBrowserHistory, object: nil)
    }

    static func requestClearCache() {
        NotificationCenter.default.post(name: .dagoMailClearBrowserCache, object: nil)
    }
}
