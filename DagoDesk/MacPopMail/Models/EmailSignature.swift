import Foundation

/// A named plain-text signature that can be inserted into outgoing mail.
struct EmailSignature: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var body: String

    init(id: UUID = UUID(), name: String, body: String) {
        self.id = id
        self.name = name
        self.body = body
    }
}
