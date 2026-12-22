import Foundation

/// System mailboxes plus user-created folders.
enum MailFolder: Hashable, Identifiable {
    case inbox
    case sent
    case drafts
    case spam
    case trash
    case custom(UUID)
    /// Inbox view for one saved account. Messages stay in the shared Inbox.
    case account(UUID)

    var id: String {
        switch self {
        case .inbox: return "Inbox"
        case .sent: return "Sent"
        case .drafts: return "Drafts"
        case .spam: return "Spam"
        case .trash: return "Trash"
        case .custom(let uuid): return "custom:\(uuid.uuidString)"
        case .account(let uuid): return "account:\(uuid.uuidString)"
        }
    }

    var isSystem: Bool {
        if case .custom = self { return false }
        return true
    }

    var isAccountMailbox: Bool {
        if case .account = self { return true }
        return false
    }

    var isCustom: Bool { !isSystem }

    static let systemCases: [MailFolder] = [.inbox, .sent, .drafts, .spam, .trash]

    func displayName(customFolders: [CustomMailFolder]) -> String {
        switch self {
        case .inbox: return "Inbox"
        case .sent: return "Sent"
        case .drafts: return "Drafts"
        case .spam: return "Spam"
        case .trash: return "Trash"
        case .custom(let uuid):
            return customFolders.first(where: { $0.id == uuid })?.name ?? "Folder"
        case .account:
            return "Account"
        }
    }

    var systemImage: String {
        switch self {
        case .inbox: return "tray"
        case .sent: return "paperplane"
        case .drafts: return "doc"
        case .spam: return "xmark.bin"
        case .trash: return "trash"
        case .custom: return "folder"
        case .account: return "envelope"
        }
    }
}

extension MailFolder: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "Inbox": self = .inbox
        case "Sent": self = .sent
        case "Drafts": self = .drafts
        case "Spam": self = .spam
        case "Trash": self = .trash
        default:
            if raw.hasPrefix("custom:"),
               let uuid = UUID(uuidString: String(raw.dropFirst("custom:".count))) {
                self = .custom(uuid)
            } else if raw.hasPrefix("account:"),
                      let uuid = UUID(uuidString: String(raw.dropFirst("account:".count))) {
                self = .account(uuid)
            } else if let uuid = UUID(uuidString: raw) {
                // Older experimental encodings.
                self = .custom(uuid)
            } else {
                self = .inbox
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(id)
    }
}

/// User-created mailbox stored locally.
struct CustomMailFolder: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    /// Optional nesting under another custom folder.
    var parentID: UUID?

    init(id: UUID = UUID(), name: String, parentID: UUID? = nil) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.parentID = parentID
    }

    var asFolder: MailFolder { .custom(id) }
}
