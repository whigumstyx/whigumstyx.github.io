import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var settings: AccountSettings
    @State private var password: String = ""
    @State private var saveError: String?
    @State private var didLoadPassword = false

    var onSave: (AccountSettings, String) throws -> Void

    init(settings: AccountSettings, onSave: @escaping (AccountSettings, String) throws -> Void) {
        _settings = State(initialValue: settings)
        self.onSave = onSave
    }

    var body: some View {
        Form {
            Section("Identity") {
                TextField("Display name", text: $settings.displayName)
                TextField("Email address", text: $settings.emailAddress)
                    .textContentType(.username)
                TextField("Username", text: $settings.username)
                    .textContentType(.username)
                SecureField("Password (Keychain)", text: $password)
                    .textContentType(.password)
            }

            Section("POP3 (Receive)") {
                TextField("Host", text: $settings.popHost)
                TextField("Port", value: $settings.popPort, format: .number)
                Toggle("Use TLS", isOn: $settings.popUseTLS)
            }

            Section("SMTP (Send)") {
                TextField("Host", text: $settings.smtpHost)
                TextField("Port", value: $settings.smtpPort, format: .number)
                Toggle("Use TLS", isOn: $settings.smtpUseTLS)
            }

            if let saveError {
                Section {
                    Text(saveError)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Text("Password is stored in the macOS Keychain only. Account host/user settings are saved under Application Support. Nothing secret is written into this project.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .padding()
        .frame(minWidth: 480, minHeight: 520)
        .navigationTitle("Account Settings")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .onAppear {
            guard !didLoadPassword else { return }
            didLoadPassword = true
            password = (try? KeychainStore.loadPassword()) ?? ""
        }
    }

    private func save() {
        do {
            try onSave(settings, password)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
