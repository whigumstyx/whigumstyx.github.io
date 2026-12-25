import AppKit
import Foundation
import WebKit

/// Browser privacy: caches, history, site data, and tracking-protection content rules.
@MainActor
enum BrowserPrivacy {
    private static let trackingProtectionKey = "dagomail.browser.trackingProtection"
    private static let contentRuleListIdentifier = "DagoMailTrackingProtection"

    /// Disk + memory HTTP caches used by the built-in Browser.
    static var cacheDataTypes: Set<String> {
        [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache
        ]
    }

    static var siteDataTypes: Set<String> {
        WKWebsiteDataStore.allWebsiteDataTypes()
    }

    /// Enhanced Tracking Protection — on by default.
    static var trackingProtectionEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: trackingProtectionKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: trackingProtectionKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: trackingProtectionKey)
        }
    }

    private static var compiledRuleList: WKContentRuleList?
    private static var compileTask: Task<WKContentRuleList?, Never>?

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
        BrowserSearchHistoryStore.shared.clearAll()
    }

    /// Clears cookies and stored website data for one host (and related records).
    static func clearCookiesAndSiteData(forHost host: String) async {
        let needle = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return }
        let store = WKWebsiteDataStore.default()
        let records: [WKWebsiteDataRecord] = await withCheckedContinuation { continuation in
            store.fetchDataRecords(ofTypes: siteDataTypes) { records in
                continuation.resume(returning: records)
            }
        }
        let matching = records.filter { record in
            let name = record.displayName.lowercased()
            return name == needle
                || name.hasSuffix(".\(needle)")
                || needle.hasSuffix(".\(name)")
        }
        guard !matching.isEmpty else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: siteDataTypes, for: matching) {
                continuation.resume()
            }
        }
    }

    /// Compiles (once) and returns the tracking-protection content rule list.
    @discardableResult
    static func ensureTrackingRuleList() async -> WKContentRuleList? {
        if let compiledRuleList { return compiledRuleList }
        if let compileTask {
            return await compileTask.value
        }
        let task = Task<WKContentRuleList?, Never> {
            await compileTrackingRules()
        }
        compileTask = task
        let list = await task.value
        compiledRuleList = list
        compileTask = nil
        return list
    }

    /// Apply currently compiled rules (no await). Safe when the list was prepared earlier.
    static func applyTrackingRulesSync(to configuration: WKWebViewConfiguration) {
        configuration.userContentController.removeAllContentRuleLists()
        guard trackingProtectionEnabled, let list = compiledRuleList else { return }
        configuration.userContentController.add(list)
    }

    /// Compile if needed, then apply or remove content rules on a configuration.
    static func configure(_ configuration: WKWebViewConfiguration) async {
        if trackingProtectionEnabled {
            _ = await ensureTrackingRuleList()
        }
        applyTrackingRulesSync(to: configuration)
    }

    /// Toggle tracking protection and refresh every open Browser tab.
    static func setTrackingProtectionEnabled(_ enabled: Bool) async {
        trackingProtectionEnabled = enabled
        if enabled {
            _ = await ensureTrackingRuleList()
        }
        await applyTrackingProtectionToOpenWebViews()
    }

    static func applyTrackingProtectionToOpenWebViews() async {
        if trackingProtectionEnabled {
            _ = await ensureTrackingRuleList()
        }
        for bridge in BrowserSessionController.shared.allBridges() {
            guard let webView = bridge.webView else { continue }
            applyTrackingRulesSync(to: webView.configuration)
            if webView.url != nil {
                webView.reload()
            }
        }
    }

    /// Menu / Settings entry point with a blocking confirmation. Returns whether the user cleared.
    @discardableResult
    static func confirmClearHistoryFromMenu() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Clear browsing history?"
        alert.informativeText = "Removes Back/Forward history, address autofill visits, and recent searches for every Browser tab. Open tabs and favorites stay. Cookies are kept."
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

    // MARK: - Content rules

    private static func compileTrackingRules() async -> WKContentRuleList? {
        // `default()` is optional on current SDKs (WKContentRuleListStore?).
        guard let store = WKContentRuleListStore.default() else {
            NSLog("DagoMail tracking rules: WKContentRuleListStore.default() unavailable")
            return nil
        }
        // Prefer a previously compiled list.
        if let existing = await withCheckedContinuation({ (continuation: CheckedContinuation<WKContentRuleList?, Never>) in
            store.lookUpContentRuleList(forIdentifier: contentRuleListIdentifier) { list, _ in
                continuation.resume(returning: list)
            }
        }) {
            return existing
        }

        let json = trackingProtectionRulesJSON
        return await withCheckedContinuation { continuation in
            store.compileContentRuleList(
                forIdentifier: contentRuleListIdentifier,
                encodedContentRuleList: json
            ) { list, error in
                if let error {
                    NSLog("DagoMail tracking rules compile failed: \(error.localizedDescription)")
                }
                continuation.resume(returning: list)
            }
        }
    }

    /// Compact first-party block list for common trackers / beacons (Safari content-blocker format).
    private static var trackingProtectionRulesJSON: String {
        let filters = [
            "doubleclick\\.net",
            "google-analytics\\.com",
            "googletagmanager\\.com",
            "googlesyndication\\.com",
            "googleadservices\\.com",
            "facebook\\.net",
            "facebook\\.com\\/tr",
            "connect\\.facebook\\.net",
            "scorecardresearch\\.com",
            "quantserve\\.com",
            "adservice\\.google\\.",
            "pagead2\\.googlesyndication\\.com",
            "hotjar\\.com",
            "mouseflow\\.com",
            "fullstory\\.com",
            "segment\\.io",
            "segment\\.com",
            "mixpanel\\.com",
            "amplitude\\.com",
            "newrelic\\.com",
            "nr-data\\.net",
            "sentry\\.io",
            "ads-twitter\\.com",
            "analytics\\.tiktok\\.com",
            "bat\\.bing\\.com",
            "ads\\.linkedin\\.com",
            "snap\\.licdn\\.com",
            "adnxs\\.com",
            "adsrvr\\.org",
            "taboola\\.com",
            "outbrain\\.com",
            "criteo\\.com",
            "pubmatic\\.com",
            "openx\\.net",
            "rubiconproject\\.com",
            "moatads\\.com",
            "amazon-adsystem\\.com",
            "adsafeprotected\\.com"
        ]
        let rules: [[String: Any]] = filters.map { filter in
            [
                "trigger": [
                    "url-filter": filter,
                    "resource-type": ["script", "image", "raw", "style-sheet", "media", "popup", "fetch"]
                ],
                "action": ["type": "block"]
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: []),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}
