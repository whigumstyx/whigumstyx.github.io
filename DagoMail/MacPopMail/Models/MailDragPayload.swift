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

/// Drag payload for moving a local message between folders.
struct MailDragPayload: Codable, Transferable, Hashable {
    let messageID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .dagomailMessage)
    }
}
