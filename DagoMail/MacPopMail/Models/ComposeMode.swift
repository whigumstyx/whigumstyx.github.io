import Foundation

enum ComposeMode: Equatable, Hashable {
    case new
    case draft(MailMessage)
    case reply(MailMessage)
    case replyAll(MailMessage)
    case forward(MailMessage)

    var navigationTitle: String {
        switch self {
        case .new: return "New Message"
        case .draft: return "Edit Draft"
        case .reply: return "Reply"
        case .replyAll: return "Reply All"
        case .forward: return "Forward"
        }
    }
}
