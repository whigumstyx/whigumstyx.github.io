import Foundation

@MainActor
final class MailStore: ObservableObject {
    @Published private(set) var messages: [MailMessage] = []
    @Published var account: AccountSettings = .empty
    /// Shared with the Folder menu and sidebar.
    @Published var selectedFolder: MailFolder = .inbox
    /// Shared with Flag menu / toolbar (selected message in the list).
    @Published var selectedMessageID: UUID?

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private var rootURL: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("MacPopMail", isDirectory: true)
    }

    private var messagesURL: URL {
        rootURL.appendingPathComponent("messages.json")
    }

    private var accountURL: URL {
        rootURL.appendingPathComponent("account.json")
    }

    func load() {
        try? fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: messagesURL),
           let decoded = try? decoder.decode([MailMessage].self, from: data) {
            messages = decoded.sorted { $0.date > $1.date }
        }
        if let data = try? Data(contentsOf: accountURL),
           let decoded = try? decoder.decode(AccountSettings.self, from: data) {
            account = decoded
        }
    }

    func saveAccount(_ settings: AccountSettings) throws {
        account = settings
        try persistAccount()
    }

    func messages(in folder: MailFolder) -> [MailMessage] {
        messages.filter { $0.folder == folder }.sorted { $0.date > $1.date }
    }

    func knownPOPUIDLs() -> Set<String> {
        knownRemoteUIDs()
    }

    /// Remote IDs from POP UIDL or IMAP UID (stored in `MailMessage.popUIDL`).
    func knownRemoteUIDs() -> Set<String> {
        Set(messages.compactMap(\.popUIDL))
    }

    @discardableResult
    func upsert(_ message: MailMessage) throws -> MailMessage {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
        } else if let uidl = message.popUIDL,
                  let index = messages.firstIndex(where: { $0.popUIDL == uidl }) {
            var merged = message
            merged.id = messages[index].id
            merged.isRead = messages[index].isRead
            messages[index] = merged
        } else {
            messages.insert(message, at: 0)
        }
        messages.sort { $0.date > $1.date }
        try persistMessages()
        return message
    }

    func upsertMany(_ newMessages: [MailMessage]) throws {
        for message in newMessages {
            try upsert(message)
        }
    }

    func markRead(_ id: UUID, isRead: Bool = true) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].isRead = isRead
        try persistMessages()
    }

    func setFlag(_ id: UUID, color: MessageFlagColor?) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].flagColor = color
        try persistMessages()
    }

    func toggleFlag(_ id: UUID, defaultColor: MessageFlagColor = .orange) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        if messages[index].flagColor == nil {
            messages[index].flagColor = defaultColor
        } else {
            messages[index].flagColor = nil
        }
        try persistMessages()
    }

    var selectedMessage: MailMessage? {
        guard let selectedMessageID else { return nil }
        return messages.first { $0.id == selectedMessageID }
    }

    func move(_ id: UUID, to folder: MailFolder) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].folder = folder
        try persistMessages()
    }

    func deletePermanently(_ id: UUID) throws {
        messages.removeAll { $0.id == id }
        try persistMessages()
    }

    func replaceDraft(_ draft: MailMessage) throws {
        messages.removeAll { $0.id == draft.id }
        messages.insert(draft, at: 0)
        try persistMessages()
    }

    private func persistMessages() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(messages)
        try data.write(to: messagesURL, options: .atomic)
    }

    private func persistAccount() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(account)
        try data.write(to: accountURL, options: .atomic)
    }
}
