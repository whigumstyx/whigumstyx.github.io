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
}

/// Drag payload for moving one or more local messages between folders.
struct MailDragPayload: Codable, Transferable, Hashable {
    let messageIDs: [UUID]

    init(messageIDs: [UUID]) {
        self.messageIDs = messageIDs
    }

    init(messageID: UUID) {
        self.messageIDs = [messageID]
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
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(messageIDs, forKey: .messageIDs)
    }

    private enum CodingKeys: String, CodingKey {
        case messageIDs, messageID
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .dagomailMessage)
    }
}
