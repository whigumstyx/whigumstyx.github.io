import Foundation

@MainActor
final class MailService: ObservableObject {
    @Published var isBusy = false
    @Published var statusMessage: String?
    @Published var lastError: String?

    let store: MailStore

    init(store: MailStore) {
        self.store = store
    }

    func checkMail() async {
        guard !isBusy else { return }
        let account = store.account

        if account.authMethod == .microsoft {
            await checkMailMicrosoft(account)
            return
        }

        guard account.isConfigured else {
            lastError = "Configure your account in Settings first (receive + SMTP)."
            return
        }

        if looksLikeMicrosoftHost(account) {
            lastError = "Microsoft / Outlook hosts need Settings → Sign-in method → Microsoft 365 → Sign in with Microsoft. Password POP/IMAP is blocked by Microsoft."
            return
        }

        isBusy = true
        lastError = nil
        defer { isBusy = false }

        do {
            guard let password = try KeychainStore.loadPassword(), !password.isEmpty else {
                lastError = "No password in Keychain. Save it in Settings."
                statusMessage = nil
                return
            }

            let known = store.knownRemoteUIDs()
            let fetched: [POP3FetchedMessage]

            switch account.receiveProtocol {
            case .pop3:
                statusMessage = "Connecting to POP3…"
                fetched = try await POP3Client.fetchNewMessages(
                    host: account.popHost,
                    port: account.popPort,
                    useTLS: account.popUseTLS,
                    username: account.username,
                    password: password,
                    knownUIDLs: known
                )
            case .imap:
                statusMessage = "Connecting to IMAP…"
                fetched = try await IMAPClient.fetchNewMessages(
                    host: account.imapHost,
                    port: account.imapPort,
                    useTLS: account.imapUseTLS,
                    username: account.username,
                    password: password,
                    knownUIDs: known
                )
            }

            var imported: [MailMessage] = []
            for item in fetched {
                imported.append(RFC822Parser.parse(item.raw, folder: .inbox, uidl: item.uidl))
            }
            let blocked = MailBlacklistStore.shared.apply(to: &imported)
            try store.upsertMany(imported)
            SavedAddressStore.shared.rememberSenders(from: imported)
            let proto = account.receiveProtocol.rawValue
            if imported.isEmpty {
                statusMessage = "Up to date — no new \(proto) messages."
            } else if blocked > 0 {
                statusMessage = "Downloaded \(imported.count) via \(proto) (\(blocked) blocked → Trash)."
            } else {
                statusMessage = "Downloaded \(imported.count) new message\(imported.count == 1 ? "" : "s") via \(proto)."
            }
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
        }
    }

    private func checkMailMicrosoft(_ account: AccountSettings) async {
        guard !account.microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            lastError = "Add your Azure Application (client) ID in Settings, then Sign in with Microsoft."
            return
        }
        guard KeychainStore.hasMicrosoftRefreshToken() else {
            lastError = "Sign in with Microsoft in Settings first."
            return
        }

        isBusy = true
        statusMessage = "Fetching Inbox from Microsoft Graph…"
        lastError = nil
        defer { isBusy = false }

        do {
            let token = try await MicrosoftOAuthClient.shared.validAccessToken(
                clientId: account.microsoftClientId,
                tenant: account.microsoftTenant
            )
            var imported = try await GraphMailClient.fetchNewInboxMessages(
                accessToken: token,
                knownIDs: store.knownRemoteUIDs()
            )
            let blocked = MailBlacklistStore.shared.apply(to: &imported)
            try store.upsertMany(imported)
            SavedAddressStore.shared.rememberSenders(from: imported)

            // Upgrade older Graph downloads (HTML body / attachments).
            statusMessage = "Updating Microsoft messages…"
            let staleGraph = store.messages.filter {
                guard $0.popUIDL?.hasPrefix("graph:") == true else { return false }
                return !$0.hasHTML
                    || $0.needsAttachmentRefresh
                    || $0.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let refreshed = try await GraphMailClient.refreshPlainGraphMessages(
                accessToken: token,
                messages: staleGraph
            )
            try store.upsertMany(refreshed)

            if imported.isEmpty && refreshed.isEmpty {
                statusMessage = "Up to date — no new Microsoft messages."
            } else if imported.isEmpty {
                statusMessage = "Updated \(refreshed.count) message\(refreshed.count == 1 ? "" : "s")."
            } else if refreshed.isEmpty && blocked == 0 {
                statusMessage = "Downloaded \(imported.count) new Microsoft message\(imported.count == 1 ? "" : "s")."
            } else if refreshed.isEmpty {
                statusMessage = "Downloaded \(imported.count) Microsoft (\(blocked) blocked → Trash)."
            } else if blocked == 0 {
                statusMessage = "Downloaded \(imported.count) new, updated \(refreshed.count)."
            } else {
                statusMessage = "Downloaded \(imported.count) (\(blocked) blocked → Trash), updated \(refreshed.count)."
            }
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
        }
    }

    func send(_ draft: MailMessage) async -> Bool {
        let account = store.account

        if account.authMethod == .microsoft {
            return await sendMicrosoft(draft, account: account)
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
            guard let password = try KeychainStore.loadPassword(), !password.isEmpty else {
                lastError = "No password in Keychain. Save it in Settings."
                statusMessage = nil
                return false
            }

            try await SMTPClient.send(
                host: account.smtpHost,
                port: account.smtpPort,
                useTLS: account.smtpUseTLS,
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

            var sent = draft
            sent.folder = .sent
            sent.from = account.emailAddress
            sent.date = Date()
            sent.isRead = true
            try store.upsert(sent)
            statusMessage = "Message sent."
            return true
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
            return false
        }
    }

    private func sendMicrosoft(_ draft: MailMessage, account: AccountSettings) async -> Bool {
        guard KeychainStore.hasMicrosoftRefreshToken() else {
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
                tenant: account.microsoftTenant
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
            sent.from = account.emailAddress
            sent.date = Date()
            sent.isRead = true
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
        guard let urls = MailImportService.presentOpenPanel(destination: folder), !urls.isEmpty else {
            return
        }

        isBusy = true
        statusMessage = "Importing mail…"
        lastError = nil
        defer { isBusy = false }

        let known = store.knownRemoteUIDs()
        let (messages, result) = MailImportService.importURLs(
            urls,
            into: folder,
            destinationName: store.displayName(for: folder),
            knownUIDLs: known
        )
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
        let account = store.account
        guard account.authMethod == .microsoft,
              KeychainStore.hasMicrosoftRefreshToken() else { return }

        do {
            let token = try await MicrosoftOAuthClient.shared.validAccessToken(
                clientId: account.microsoftClientId,
                tenant: account.microsoftTenant
            )
            let refreshed = try await GraphMailClient.refreshPlainGraphMessages(
                accessToken: token,
                messages: [message],
                limit: 1
            )
            if !refreshed.isEmpty {
                try store.upsertMany(refreshed)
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
        let hosts = [account.popHost, account.imapHost, account.smtpHost]
            .map { $0.lowercased() }
        return hosts.contains { host in
            host.contains("office365")
                || host.contains("outlook.office")
                || host.contains("outlook.com")
                || host.contains("hotmail.com")
                || host.contains("live.com")
        }
    }
}
