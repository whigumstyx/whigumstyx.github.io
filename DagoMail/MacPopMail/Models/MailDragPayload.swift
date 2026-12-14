import Foundation
import UniformTypeIdentifiers
import CoreTransferable

/// Drag payload for moving a local message between folders.
struct MailDragPayload: Codable, Transferable, Hashable {
    let messageID: UUID

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(contentType: .data) { payload in
            try JSONEncoder().encode(payload)
        } importing: { data in
            try JSONDecoder().decode(MailDragPayload.self, from: data)
        }
    }
}
