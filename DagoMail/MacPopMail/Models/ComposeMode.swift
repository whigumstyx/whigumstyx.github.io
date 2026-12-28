import Foundation

enum ComposeMode: Equatable, Hashable {
    case new
    case draft(MailMessage)
    case reply(MailMessage)
    case replyAll(MailMessage)
    case forward(MailMessage)

    /// Message being replied to / forwarded (nil for new / draft).
    var sourceMessage: MailMessage? {
        switch self {
        case .reply(let message), .replyAll(let message), .forward(let message):
            return message
        case .new, .draft:
            return nil
        }
    }

    var navigationTitle: String {
        chromeTitle
    }

    /// Window / toolbar title — Reply to Name, email when a source exists.
    var chromeTitle: String {
        switch self {
        case .new:
            return "New Message"
        case .draft:
            return "Edit Draft"
        case .reply(let message):
            return "Reply to \(Self.senderLabel(for: message))"
        case .replyAll(let message):
            return "Reply All to \(Self.senderLabel(for: message))"
        case .forward(let message):
            return "Forward from \(Self.senderLabel(for: message))"
        }
    }

    /// "Name, email@host" (falls back to whichever part exists).
    private static func senderLabel(for message: MailMessage) -> String {
        let raw = message.from.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = MailAddressParsing.extract(raw)
        let name = MailAddressParsing.displayName(from: raw)
            ?? (email.isEmpty || email == raw ? nil : message.displayFrom)

        if let name, !name.isEmpty, !email.isEmpty, name.caseInsensitiveCompare(email) != .orderedSame {
            return "\(name), \(email)"
        }
        if let name, !name.isEmpty { return name }
        if !email.isEmpty { return email }
        return "(Unknown sender)"
    }
}
