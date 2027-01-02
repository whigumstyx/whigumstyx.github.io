import Foundation

/// System mailboxes plus user-created folders.
enum MailFolder: Hashable, Identifiable {
    case inbox
    case sent
    case drafts
    case spam
    case trash
    case custom(UUID)
    /// Alias to a local custom folder. Messages stay in the target folder.
    case favorite(UUID)
    /// Account header. Messages stay in that account’s Inbox.
    case account(UUID)
    /// One system mailbox that belongs to one account. `box` is Inbox, Sent, Drafts, Spam, or Trash.
    case accountBox(UUID, String)

    var id: String {
        switch self {
        case .inbox: return "Inbox"
        case .sent: return "Sent"
        case .drafts: return "Drafts"
        case .spam: return "Spam"
        case .trash: return "Trash"
        case .custom(let uuid): return "custom:\(uuid.uuidString)"
        case .favorite(let uuid): return "favorite:\(uuid.uuidString)"
        case .account(let uuid): return "account:\(uuid.uuidString)"
        case .accountBox(let uuid, let box): return "accountbox:\(uuid.uuidString):\(box)"
        }
    }

    /// Folder stored on each message. Account rows resolve to that mailbox.
    var storageFolder: MailFolder {
        switch self {
        case .account:
            return .inbox
        case .accountBox(_, let box):
            return Self.systemFolder(named: box)
        default:
            return self
        }
    }

    /// Account that owns this sidebar row, if the row is inside an account.
    var scopedAccountID: UUID? {
        switch self {
        case .account(let uuid), .accountBox(let uuid, _):
            return uuid
        default:
            return nil
        }
    }

    static func accountMailbox(_ accountID: UUID, _ box: MailFolder) -> MailFolder {
        .accountBox(accountID, box.storageFolder.id)
    }

    static func systemFolder(named raw: String) -> MailFolder {
        switch raw {
        case "Sent": return .sent
        case "Drafts": return .drafts
        case "Spam": return .spam
        case "Trash": return .trash
        default: return .inbox
        }
    }

    var isSystem: Bool {
        if case .custom = self { return false }
        return true
    }

    /// Account header rows are not drop targets. The mailboxes under an account are.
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
        case .favorite:
            return "Favorite"
        case .account:
            return "Account"
        case .accountBox(_, let box):
            return Self.systemFolder(named: box).displayName(customFolders: customFolders)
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
        case .favorite: return "folder"
        case .account: return "envelope"
        case .accountBox(_, let box):
            return Self.systemFolder(named: box).systemImage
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
            } else if raw.hasPrefix("favorite:"),
                      let uuid = UUID(uuidString: String(raw.dropFirst("favorite:".count))) {
                self = .favorite(uuid)
            } else if raw.hasPrefix("accountbox:") {
                let rest = String(raw.dropFirst("accountbox:".count))
                let parts = rest.split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2, let uuid = UUID(uuidString: parts[0]) {
                    self = .accountBox(uuid, parts[1])
                } else {
                    self = .inbox
                }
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
    /// Path of the mailbox or folder this was imported from, so importing it again reuses this folder.
    var importSource: String?
    /// Order among folders that share the same parent. Missing on older saves.
    var sortIndex: Int?
    /// SF Symbol shown on the folder. Missing keeps the plain folder drawing.
    var iconName: String?
    /// Folder drawing color as `#RRGGBB`. Missing keeps the current folder look.
    var folderColor: String?

    init(
        id: UUID = UUID(),
        name: String,
        parentID: UUID? = nil,
        importSource: String? = nil,
        sortIndex: Int? = nil,
        iconName: String? = nil,
        folderColor: String? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.parentID = parentID
        self.importSource = importSource
        self.sortIndex = sortIndex
        self.iconName = iconName
        self.folderColor = folderColor
    }

    var asFolder: MailFolder { .custom(id) }
}

/// Alias to a local folder in the sidebar. Renaming and customizing affects only the alias.
struct FavoriteMailFolder: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    /// Local folder this favorite opens.
    var targetFolderID: UUID
    var sortIndex: Int?
    var iconName: String?
    /// Folder drawing color as `#RRGGBB`.
    var folderColor: String?
    /// When set, the favorite sits in the mailbox group in the sidebar.
    var mailboxAccountID: UUID?
    /// System mailbox id (`Inbox`, `Sent`, …) when grouped with an account mailbox.
    var mailboxBox: String?
    /// Listed in the Favorite Folders section instead of inline below the target folder.
    var pinnedInFavoriteSection: Bool?

    init(
        id: UUID = UUID(),
        name: String,
        targetFolderID: UUID,
        sortIndex: Int? = nil,
        iconName: String? = nil,
        folderColor: String? = nil,
        mailboxAccountID: UUID? = nil,
        mailboxBox: String? = nil,
        pinnedInFavoriteSection: Bool? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.targetFolderID = targetFolderID
        self.sortIndex = sortIndex
        self.iconName = iconName
        self.folderColor = folderColor
        self.mailboxAccountID = mailboxAccountID
        self.mailboxBox = mailboxBox
        self.pinnedInFavoriteSection = pinnedInFavoriteSection
    }

    var asFolder: MailFolder { .favorite(id) }
}

enum FavoriteMailFolderPlacement: Equatable {
    case before(UUID)
    case after(UUID)
}

/// Where a dragged local folder should land in the Folders tree.
enum MailFolderPlacement: Equatable {
    /// Nest under this folder, as its last child.
    case into(UUID)
    /// Become a sibling immediately before this folder.
    case before(UUID)
    /// Become a sibling immediately after this folder.
    case after(UUID)
    /// Move to the top level of Folders, after the current top-level folders.
    case topLevel
}
