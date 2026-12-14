import Foundation

enum MailFolder: String, CaseIterable, Identifiable, Codable, Hashable {
    case inbox = "Inbox"
    case sent = "Sent"
    case drafts = "Drafts"
    case spam = "Spam"
    case trash = "Trash"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .inbox: return "tray"
        case .sent: return "paperplane"
        case .drafts: return "doc"
        case .spam: return "xmark.bin"
        case .trash: return "trash"
        }
    }
}
