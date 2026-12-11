import SwiftUI

/// Account settings editor.
///
/// Uses flat `@State` fields + rounded-border `TextField`s (not bindings into a nested
/// `@State` struct inside a macOS `Form`). Nested `$settings.property` bindings inside
/// `Form` / `NavigationStack` sheets over `NavigationSplitView` often fail to take
/// keyboard focus on macOS, so typing appears ignored.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?

    @State private var displayName: String
    @State private var emailAddress: String
    @State private var username: String
    @State private var password: String = ""
    @State private var popHost: String
    @State private var popPortText: String
    @State private var popUseTLS: Bool
    @State private var smtpHost: String
    @State private var smtpPortText: String
    @State private var smtpUseTLS: Bool
    @State private var saveError: String?
    @State private var didLoadPassword = false

    var onSave: (AccountSettings, String) throws -> Void

    private enum Field: Hashable {
        case displayName, email, username, password
        case popHost, popPort, smtpHost, smtpPort
    }

    init(settings: AccountSettings, onSave: @escaping (AccountSettings, String) throws -> Void) {
        _displayName = State(initialValue: settings.displayName)
        _emailAddress = State(initialValue: settings.emailAddress)
        _username = State(initialValue: settings.username)
        _popHost = State(initialValue: settings.popHost)
        _popPortText = State(initialValue: String(settings.popPort))
        _popUseTLS = State(initialValue: settings.popUseTLS)
        _smtpHost = State(initialValue: settings.smtpHost)
        _smtpPortText = State(initialValue: String(settings.smtpPort))
        _smtpUseTLS = State(initialValue: settings.smtpUseTLS)
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    fieldGroup("Identity") {
                        labeledField("Display name", text: $displayName, focus: .displayName)
                        labeledField("Email address", text: $emailAddress, focus: .email)
                        labeledField("Username", text: $username, focus: .username)
                        labeledSecureField("Password (Keychain)", text: $password, focus: .password)
                    }

                    fieldGroup("POP3 (Receive)") {
                        labeledField("Host", text: $popHost, focus: .popHost)
                        labeledField("Port", text: $popPortText, focus: .popPort)
                        Toggle("Use TLS", isOn: $popUseTLS)
                            .toggleStyle(.checkbox)
                    }

                    fieldGroup("SMTP (Send)") {
                        labeledField("Host", text: $smtpHost, focus: .smtpHost)
                        labeledField("Port", text: $smtpPortText, focus: .smtpPort)
                        Toggle("Use TLS", isOn: $smtpUseTLS)
                            .toggleStyle(.checkbox)
                    }

                    if let saveError {
                        Text(saveError)
                            .foregroundStyle(.red)
                            .font(.callout)
                    }

                    Text("Password is stored in the macOS Keychain only. Host/user settings are saved under Application Support — never commit secrets.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560)
        .onAppear {
            if !didLoadPassword {
                didLoadPassword = true
                password = (try? KeychainStore.loadPassword()) ?? ""
            }
            // Defer focus so the sheet/window is key before we claim first responder.
            DispatchQueue.main.async {
                focusedField = .displayName
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Account Settings")
                .font(.headline)
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Save") { save() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private func fieldGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func labeledField(_ title: String, text: Binding<String>, focus: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: focus)
        }
    }

    private func labeledSecureField(_ title: String, text: Binding<String>, focus: Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            SecureField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: focus)
        }
    }

    private func save() {
        let popPort = Int(popPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let smtpPort = Int(smtpPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        guard popPort > 0, smtpPort > 0 else {
            saveError = "POP and SMTP ports must be positive numbers."
            return
        }

        let settings = AccountSettings(
            displayName: displayName,
            emailAddress: emailAddress.trimmingCharacters(in: .whitespacesAndNewlines),
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            popHost: popHost.trimmingCharacters(in: .whitespacesAndNewlines),
            popPort: popPort,
            popUseTLS: popUseTLS,
            smtpHost: smtpHost.trimmingCharacters(in: .whitespacesAndNewlines),
            smtpPort: smtpPort,
            smtpUseTLS: smtpUseTLS
        )

        do {
            try onSave(settings, password)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}
