import AppKit
import ObjectiveC
import SwiftUI
import WebKit

final class DagoDeskAppDelegate: NSObject, NSApplicationDelegate {
    private var unreadBadgeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Do not set NSApp.applicationIconImage — that bypasses macOS Dock/Finder
        // squircle masking and shows a raw square. The asset-catalog AppIcon is enough.
        DDTextHighlight.install()
        DDSearchClear.install()

        unreadBadgeObserver = NotificationCenter.default.addObserver(
            forName: .dagoMailUnreadInboxCountDidChange,
            object: nil,
            queue: .main
        ) { note in
            let count = note.userInfo?["unreadInbox"] as? Int ?? 0
            DockUnreadBadge.update(unreadInboxCount: count)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { OfficeQuitReview.shared.begin() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let unreadBadgeObserver {
            NotificationCenter.default.removeObserver(unreadBadgeObserver)
        }
    }
}

/// Red Dock badge with the unread Inbox count (same number as the Email top-tab badge).
enum DockUnreadBadge {
    static func update(unreadInboxCount: Int) {
        let tile = NSApp.dockTile
        tile.badgeLabel = unreadInboxCount > 0 ? "\(unreadInboxCount)" : nil
        tile.display()
    }
}

@main
struct MacPopMailApp: App {
    @NSApplicationDelegateAdaptor(DagoDeskAppDelegate.self) private var appDelegate
    @StateObject private var store: MailStore
    @StateObject private var mailService: MailService
    @ObservedObject private var browserFocus = BrowserWorkspaceFocus.shared

    init() {
        // AppKit waits about 2 seconds before showing a tooltip. Set a short hover
        // so toolbar buttons show their help text quickly.
        UserDefaults.standard.set(200, forKey: "NSInitialToolTipDelay")
        let store = MailStore()
        MailMessagesDrag.mailStore = store
        _store = StateObject(wrappedValue: store)
        _mailService = StateObject(wrappedValue: MailService(store: store))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(mailService)
                .environmentObject(AppearanceSettings.shared)
                .environmentObject(SignatureStore.shared)
                .environmentObject(SavedAddressStore.shared)
                .environmentObject(MailBlacklistStore.shared)
                .environmentObject(BrowserFavoritesStore.shared)
                .environmentObject(BrowserVisitHistoryStore.shared)
                .environmentObject(CalendarStore.shared)
                .environmentObject(SavedWebsitesStore.shared)
                .environmentObject(WebsiteWorkspaceStore.shared)
                // All SwiftUI Link / openURL actions → DagoDesk Browser (not Safari).
                .environment(\.openURL, OpenURLAction { url in
                    _ = DagoDeskLinkOpening.open(url)
                    return .handled
                })
                .tint(AppearanceSettings.shared.accentColor)
                .frame(minWidth: 720, minHeight: 480)
                .onAppear {
                    // Open the window first, then read the saved mailbox.
                    store.loadIfNeeded()
                    let messages = store.messages
                    DockUnreadBadge.update(unreadInboxCount: store.unreadInboxCount)
                    Task { @MainActor in
                        SavedAddressStore.shared.seedIfEmpty(from: messages)
                        SavedAddressStore.shared.backfillReceivedEmailOriginsIfNeeded(from: messages)
                    }
                }
                .onReceive(store.$messages) { _ in
                    DockUnreadBadge.update(unreadInboxCount: store.unreadInboxCount)
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Mailbox") {
                Button("Get New Mail") {
                    Task { await mailService.checkMail() }
                }
                .keyboardShortcut(browserFocus.isActive ? nil : KeyboardShortcut("r", modifiers: [.command, .shift]))
                Menu("Check for New Messages") {
                    GetMailMenuContent()
                }
                Button("Import Messages…") {
                    NotificationCenter.default.post(name: .dagoMailImportMail, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Import Calendar…") {
                    NotificationCenter.default.post(name: .dagoMailImportCalendar, object: nil)
                }
                Button("Send…") {
                    NotificationCenter.default.post(name: .dagoMailSend, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
            CommandMenu("Calendar") {
                Button("Import Calendar…") {
                    NotificationCenter.default.post(name: .dagoMailImportCalendar, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
            CommandMenu("Message") {
                Button("Send…") {
                    NotificationCenter.default.post(name: .dagoMailSend, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
            DagoDeskViewCommands(appearance: AppearanceSettings.shared)
            DagoDeskBrowserCommands(appearance: AppearanceSettings.shared)
            CommandMenu("Flag") {
                let hasSelection = store.selectedMessageID != nil
                FlagMenuContent(
                    current: store.selectedMessage?.flagColor,
                    onSet: { color in
                        guard let id = store.selectedMessageID else { return }
                        try? mailService.setFlag(id, color: color)
                    },
                    onToggle: {
                        guard let id = store.selectedMessageID else { return }
                        try? mailService.toggleFlag(id)
                    },
                    toggleKeyboardShortcut: true
                )
                .disabled(!hasSelection)
            }
        }

        // Free-floating compose windows: drag by title bar, resize from edges.
        WindowGroup("New Message", id: "compose", for: UUID.self) { $sessionID in
            ComposeWindowRoot(sessionID: $sessionID)
                .environmentObject(store)
                .environmentObject(mailService)
                .environmentObject(AppearanceSettings.shared)
                .environmentObject(SignatureStore.shared)
                .environmentObject(SavedAddressStore.shared)
                .environmentObject(MailBlacklistStore.shared)
                .environmentObject(BrowserFavoritesStore.shared)
                .environmentObject(BrowserVisitHistoryStore.shared)
                .tint(AppearanceSettings.shared.accentColor)
        } defaultValue: {
            UUID()
        }
        .defaultSize(width: 740, height: 640)
        .windowResizability(.contentMinSize)

        // Separate reader windows: double-click a mailbox row. Same UUID brings the
        // existing window forward instead of opening a duplicate.
        WindowGroup(id: "message-reader", for: UUID.self) { $messageID in
            MessageReaderWindowRoot(messageID: messageID)
                .environmentObject(store)
                .environmentObject(mailService)
                .environmentObject(AppearanceSettings.shared)
                .environmentObject(SignatureStore.shared)
                .environmentObject(SavedAddressStore.shared)
                .environmentObject(MailBlacklistStore.shared)
                .environmentObject(BrowserFavoritesStore.shared)
                .environmentObject(BrowserVisitHistoryStore.shared)
                .environmentObject(CalendarStore.shared)
                .environment(\.openURL, OpenURLAction { url in
                    _ = DagoDeskLinkOpening.open(url)
                    return .handled
                })
                .preferredColorScheme(AppearanceSettings.shared.preferredColorScheme)
                .tint(AppearanceSettings.shared.accentColor)
        }
        .defaultSize(width: 720, height: 640)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView(
                accounts: store.accounts,
                defaultAccountID: store.defaultAccountID,
                onSave: { settings, password in
                    try store.saveAccount(settings)
                    if password.isEmpty {
                        try KeychainStore.deletePassword(accountID: settings.id)
                    } else {
                        try KeychainStore.savePassword(password, accountID: settings.id)
                    }
                },
                onAddAccount: {
                    try store.addAccount()
                },
                onDeleteAccount: { id in
                    try store.deleteAccount(id)
                },
                onSetDefaultAccount: { id in
                    try store.setDefaultAccount(id)
                }
            )
            .environmentObject(AppearanceSettings.shared)
            .environmentObject(SignatureStore.shared)
            .environmentObject(SavedAddressStore.shared)
            .environmentObject(MailBlacklistStore.shared)
            .environmentObject(BrowserFavoritesStore.shared)
            .environmentObject(BrowserVisitHistoryStore.shared)
            .environmentObject(CalendarStore.shared)
            .environmentObject(SavedWebsitesStore.shared)
            .environmentObject(WebsiteWorkspaceStore.shared)
            // Must match SettingsView’s preferred size — a narrower fixed frame clips the split.
            .frame(width: SettingsView.preferredWidth, height: SettingsView.preferredHeight)
        }
    }
}

/// Browser menu with live font dropdowns for the URL, Favorites, and Tabs fields.
private struct DagoDeskBrowserCommands: Commands {
    @ObservedObject var appearance: AppearanceSettings
    @ObservedObject var browserFocus = BrowserWorkspaceFocus.shared

    var body: some Commands {
        CommandMenu("Browser") {
            BrowserReloadMenuContent(focus: browserFocus)
            Divider()
            BrowserFontMenuContent(appearance: appearance)
            Divider()
            Button("Clear History…") {
                BrowserPrivacy.confirmClearHistoryFromMenu()
            }
            Button("Clear Cache…") {
                BrowserPrivacy.confirmClearCacheFromMenu()
            }
            Divider()
            Button("Import Favorites…") {
                BrowserFavoritesImport.chooseAndImport()
            }
        }
    }
}

/// View menu with a live theme-template Picker (static Button checkmarks never update in Commands).
private struct DagoDeskViewCommands: Commands {
    @ObservedObject var appearance: AppearanceSettings

    var body: some Commands {
        CommandMenu("View") {
            Button("Refresh Reno Forecast") {
                Task { await RenoWeatherService.shared.refresh() }
            }
            Divider()
            Picker("Theme Template", selection: $appearance.themeTemplate) {
                ForEach(AppThemeTemplate.allCases) { theme in
                    Text(theme.rawValue).tag(theme)
                }
            }
            .pickerStyle(.inline)
        }
    }
}

/// Selected text is blue, the letters are white, and the highlight has rounded corners.
enum DDTextHighlight {
    static let blue = NSColor(calibratedRed: 0.10, green: 0.42, blue: 0.95, alpha: 1)
    private static var installed = false
    private static var styleScheduled = false
    private static var lastStyle = Date.distantPast
    private static var styledKey: UInt8 = 0

    static let webSelectionScript = """
    (function() {
      if (document.getElementById('dd-text-highlight')) { return; }
      var style = document.createElement('style');
      style.id = 'dd-text-highlight';
      style.textContent = '::selection{background:#1a6bf2;color:#ffffff;border-radius:4px;}';
      (document.head || document.documentElement).appendChild(style);
    })();
    """

    static func install() {
        guard !installed else { return }
        installed = true
        swizzleSelectionDrawing()
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { _ in
            scheduleStyle()
        }
        center.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: .main) { _ in
            scheduleStyle()
        }
        center.addObserver(forName: NSText.didBeginEditingNotification, object: nil, queue: .main) { note in
            if let textView = note.object as? NSTextView {
                style(textView)
            } else if let field = note.object as? NSControl,
                      let editor = field.currentEditor() as? NSTextView {
                style(editor)
            }
            scheduleStyle()
        }
        scheduleStyle()
    }

    static func prepare(_ configuration: WKWebViewConfiguration) {
        let script = WKUserScript(source: webSelectionScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        configuration.userContentController.addUserScript(script)
    }

    private static func scheduleStyle() {
        guard !styleScheduled else { return }
        guard Date().timeIntervalSince(lastStyle) > 0.3 else { return }
        styleScheduled = true
        DispatchQueue.main.async {
            styleScheduled = false
            lastStyle = Date()
            for window in NSApp.windows {
                style(window.contentView)
            }
        }
    }

    private static func style(_ view: NSView?) {
        guard let view else { return }
        if let textView = view as? NSTextView {
            style(textView)
        }
        if let field = view as? NSTextField, let editor = field.currentEditor() as? NSTextView {
            style(editor)
        }
        for child in view.subviews {
            style(child)
        }
    }

    private static func style(_ textView: NSTextView) {
        if objc_getAssociatedObject(textView, &styledKey) != nil { return }
        textView.selectedTextAttributes = [
            .backgroundColor: blue,
            .foregroundColor: NSColor.white
        ]
        objc_setAssociatedObject(textView, &styledKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func swizzleSelectionDrawing() {
        let original = #selector(NSLayoutManager.fillBackgroundRectArray(_:count:forCharacterRange:color:))
        let replacement = #selector(NSLayoutManager.dd_fillBackgroundRectArray(_:count:forCharacterRange:color:))
        guard let originalMethod = class_getInstanceMethod(NSLayoutManager.self, original),
              let replacementMethod = class_getInstanceMethod(NSLayoutManager.self, replacement) else { return }
        method_exchangeImplementations(originalMethod, replacementMethod)
    }
}

extension NSLayoutManager {
    /// Draws text highlight rectangles with rounded corners.
    @objc func dd_fillBackgroundRectArray(
        _ rectArray: UnsafePointer<NSRect>,
        count rectCount: Int,
        forCharacterRange charRange: NSRange,
        color: NSColor
    ) {
        color.setFill()
        for index in 0..<rectCount {
            let rect = rectArray[index].insetBy(dx: -1, dy: 0)
            let radius = min(4, max(rect.height / 2, 0))
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
    }
}
