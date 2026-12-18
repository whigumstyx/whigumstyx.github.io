import AppKit
import SwiftUI

final class DagoMailAppDelegate: NSObject, NSApplicationDelegate {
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
                .tint(AppearanceSettings.shared.accentColor)
                .frame(minWidth: 1100, minHeight: 600)
                .onAppear {
                    SavedAddressStore.shared.seedIfEmpty(from: store.messages)
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Mailbox") {
                Button("Get New Mail") {
                    Task { await mailService.checkMail() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Import Messages…") {
                    NotificationCenter.default.post(name: .dagoMailImportMail, object: nil)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Send…") {
                    NotificationCenter.default.post(name: .dagoMailSend, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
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
            CommandMenu("View") {
                Button("Customize Toolbar…") {
                    MailToolbarActions.customize()
                }
                Divider()
                Button("Refresh Reno Forecast") {
                    Task { await RenoWeatherService.shared.refresh() }
                }
                Divider()
                ForEach(AppThemeTemplate.allCases) { theme in
                    Button {
                        AppearanceSettings.shared.themeTemplate = theme
                    } label: {
                        HStack {
                            Text(theme.rawValue)
                            if AppearanceSettings.shared.themeTemplate == theme {
                                Spacer(minLength: 12)
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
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
                let current = store.selectedMessage?.flagColor
                ForEach(MessageFlagColor.allCases) { color in
                    Button {
                        guard let id = store.selectedMessageID else { return }
                        try? mailService.setFlag(id, color: color)
                    } label: {
                        HStack {
                            Image(nsImage: color.menuFlagImage)
                            Text(color.title)
                            if current == color {
                                Spacer(minLength: 12)
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .disabled(!hasSelection)
                }
                Divider()
                Button("Clear Flag") {
                    guard let id = store.selectedMessageID else { return }
                    try? mailService.setFlag(id, color: nil)
                }
                .disabled(!hasSelection || store.selectedMessage?.flagColor == nil)
                Button("Toggle Flag") {
                    guard let id = store.selectedMessageID else { return }
                    try? mailService.toggleFlag(id)
                }
                .disabled(!hasSelection)
                .keyboardShortcut("l", modifiers: [.command, .shift])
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
            SettingsView(settings: store.account) { settings, password in
                try store.saveAccount(settings)
                if password.isEmpty {
                    try KeychainStore.deletePassword()
                } else {
                    try KeychainStore.savePassword(password)
                }
            }
            .environmentObject(AppearanceSettings.shared)
            .environmentObject(SignatureStore.shared)
            .environmentObject(SavedAddressStore.shared)
            .environmentObject(MailBlacklistStore.shared)
            .environmentObject(BrowserFavoritesStore.shared)
            .environmentObject(BrowserVisitHistoryStore.shared)
            .frame(width: 600, height: 860)
        }
    }
}
