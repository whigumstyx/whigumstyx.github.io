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
    /// Colored flag; `nil` means no flag.
    var flagColor: MessageFlagColor?
    /// Remote POP3 UIDL / IMAP UID / Graph id when known (used to skip re-download).
    var popUIDL: String?
    /// File attachments available to open / save.
    var attachments: [MailAttachment]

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
        flagColor: MessageFlagColor? = nil,
        popUIDL: String? = nil,
        attachments: [MailAttachment] = []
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
        self.flagColor = flagColor
        self.popUIDL = popUIDL
        self.attachments = attachments
    }

    enum CodingKeys: String, CodingKey {
        case id, folder, from, to, subject, body, htmlBody, date, isRead, isFlagged, flagColor, popUIDL, attachments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        folder = try c.decode(MailFolder.self, forKey: .folder)
        from = try c.decode(String.self, forKey: .from)
        to = try c.decode(String.self, forKey: .to)
        subject = try c.decode(String.self, forKey: .subject)
        body = try c.decode(String.self, forKey: .body)
        htmlBody = try c.decodeIfPresent(String.self, forKey: .htmlBody)
        date = try c.decode(Date.self, forKey: .date)
        isRead = try c.decodeIfPresent(Bool.self, forKey: .isRead) ?? false
        if let color = try c.decodeIfPresent(MessageFlagColor.self, forKey: .flagColor) {
            flagColor = color
        } else if try c.decodeIfPresent(Bool.self, forKey: .isFlagged) == true {
            flagColor = .orange
        } else {
            flagColor = nil
        }
        popUIDL = try c.decodeIfPresent(String.self, forKey: .popUIDL)
        attachments = try c.decodeIfPresent([MailAttachment].self, forKey: .attachments) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(folder, forKey: .folder)
        try c.encode(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try c.encode(subject, forKey: .subject)
        try c.encode(body, forKey: .body)
        try c.encodeIfPresent(htmlBody, forKey: .htmlBody)
        try c.encode(date, forKey: .date)
        try c.encode(isRead, forKey: .isRead)
        try c.encode(flagColor != nil, forKey: .isFlagged)
        try c.encodeIfPresent(flagColor, forKey: .flagColor)
        try c.encodeIfPresent(popUIDL, forKey: .popUIDL)
        try c.encode(attachments, forKey: .attachments)
    }

    var isFlagged: Bool { flagColor != nil }

    var hasHTML: Bool {
        guard let htmlBody else { return false }
        return !htmlBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var viewableAttachments: [MailAttachment] {
        attachments.filter { !$0.isInline && !$0.contentBase64.isEmpty }
    }

    var hasViewableAttachments: Bool {
        !viewableAttachments.isEmpty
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
