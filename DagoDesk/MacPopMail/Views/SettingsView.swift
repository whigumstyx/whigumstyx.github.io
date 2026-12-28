import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Account settings editor (flat @State fields for reliable macOS text input).
struct SettingsView: View {
    /// Preferred sheet / Settings-window size. Keep wide enough for the sidebar + detail split.
    static let preferredWidth: CGFloat = 820
    static let preferredHeight: CGFloat = 700

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var signatures: SignatureStore
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @EnvironmentObject private var blacklist: MailBlacklistStore
    @EnvironmentObject private var browserFavorites: BrowserFavoritesStore
    @EnvironmentObject private var savedWebsites: SavedWebsitesStore
    @EnvironmentObject private var calendarStore: CalendarStore
    @FocusState private var focusedField: Field?
    @State private var selectedSignatureID: UUID?
    @State private var newAddressText = ""
    @State private var newContactName = ""
    @State private var editingContactID: UUID?
    @State private var editingDraft = ContactInfoDraft.blank()
    @State private var blacklistKind: BlacklistEntryKind = .email
    @State private var newBlacklistText = ""
    @State private var addressError: String?
    @State private var blacklistError: String?
    @State private var showBrowserFavoritesManager = false
    @State private var browserPrivacyNote: String?
    @State private var photoEditSession: ContactPhotoEditSession?
    @State private var photoDropTargetID: UUID?
    @State private var selectedSettingsTab: SettingsTab = .appearance
    @State private var newCalendarName = ""
    @State private var newCalendarColorRGB: UInt32 = MessageFlagColor.blue.packedRGB
    @State private var calendarError: String?
    @State private var giphyAPIKey = ""
    @State private var giphyKeyNote: String?
    @State private var newSavedWebsiteCategoryName = ""
    @State private var renamingSavedWebsiteCategoryID: UUID?
    @State private var renamingSavedWebsiteCategoryText = ""

    /// Optional initial sidebar tab (e.g. `"calendars"` from the calendar sidebar link).
    var initialTabRaw: String? = nil
    /// Account to edit when Settings opens from a sidebar account double-click.
    var initialAccountID: UUID? = nil

    @State private var accountList: [AccountSettings]
    @State private var defaultAccountID: UUID?
    @State private var editingAccountID: UUID
    @State private var displayName: String
    @State private var emailAddress: String
    @State private var username: String
    @State private var password: String = ""
    @State private var authMethod: MailAuthMethod
    @State private var microsoftClientId: String
    @State private var microsoftTenant: String
    @State private var microsoftSignedIn = false
    @State private var microsoftBusy = false
    @State private var yahooClientId: String
    @State private var yahooClientSecret: String = ""
    @State private var yahooSignedIn = false
    @State private var yahooBusy = false
    @State private var receiveProtocol: MailReceiveProtocol
    @State private var popHost: String
    @State private var popPortText: String
    @State private var popSecurity: MailSocketSecurity
    @State private var imapHost: String
    @State private var imapPortText: String
    @State private var imapSecurity: MailSocketSecurity
    @State private var smtpHost: String
    @State private var smtpPortText: String
    @State private var smtpSecurity: MailSocketSecurity
    @State private var saveError: String?
    @State private var statusNote: String?
    @State private var didLoadSecrets = false
    /// Window that hosts this Settings view, so Close can shut the Settings window.
    @State private var hostWindow: NSWindow?

    var onSave: (AccountSettings, String) throws -> Void
    var onAddAccount: () throws -> AccountSettings
    var onDeleteAccount: (UUID) throws -> Void
    var onSetDefaultAccount: (UUID) throws -> Void

    private enum Field: Hashable {
        case displayName, email, username, password
        case clientId, tenant
        case yahooClientId, yahooClientSecret
        case popHost, popPort, imapHost, imapPort, smtpHost, smtpPort
    }

    private enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
        case appearance
        case signatures
        case addressBook
        case blocked
        case calendars
        case browser
        case savedWebsites
        case accounts
        case signIn
        case microsoft
        case yahoo
        case identity
        case receive
        case smtp

        var id: String { rawValue }

        var title: String {
            switch self {
            case .appearance: return "DagoDesk display"
            case .signatures: return "Email signatures"
            case .addressBook: return "Address book"
            case .blocked: return "Blocked senders"
            case .calendars: return "Calendars"
            case .browser: return "Browser"
            case .savedWebsites: return "Saved websites"
            case .accounts: return "Accounts"
            case .signIn: return "Sign-in method"
            case .microsoft: return "Microsoft / Azure app"
            case .yahoo: return "Yahoo Mail"
            case .identity: return "Identity"
            case .receive: return "Receive mail"
            case .smtp: return "SMTP (Send)"
            }
        }

        var systemImage: String {
            switch self {
            case .appearance: return "textformat.size"
            case .signatures: return "signature"
            case .addressBook: return "person.crop.circle"
            case .blocked: return "hand.raised"
            case .calendars: return "calendar"
            case .browser: return "globe"
            case .savedWebsites: return "folder"
            case .accounts: return "person.2"
            case .signIn: return "person.badge.key"
            case .microsoft: return "m.circle"
            case .yahoo: return "y.circle"
            case .identity: return "person.text.rectangle"
            case .receive: return "tray.and.arrow.down"
            case .smtp: return "paperplane"
            }
        }

        static func tabs(for authMethod: MailAuthMethod) -> [SettingsTab] {
            var tabs: [SettingsTab] = [
                .appearance, .signatures, .addressBook, .blocked, .calendars, .browser,
                .savedWebsites, .accounts, .signIn
            ]
            switch authMethod {
            case .microsoft:
                tabs.append(.microsoft)
            case .yahoo:
                tabs.append(.yahoo)
            case .password:
                tabs.append(contentsOf: [.identity, .receive, .smtp])
            }
            return tabs
        }
    }

    init(
        accounts: [AccountSettings],
        defaultAccountID: UUID?,
        onSave: @escaping (AccountSettings, String) throws -> Void,
        onAddAccount: @escaping () throws -> AccountSettings,
        onDeleteAccount: @escaping (UUID) throws -> Void,
        onSetDefaultAccount: @escaping (UUID) throws -> Void,
        initialTabRaw: String? = nil,
        initialAccountID: UUID? = nil
    ) {
        let list = accounts.isEmpty ? [AccountSettings.makeEmpty()] : accounts
        let preferredID = defaultAccountID.flatMap { id in list.contains(where: { $0.id == id }) ? id : nil }
            ?? list.first!.id
        let editingID = initialAccountID.flatMap { id in list.contains(where: { $0.id == id }) ? id : nil }
            ?? preferredID
        let selected = list.first(where: { $0.id == editingID }) ?? list[0]
        _accountList = State(initialValue: list)
        _defaultAccountID = State(initialValue: preferredID)
        _editingAccountID = State(initialValue: selected.id)
        _displayName = State(initialValue: selected.displayName)
        _emailAddress = State(initialValue: selected.emailAddress)
        _username = State(initialValue: selected.username)
        _authMethod = State(initialValue: selected.authMethod)
        _microsoftClientId = State(initialValue: selected.microsoftClientId)
        _microsoftTenant = State(initialValue: selected.microsoftTenant)
        _yahooClientId = State(initialValue: selected.yahooClientId)
        _receiveProtocol = State(initialValue: selected.receiveProtocol)
        _popHost = State(initialValue: selected.popHost)
        _popPortText = State(initialValue: String(selected.popPort))
        _popSecurity = State(initialValue: selected.popSecurity)
        _imapHost = State(initialValue: selected.imapHost)
        _imapPortText = State(initialValue: String(selected.imapPort))
        _imapSecurity = State(initialValue: selected.imapSecurity)
        _smtpHost = State(initialValue: selected.smtpHost)
        _smtpPortText = State(initialValue: String(selected.smtpPort))
        _smtpSecurity = State(initialValue: selected.smtpSecurity)
        self.onSave = onSave
        self.onAddAccount = onAddAccount
        self.onDeleteAccount = onDeleteAccount
        self.onSetDefaultAccount = onSetDefaultAccount
        self.initialTabRaw = initialTabRaw
        self.initialAccountID = initialAccountID
    }

    /// Convenience for single-account call sites during transition.
    init(
        settings: AccountSettings,
        onSave: @escaping (AccountSettings, String) throws -> Void,
        initialTabRaw: String? = nil
    ) {
        self.init(
            accounts: [settings],
            defaultAccountID: settings.id,
            onSave: onSave,
            onAddAccount: { AccountSettings.makeEmpty() },
            onDeleteAccount: { _ in },
            onSetDefaultAccount: { _ in },
            initialTabRaw: initialTabRaw
        )
    }

    private var availableSettingsTabs: [SettingsTab] {
        SettingsTab.tabs(for: authMethod)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().lineShadow()
            HStack(spacing: 0) {
                settingsTabList
                    .frame(width: 196)
                    .frame(maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor))

                Divider().lineShadow(.right)

                VStack(spacing: 0) {
                    ScrollView {
                        settingsTabContent
                            .padding(20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if showsAccountFooter {
                        Divider().lineShadow()
                        settingsAccountFooter
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .windowBackgroundColor))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Explicit size so the macOS Settings scene / sheet cannot shrink below the split.
        .frame(
            minWidth: Self.preferredWidth,
            idealWidth: Self.preferredWidth,
            maxWidth: .infinity,
            minHeight: Self.preferredHeight,
            idealHeight: Self.preferredHeight,
            maxHeight: .infinity
        )
        .background(SettingsHostWindowReader { hostWindow = $0 })
        .onAppear {
            if !didLoadSecrets {
                didLoadSecrets = true
                loadSecretsForEditingAccount()
            }
            if selectedSignatureID == nil {
                selectedSignatureID = signatures.defaultSignatureID ?? signatures.signatures.first?.id
            }
            applyInitialSettingsTabIfNeeded()
            ensureValidSettingsTab()
            DispatchQueue.main.async {
                switch authMethod {
                case .microsoft: focusedField = .clientId
                case .yahoo: focusedField = .yahooClientId
                case .password: focusedField = .displayName
                }
            }
        }
        .onChange(of: authMethod) { _, newValue in
            if newValue == .yahoo {
                applyYahooMailDefaults(preserveIdentity: true)
            }
            ensureValidSettingsTab()
        }
        .onChange(of: initialTabRaw) { _, _ in
            applyInitialSettingsTabIfNeeded()
        }
    }

    private func applyInitialSettingsTabIfNeeded() {
        guard let raw = initialTabRaw,
              let tab = SettingsTab(rawValue: raw),
              availableSettingsTabs.contains(tab) else { return }
        selectedSettingsTab = tab
    }

    private var showsAccountFooter: Bool {
        switch selectedSettingsTab {
        case .accounts, .signIn, .microsoft, .yahoo, .identity, .receive, .smtp:
            return true
        default:
            return saveError != nil || statusNote != nil
        }
    }

    private var settingsTabList: some View {
        List(selection: $selectedSettingsTab) {
            ForEach(availableSettingsTabs) { tab in
                Label {
                    Text(tab.title)
                } icon: {
                    Image(systemName: tab.systemImage)
                        .foregroundStyle(appearance.mailboxIconColor)
                }
                .tag(tab)
            }
        }
        .listStyle(.sidebar)
        .listItemTint(appearance.mailboxIconColor)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var settingsTabContent: some View {
        switch selectedSettingsTab {
        case .appearance:
            appearanceSection
        case .signatures:
            signaturesSection
        case .addressBook:
            savedAddressesSection
        case .blocked:
            blacklistSection
        case .calendars:
            calendarsSection
        case .browser:
            browserFavoritesSection
        case .savedWebsites:
            savedWebsitesSection
        case .accounts:
            accountsSection
        case .signIn:
            signInMethodSection
        case .microsoft:
            microsoftSection
        case .yahoo:
            yahooSection
        case .identity:
            passwordIdentitySection
        case .receive:
            passwordReceiveSection
        case .smtp:
            passwordSMTPSection
        }
    }

    @ViewBuilder
    private var accountsSection: some View {
        fieldGroup("Accounts") {
            Text("Get Mail checks every configured account and shows all messages together. Pick which account new messages send from below.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(accountList) { account in
                HStack(spacing: 10) {
                    Button {
                        selectAccount(account.id)
                    } label: {
                        HStack {
                            Image(systemName: editingAccountID == account.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(editingAccountID == account.id ? Color.accentColor : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.listLabel)
                                    .font(.body)
                                if defaultAccountID == account.id {
                                    Text("Default for new mail")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if defaultAccountID != account.id {
                        Button("Default") {
                            do {
                                try onSetDefaultAccount(account.id)
                                defaultAccountID = account.id
                                statusNote = "New mail will send from \(account.listLabel)."
                                saveError = nil
                            } catch {
                                saveError = error.localizedDescription
                            }
                        }
                        .controlSize(.small)
                    }

                    Button(role: .destructive) {
                        deleteAccount(account.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .controlSize(.small)
                    .disabled(accountList.count <= 1)
                    .help(accountList.count <= 1 ? "Keep at least one account" : "Remove account")
                }
                .padding(.vertical, 4)
            }

            HStack {
                Button("Add account") {
                    addAccount()
                }
                Spacer()
                Text("\(accountList.count) account\(accountList.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var settingsAccountFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let saveError {
                Text(saveError)
                    .foregroundStyle(.red)
                    .font(.callout)
            }
            if let statusNote {
                Text(statusNote)
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
            Text("Secrets stay in the macOS Keychain. Never commit passwords or tokens.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ensureValidSettingsTab() {
        let tabs = availableSettingsTabs
        if !tabs.contains(selectedSettingsTab) {
            selectedSettingsTab = tabs.contains(.signIn) ? .signIn : (tabs.first ?? .appearance)
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        fieldGroup("Theme") {
            Picker("Theme template", selection: $appearance.themeTemplate) {
                ForEach(AppThemeTemplate.allCases) { theme in
                    Text(theme.rawValue).tag(theme)
                }
            }
            .pickerStyle(.segmented)

            Text(appearance.themeTemplate.settingsBlurb)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Look-and-feel for DagoDesk: theme colors, fonts, and sizes. The mailbox sidebar Fonts panel edits the same values, including the DagoDesk wordmark. Top tab icons use the Inbox icon color.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        fieldGroup("Fonts") {
            displayFontPicker(
                title: "DagoDesk text",
                help: "The large flag-colored DagoDesk wordmark above the mailbox folders. Dag is green, o is white, and Desk is red.",
                family: $appearance.brandFontName,
                size: $appearance.brandFontSize,
                sizes: AppearanceSettings.brandSizes,
                preview: "DagoDesk",
                previewFont: appearance.brandFont
            )

            displayFontPicker(
                title: "Top tabs",
                help: "Email / Address Book / Calendar / Browser / Calculator / Map labels in the top chrome.",
                family: $appearance.workspaceTabFontName,
                size: $appearance.workspaceTabFontSize,
                sizes: AppearanceSettings.workspaceTabSizes,
                preview: "Email",
                previewFont: appearance.workspaceTabFont
            )

            displayFontPicker(
                title: "Mailbox",
                help: "Folder list, message list, and other mailbox UI.",
                family: $appearance.uiFontName,
                size: $appearance.uiFontSize,
                sizes: AppearanceSettings.uiSizes,
                preview: "Inbox",
                previewFont: appearance.uiFont
            )

            displayFontPicker(
                title: "Header",
                help: "Subject / From / To / Date above the message body.",
                family: $appearance.headerFontName,
                size: $appearance.headerFontSize,
                sizes: AppearanceSettings.headerSizes,
                preview: "Subject",
                previewFont: appearance.headerFont
            )

            displayFontPicker(
                title: "Reading",
                help: "Message body in the reading pane.",
                family: $appearance.bodyFontName,
                size: $appearance.bodyFontSize,
                sizes: AppearanceSettings.bodySizes,
                preview: "The quick brown fox",
                previewFont: appearance.bodyFont
            )

            displayFontPicker(
                title: "Right sidebars",
                help: "Weather, Games, and Messages, plus the Browser Saved websites column. The same control is at the bottom of those sidebars.",
                family: $appearance.rightSidebarFontName,
                size: $appearance.rightSidebarFontSize,
                sizes: AppearanceSettings.rightSidebarSizes,
                preview: "Messages",
                previewFont: appearance.rightSidebarFont()
            )

            VStack(alignment: .leading, spacing: 8) {
                Text("Calendar selected date")
                    .font(appearance.fontControlHeaderFont)
                    .foregroundStyle(.secondary)

                Text("Chrome date under Calendar (e.g. Friday, December 25, 2026). Also under Calendar → Fonts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Picker("Selected date family", selection: $appearance.calendarSelectedDateFontName) {
                    ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                Picker("Selected date size", selection: $appearance.calendarSelectedDateFontSize) {
                    ForEach(AppearanceSettings.calendarSelectedDateSizes, id: \.self) { value in
                        Text("\(Int(value)) pt").tag(value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                HStack(spacing: 8) {
                    Text("Color")
                        .font(appearance.fontControlHeaderFont)
                        .foregroundStyle(.secondary)
                    ColorPicker(
                        "",
                        selection: Binding(
                            get: { appearance.calendarSelectedDateColor },
                            set: { appearance.setCalendarSelectedDateColor($0) }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    .frame(maxWidth: 44)
                    Text("Friday, December 25, 2026")
                        .font(appearance.calendarSelectedDateFont)
                        .foregroundStyle(appearance.calendarSelectedDateColor)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }

        fieldGroup("Compose · Giphy") {
            SecureField("Giphy API key", text: $giphyAPIKey)
                .textFieldStyle(.roundedBorder)
                .onAppear {
                    if giphyAPIKey.isEmpty {
                        giphyAPIKey = (try? KeychainStore.loadGiphyAPIKey()) ?? ""
                    }
                }

            HStack {
                Button("Save Giphy key") {
                    do {
                        try KeychainStore.saveGiphyAPIKey(giphyAPIKey)
                        giphyKeyNote = giphyAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "Giphy API key cleared."
                            : "Giphy API key saved to Keychain."
                    } catch {
                        giphyKeyNote = error.localizedDescription
                    }
                }
                Button("Get a key…") {
                    if let url = URL(string: "https://developers.giphy.com/dashboard/") {
                        DagoDeskLinkOpening.open(url)
                    }
                }
            }

            if let giphyKeyNote {
                Text(giphyKeyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("Used by the compose format bar GIF button. Free keys: developers.giphy.com. Stored in Keychain.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var signInMethodSection: some View {
        fieldGroup("Sign-in method") {
            Picker("Auth", selection: $authMethod) {
                ForEach(MailAuthMethod.allCases) { method in
                    Text(method.rawValue).tag(method)
                }
            }
            .pickerStyle(.menu)

            Text(signInMethodHelp)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if authMethod == .password {
                Divider().lineShadow().padding(.vertical, 4)

                Text("Yahoo Mail (app password)")
                    .font(.subheadline.weight(.semibold))

                Text("Fast path without a Yahoo Developer app: apply IMAP/SMTP defaults, create a Yahoo app password in Account Security, paste it on Identity, then Save.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("Use Yahoo Mail defaults") {
                        applyYahooMailDefaults(preserveIdentity: true)
                        authMethod = .password
                        selectedSettingsTab = .identity
                        statusNote = "Yahoo IMAP/SMTP filled. Create an app password on Yahoo Account Security, paste it under Identity → Password, then Save."
                    }
                    Button("Create Yahoo app password…") {
                        if let url = URL(string: "https://login.yahoo.com/account/security") {
                            DagoDeskLinkOpening.open(url)
                        }
                    }
                }

                Divider().lineShadow().padding(.vertical, 4)

                protonBridgePreset
            }
        }
    }

    private var protonBridgePreset: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Proton Mail")
                .font(.subheadline.weight(.semibold))

            Text("Proton Mail connects through Proton Mail Bridge (paid plan). Install Bridge, sign in, and leave it running. Apply the defaults below, then copy the username and the Bridge password from Bridge → your account → Mailbox details onto Identity. Your Proton account password will not work here. If Bridge lists other ports, change IMAP (1143) and SMTP (1025) to match.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("Use Proton Mail Bridge defaults") {
                    applyProtonBridgeDefaults()
                }
                Button("Open Bridge download…") {
                    if let url = URL(string: "https://proton.me/mail/bridge") {
                        DagoDeskLinkOpening.open(url)
                    }
                }
            }
        }
    }

    private var signInMethodHelp: String {
        switch authMethod {
        case .microsoft:
            return "Microsoft 365 / Outlook via OAuth + Graph (required — password IMAP is blocked by Microsoft)."
        case .yahoo:
            return "Yahoo Mail via browser OAuth (IMAP/SMTP XOAUTH2). Needs a Yahoo Developer Client ID with mail scopes, or use Password + a Yahoo app password."
        case .password:
            return "Classic username/password for POP or IMAP + SMTP (Yahoo app password, Proton Mail Bridge, and other hosts)."
        }
    }

    @ViewBuilder
    private var signaturesSection: some View {
        fieldGroup("Email signatures") {
            Text("Create signatures here, then pick one from the Signature menu when composing a new message.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Picker("Signature", selection: $selectedSignatureID) {
                    if signatures.signatures.isEmpty {
                        Text("None yet").tag(Optional<UUID>.none)
                    }
                    ForEach(signatures.signatures) { signature in
                        Text(signature.name).tag(Optional(signature.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)

                Button("Add") {
                    let created = signatures.addSignature(
                        name: "Signature \(signatures.signatures.count + 1)",
                        body: ""
                    )
                    selectedSignatureID = created.id
                }

                Button("Delete", role: .destructive) {
                    guard let id = selectedSignatureID else { return }
                    signatures.delete(id: id)
                    selectedSignatureID = signatures.defaultSignatureID ?? signatures.signatures.first?.id
                }
                .disabled(selectedSignatureID == nil)
            }

            if let binding = selectedSignatureBinding {
                TextField("Name", text: binding.name)
                    .textFieldStyle(.roundedBorder)

                Text("Signature text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: binding.body)
                    .font(.body)
                    .frame(minHeight: 100, maxHeight: 160)
                    .padding(6)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    )

                Toggle("Use as default for new messages", isOn: defaultToggleBinding(for: binding.id))
                    .toggleStyle(.checkbox)
            }
        }
    }

    @ViewBuilder
    private var savedAddressesSection: some View {
        fieldGroup("Address book") {
            Text("Contacts are remembered from Compose for autofill. Drop a photo onto the avatar (or Choose Photo), then drag and resize it into the rounded square.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                TextField("Display name (optional)", text: $newContactName)
                    .textFieldStyle(.roundedBorder)
                TextField("name@example.com", text: $newAddressText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addSavedAddress() }
                Button("Add") { addSavedAddress() }
                    .disabled(newAddressText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let addressError {
                Text(addressError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if savedAddresses.contacts.isEmpty {
                Text("No contacts yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(savedAddresses.contacts) { contact in
                        contactRow(contact)
                    }
                }
            }
        }
        .sheet(item: $photoEditSession) { session in
            ContactPhotoEditorView(
                sourceImage: session.image,
                title: session.title,
                onSave: { cropped in
                    if !savedAddresses.setImage(for: session.contactID, image: cropped) {
                        addressError = "Could not save the contact photo."
                    }
                    photoEditSession = nil
                },
                onCancel: {
                    photoEditSession = nil
                }
            )
        }
    }

    @ViewBuilder
    private func contactRow(_ contact: SavedContact) -> some View {
        HStack(alignment: .center, spacing: 10) {
            contactAvatarButton(contact)

            if editingContactID == contact.id {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Display name", text: $editingDraft.displayName)
                        .textFieldStyle(.roundedBorder)
                    ContactInfoFieldsView(
                        draft: $editingDraft,
                        isEditing: true,
                        showsEmailField: true,
                        showsNameField: false
                    )
                    HStack(spacing: 8) {
                        Button("Save") {
                            savedAddresses.replace(editingDraft.applying(to: contact))
                            clearContactEditing()
                        }
                        Button("Cancel") {
                            clearContactEditing()
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    if !contact.displayName.isEmpty {
                        Text(contact.displayName)
                            .font(.body.weight(.medium))
                    }
                    Text(contact.email)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if !contact.roleLine.isEmpty {
                        Text(contact.roleLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !contact.primaryPhoneNumber.isEmpty {
                        Text(contact.primaryPhoneNumber)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let home = contact.addresses.first(where: { $0.label == .home && !$0.isBlank }) {
                        Text(home.formattedMultiline)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
                Button("Edit") {
                    editingContactID = contact.id
                    editingDraft = ContactInfoDraft.from(contact)
                }
                Button("Remove", role: .destructive) {
                    if editingContactID == contact.id {
                        clearContactEditing()
                    }
                    savedAddresses.removeContact(id: contact.id)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func contactAvatarButton(_ contact: SavedContact) -> some View {
        Menu {
            Button("Choose Photo…") {
                pickContactImage(for: contact)
            }
            if contact.imageFileName != nil {
                Button("Adjust Photo…") {
                    adjustContactImage(for: contact)
                }
                Button("Remove Photo", role: .destructive) {
                    _ = savedAddresses.setImage(for: contact.id, image: nil)
                }
            }
        } label: {
            // Hard 48×48 — Menu labels otherwise grow to the NSImage’s intrinsic size.
            ContactAvatarView(contact: contact, size: 48, showsContactMenu: false)
                .environmentObject(savedAddresses)
                .frame(width: 48, height: 48)
                .clipped()
                .overlay {
                    if photoDropTargetID == contact.id {
                        let shape = RoundedRectangle(cornerRadius: 48 * 0.22, style: .continuous)
                        shape
                            .strokeBorder(Color.accentColor, lineWidth: 2.5)
                            .background(shape.fill(Color.accentColor.opacity(0.18)))
                    }
                }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Contact photo — drop an image to replace, then resize into the rounded square")
        .onDrop(
            of: ContactImageDrop.contentTypes,
            isTargeted: Binding(
                get: { photoDropTargetID == contact.id },
                set: { targeted in
                    if targeted {
                        photoDropTargetID = contact.id
                    } else if photoDropTargetID == contact.id {
                        photoDropTargetID = nil
                    }
                }
            )
        ) { providers in
            ContactImageDrop.loadImage(from: providers) { image in
                if let image {
                    beginPhotoEdit(for: contact, image: image)
                } else {
                    addressError = "Could not read that image."
                }
            }
            return true
        }
    }

    private func pickContactImage(for contact: SavedContact) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.prompt = "Choose Photo"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = NSImage(contentsOf: url) else {
            addressError = "Could not read that image."
            return
        }
        beginPhotoEdit(for: contact, image: image)
    }

    private func adjustContactImage(for contact: SavedContact) {
        guard let image = savedAddresses.loadImage(for: contact) else {
            addressError = "Could not open the contact photo."
            return
        }
        beginPhotoEdit(for: contact, image: image)
    }

    private func beginPhotoEdit(for contact: SavedContact, image: NSImage) {
        addressError = nil
        let label = contact.displayName.isEmpty ? contact.email : contact.displayName
        photoEditSession = ContactPhotoEditSession(
            contactID: contact.id,
            image: image,
            title: "Photo · \(label)"
        )
    }

    @ViewBuilder
    private var blacklistSection: some View {
        fieldGroup("Blocked senders") {
            Text("Matching mail is moved to Trash when downloaded. Block a full address or an entire domain (including subdomains).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker("Block type", selection: $blacklistKind) {
                ForEach(BlacklistEntryKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                TextField(
                    blacklistKind == .email ? "spam@example.com" : "example.com",
                    text: $newBlacklistText
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit { addBlacklistEntry() }
                Button("Block") { addBlacklistEntry() }
                    .disabled(newBlacklistText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let blacklistError {
                Text(blacklistError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if blacklist.entries.isEmpty {
                Text("No blocked senders yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(blacklist.entries) { entry in
                        HStack(spacing: 8) {
                            Image(systemName: entry.kind == .email ? "envelope.badge.shield.half.filled" : "globe")
                                .foregroundStyle(.secondary)
                            Text(entry.displayValue)
                                .textSelection(.enabled)
                            Text(entry.kind == .email ? "Email" : "Domain")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            Button("Remove", role: .destructive) {
                                blacklist.remove(id: entry.id)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var calendarsSection: some View {
        fieldGroup("Calendars") {
            Text("Create named calendars and assign a pastel color. Visibility toggles stay in the Calendar sidebar.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if calendarStore.calendars.isEmpty {
                Text("No calendars yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(calendarStore.calendars) { book in
                        calendarSettingsRow(book)
                    }
                }
            }

            Divider().lineShadow().padding(.vertical, 4)

            Text("New calendar")
                .font(.subheadline.weight(.semibold))

            TextField("Name", text: $newCalendarName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { addCalendarFromSettings() }

            pastelColorPicker(selection: $newCalendarColorRGB)

            HStack {
                Button("Add Calendar") { addCalendarFromSettings() }
                    .disabled(newCalendarName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer(minLength: 0)
            }

            if let calendarError {
                Text(calendarError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private func calendarSettingsRow(_ book: CalendarBook) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(book.color)
                    .frame(width: 14, height: 14)
                TextField(
                    "Calendar name",
                    text: Binding(
                        get: { book.name },
                        set: { calendarStore.renameCalendar(book.id, name: $0) }
                    )
                )
                .textFieldStyle(.roundedBorder)
                Button("Remove", role: .destructive) {
                    if !calendarStore.deleteCalendar(book.id) {
                        calendarError = "Keep at least one calendar."
                    } else {
                        calendarError = nil
                    }
                }
                .disabled(calendarStore.calendars.count <= 1)
            }
            pastelColorPicker(
                selection: Binding(
                    get: { book.colorRGB },
                    set: { calendarStore.updateCalendarColor(book.id, colorRGB: $0) }
                )
            )
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func pastelColorPicker(selection: Binding<UInt32>) -> some View {
        HStack(spacing: 6) {
            ForEach(CalendarBook.pastelPalette, id: \.self) { rgb in
                let selected = selection.wrappedValue == rgb
                Button {
                    selection.wrappedValue = rgb
                } label: {
                    Circle()
                        .fill(Color(
                            red: Double((rgb >> 16) & 0xFF) / 255,
                            green: Double((rgb >> 8) & 0xFF) / 255,
                            blue: Double(rgb & 0xFF) / 255
                        ))
                        .frame(width: 22, height: 22)
                        .overlay {
                            Circle()
                                .strokeBorder(selected ? Color.primary : Color.clear, lineWidth: 2)
                        }
                        .overlay {
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.primary.opacity(0.85))
                            }
                        }
                }
                .buttonStyle(.plain)
                .help(flagSwatchHelp(for: rgb))
            }
            Spacer(minLength: 0)
        }
    }

    private func flagSwatchHelp(for rgb: UInt32) -> String {
        if let flag = MessageFlagColor.allCases.first(where: { $0.packedRGB == rgb }) {
            return flag.title
        }
        return String(format: "#%06X", rgb)
    }

    private func addCalendarFromSettings() {
        let trimmed = newCalendarName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = calendarStore.addCalendar(name: trimmed, colorRGB: newCalendarColorRGB)
        newCalendarName = ""
        // Advance flag color for the next add so consecutive calendars differ.
        if let index = CalendarBook.pastelPalette.firstIndex(of: newCalendarColorRGB) {
            newCalendarColorRGB = CalendarBook.pastelPalette[(index + 1) % CalendarBook.pastelPalette.count]
        }
        calendarError = nil
    }

    private func addSavedWebsiteCategory() {
        guard savedWebsites.addCategory(named: newSavedWebsiteCategoryName) != nil else { return }
        newSavedWebsiteCategoryName = ""
    }

    private func commitSavedWebsiteCategoryRename() {
        guard let id = renamingSavedWebsiteCategoryID else { return }
        savedWebsites.renameCategory(id, to: renamingSavedWebsiteCategoryText)
        renamingSavedWebsiteCategoryID = nil
        renamingSavedWebsiteCategoryText = ""
    }

    @ViewBuilder
    private var savedWebsitesSection: some View {
        fieldGroup("Saved websites") {
            Text("Right-click a page, tab, or favorite in Browser (or a website in mail) and choose Save Website… Each page is stored in its own subfolder named after the page. Open copies from the Browser’s Saved websites column.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text("Save folder location")
                    .font(.headline)

                if savedWebsites.folderDisplayPath.isEmpty {
                    Text("Not set — choose a folder below. Saved websites are written here.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(savedWebsites.folderDisplayPath)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(savedWebsites.folderDisplayPath)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            HStack(spacing: 12) {
                Button("Choose Folder…") {
                    _ = savedWebsites.chooseSaveFolder()
                }
                Button("Open in Finder") {
                    savedWebsites.revealSaveFolder()
                }
                .disabled(!savedWebsites.hasSaveFolder)
                Button("Clear Folder", role: .destructive) {
                    savedWebsites.clearSaveFolder()
                }
                .disabled(!savedWebsites.hasSaveFolder)
                Spacer(minLength: 0)
            }

            Picker(
                "Save format",
                selection: Binding(
                    get: { savedWebsites.preferredFormat },
                    set: { savedWebsites.preferredFormat = $0 }
                )
            ) {
                ForEach(SavedWebsiteFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.radioGroup)

            Text("Web Archive keeps more of the live page when saving from Browser. HTML works for favorites and mail links.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                Text("Categories")
                    .font(.headline)
                Text("Create categories here, then assign them to saved pages in Browser or in the list below.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    TextField("New category name", text: $newSavedWebsiteCategoryName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { addSavedWebsiteCategory() }
                    Button("Add") {
                        addSavedWebsiteCategory()
                    }
                    .disabled(newSavedWebsiteCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if savedWebsites.categories.isEmpty {
                    Text("No categories yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(savedWebsites.sortedCategories) { category in
                        HStack(spacing: 8) {
                            if renamingSavedWebsiteCategoryID == category.id {
                                TextField("Category name", text: $renamingSavedWebsiteCategoryText)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { commitSavedWebsiteCategoryRename() }
                                Button("Save") { commitSavedWebsiteCategoryRename() }
                                    .buttonStyle(.borderless)
                                Button("Cancel") {
                                    renamingSavedWebsiteCategoryID = nil
                                    renamingSavedWebsiteCategoryText = ""
                                }
                                .buttonStyle(.borderless)
                            } else {
                                Text(category.name)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Button("Rename") {
                                    renamingSavedWebsiteCategoryID = category.id
                                    renamingSavedWebsiteCategoryText = category.name
                                }
                                .buttonStyle(.borderless)
                                Button("Delete", role: .destructive) {
                                    savedWebsites.deleteCategory(category.id)
                                    if renamingSavedWebsiteCategoryID == category.id {
                                        renamingSavedWebsiteCategoryID = nil
                                        renamingSavedWebsiteCategoryText = ""
                                    }
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            if savedWebsites.records.isEmpty {
                Text("No saved websites yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(savedWebsites.sortedRecords.prefix(20)) { record in
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.displayTitle)
                                    .lineLimit(1)
                                Text(savedWebsites.categoryName(for: record.categoryID))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(record.folderDisplayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(record.urlString)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Menu {
                                Button("Uncategorized") {
                                    savedWebsites.setCategory(for: record.id, categoryID: nil)
                                }
                                if !savedWebsites.sortedCategories.isEmpty {
                                    Divider()
                                    ForEach(savedWebsites.sortedCategories) { category in
                                        Button(category.name) {
                                            savedWebsites.setCategory(for: record.id, categoryID: category.id)
                                        }
                                    }
                                }
                            } label: {
                                Text("Category")
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            Button("Reveal") {
                                savedWebsites.reveal(record)
                            }
                            .buttonStyle(.borderless)
                            Button("Remove", role: .destructive) {
                                savedWebsites.remove(record)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    if savedWebsites.records.count > 20 {
                        Text("+\(savedWebsites.records.count - 20) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let status = savedWebsites.lastStatusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var browserFavoritesSection: some View {
        fieldGroup("Browser") {
            Text("Favorites bar shortcuts, fonts, and privacy for the built-in Browser.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            displayFontPicker(
                title: "URL",
                help: "Address bar and the search dropdown.",
                family: $appearance.browserFontName,
                size: $appearance.browserFontSize,
                sizes: AppearanceSettings.browserSizes,
                preview: "Search or enter address",
                previewFont: appearance.browserFont
            )

            displayFontPicker(
                title: "Favorites",
                help: "Favorites bar. Starts two sizes larger than the URL field and tabs.",
                family: $appearance.browserFavoriteFontName,
                size: $appearance.browserFavoriteFontSize,
                sizes: AppearanceSettings.browserSizes,
                preview: "tryingfaith.com",
                previewFont: appearance.browserFavoriteFont
            )

            displayFontPicker(
                title: "Tabs",
                help: "Browser page tabs and Create New Tab.",
                family: $appearance.browserTabFontName,
                size: $appearance.browserTabFontSize,
                sizes: AppearanceSettings.browserSizes,
                preview: "Create New Tab",
                previewFont: appearance.browserTabFont
            )

            Toggle(
                "Enhanced Tracking Protection",
                isOn: Binding(
                    get: { BrowserPrivacy.trackingProtectionEnabled },
                    set: { enabled in
                        Task { @MainActor in
                            await BrowserPrivacy.setTrackingProtectionEnabled(enabled)
                            browserPrivacyNote = enabled
                                ? "Tracking protection on — common trackers blocked."
                                : "Tracking protection off."
                        }
                    }
                )
            )
            .toggleStyle(.checkbox)

            Text("Blocks common ad/analytics trackers in the Browser. Turn off if a site looks broken.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if browserFavorites.favorites.isEmpty {
                Text("No favorites yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(browserFavorites.favorites.prefix(6)) { favorite in
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text(favorite.displayTitle)
                            Spacer(minLength: 0)
                            Text(favorite.urlString)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    if browserFavorites.favorites.count > 6 {
                        Text("+\(browserFavorites.favorites.count - 6) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 12) {
                Button("Manage Favorites…") {
                    showBrowserFavoritesManager = true
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 12) {
                Button("Clear History…") {
                    if BrowserPrivacy.confirmClearHistoryFromMenu() {
                        browserPrivacyNote = "Browsing history cleared (Back/Forward, autofill, and recent searches)."
                    }
                }
                Button("Clear Cache…") {
                    if BrowserPrivacy.confirmClearCacheFromMenu() {
                        browserPrivacyNote = "Clearing browser cache…"
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            browserPrivacyNote = "Browser cache cleared."
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if let browserPrivacyNote {
                Text(browserPrivacyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showBrowserFavoritesManager) {
            BrowserFavoritesManagerView(favorites: browserFavorites, showsDoneButton: true)
        }
    }

    private func clearContactEditing() {
        editingContactID = nil
        editingDraft = ContactInfoDraft.blank()
    }

    private func addSavedAddress() {
        addressError = nil
        let raw = newAddressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SavedAddressStore.looksLikeEmail(SavedAddressStore.normalize(MailAddressParsing.extract(raw))) else {
            addressError = "Enter a valid email address."
            return
        }
        savedAddresses.add(raw, displayName: newContactName)
        newAddressText = ""
        newContactName = ""
    }

    private func addBlacklistEntry() {
        blacklistError = nil
        let raw = newBlacklistText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard blacklist.add(kind: blacklistKind, raw: raw) != nil else {
            blacklistError = blacklistKind == .email
                ? "Enter a valid email address."
                : "Enter a domain like example.com"
            return
        }
        newBlacklistText = ""
    }

    private var selectedSignatureBinding: Binding<EmailSignature>? {
        guard let id = selectedSignatureID,
              let index = signatures.signatures.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        return Binding(
            get: { signatures.signatures[index] },
            set: { signatures.update($0) }
        )
    }

    private func defaultToggleBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { signatures.defaultSignatureID == id },
            set: { isOn in
                signatures.defaultSignatureID = isOn ? id : nil
            }
        )
    }

    private var header: some View {
        HStack {
            Text("Settings")
                .font(.headline)
            if accountList.count > 1 {
                Text("· editing \(accountList.first(where: { $0.id == editingAccountID })?.listLabel ?? "account")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Cancel") { closeSettings() }
                .keyboardShortcut(.cancelAction)
            Button("Close") { closeSettings() }
            Button("Save") { save() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func loadSecretsForEditingAccount() {
        password = (try? KeychainStore.loadPassword(accountID: editingAccountID)) ?? ""
        microsoftSignedIn = KeychainStore.hasMicrosoftRefreshToken(accountID: editingAccountID)
        yahooSignedIn = KeychainStore.hasYahooRefreshToken(accountID: editingAccountID)
        yahooClientSecret = (try? KeychainStore.loadYahooClientSecret(accountID: editingAccountID)) ?? ""
    }

    private func applyAccountFields(_ settings: AccountSettings) {
        editingAccountID = settings.id
        displayName = settings.displayName
        emailAddress = settings.emailAddress
        username = settings.username
        authMethod = settings.authMethod
        microsoftClientId = settings.microsoftClientId
        microsoftTenant = settings.microsoftTenant
        yahooClientId = settings.yahooClientId
        receiveProtocol = settings.receiveProtocol
        popHost = settings.popHost
        popPortText = String(settings.popPort)
        popSecurity = settings.popSecurity
        imapHost = settings.imapHost
        imapPortText = String(settings.imapPort)
        imapSecurity = settings.imapSecurity
        smtpHost = settings.smtpHost
        smtpPortText = String(settings.smtpPort)
        smtpSecurity = settings.smtpSecurity
        loadSecretsForEditingAccount()
        ensureValidSettingsTab()
    }

    private func applyProtonBridgeDefaults() {
        authMethod = .password
        receiveProtocol = .imap
        imapHost = ProtonBridge.host
        imapPortText = String(ProtonBridge.imapPort)
        imapSecurity = .startTLS
        smtpHost = ProtonBridge.host
        smtpPortText = String(ProtonBridge.smtpPort)
        smtpSecurity = .startTLS
        let email = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.contains("@"), !email.isEmpty {
            username = email
        }
        selectedSettingsTab = .identity
        statusNote = "Proton Bridge defaults applied. On Identity, enter the username and paste the password from Bridge Mailbox details, then Save. Leave Bridge running."
        saveError = nil
    }

    private var editingProtonBridge: Bool {
        AccountSettings.looksLikeProtonEmail(emailAddress)
            || (receiveProtocol == .imap && ProtonBridge.isLoopback(imapHost))
            || ProtonBridge.isLoopback(smtpHost)
    }

    /// Points a Proton account at the local Bridge and keeps any Bridge ports already entered.
    private func normalizeProtonBridgeFields() {
        receiveProtocol = .imap
        let imapLocal = ProtonBridge.isLoopback(imapHost)
        let smtpLocal = ProtonBridge.isLoopback(smtpHost)
        if !imapLocal {
            imapHost = ProtonBridge.host
            imapPortText = String(ProtonBridge.imapPort)
            imapSecurity = .startTLS
        } else if imapSecurity == .plain {
            imapSecurity = .startTLS
        }
        if !smtpLocal {
            smtpHost = ProtonBridge.host
            smtpPortText = String(ProtonBridge.smtpPort)
            smtpSecurity = .startTLS
        } else if smtpSecurity == .plain {
            smtpSecurity = .startTLS
        }
    }

    private func applyYahooMailDefaults(preserveIdentity: Bool) {
        receiveProtocol = .imap
        imapHost = "imap.mail.yahoo.com"
        imapPortText = "993"
        imapSecurity = .tls
        smtpHost = "smtp.mail.yahoo.com"
        smtpPortText = "465"
        smtpSecurity = .tls
        if !preserveIdentity {
            displayName = ""
            emailAddress = ""
            username = ""
        } else if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            username = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        saveError = nil
    }

    private func selectAccount(_ id: UUID) {
        guard let account = accountList.first(where: { $0.id == id }) else { return }
        applyAccountFields(account)
        statusNote = nil
        saveError = nil
    }

    private func addAccount() {
        do {
            let created = try onAddAccount()
            accountList.append(created)
            if defaultAccountID == nil {
                defaultAccountID = created.id
            }
            applyAccountFields(created)
            selectedSettingsTab = .signIn
            statusNote = "New account added — configure it, then Save."
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func deleteAccount(_ id: UUID) {
        guard accountList.count > 1 else { return }
        do {
            try onDeleteAccount(id)
            accountList.removeAll { $0.id == id }
            if defaultAccountID == id {
                defaultAccountID = accountList.first?.id
            }
            if editingAccountID == id, let next = accountList.first {
                applyAccountFields(next)
            }
            statusNote = "Account removed."
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var yahooSection: some View {
        fieldGroup("Yahoo Mail") {
            labeledField("Display name", text: $displayName, focus: .displayName)
            labeledField("Yahoo email", text: $emailAddress, focus: .email)
            labeledField("Client ID (Consumer Key)", text: $yahooClientId, focus: .yahooClientId)
            labeledSecureField("Client Secret (optional)", text: $yahooClientSecret, focus: .yahooClientSecret)

            Text("Create an app at developer.yahoo.com, set redirect URI to exactly `macpopmail://auth`, and request mail-r / mail-w (Yahoo approval required). Then Sign in with Yahoo. If mail scopes are unavailable, switch Sign-in method to Password and use a Yahoo app password with the Yahoo defaults.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(yahooSignedIn ? "Sign in again…" : "Sign in with Yahoo…") {
                    Task { await signInYahoo() }
                }
                .disabled(yahooBusy || yahooClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if yahooBusy {
                    Button("Cancel sign-in") {
                        YahooOAuthClient.shared.cancelSignIn()
                    }
                }

                if yahooSignedIn {
                    Button("Sign out") {
                        try? YahooOAuthClient.shared.signOut(accountID: editingAccountID)
                        yahooSignedIn = false
                        statusNote = "Signed out of Yahoo."
                    }
                }
            }

            if yahooBusy {
                ProgressView("Waiting for Yahoo…")
                    .controlSize(.small)
            }

            if yahooSignedIn {
                Text("Signed in. Click Save, then Get Mail.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Open Yahoo Account Security (app passwords)…") {
                if let url = URL(string: "https://login.yahoo.com/account/security") {
                    DagoDeskLinkOpening.open(url)
                }
            }
        }
    }

    @ViewBuilder
    private var microsoftSection: some View {
        fieldGroup("Microsoft / Azure app") {
            labeledField("Application (client) ID", text: $microsoftClientId, focus: .clientId)
            labeledField("Tenant", text: $microsoftTenant, focus: .tenant)
            Text("Tenant: use `common` only if Azure Supported account types is multi-tenant (+ personal accounts). If Azure is single-tenant, paste your Directory (tenant) ID here instead. Redirect URI must be `macpopmail://auth`.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button(microsoftSignedIn ? "Sign in again…" : "Sign in with Microsoft…") {
                    Task { await signInMicrosoft() }
                }
                .disabled(microsoftBusy || microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if microsoftBusy {
                    Button("Cancel sign-in") {
                        MicrosoftOAuthClient.shared.cancelSignIn()
                    }
                    ProgressView()
                        .controlSize(.small)
                }

                if microsoftSignedIn {
                    Button("Sign out") {
                        try? MicrosoftOAuthClient.shared.signOut(accountID: editingAccountID)
                        microsoftSignedIn = false
                        statusNote = "Signed out of Microsoft."
                    }
                }
            }

            if microsoftBusy {
                Text("A Microsoft login window should open. Finish signing in there. If Azure shows a redirect error, the URI must be exactly macpopmail://auth under Mobile and desktop applications.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if microsoftSignedIn {
                Text("Signed in as \(emailAddress.isEmpty ? "Microsoft account" : emailAddress)")
                    .font(.callout)
            }

            labeledField("Display name", text: $displayName, focus: .displayName)
            labeledField("Email address", text: $emailAddress, focus: .email)
                .disabled(true)
        }
    }

    @ViewBuilder
    private var passwordIdentitySection: some View {
        fieldGroup("Identity") {
            labeledField("Display name", text: $displayName, focus: .displayName)
            labeledField("Email address", text: $emailAddress, focus: .email)
            labeledField("Username", text: $username, focus: .username)
            labeledSecureField("Password (Keychain)", text: $password, focus: .password)

            if editingProtonBridge {
                Text("For Proton Mail, fill in Username and Password from Proton Mail Bridge → Mailbox details. Use the password Bridge shows there; your Proton account password will not work. Leave Username empty to use the email address. Keep Bridge running while you Get Mail or send.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var passwordReceiveSection: some View {
        fieldGroup("Receive mail") {
            Picker("Receive protocol", selection: $receiveProtocol) {
                ForEach(MailReceiveProtocol.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: receiveProtocol) { _, newValue in
                if newValue == .imap, imapHost.isEmpty, !popHost.isEmpty {
                    imapHost = popHost
                }
                if newValue == .pop3, popHost.isEmpty, !imapHost.isEmpty {
                    popHost = imapHost
                }
            }

            Text(receiveProtocol.helpText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if receiveProtocol == .pop3 {
                labeledField("POP3 host", text: $popHost, focus: .popHost)
                labeledField("POP3 port", text: $popPortText, focus: .popPort)
                Picker("POP3 security", selection: $popSecurity) {
                    ForEach(MailSocketSecurity.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Text(popSecurity.helpText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                labeledField("IMAP host", text: $imapHost, focus: .imapHost)
                labeledField("IMAP port", text: $imapPortText, focus: .imapPort)
                Picker("IMAP security", selection: $imapSecurity) {
                    ForEach(MailSocketSecurity.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                Text(imapSecurity.helpText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var passwordSMTPSection: some View {
        fieldGroup("SMTP (Send)") {
            Text("Compose uses SMTP to send. Common: 465 + TLS, or 587 / Bridge with STARTTLS.")
                .font(.caption)
                .foregroundStyle(.secondary)
            labeledField("SMTP host", text: $smtpHost, focus: .smtpHost)
            labeledField("SMTP port", text: $smtpPortText, focus: .smtpPort)
            Picker("SMTP security", selection: $smtpSecurity) {
                ForEach(MailSocketSecurity.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Text(smtpSecurity.helpText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func fieldGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        // Title lives in the settings tab list; keep content only inside the pane.
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Family + size pickers with a live preview for Settings → DagoDesk display.
    private func displayFontPicker(
        title: String,
        help: String,
        family: Binding<String>,
        size: Binding<Double>,
        sizes: [Double],
        preview: String,
        previewFont: Font
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(appearance.fontControlHeaderFont)
                .foregroundStyle(.secondary)

            Text(help)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker(title + " family", selection: family) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            Picker(title + " size", selection: size) {
                ForEach(sizes, id: \.self) { value in
                    Text("\(Int(value)) pt").tag(value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

            Text(preview)
                .font(previewFont)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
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

    private func signInMicrosoft() async {
        saveError = nil
        statusNote = nil
        microsoftBusy = true
        defer { microsoftBusy = false }
        do {
            let profile = try await MicrosoftOAuthClient.shared.signIn(
                clientId: microsoftClientId,
                tenant: microsoftTenant,
                accountID: editingAccountID
            )
            emailAddress = profile.email
            username = profile.email
            if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                displayName = profile.displayName
            }
            microsoftSignedIn = true
            statusNote = "Signed in. Click Save, then Check Mail."
        } catch {
            saveError = error.localizedDescription
            microsoftSignedIn = KeychainStore.hasMicrosoftRefreshToken(accountID: editingAccountID)
        }
    }

    private func signInYahoo() async {
        saveError = nil
        statusNote = nil
        applyYahooMailDefaults(preserveIdentity: true)
        yahooBusy = true
        defer { yahooBusy = false }
        do {
            let profile = try await YahooOAuthClient.shared.signIn(
                clientId: yahooClientId,
                clientSecret: yahooClientSecret,
                accountID: editingAccountID,
                preferredEmail: emailAddress
            )
            emailAddress = profile.email
            username = profile.email
            if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                displayName = profile.displayName
            }
            yahooSignedIn = true
            statusNote = "Signed in to Yahoo. Click Save, then Get Mail."
        } catch {
            saveError = error.localizedDescription
            yahooSignedIn = KeychainStore.hasYahooRefreshToken(accountID: editingAccountID)
        }
    }

    private func save() {
        saveError = nil
        statusNote = nil

        if authMethod == .microsoft {
            let clientId = microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clientId.isEmpty else {
                saveError = "Azure Application (client) ID is required for Microsoft sign-in."
                return
            }
            if !KeychainStore.hasMicrosoftRefreshToken(accountID: editingAccountID) {
                saveError = "Sign in with Microsoft before saving."
                return
            }
            let settings = AccountSettings(
                id: editingAccountID,
                displayName: displayName,
                emailAddress: emailAddress.trimmingCharacters(in: .whitespacesAndNewlines),
                username: username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                    : username.trimmingCharacters(in: .whitespacesAndNewlines),
                authMethod: .microsoft,
                microsoftClientId: clientId,
                microsoftTenant: microsoftTenant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "common"
                    : microsoftTenant.trimmingCharacters(in: .whitespacesAndNewlines),
                yahooClientId: yahooClientId,
                receiveProtocol: .imap,
                popHost: popHost,
                popPort: Int(popPortText) ?? 995,
                popSecurity: popSecurity,
                imapHost: imapHost.isEmpty ? "outlook.office365.com" : imapHost,
                imapPort: Int(imapPortText) ?? 993,
                imapSecurity: imapSecurity,
                smtpHost: smtpHost.isEmpty ? "smtp.office365.com" : smtpHost,
                smtpPort: Int(smtpPortText) ?? 587,
                smtpSecurity: smtpSecurity
            )
            do {
                try onSave(settings, "")
                if let index = accountList.firstIndex(where: { $0.id == settings.id }) {
                    accountList[index] = settings
                } else {
                    accountList.append(settings)
                }
                statusNote = "Saved."
            } catch {
                saveError = error.localizedDescription
            }
            return
        }

        if authMethod == .yahoo {
            let clientId = yahooClientId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clientId.isEmpty else {
                saveError = "Yahoo Client ID is required for Yahoo OAuth."
                return
            }
            if !KeychainStore.hasYahooRefreshToken(accountID: editingAccountID) {
                saveError = "Sign in with Yahoo before saving."
                return
            }
            let email = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !email.isEmpty else {
                saveError = "Yahoo email address is required."
                return
            }
            applyYahooMailDefaults(preserveIdentity: true)
            let settings = AccountSettings(
                id: editingAccountID,
                displayName: displayName,
                emailAddress: email,
                username: username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? email
                    : username.trimmingCharacters(in: .whitespacesAndNewlines),
                authMethod: .yahoo,
                microsoftClientId: microsoftClientId,
                microsoftTenant: microsoftTenant.isEmpty ? "common" : microsoftTenant,
                yahooClientId: clientId,
                receiveProtocol: .imap,
                popHost: popHost,
                popPort: Int(popPortText) ?? 995,
                popSecurity: popSecurity,
                imapHost: imapHost.isEmpty ? "imap.mail.yahoo.com" : imapHost,
                imapPort: Int(imapPortText) ?? 993,
                imapSecurity: .tls,
                smtpHost: smtpHost.isEmpty ? "smtp.mail.yahoo.com" : smtpHost,
                smtpPort: Int(smtpPortText) ?? 465,
                smtpSecurity: .tls
            )
            do {
                try KeychainStore.saveYahooClientSecret(yahooClientSecret, accountID: editingAccountID)
                try onSave(settings, "")
                if let index = accountList.firstIndex(where: { $0.id == settings.id }) {
                    accountList[index] = settings
                } else {
                    accountList.append(settings)
                }
                statusNote = "Saved."
            } catch {
                saveError = error.localizedDescription
            }
            return
        }

        let proton = editingProtonBridge
        if proton {
            normalizeProtonBridgeFields()
        }

        let popPort = Int(popPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let imapPort = Int(imapPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let smtpPort = Int(smtpPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

        if receiveProtocol == .pop3, popPort <= 0 {
            saveError = "POP3 port must be a positive number."
            return
        }
        if receiveProtocol == .imap, imapPort <= 0 {
            saveError = "IMAP port must be a positive number."
            return
        }
        guard smtpPort > 0 else {
            saveError = "SMTP port must be a positive number."
            return
        }

        let email = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        var user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if user.isEmpty { user = email }
        guard !email.isEmpty else {
            saveError = "Email address is required."
            return
        }
        if receiveProtocol == .imap,
           imapHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saveError = "IMAP host is required."
            return
        }
        if receiveProtocol == .pop3,
           popHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saveError = "POP3 host is required."
            return
        }
        guard !smtpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            saveError = "SMTP host is required."
            return
        }
        var secret = password.trimmingCharacters(in: .whitespacesAndNewlines)
        if secret.isEmpty {
            secret = (try? KeychainStore.loadPassword(accountID: editingAccountID)) ?? ""
        }
        guard !secret.isEmpty else {
            saveError = "Enter the password. For Proton Mail, paste the Bridge mailbox password, not your Proton login password."
            return
        }
        if proton {
            user = ProtonBridge.usernames(username: user, email: email).first ?? email
            username = user
        }

        let settings = AccountSettings(
            id: editingAccountID,
            displayName: displayName,
            emailAddress: email,
            username: user,
            authMethod: .password,
            microsoftClientId: microsoftClientId,
            microsoftTenant: microsoftTenant.isEmpty ? "common" : microsoftTenant,
            yahooClientId: yahooClientId,
            receiveProtocol: receiveProtocol,
            popHost: popHost.trimmingCharacters(in: .whitespacesAndNewlines),
            popPort: popPort > 0 ? popPort : 995,
            popSecurity: popSecurity,
            imapHost: imapHost.trimmingCharacters(in: .whitespacesAndNewlines),
            imapPort: imapPort > 0 ? imapPort : 993,
            imapSecurity: imapSecurity,
            smtpHost: smtpHost.trimmingCharacters(in: .whitespacesAndNewlines),
            smtpPort: smtpPort,
            smtpSecurity: smtpSecurity
        )

        do {
            try onSave(settings, secret)
            if let index = accountList.firstIndex(where: { $0.id == settings.id }) {
                accountList[index] = settings
            } else {
                accountList.append(settings)
            }
            statusNote = "Saved."
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Closes the Settings sheet or the Settings window. Save does not call this.
    private func closeSettings() {
        if let hostWindow, hostWindow.sheetParent != nil {
            dismiss()
            return
        }
        if let hostWindow, hostWindow.isVisible,
           hostWindow !== NSApp.mainWindow
            || hostWindow.title.localizedCaseInsensitiveContains("settings") {
            hostWindow.close()
            return
        }
        dismiss()
    }
}

/// Remembers the AppKit window behind Settings so Close can shut that window.
private struct SettingsHostWindowReader: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(nsView.window) }
    }
}
