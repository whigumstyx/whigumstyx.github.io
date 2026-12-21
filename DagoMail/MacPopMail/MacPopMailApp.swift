import AppKit
import SwiftUI

final class DagoMailAppDelegate: NSObject, NSApplicationDelegate {
    private var unreadBadgeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Safe here — NSApp is ready. Setting the icon in App.init() can crash launch.
        // Prefer AppIcon (transparent continuous corners). Avoid square opaque logos —
        // applicationIconImage is shown as-is without macOS re-masking the dock squircle.
        if let named = NSImage(named: "AppIcon"), named.isValid {
            NSApp.applicationIconImage = named
        } else if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
                  let icns = NSImage(contentsOf: url), icns.isValid {
            NSApp.applicationIconImage = icns
        } else if let named = NSImage(named: "DagoMailLogo"), named.isValid {
            NSApp.applicationIconImage = named
        }

        unreadBadgeObserver = NotificationCenter.default.addObserver(
            forName: .dagoMailUnreadInboxCountDidChange,
            object: nil,
            queue: .main
        ) { note in
            let count = note.userInfo?["unreadInbox"] as? Int ?? 0
            DockUnreadBadge.update(unreadInboxCount: count)
        }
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
    @NSApplicationDelegateAdaptor(DagoMailAppDelegate.self) private var appDelegate
    @StateObject private var store: MailStore
    @StateObject private var mailService: MailService

    init() {
        let store = MailStore()
        store.load()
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
                // All SwiftUI Link / openURL actions → DagoMail Browser (not Safari).
                .environment(\.openURL, OpenURLAction { url in
                    _ = DagoMailLinkOpening.open(url)
                    return .handled
                })
                .tint(AppearanceSettings.shared.accentColor)
                .frame(minWidth: 1100, minHeight: 600)
                .onAppear {
                    // Defer off the first frame so the window can open before contact seeding.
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
                .keyboardShortcut("r", modifiers: [.command, .shift])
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
            CommandGroup(after: .toolbar) {
                Button("Customize Toolbar…") {
                    MailToolbarActions.customize()
                }
            }
            DagoMailViewCommands(appearance: AppearanceSettings.shared)
            CommandMenu("Browser") {
                Button("Clear History…") {
                    BrowserPrivacy.confirmClearHistoryFromMenu()
                }
                Button("Clear Cache…") {
                    BrowserPrivacy.confirmClearCacheFromMenu()
                }
            }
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

/// View menu with a live theme-template Picker (static Button checkmarks never update in Commands).
private struct DagoMailViewCommands: Commands {
    @ObservedObject var appearance: AppearanceSettings

    var body: some Commands {
        CommandMenu("View") {
            Button("Customize Toolbar…") {
                MailToolbarActions.customize()
            }
            Divider()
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
