import Foundation

@MainActor
final class MailService: ObservableObject {
    @Published var isBusy = false
    @Published var statusMessage: String?
    @Published var lastError: String?

    let store: MailStore
    /// A save or Get Mail that arrives while a check is already running.
    private var checkMailAgain = false

    init(store: MailStore) {
        self.store = store
    }

    /// Checks every configured account and merges new mail into the shared mailbox.
    func checkMail() async {
        store.loadIfNeeded()
        if isBusy {
            checkMailAgain = true
            return
        }

        let targets = store.accounts.filter { account in
            switch account.authMethod {
            case .microsoft:
                return account.isConfigured
                    && KeychainStore.hasMicrosoftRefreshToken(accountID: account.id)
            case .yahoo:
                return account.isConfigured
                    && KeychainStore.hasYahooRefreshToken(accountID: account.id)
            case .password:
                return account.isConfigured && !looksLikeMicrosoftHost(account)
            }
        }

        guard !targets.isEmpty else {
            if store.accounts.contains(where: { looksLikeMicrosoftHost($0) && $0.authMethod == .password }) {
                lastError = "Microsoft / Outlook hosts need Settings → Sign-in method → Microsoft 365 → Sign in with Microsoft. Password POP/IMAP is blocked by Microsoft."
            } else if store.accounts.contains(where: {
                $0.authMethod == .microsoft && $0.isConfigured
                    && !KeychainStore.hasMicrosoftRefreshToken(accountID: $0.id)
            }) {
                lastError = "Sign in with Microsoft in Settings for each Microsoft account."
            } else if store.accounts.contains(where: {
                $0.authMethod == .yahoo && $0.isConfigured
                    && !KeychainStore.hasYahooRefreshToken(accountID: $0.id)
            }) {
                lastError = "Sign in with Yahoo in Settings for each Yahoo account."
            } else {
                lastError = "Configure at least one account in Settings first (receive + SMTP)."
            }
            return
        }

        isBusy = true
        lastError = nil
        defer {
            isBusy = false
            if checkMailAgain {
                checkMailAgain = false
                Task { await self.checkMail() }
            }
        }

        var totalImported = 0
        var totalBlocked = 0
        var totalRefreshed = 0
        var checked = 0
        var failures: [String] = []

        for account in targets {
            let label = account.emailAddress.isEmpty ? account.listLabel : account.emailAddress
            statusMessage = "Checking \(label)…"
            do {
                let result = try await checkOneAccount(account)
                totalImported += result.imported
                totalBlocked += result.blocked
                totalRefreshed += result.refreshed
                checked += 1
            } catch {
                failures.append("\(label): \(error.localizedDescription)")
            }
        }

        if checked == 0 {
            lastError = failures.first ?? "Could not check mail."
            statusMessage = nil
            return
        }

        if !failures.isEmpty {
            lastError = failures.joined(separator: " · ")
        }

        let accountWord = checked == 1 ? "account" : "accounts"
        if totalImported == 0 && totalRefreshed == 0 {
            statusMessage = "Up to date — checked \(checked) \(accountWord)."
        } else if totalRefreshed == 0 && totalBlocked == 0 {
            statusMessage = "Downloaded \(totalImported) new message\(totalImported == 1 ? "" : "s") from \(checked) \(accountWord)."
        } else if totalRefreshed == 0 {
            statusMessage = "Downloaded \(totalImported) (\(totalBlocked) blocked → Trash) from \(checked) \(accountWord)."
        } else if totalImported == 0 {
            statusMessage = "Updated \(totalRefreshed) message\(totalRefreshed == 1 ? "" : "s") across \(checked) \(accountWord)."
        } else if totalBlocked == 0 {
            statusMessage = "Downloaded \(totalImported) new, updated \(totalRefreshed) from \(checked) \(accountWord)."
        } else {
            statusMessage = "Downloaded \(totalImported) (\(totalBlocked) blocked), updated \(totalRefreshed) from \(checked) \(accountWord)."
        }
    }

    private struct CheckResult {
        var imported: Int
        var blocked: Int
        var refreshed: Int
    }

    private func checkOneAccount(_ account: AccountSettings) async throws -> CheckResult {
        switch account.authMethod {
        case .microsoft:
            return try await checkMailMicrosoft(account)
        case .yahoo:
            return try await checkMailYahoo(account)
        case .password:
            return try await checkMailPassword(account)
        }
    }

    private func checkMailYahoo(_ account: AccountSettings) async throws -> CheckResult {
        guard !account.yahooClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MailServiceError.missingYahooClientID
        }
        guard KeychainStore.hasYahooRefreshToken(accountID: account.id) else {
            throw MailServiceError.missingYahooSignIn
        }

        let token = try await YahooOAuthClient.shared.validAccessToken(
            clientId: account.yahooClientId,
            accountID: account.id
        )
        let user = account.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? account.emailAddress
            : account.username
        let refetch = store.pendingBodyRefetch(for: account.id)
        let known = store.knownRemoteUIDs(for: account.id).subtracting(refetch)
        let fetched = try await IMAPClient.fetchNewMessages(
            host: account.imapHost.isEmpty ? "imap.mail.yahoo.com" : account.imapHost,
            port: account.imapPort > 0 ? account.imapPort : 993,
            security: account.imapSecurity,
            username: user,
            accessToken: token,
            knownUIDs: known
        )

        return try storeFetched(fetched, refetch: refetch, accountID: account.id)
    }

    private func storeFetched(_ fetched: [POP3FetchedMessage], refetch: Set<String>, accountID: UUID, isPOP: Bool = false) throws -> CheckResult {
        let parsed = fetched.map { item -> MailMessage in
            var message = RFC822Parser.parse(item)
            message.accountID = accountID
            return message
        }
        // IMAP downloads at most 80 messages per check; leave the rest of the repairs for next time.
        let complete = isPOP || fetched.count < IMAPClient.messagesPerCheck
        var imported = try store.applyBodyRefetch(parsed, requested: refetch, accountID: accountID, complete: complete)
        let refreshed = parsed.count - imported.count
        let blocked = MailBlacklistStore.shared.apply(to: &imported)
        try store.upsertMany(imported)
        SavedAddressStore.shared.rememberSenders(from: imported)
        return CheckResult(imported: imported.count, blocked: blocked, refreshed: refreshed)
    }

    private func checkMailPassword(_ account: AccountSettings) async throws -> CheckResult {
        guard let storedPassword = try KeychainStore.loadPassword(accountID: account.id) else {
            throw MailServiceError.missingPassword
        }
        let password = storedPassword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !password.isEmpty else {
            throw MailServiceError.missingPassword
        }
        let savedUsername = account.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = account.emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let username = savedUsername.isEmpty ? email : savedUsername

        let refetch = store.pendingBodyRefetch(for: account.id)
        let known = store.knownRemoteUIDs(for: account.id).subtracting(refetch)
        let fetched: [POP3FetchedMessage]

        if account.usesProtonBridge {
            let endpoint = ProtonBridge.imapEndpoint(for: account)
            let users = ProtonBridge.usernames(username: savedUsername, email: email)
            let first = users.first ?? username
            do {
                fetched = try await IMAPClient.fetchNewMessages(
                    host: ProtonBridge.host,
                    port: endpoint.port,
                    security: endpoint.security,
                    username: first,
                    password: password,
                    knownUIDs: known
                )
            } catch {
                let failure = error.localizedDescription
                guard users.count > 1,
                      failure.contains("Bridge sign-in failed"),
                      ProtonBridge.isCredentialFailure(failure) else {
                    throw error
                }
                fetched = try await IMAPClient.fetchNewMessages(
                    host: ProtonBridge.host,
                    port: endpoint.port,
                    security: endpoint.security,
                    username: users[1],
                    password: password,
                    knownUIDs: known
                )
            }
        } else {
            switch account.receiveProtocol {
            case .pop3:
                fetched = try await POP3Client.fetchNewMessages(
                    host: account.popHost,
                    port: account.popPort,
                    useTLS: account.popSecurity == .tls,
                    username: username,
                    password: password,
                    knownUIDLs: known
                )
            case .imap:
                fetched = try await IMAPClient.fetchNewMessages(
                    host: account.imapHost,
                    port: account.imapPort,
                    security: account.imapSecurity,
                    username: username,
                    password: password,
                    knownUIDs: known
                )
            }
        }

        let isPOP = !account.usesProtonBridge && account.receiveProtocol == .pop3
        return try storeFetched(fetched, refetch: refetch, accountID: account.id, isPOP: isPOP)
    }

    private func checkMailMicrosoft(_ account: AccountSettings) async throws -> CheckResult {
        guard !account.microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MailServiceError.missingMicrosoftClientID
        }
        guard KeychainStore.hasMicrosoftRefreshToken(accountID: account.id) else {
            throw MailServiceError.missingMicrosoftSignIn
        }

        let token = try await MicrosoftOAuthClient.shared.validAccessToken(
            clientId: account.microsoftClientId,
            tenant: account.microsoftTenant,
            accountID: account.id
        )
        var imported = try await GraphMailClient.fetchNewInboxMessages(
            accessToken: token,
            knownIDs: store.knownRemoteUIDs(for: account.id),
            accountID: account.id
        )
        let blocked = MailBlacklistStore.shared.apply(to: &imported)
        try store.upsertMany(imported)
        SavedAddressStore.shared.rememberSenders(from: imported)

        let staleGraph = store.messages.filter {
            guard $0.accountID == account.id || ($0.accountID == nil && $0.popUIDL?.hasPrefix("graph:") == true) else {
                return false
            }
            guard $0.popUIDL?.hasPrefix("graph:") == true else { return false }
            return !$0.hasHTML
                || $0.needsAttachmentRefresh
                || $0.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let refreshed = try await GraphMailClient.refreshPlainGraphMessages(
            accessToken: token,
            messages: staleGraph
        )
        let tagged = refreshed.map { message -> MailMessage in
            var copy = message
            if copy.accountID == nil {
                copy.accountID = account.id
            }
            return copy
        }
        try store.upsertMany(tagged)

        return CheckResult(imported: imported.count, blocked: blocked, refreshed: tagged.count)
    }

    func send(_ draft: MailMessage) async -> Bool {
        let account = store.account(for: draft.accountID) ?? store.account

        if account.authMethod == .microsoft {
            return await sendMicrosoft(draft, account: account)
        }
        if account.authMethod == .yahoo {
            return await sendYahoo(draft, account: account)
        }

        guard account.isConfigured else {
            lastError = "Configure your account in Settings first (receive + SMTP)."
            return false
        }

        isBusy = true
        statusMessage = "Sending via SMTP…"
        lastError = nil
        defer { isBusy = false }

        do {
            guard let password = try KeychainStore.loadPassword(accountID: account.id), !password.isEmpty else {
                lastError = "No password in Keychain. Save it in Settings."
                statusMessage = nil
                return false
            }

            if account.usesProtonBridge {
                try await sendThroughBridge(draft, account: account, password: password)
            } else {
                try await SMTPClient.send(
                    host: account.smtpHost,
                    port: account.smtpPort,
                    security: account.smtpSecurity,
                    username: account.username,
                    password: password,
                    from: account.emailAddress,
                    to: draft.to,
                    subject: draft.subject,
                    body: draft.body,
                    htmlBody: draft.htmlBody,
                    displayName: account.displayName,
                    attachments: Self.outboundAttachments(from: draft)
                )
            }

            var sent = draft
            sent.folder = .sent
            sent.originFolder = .sent
            sent.from = account.emailAddress
            sent.date = Date()
            sent.isRead = true
            sent.accountID = account.id
            try store.upsert(sent)
            statusMessage = "Message sent."
            return true
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
            return false
        }
    }

    private func sendThroughBridge(_ draft: MailMessage, account: AccountSettings, password: String) async throws {
        let secret = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = ProtonBridge.smtpEndpoint(for: account)
        let from = account.emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let users = ProtonBridge.usernames(username: account.username, email: from)
        guard !users.isEmpty else { throw MailServiceError.missingPassword }
        var lastFailure: Error?
        for user in users {
            do {
                try await SMTPClient.send(
                    host: ProtonBridge.host,
                    port: endpoint.port,
                    security: endpoint.security,
                    username: user,
                    password: secret,
                    from: from,
                    to: draft.to,
                    subject: draft.subject,
                    body: draft.body,
                    htmlBody: draft.htmlBody,
                    displayName: account.displayName,
                    attachments: Self.outboundAttachments(from: draft)
                )
                return
            } catch {
                lastFailure = error
                guard error.localizedDescription.contains("Bridge sign-in failed"),
                      ProtonBridge.isCredentialFailure(error.localizedDescription) else {
                    throw error
                }
            }
        }
        if let lastFailure { throw lastFailure }
    }

    private func sendYahoo(_ draft: MailMessage, account: AccountSettings) async -> Bool {
        guard KeychainStore.hasYahooRefreshToken(accountID: account.id) else {
            lastError = "Sign in with Yahoo in Settings first."
            return false
        }

        isBusy = true
        statusMessage = "Sending via Yahoo SMTP…"
        lastError = nil
        defer { isBusy = false }

        do {
            let token = try await YahooOAuthClient.shared.validAccessToken(
                clientId: account.yahooClientId,
                accountID: account.id
            )
            let user = account.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? account.emailAddress
                : account.username
            try await SMTPClient.send(
                host: account.smtpHost.isEmpty ? "smtp.mail.yahoo.com" : account.smtpHost,
                port: account.smtpPort > 0 ? account.smtpPort : 465,
                security: account.smtpSecurity,
                username: user,
                accessToken: token,
                from: account.emailAddress,
                to: draft.to,
                subject: draft.subject,
                body: draft.body,
                htmlBody: draft.htmlBody,
                displayName: account.displayName,
                attachments: Self.outboundAttachments(from: draft)
            )

            var sent = draft
            sent.folder = .sent
            sent.originFolder = .sent
            sent.from = account.emailAddress
            sent.date = Date()
            sent.isRead = true
            sent.accountID = account.id
            try store.upsert(sent)
            statusMessage = "Message sent via Yahoo."
            return true
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
            return false
        }
    }

    private func sendMicrosoft(_ draft: MailMessage, account: AccountSettings) async -> Bool {
        guard KeychainStore.hasMicrosoftRefreshToken(accountID: account.id) else {
            lastError = "Sign in with Microsoft in Settings first."
            return false
        }

        isBusy = true
        statusMessage = "Sending via Microsoft Graph…"
        lastError = nil
        defer { isBusy = false }

        do {
            let token = try await MicrosoftOAuthClient.shared.validAccessToken(
                clientId: account.microsoftClientId,
                tenant: account.microsoftTenant,
                accountID: account.id
            )
            try await GraphMailClient.sendMail(
                accessToken: token,
                subject: draft.subject,
                body: draft.body,
                htmlBody: draft.htmlBody,
                to: draft.to,
                attachments: Self.outboundAttachments(from: draft)
            )

            var sent = draft
            sent.folder = .sent
            sent.originFolder = .sent
            sent.from = account.emailAddress
            sent.date = Date()
            sent.isRead = true
            sent.accountID = account.id
            try store.upsert(sent)
            statusMessage = "Message sent via Microsoft."
            return true
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
            return false
        }
    }

    func saveDraft(_ draft: MailMessage) throws {
        var copy = draft
        copy.folder = .drafts
        copy.originFolder = .drafts
        if copy.accountID == nil {
            copy.accountID = store.account.id
        }
        try store.replaceDraft(copy)
        statusMessage = "Draft saved."
    }

    /// Real file parts for SMTP / Graph — every attachment with payload bytes (not path text).
    private static func outboundAttachments(from draft: MailMessage) -> [MailAttachment] {
        draft.attachments.filter { !$0.contentBase64.isEmpty }
    }

    /// Import `.eml` / Apple Mail `.emlx` / `.mbox` (and folders) into the selected mailbox.
    func importMail(destination: MailFolder? = nil) async {
        guard !isBusy else { return }
        let folder = destination ?? store.selectedFolder
        guard let urls = MailImportService.presentOpenPanel(destination: folder.storageFolder), !urls.isEmpty else {
            return
        }

        isBusy = true
        statusMessage = "Importing mail…"
        lastError = nil
        defer { isBusy = false }

        let known = store.knownRemoteUIDs()
        var (messages, result) = MailImportService.importURLs(
            urls,
            into: folder.storageFolder,
            destinationName: store.displayName(for: folder),
            knownUIDLs: known
        )
        let defaultID = folder.scopedAccountID ?? store.account.id
        messages = messages.map { message in
            var copy = message
            copy.accountID = defaultID
            return copy
        }
        do {
            if !messages.isEmpty {
                try store.upsertMany(messages)
                SavedAddressStore.shared.rememberSenders(from: messages)
                store.selectedFolder = folder
            }
            statusMessage = result.summary
            if result.imported == 0, result.failed > 0 {
                lastError = "Could not read some of the selected mail files."
            }
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
        }
    }

    func move(_ id: UUID, to folder: MailFolder) throws {
        try store.move(id, to: folder)
        statusMessage = "Moved to \(store.displayName(for: folder))."
    }

    /// Soft-delete: messages always go to Trash.
    func moveToTrash(_ id: UUID) throws {
        try store.move(id, to: .trash)
        statusMessage = "Moved to Trash."
    }

    func markAsSpam(_ id: UUID) throws {
        try store.move(id, to: .spam)
        statusMessage = "Marked as Spam."
    }

    func setFlag(_ id: UUID, color: MessageFlagColor?) throws {
        try store.setFlag(id, color: color)
        if let color {
            statusMessage = "Flagged \(color.title)."
        } else {
            statusMessage = "Flag cleared."
        }
    }

    func toggleFlag(_ id: UUID) throws {
        let wasFlagged = store.messages.first(where: { $0.id == id })?.isFlagged == true
        try store.toggleFlag(id)
        statusMessage = wasFlagged ? "Flag cleared." : "Flagged Orange."
    }

    /// Permanent delete — only for messages already in Trash.
    func deleteForever(_ id: UUID) throws {
        try store.deletePermanently(id)
        statusMessage = "Deleted forever."
    }

    /// Re-fetch Graph attachments for one message when opening it.
    func ensureAttachments(for id: UUID) async {
        guard let message = store.messages.first(where: { $0.id == id }),
              message.needsAttachmentRefresh,
              let remote = message.popUIDL,
              remote.hasPrefix("graph:") else { return }
        let account = store.account(for: message.accountID) ?? store.account
        guard account.authMethod == .microsoft,
              KeychainStore.hasMicrosoftRefreshToken(accountID: account.id) else { return }

        do {
            let token = try await MicrosoftOAuthClient.shared.validAccessToken(
                clientId: account.microsoftClientId,
                tenant: account.microsoftTenant,
                accountID: account.id
            )
            let refreshed = try await GraphMailClient.refreshPlainGraphMessages(
                accessToken: token,
                messages: [message],
                limit: 1
            )
            if !refreshed.isEmpty {
                let tagged = refreshed.map { item -> MailMessage in
                    var copy = item
                    if copy.accountID == nil {
                        copy.accountID = account.id
                    }
                    return copy
                }
                try store.upsertMany(tagged)
            } else if var marked = store.messages.first(where: { $0.id == id }) {
                // Nothing returned — avoid retrying forever on open.
                marked.attachmentsProbed = true
                try store.upsert(marked)
            }
        } catch let error as GraphMailClient.GraphError where error.isNotFound {
            if var marked = store.messages.first(where: { $0.id == id }) {
                marked.attachmentsProbed = true
                marked.remoteHasAttachments = !marked.viewableAttachments.isEmpty
                _ = try? store.upsert(marked)
            }
        } catch {
            // Keep the message readable; don't sticky-banner attachment misses.
        }
    }

    private func looksLikeMicrosoftHost(_ account: AccountSettings) -> Bool {
        if account.usesProtonBridge {
            return false
        }
        let receiveHost = (account.receiveProtocol == .imap ? account.imapHost : account.popHost).lowercased()
        return receiveHost.contains("office365")
            || receiveHost.contains("outlook.office")
            || receiveHost.contains("outlook.com")
            || receiveHost.contains("hotmail.com")
            || receiveHost.contains("live.com")
    }
}

enum MailServiceError: LocalizedError {
    case missingPassword
    case missingMicrosoftClientID
    case missingMicrosoftSignIn
    case missingYahooClientID
    case missingYahooSignIn

    var errorDescription: String? {
        switch self {
        case .missingPassword:
            return "No password in Keychain. Save it in Settings."
        case .missingMicrosoftClientID:
            return "Add your Azure Application (client) ID in Settings, then Sign in with Microsoft."
        case .missingMicrosoftSignIn:
            return "Sign in with Microsoft in Settings first."
        case .missingYahooClientID:
            return "Add your Yahoo Client ID in Settings, then Sign in with Yahoo."
        case .missingYahooSignIn:
            return "Sign in with Yahoo in Settings first."
        }
    }
}
