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
        guard account.isConfigured else {
            lastError = "Configure your POP/SMTP account in Settings first."
            return
        }

        isBusy = true
        statusMessage = "Connecting to POP3…"
        lastError = nil
        defer { isBusy = false }

        do {
            guard let password = try KeychainStore.loadPassword(), !password.isEmpty else {
                lastError = "No password in Keychain. Save it in Settings."
                statusMessage = nil
                return
            }

            let known = store.knownPOPUIDLs()
            let fetched = try await POP3Client.fetchNewMessages(
                host: account.popHost,
                port: account.popPort,
                useTLS: account.popUseTLS,
                username: account.username,
                password: password,
                knownUIDLs: known
            )

            var imported: [MailMessage] = []
            for item in fetched {
                imported.append(RFC822Parser.parse(item.raw, folder: .inbox, uidl: item.uidl))
            }
            try store.upsertMany(imported)
            statusMessage = imported.isEmpty
                ? "Up to date — no new messages."
                : "Downloaded \(imported.count) new message\(imported.count == 1 ? "" : "s")."
        } catch {
            lastError = error.localizedDescription
            statusMessage = nil
        }
    }

    func send(_ draft: MailMessage) async -> Bool {
        let account = store.account
        guard account.isConfigured else {
            lastError = "Configure your POP/SMTP account in Settings first."
            return false
        }

        isBusy = true
        statusMessage = "Sending…"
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
                displayName: account.displayName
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

    func saveDraft(_ draft: MailMessage) throws {
        var copy = draft
        copy.folder = .drafts
        try store.replaceDraft(copy)
        statusMessage = "Draft saved."
    }

    func moveToTrash(_ id: UUID) throws {
        try store.move(id, to: .trash)
    }

    func deleteForever(_ id: UUID) throws {
        try store.deletePermanently(id)
    }
}
