import Foundation

struct MailMessage: Identifiable, Codable, Hashable {
    var id: UUID
    var folder: MailFolder
    var from: String
    var to: String
    /// Carbon-copy recipients when known (Graph / RFC822 Cc).
    var cc: String
    /// Reply-To header when present (Graph / RFC822 Reply-To).
    var replyTo: String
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
    /// Graph/server reported that this message has attachments.
    var remoteHasAttachments: Bool
    /// True after we have listed/downloaded attachments for this message at least once.
    var attachmentsProbed: Bool

    init(
        id: UUID = UUID(),
        folder: MailFolder,
        from: String,
        to: String,
        cc: String = "",
        replyTo: String = "",
        subject: String,
        body: String,
        htmlBody: String? = nil,
        date: Date = Date(),
        isRead: Bool = false,
        flagColor: MessageFlagColor? = nil,
        popUIDL: String? = nil,
        attachments: [MailAttachment] = [],
        remoteHasAttachments: Bool = false,
        attachmentsProbed: Bool = false
    ) {
        self.id = id
        self.folder = folder
        self.from = from
        self.to = to
        self.cc = cc
        self.replyTo = replyTo
        self.subject = subject
        self.body = body
        self.htmlBody = htmlBody
        self.date = date
        self.isRead = isRead
        self.flagColor = flagColor
        self.popUIDL = popUIDL
        self.attachments = attachments
        self.remoteHasAttachments = remoteHasAttachments || !attachments.isEmpty
        self.attachmentsProbed = attachmentsProbed || !attachments.isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case id, folder, from, to, cc, replyTo, subject, body, htmlBody, date, isRead, isFlagged, flagColor, popUIDL, attachments, remoteHasAttachments, attachmentsProbed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        folder = try c.decode(MailFolder.self, forKey: .folder)
        from = try c.decode(String.self, forKey: .from)
        to = try c.decode(String.self, forKey: .to)
        cc = try c.decodeIfPresent(String.self, forKey: .cc) ?? ""
        replyTo = try c.decodeIfPresent(String.self, forKey: .replyTo) ?? ""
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
        remoteHasAttachments = try c.decodeIfPresent(Bool.self, forKey: .remoteHasAttachments) ?? !attachments.isEmpty
        attachmentsProbed = try c.decodeIfPresent(Bool.self, forKey: .attachmentsProbed) ?? !attachments.isEmpty
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(folder, forKey: .folder)
        try c.encode(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try c.encode(cc, forKey: .cc)
        try c.encode(replyTo, forKey: .replyTo)
        try c.encode(subject, forKey: .subject)
        try c.encode(body, forKey: .body)
        try c.encodeIfPresent(htmlBody, forKey: .htmlBody)
        try c.encode(date, forKey: .date)
        try c.encode(isRead, forKey: .isRead)
        try c.encode(flagColor != nil, forKey: .isFlagged)
        try c.encodeIfPresent(flagColor, forKey: .flagColor)
        try c.encodeIfPresent(popUIDL, forKey: .popUIDL)
        try c.encode(attachments, forKey: .attachments)
        try c.encode(remoteHasAttachments, forKey: .remoteHasAttachments)
        try c.encode(attachmentsProbed, forKey: .attachmentsProbed)
    }

    var isFlagged: Bool { flagColor != nil }

    var hasHTML: Bool {
        guard let htmlBody else { return false }
        return !htmlBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var viewableAttachments: [MailAttachment] {
        attachments.filter { attachment in
            guard !attachment.contentBase64.isEmpty else { return false }
            let mime = attachment.mimeType.lowercased()
            let name = attachment.filename.lowercased()
            // Hide unnamed CID inline images; keep named files (pdf/docx/etc) even if marked inline.
            if attachment.isInline, mime.hasPrefix("image/") {
                let looksNamed = name.contains(".") && !name.hasPrefix("image00") && name != "image.png" && name != "image.jpg"
                return looksNamed
            }
            return true
        }
    }

    var hasViewableAttachments: Bool {
        !viewableAttachments.isEmpty
    }

    /// True when the server claims attachments but we do not have downloadable files yet.
    var needsAttachmentRefresh: Bool {
        !attachmentsProbed || (remoteHasAttachments && viewableAttachments.isEmpty)
    }

    /// To line for the detail header (falls back to Cc when To was empty).
    var displayTo: String {
        let trimmedTo = to.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTo.isEmpty { return trimmedTo }
        let trimmedCc = cc.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedCc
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

    /// Prefer a friendly display name when the From header includes one.
    var displayFrom: String {
        let trimmed = from.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "(Unknown sender)" }
        if let name = MailAddressParsing.displayName(from: trimmed) { return name }
        return trimmed
    }
}
