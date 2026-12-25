import Foundation

struct POP3FetchedMessage: Sendable {
    let uidl: String
    let raw: String
}

enum POP3Client {
    enum POP3Error: LocalizedError {
        case server(String)
        case unexpected(String)

        var errorDescription: String? {
            switch self {
            case .server(let message): return "POP3: \(message)"
            case .unexpected(let message): return message
            }
        }
    }

    /// Fetch messages from POP3. Leaves messages on the server (no DELE).
    static func fetchNewMessages(
        host: String,
        port: Int,
        useTLS: Bool,
        username: String,
        password: String,
        knownUIDLs: Set<String>
    ) async throws -> [POP3FetchedMessage] {
        let client = TCPClient()
        do {
            try await client.connect(host: host, port: port, useTLS: useTLS)
            try expectOK(try await client.readLine())

            try await client.sendLine("USER \(username)")
            try expectOK(try await client.readLine())

            try await client.sendLine("PASS \(password)")
            try expectOK(try await client.readLine())

            try await client.sendLine("UIDL")
            try expectOK(try await client.readLine())
            let uidlBody = try await client.readMultiline()
            var indexToUIDL: [Int: String] = [:]
            for line in uidlBody.split(separator: "\n", omittingEmptySubsequences: true) {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard parts.count >= 2, let index = Int(parts[0]) else { continue }
                indexToUIDL[index] = String(parts[1])
            }

            var fetched: [POP3FetchedMessage] = []
            for (index, uidl) in indexToUIDL.sorted(by: { $0.key < $1.key }) {
                if knownUIDLs.contains(uidl) { continue }
                try await client.sendLine("RETR \(index)")
                try expectOK(try await client.readLine())
                let raw = try await client.readMultiline()
                fetched.append(POP3FetchedMessage(uidl: uidl, raw: raw))
            }

            try await client.sendLine("QUIT")
            _ = try? await client.readLine()
            await client.close()
            return fetched
        } catch {
            await client.close()
            throw error
        }
    }

    private static func expectOK(_ line: String) throws {
        if line.hasPrefix("+OK") { return }
        if line.hasPrefix("-ERR") {
            throw POP3Error.server(String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces))
        }
        let lower = line.lowercased()
        if line.hasPrefix("* OK") || lower.contains("imap4") || lower.contains("imap server") {
            throw POP3Error.unexpected(
                """
                That server is speaking IMAP, but this account is set to POP3. \
                For Microsoft 365 / Outlook: Settings → Sign-in method → Microsoft 365 → Sign in with Microsoft \
                (password POP/IMAP will not work). For other hosts: switch Receive protocol to IMAP.
                """
            )
        }
        throw POP3Error.unexpected("Unexpected POP3 response: \(line)")
    }
}

enum RFC822Parser {
    static func parse(_ raw: String, folder: MailFolder = .inbox, uidl: String?) -> MailMessage {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = normalized.split(separator: "\n\n", maxSplits: 1, omittingEmptySubsequences: false)
        let headerText = String(parts.first ?? "")
        let body = parts.count > 1 ? String(parts[1]) : ""

        let headers = parseHeaders(headerText)
        let from = decodeMIMEWords(headers["from"] ?? "")
        let to = decodeMIMEWords(headers["to"] ?? "")
        let cc = decodeMIMEWords(headers["cc"] ?? "")
        let replyTo = decodeMIMEWords(headers["reply-to"] ?? "")
        let listId = (headers["list-id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let listUnsubscribe = (headers["list-unsubscribe"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let precedence = (headers["precedence"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Some senders only set Precedence: list/bulk without List-* headers.
        let mailingListHint = precedence == "list" || precedence == "bulk"
        let subject = decodeMIMEWords(headers["subject"] ?? "")
        let date = parseDate(headers["date"]) ?? Date()
        let contentType = headers["content-type"] ?? ""
        let parsed = parseMIMEEntity(contentType: contentType, body: body)
        let rfcMessageID = headers["message-id"] ?? ""
        let inReplyTo = headers["in-reply-to"] ?? ""
        let references = headers["references"] ?? ""

        return MailMessage(
            folder: folder,
            from: from,
            to: to,
            cc: cc,
            replyTo: replyTo,
            listId: listId,
            listUnsubscribe: listUnsubscribe,
            mailingListHint: mailingListHint,
            subject: subject,
            body: parsed.plain.isEmpty ? unwrapBody(body) : parsed.plain,
            htmlBody: parsed.html,
            date: date,
            isRead: false,
            popUIDL: uidl,
            attachments: parsed.attachments,
            remoteHasAttachments: !parsed.attachments.isEmpty,
            attachmentsProbed: true,
            rfcMessageID: rfcMessageID,
            inReplyTo: inReplyTo,
            references: references
        )
    }

    private struct MIMEParseResult {
        var plain: String = ""
        var html: String?
        var attachments: [MailAttachment] = []
    }

    private static func parseMIMEEntity(contentType: String, body: String) -> MIMEParseResult {
        let lower = contentType.lowercased()
        if let boundary = mimeBoundary(from: contentType) {
            return parseMultipart(body: body, boundary: boundary)
        }

        var result = MIMEParseResult()
        if lower.contains("text/html") {
            result.html = body.trimmingCharacters(in: .whitespacesAndNewlines)
            result.plain = stripTags(result.html ?? "")
        } else {
            result.plain = body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func parseMultipart(body: String, boundary: String) -> MIMEParseResult {
        var result = MIMEParseResult()
        let delimiter = "--\(boundary)"
        let chunks = body.components(separatedBy: delimiter)
        for chunk in chunks {
            let trimmed = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "--" || trimmed.hasPrefix("--") { continue }
            let split = trimmed.split(separator: "\n\n", maxSplits: 1, omittingEmptySubsequences: false)
            let partHeaders = parseHeaders(String(split.first ?? ""))
            let partBody = split.count > 1 ? String(split[1]).trimmingCharacters(in: CharacterSet(charactersIn: "-").union(.whitespacesAndNewlines)) : ""
            let partType = (partHeaders["content-type"] ?? "text/plain").lowercased()
            let disposition = (partHeaders["content-disposition"] ?? "").lowercased()
            let encoding = (partHeaders["content-transfer-encoding"] ?? "").lowercased()
            let filename = mimeFilename(disposition: partHeaders["content-disposition"] ?? "", contentType: partHeaders["content-type"] ?? "")

            if partType.contains("multipart/"), let nested = mimeBoundary(from: partHeaders["content-type"] ?? "") {
                let nestedResult = parseMultipart(body: partBody, boundary: nested)
                if result.plain.isEmpty { result.plain = nestedResult.plain }
                if result.html == nil { result.html = nestedResult.html }
                result.attachments.append(contentsOf: nestedResult.attachments)
                continue
            }

            let isCalendarPart = partType.contains("text/calendar")
                || partType.contains("application/ics")
                || partType.contains("application/calendar")
                || partType.contains("text/x-vcalendar")
            let looksLikeFile = filename != nil
                && (disposition.contains("attachment")
                    || !partType.hasPrefix("text/")
                    || disposition.contains("filename=")
                    || partType.contains("name=")
                    || isCalendarPart)
            let isAttachment = disposition.contains("attachment")
                || looksLikeFile
                || isCalendarPart
                || (filename != nil && !partType.hasPrefix("text/"))
            if isAttachment, let name = filename ?? optionalAttachmentName(partType) {
                if let data = decodePartBody(partBody, encoding: encoding), !data.isEmpty {
                    let isInlineOnly = disposition.contains("inline") && !disposition.contains("attachment")
                    result.attachments.append(
                        MailAttachment(
                            filename: name,
                            mimeType: partType.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? "application/octet-stream",
                            byteCount: data.count,
                            isInline: isInlineOnly,
                            contentBase64: data.base64EncodedString()
                        )
                    )
                }
                continue
            }

            let decodedText: String
            if encoding.contains("base64"), let data = Data(base64Encoded: partBody.filter { !$0.isWhitespace }, options: [.ignoreUnknownCharacters]) {
                decodedText = String(data: data, encoding: .utf8) ?? partBody
            } else if encoding.contains("quoted-printable") {
                decodedText = decodeQuotedPrintable(partBody.replacingOccurrences(of: "=\n", with: ""), charset: "UTF-8") ?? partBody
            } else {
                decodedText = partBody
            }

            if partType.contains("text/html") {
                if result.html == nil {
                    result.html = decodedText.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if partType.contains("text/plain") {
                if result.plain.isEmpty {
                    result.plain = decodedText.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }

        if result.plain.isEmpty, let html = result.html {
            result.plain = stripTags(html)
        }
        return result
    }

    private static func mimeBoundary(from contentType: String) -> String? {
        guard let range = contentType.range(of: "boundary=", options: .caseInsensitive) else { return nil }
        var value = String(contentType[range.upperBound...])
        if let semi = value.firstIndex(of: ";") {
            value = String(value[..<semi])
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    private static func mimeFilename(disposition: String, contentType: String) -> String? {
        let sources = [disposition, contentType]
        for source in sources {
            guard let range = source.range(of: "filename=", options: .caseInsensitive)
                    ?? source.range(of: "name=", options: .caseInsensitive) else { continue }
            var value = String(source[range.upperBound...])
            if let semi = value.firstIndex(of: ";") {
                value = String(value[..<semi])
            }
            let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !cleaned.isEmpty { return decodeMIMEWords(cleaned) }
        }
        return nil
    }

    private static func optionalAttachmentName(_ mime: String) -> String? {
        let lower = mime.lowercased()
        if lower.contains("text/calendar")
            || lower.contains("application/ics")
            || lower.contains("application/calendar")
            || lower.contains("text/x-vcalendar") {
            return "invite.ics"
        }
        if mime.hasPrefix("image/") { return "image.\(mime.split(separator: "/").last ?? "bin")" }
        if mime.hasPrefix("application/") { return "attachment.bin" }
        return nil
    }

    private static func decodePartBody(_ body: String, encoding: String) -> Data? {
        if encoding.contains("base64") {
            return Data(base64Encoded: body.filter { !$0.isWhitespace }, options: [.ignoreUnknownCharacters])
        }
        if encoding.contains("quoted-printable") {
            let decoded = decodeQuotedPrintable(
                body.replacingOccurrences(of: "=\n", with: "").replacingOccurrences(of: "=\r\n", with: ""),
                charset: "UTF-8"
            )
            return decoded?.data(using: .utf8) ?? body.data(using: .utf8)
        }
        return body.data(using: .utf8)
    }

    private static func stripTags(_ html: String) -> String {
        html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseHeaders(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var currentKey: String?
        var currentValue = ""

        func flush() {
            guard let key = currentKey else { return }
            let trimmed = currentValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            // Address headers can repeat; concatenate so multi-recipient To/Cc survive.
            if ["to", "cc", "bcc", "from"].contains(key), let existing = result[key], !existing.isEmpty {
                result[key] = existing + ", " + trimmed
            } else {
                result[key] = trimmed
            }
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let lineString = String(line)
            if lineString.first?.isWhitespace == true, currentKey != nil {
                currentValue += " " + lineString.trimmingCharacters(in: .whitespaces)
                continue
            }
            flush()
            guard let colon = lineString.firstIndex(of: ":") else {
                currentKey = nil
                currentValue = ""
                continue
            }
            currentKey = lineString[..<colon].lowercased()
            currentValue = String(lineString[lineString.index(after: colon)...])
        }
        flush()
        return result
    }

    private static func parseDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz"
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) {
                return date
            }
        }
        return nil
    }

    /// Minimal MIME encoded-word decoder for =?UTF-8?B?...?= and =?UTF-8?Q?...?=
    private static func decodeMIMEWords(_ value: String) -> String {
        let pattern = #"=\?([^?]+)\?([bqBQ])\?([^?]*)\?="#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        let ns = value as NSString
        var output = value
        let matches = regex.matches(in: value, range: NSRange(location: 0, length: ns.length)).reversed()
        for match in matches {
            guard match.numberOfRanges == 4,
                  let charsetRange = Range(match.range(at: 1), in: value),
                  let encodingRange = Range(match.range(at: 2), in: value),
                  let dataRange = Range(match.range(at: 3), in: value),
                  let fullRange = Range(match.range, in: value) else { continue }
            let charset = String(value[charsetRange]).uppercased()
            let encoding = String(value[encodingRange]).uppercased()
            let payload = String(value[dataRange])
            let decoded: String?
            if encoding == "B" {
                decoded = Data(base64Encoded: payload).flatMap { String(data: $0, encoding: encodingFor(charset)) }
            } else {
                decoded = decodeQuotedPrintable(payload, charset: charset)
            }
            if let decoded {
                output.replaceSubrange(fullRange, with: decoded)
            }
        }
        return output
    }

    private static func encodingFor(_ charset: String) -> String.Encoding {
        switch charset {
        case "UTF-8": return .utf8
        case "ISO-8859-1", "LATIN1": return .isoLatin1
        default: return .utf8
        }
    }

    private static func decodeQuotedPrintable(_ value: String, charset: String) -> String? {
        var bytes = [UInt8]()
        var index = value.startIndex
        while index < value.endIndex {
            let ch = value[index]
            if ch == "_" {
                bytes.append(0x20)
                index = value.index(after: index)
            } else if ch == "=", value.index(after: index) < value.endIndex {
                let next = value.index(after: index)
                if value[next] == "\n" || value[next] == "\r" {
                    index = value.index(after: next)
                    continue
                }
                let hexEnd = value.index(next, offsetBy: 1, limitedBy: value.endIndex) ?? value.endIndex
                if hexEnd < value.endIndex {
                    let hex = String(value[next...hexEnd])
                    if let byte = UInt8(hex, radix: 16) {
                        bytes.append(byte)
                        index = value.index(after: hexEnd)
                        continue
                    }
                }
                bytes.append(UInt8(ascii: "="))
                index = next
            } else {
                if let ascii = ch.asciiValue {
                    bytes.append(ascii)
                }
                index = value.index(after: index)
            }
        }
        return String(data: Data(bytes), encoding: encodingFor(charset))
    }

    private static func unwrapBody(_ body: String) -> String {
        // Prefer first text/plain part in a very simple multipart sniff; otherwise return as-is.
        if body.contains("Content-Type: text/plain") || body.lowercased().contains("content-type: text/plain") {
            if let range = body.range(of: "\n\n") {
                let after = String(body[range.upperBound...])
                if let boundaryEnd = after.range(of: "\n--") {
                    return String(after[..<boundaryEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return after.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
