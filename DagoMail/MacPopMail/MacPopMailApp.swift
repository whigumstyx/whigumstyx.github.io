import SwiftUI

@main
struct MacPopMailApp: App {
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
                .frame(minWidth: 900, minHeight: 560)
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Mailbox") {
                Button("Check Mail") {
                    Task { await mailService.checkMail() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
            CommandMenu("Folder") {
                ForEach(MailFolder.allCases) { folder in
                    Button {
                        store.selectedFolder = folder
                    } label: {
                        HStack {
                            Text(folder.rawValue)
                            if store.selectedFolder == folder {
                                Spacer(minLength: 12)
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
        }

        Settings {
            SettingsView(settings: store.account) { settings, password in
                try store.saveAccount(settings)
                if password.isEmpty {
                    try KeychainStore.deletePassword()
                } else {
                    try KeychainStore.savePassword(password)
                }
            }
            .frame(width: 580, height: 720)
        }
    }
}
