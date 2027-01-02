import Foundation
import UniformTypeIdentifiers
import CoreTransferable

extension UTType {
    /// In-app drag of a mailbox message (folder moves).
    static var dagomailMessage: UTType {
        UTType(exportedAs: "com.whigumstyx.MacPopMail.message-drag")
    }

    /// In-app drag of a mail attachment into compose.
    static var dagomailAttachment: UTType {
        UTType(exportedAs: "com.whigumstyx.MacPopMail.attachment-drag")
    }

    /// In-app drag of a local mail folder in the sidebar tree.
    static var dagomailFolder: UTType {
        UTType(exportedAs: "com.whigumstyx.dagodesk.mail-folder-drag")
    }

    /// In-app drag of a favorite-folder alias in the sidebar.
    static var dagomailFavoriteFolder: UTType {
        UTType(exportedAs: "com.whigumstyx.dagodesk.mail-favorite-folder-drag")
    }
}

/// Drag payload for moving one or more local messages between folders.
struct MailDragPayload: Codable, Transferable, Hashable {
    let messageIDs: [UUID]
    /// The rows the user dragged, without the rest of their conversations. Messages copies these.
    let copyIDs: [UUID]

    init(messageIDs: [UUID], copyIDs: [UUID]? = nil) {
        self.messageIDs = messageIDs
        self.copyIDs = copyIDs ?? messageIDs
    }

    init(messageID: UUID) {
        self.messageIDs = [messageID]
        self.copyIDs = [messageID]
    }

    /// Backward-compatible decode for older single-id payloads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let ids = try container.decodeIfPresent([UUID].self, forKey: .messageIDs) {
            messageIDs = ids
        } else if let id = try container.decodeIfPresent(UUID.self, forKey: .messageID) {
            messageIDs = [id]
        } else {
            messageIDs = []
        }
        copyIDs = try container.decodeIfPresent([UUID].self, forKey: .copyIDs) ?? messageIDs
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(messageIDs, forKey: .messageIDs)
        try container.encode(copyIDs, forKey: .copyIDs)
    }

    private enum CodingKeys: String, CodingKey {
        case messageIDs, messageID, copyIDs
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .dagomailMessage)
    }
}
