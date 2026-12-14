import Foundation

struct MailMessage: Identifiable, Codable, Hashable {
    var id: UUID
    var folder: MailFolder
    var from: String
    var to: String
    var subject: String
    /// Plain-text body (list preview + compose quote).
    var body: String
    /// HTML body when available (Microsoft Graph / rich mail).
    var htmlBody: String?
    var date: Date
    var isRead: Bool
    /// Remote POP3 UIDL / IMAP UID / Graph id when known (used to skip re-download).
    var popUIDL: String?

    init(
        id: UUID = UUID(),
        folder: MailFolder,
        from: String,
        to: String,
        subject: String,
        body: String,
        htmlBody: String? = nil,
        date: Date = Date(),
        isRead: Bool = false,
        popUIDL: String? = nil
    ) {
        self.id = id
        self.folder = folder
        self.from = from
        self.to = to
        self.subject = subject
        self.body = body
        self.htmlBody = htmlBody
        self.date = date
        self.isRead = isRead
        self.popUIDL = popUIDL
    }

    var hasHTML: Bool {
        guard let htmlBody else { return false }
        return !htmlBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var preview: String {
        let cleaned = body
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return "(No content)" }
        return String(cleaned.prefix(120))
    }

    var displaySubject: String {
        subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "(No subject)"
            : subject
    }
}
