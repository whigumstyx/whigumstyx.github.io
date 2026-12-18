import Foundation

extension Notification.Name {
    /// Posted from the menu bar Send command; ContentView opens the composer.
    static let dagoMailSend = Notification.Name("com.whigumstyx.MacPopMail.send")
    /// Browser: clear back/forward navigation history (keeps open tabs / current pages).
    static let dagoMailClearBrowserHistory = Notification.Name("com.whigumstyx.MacPopMail.clearBrowserHistory")
    /// Browser: clear WKWebView HTTP disk/memory caches.
    static let dagoMailClearBrowserCache = Notification.Name("com.whigumstyx.MacPopMail.clearBrowserCache")
    /// Mailbox → Import Messages… (Apple Mail .eml/.emlx/.mbox and folders).
    static let dagoMailImportMail = Notification.Name("com.whigumstyx.MacPopMail.importMail")
    /// Open Settings (sheet). Optional `userInfo["tab"]` raw value selects a settings sidebar tab.
    static let dagoMailOpenSettingsTab = Notification.Name("com.whigumstyx.MacPopMail.openSettingsTab")
}
