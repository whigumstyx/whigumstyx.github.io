import Foundation

struct MailMessage: Identifiable, Codable, Hashable {
    var id: UUID
    var folder: MailFolder
    /// Folder where this message first lived (Inbox/Sent/Drafts/custom…). Kept across moves so
    /// Mark as Unread can restore it from Trash/Spam/etc.
    var originFolder: MailFolder
    var from: String
    var to: String
    /// Carbon-copy recipients when known (Graph / RFC822 Cc).
    var cc: String
    /// Reply-To header when present (Graph / RFC822 Reply-To).
    var replyTo: String
    /// RFC 2919 `List-Id` when present (mailing lists / many bulk senders).
    var listId: String
    /// RFC 2369 `List-Unsubscribe` raw value (`<mailto:…>`, `<https://…>`, or both).
    var listUnsubscribe: String
    /// True when `Precedence: list` / `bulk` was set without List-* headers.
    var mailingListHint: Bool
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
    /// RFC 5322 `Message-ID` (angle brackets stripped, lowercased when stored).
    var rfcMessageID: String
    /// RFC 5322 `In-Reply-To` (angle brackets stripped).
    var inReplyTo: String
    /// RFC 5322 `References` header (space-separated ids, as stored).
    var references: String
    /// Microsoft Graph `conversationId` when available.
    var conversationId: String
    /// Which configured account downloaded or sent this message (nil = legacy / unknown).
    var accountID: UUID?
    /// Which MIME decoder read this message; see `RFC822Parser.currentMIMEVersion`.
    var mimeVersion: Int

    init(
        id: UUID = UUID(),
        folder: MailFolder,
        originFolder: MailFolder? = nil,
        from: String,
        to: String,
        cc: String = "",
        replyTo: String = "",
        listId: String = "",
        listUnsubscribe: String = "",
        mailingListHint: Bool = false,
        subject: String,
        body: String,
        htmlBody: String? = nil,
        date: Date = Date(),
        isRead: Bool = false,
        flagColor: MessageFlagColor? = nil,
        popUIDL: String? = nil,
        attachments: [MailAttachment] = [],
        remoteHasAttachments: Bool = false,
        attachmentsProbed: Bool = false,
        rfcMessageID: String = "",
        inReplyTo: String = "",
        references: String = "",
        conversationId: String = "",
        accountID: UUID? = nil,
        mimeVersion: Int = RFC822Parser.currentMIMEVersion
    ) {
        self.id = id
        self.folder = folder
        self.originFolder = originFolder ?? Self.defaultOriginFolder(for: folder)
        self.from = from
        self.to = to
        self.cc = cc
        self.replyTo = replyTo
        self.listId = listId
        self.listUnsubscribe = listUnsubscribe
        self.mailingListHint = mailingListHint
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
        self.rfcMessageID = Self.normalizeMessageID(rfcMessageID)
        self.inReplyTo = Self.normalizeMessageID(inReplyTo)
        self.references = references.trimmingCharacters(in: .whitespacesAndNewlines)
        self.conversationId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountID = accountID
        self.mimeVersion = mimeVersion
    }

    /// For legacy messages without `originFolder`: Trash/Spam → Inbox; otherwise current folder.
    static func defaultOriginFolder(for folder: MailFolder) -> MailFolder {
        switch folder {
        case .trash, .spam:
            return .inbox
        default:
            return folder
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, folder, originFolder, from, to, cc, replyTo, listId, listUnsubscribe, mailingListHint, subject, body, htmlBody, date, isRead, isFlagged, flagColor, popUIDL, attachments, remoteHasAttachments, attachmentsProbed
        case rfcMessageID, inReplyTo, references, conversationId, accountID, mimeVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        folder = try c.decode(MailFolder.self, forKey: .folder)
        originFolder = try c.decodeIfPresent(MailFolder.self, forKey: .originFolder)
            ?? Self.defaultOriginFolder(for: folder)
        from = try c.decode(String.self, forKey: .from)
        to = try c.decode(String.self, forKey: .to)
        cc = try c.decodeIfPresent(String.self, forKey: .cc) ?? ""
        replyTo = try c.decodeIfPresent(String.self, forKey: .replyTo) ?? ""
        listId = try c.decodeIfPresent(String.self, forKey: .listId) ?? ""
        listUnsubscribe = try c.decodeIfPresent(String.self, forKey: .listUnsubscribe) ?? ""
        mailingListHint = try c.decodeIfPresent(Bool.self, forKey: .mailingListHint) ?? false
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
        rfcMessageID = Self.normalizeMessageID(try c.decodeIfPresent(String.self, forKey: .rfcMessageID) ?? "")
        inReplyTo = Self.normalizeMessageID(try c.decodeIfPresent(String.self, forKey: .inReplyTo) ?? "")
        references = try c.decodeIfPresent(String.self, forKey: .references) ?? ""
        conversationId = try c.decodeIfPresent(String.self, forKey: .conversationId) ?? ""
        accountID = try c.decodeIfPresent(UUID.self, forKey: .accountID)
        mimeVersion = try c.decodeIfPresent(Int.self, forKey: .mimeVersion) ?? RFC822Parser.legacyMIMEVersion
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(folder, forKey: .folder)
        try c.encode(originFolder, forKey: .originFolder)
        try c.encode(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try c.encode(cc, forKey: .cc)
        try c.encode(replyTo, forKey: .replyTo)
        try c.encode(listId, forKey: .listId)
        try c.encode(listUnsubscribe, forKey: .listUnsubscribe)
        try c.encode(mailingListHint, forKey: .mailingListHint)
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
        try c.encode(rfcMessageID, forKey: .rfcMessageID)
        try c.encode(inReplyTo, forKey: .inReplyTo)
        try c.encode(references, forKey: .references)
        try c.encode(conversationId, forKey: .conversationId)
        try c.encodeIfPresent(accountID, forKey: .accountID)
        try c.encode(mimeVersion, forKey: .mimeVersion)
    }

    static func normalizeMessageID(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    /// Subject with Re:/Fwd:/… prefixes stripped for conversation matching.
    var normalizedThreadSubject: String {
        Self.normalizeThreadSubject(subject)
    }

    /// Compiled once — recreating NSRegularExpression per message pegged CPU at launch.
    private static let replyPrefixRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"^(?i)((re|fw|fwd|aw|sv|vs|antw|antwort)\s*(\[\d+\])?\s*:)\s*"#
    )

    static func normalizeThreadSubject(_ subject: String) -> String {
        var value = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = replyPrefixRegex else { return value.lowercased() }
        while true {
            let nsRange = NSRange(value.startIndex..., in: value)
            guard let match = regex.firstMatch(in: value, range: nsRange),
                  let range = Range(match.range, in: value) else { break }
            value = String(value[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.lowercased()
    }

    var participantEmails: Set<String> {
        var emails = Set<String>()
        for part in [from, to, cc, replyTo] {
            for piece in MailAddressParsing.split(part) {
                let email = SavedAddressStore.normalize(MailAddressParsing.extract(piece))
                if SavedAddressStore.looksLikeEmail(email) {
                    emails.insert(email)
                }
            }
        }
        return emails
    }

    var referencedMessageIDs: [String] {
        var ids: [String] = []
        if !inReplyTo.isEmpty { ids.append(inReplyTo) }
        for token in references.split(whereSeparator: { $0.isWhitespace || $0 == "," }) {
            let id = Self.normalizeMessageID(String(token))
            if !id.isEmpty { ids.append(id) }
        }
        return ids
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

    /// True when list headers indicate bulk / mailing-list mail (Apple Mail–style cue).
    var isFromMailingList: Bool {
        mailingListHint
            || !listUnsubscribe.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !listId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Prefer an https/http unsubscribe link; fall back to `mailto:`.
    var mailingListUnsubscribeURL: URL? {
        Self.unsubscribeURL(from: listUnsubscribe)
    }

    static func unsubscribeURL(from listUnsubscribeHeader: String) -> URL? {
        let trimmed = listUnsubscribeHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var candidates: [String] = []
        // Angle-bracket form: <https://…>, <mailto:…>
        let pattern = #"<([^>]+)>"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            regex.enumerateMatches(in: trimmed, options: [], range: range) { match, _, _ in
                guard let match,
                      let r = Range(match.range(at: 1), in: trimmed) else { return }
                candidates.append(String(trimmed[r]).trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        if candidates.isEmpty {
            candidates = trimmed
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        let http = candidates.first { $0.lowercased().hasPrefix("https://") || $0.lowercased().hasPrefix("http://") }
        if let http, let url = URL(string: http) { return url }
        if let mailto = candidates.first(where: { $0.lowercased().hasPrefix("mailto:") }),
           let url = URL(string: mailto) {
            return url
        }
        return nil
    }
}
