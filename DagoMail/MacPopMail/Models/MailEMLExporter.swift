import Foundation

/// Builds a standalone `.eml` / `message/rfc822` payload from a stored `MailMessage`
/// so inbox rows can be dragged onto compose as attachments.
enum MailEMLExporter {
    static func attachment(from message: MailMessage) -> MailAttachment? {
        let rfc822 = rfc822String(from: message)
        guard let data = rfc822.data(using: .utf8), !data.isEmpty else { return nil }
        return MailAttachment(
            filename: emlFilename(for: message),
            mimeType: "message/rfc822",
            byteCount: data.count,
            isInline: false,
            contentBase64: data.base64EncodedString()
        )
    }

    static func emlFilename(for message: MailMessage) -> String {
        let raw = message.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = sanitizeFilename(raw.isEmpty ? "Message" : raw)
        let clipped = String(base.prefix(60))
        let suffix = String(message.id.uuidString.prefix(8))
        return "\(clipped)-\(suffix).eml"
    }

    static func rfc822String(from message: MailMessage) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let date = formatter.string(from: message.date)

        var headers: [String] = [
            "From: \(headerValue(message.from.isEmpty ? "(Unknown sender)" : message.from))",
            "Date: \(date)",
            "Subject: \(headerValue(message.displaySubject))",
            "MIME-Version: 1.0"
        ]
        let to = message.to.trimmingCharacters(in: .whitespacesAndNewlines)
        if !to.isEmpty {
            headers.append("To: \(headerValue(to))")
        }
        let cc = message.cc.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cc.isEmpty {
            headers.append("Cc: \(headerValue(cc))")
        }
        let replyTo = message.replyTo.trimmingCharacters(in: .whitespacesAndNewlines)
        if !replyTo.isEmpty {
            headers.append("Reply-To: \(headerValue(replyTo))")
        }
        let listId = message.listId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !listId.isEmpty {
            headers.append("List-Id: \(headerValue(listId))")
        }
        let listUnsub = message.listUnsubscribe.trimmingCharacters(in: .whitespacesAndNewlines)
        if !listUnsub.isEmpty {
            headers.append("List-Unsubscribe: \(listUnsub)")
        }

        let plain = normalizeNewlines(message.body)
        let trimmedHTML = message.htmlBody?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHTML = !(trimmedHTML?.isEmpty ?? true)
        let bodyPart = mimeBodyPart(plain: plain, html: hasHTML ? trimmedHTML : nil)
        let fileAttachments = message.viewableAttachments.filter { !$0.contentBase64.isEmpty }

        if fileAttachments.isEmpty {
            return (headers + bodyPart + [""]).joined(separator: "\r\n")
        }

        let boundary = "DagoMailEML_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        var parts: [String] = headers + [
            "Content-Type: multipart/mixed; boundary=\"\(boundary)\"",
            "",
            "--\(boundary)"
        ]
        parts += bodyPart
        parts.append("")

        for attachment in fileAttachments {
            let filename = sanitizeFilename(attachment.filename)
            let mime = attachment.mimeType.isEmpty ? "application/octet-stream" : attachment.mimeType
            parts += [
                "--\(boundary)",
                "Content-Type: \(mime); name=\"\(filename)\"",
                "Content-Transfer-Encoding: base64",
                "Content-Disposition: attachment; filename=\"\(filename)\"",
                "",
                wrapBase64(attachment.contentBase64),
                ""
            ]
        }
        parts.append("--\(boundary)--")
        parts.append("")
        return parts.joined(separator: "\r\n")
    }

    private static func mimeBodyPart(plain: String, html: String?) -> [String] {
        guard let html, !html.isEmpty else {
            return [
                "Content-Type: text/plain; charset=utf-8",
                "Content-Transfer-Encoding: 8bit",
                "",
                plain
            ]
        }

        let boundary = "DagoMailAlt_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        return [
            "Content-Type: multipart/alternative; boundary=\"\(boundary)\"",
            "",
            "--\(boundary)",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: 8bit",
            "",
            plain,
            "",
            "--\(boundary)",
            "Content-Type: text/html; charset=utf-8",
            "Content-Transfer-Encoding: 8bit",
            "",
            normalizeNewlines(html),
            "",
            "--\(boundary)--"
        ]
    }

    private static func normalizeNewlines(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
    }

    private static func headerValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\"", with: "'")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Message" : cleaned
    }

    private static func wrapBase64(_ value: String, width: Int = 76) -> String {
        let cleaned = value.filter { !$0.isWhitespace }
        guard !cleaned.isEmpty else { return "" }
        var lines: [String] = []
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let end = cleaned.index(index, offsetBy: width, limitedBy: cleaned.endIndex) ?? cleaned.endIndex
            lines.append(String(cleaned[index..<end]))
            index = end
        }
        return lines.joined(separator: "\r\n")
    }
}
