import Foundation

struct POP3FetchedMessage: Sendable {
    let uidl: String
    /// Exact message bytes, so 8-bit bodies can be read in their own charset.
    let data: Data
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
                let data = try await client.readMultilineData()
                fetched.append(POP3FetchedMessage(uidl: uidl, data: data))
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
    /// Parsing version stored on each message.
    static let legacyMIMEVersion = 0
    static let refetchMIMEVersion = 1
    static let currentMIMEVersion = 2

    static func parse(_ raw: String, folder: MailFolder = .inbox, uidl: String?) -> MailMessage {
        parse(data: Data(raw.utf8), folder: folder, uidl: uidl)
    }

    static func parse(_ fetched: POP3FetchedMessage, folder: MailFolder = .inbox) -> MailMessage {
        parse(data: fetched.data, folder: folder, uidl: fetched.uidl)
    }

    static func parse(data: Data, folder: MailFolder = .inbox, uidl: String?) -> MailMessage {
        let bytes = normalizeLineEndings(data)
        return buildMessage(from: splitEntity(bytes[...]), folder: folder, uidl: uidl)
    }

    private static func buildMessage(from entity: Entity, folder: MailFolder, uidl: String?) -> MailMessage {
        let headers = entity.headers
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
        let parsed = decodeBody(headers: headers, body: entity.body)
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
            body: parsed.plain,
            htmlBody: parsed.html,
            date: date,
            isRead: false,
            popUIDL: uidl,
            attachments: parsed.attachments,
            remoteHasAttachments: !parsed.attachments.isEmpty,
            attachmentsProbed: true,
            rfcMessageID: rfcMessageID,
            inReplyTo: inReplyTo,
            references: references,
            mimeVersion: currentMIMEVersion
        )
    }

    /// Reads one imported message, filling in a missing date or sender from the mailbox that held it.
    static func parseImported(
        data: Data,
        uidl: String,
        fallbackDate: Date?,
        envelopeFrom: String?
    ) -> MailMessage {
        let bytes = normalizeLineEndings(data)
        let entity = splitEntity(bytes[...])
        let headers = entity.headers
        var message = buildMessage(from: entity, folder: .inbox, uidl: uidl)
        if headers.isEmpty {
            message.body = decodeText(Data(bytes), charset: "").trimmingCharacters(in: .whitespacesAndNewlines)
            message.htmlBody = nil
            message.attachments = []
            message.remoteHasAttachments = false
        }
        if message.from.isEmpty {
            if let sender = headers["sender"] ?? headers["return-path"], !sender.isEmpty, sender != "<>" {
                message.from = decodeMIMEWords(sender)
            } else if let envelopeFrom, envelopeFrom.contains("@") {
                message.from = envelopeFrom
            }
        }
        if parseDate(headers["date"]) == nil {
            let received = headers["received"]?.split(separator: ";").last.map(String.init)
            message.date = parseDate(received) ?? fallbackDate ?? Date()
        }
        message.date = saneDate(message.date)
        message.isRead = true
        if let status = headers["x-mozilla-status"], let bits = Int(status, radix: 16), bits & 0x0004 != 0 {
            message.flagColor = .orange
        } else if headers["x-status"]?.contains("F") == true {
            message.flagColor = .orange
        }
        return message
    }

    static func mailDate(_ value: String) -> Date? {
        parseDate(value).map(saneDate)
    }

    /// Keeps odd header dates inside a range the mailbox file can store.
    private static func saneDate(_ date: Date) -> Date {
        let seconds = date.timeIntervalSince1970
        guard seconds.isFinite else { return Date() }
        return Date(timeIntervalSince1970: min(max(seconds, -2_208_988_800), 7_258_118_400))
    }

    // MARK: - Stored messages

    /// Repairs messages saved by the older decoder, which left single-part
    /// quoted-printable and base64 bodies encoded.
    static func migrateLegacy(_ message: inout MailMessage) {
        guard message.mimeVersion == legacyMIMEVersion else { return }
        message.mimeVersion = currentMIMEVersion
        let uid = message.popUIDL ?? ""
        guard !uid.hasPrefix("graph:") else { return }
        guard !uid.isEmpty else { return }

        message.from = decodeMIMEWords(message.from)
        message.to = decodeMIMEWords(message.to)
        message.cc = decodeMIMEWords(message.cc)
        message.replyTo = decodeMIMEWords(message.replyTo)
        message.subject = decodeMIMEWords(message.subject)
        for index in message.attachments.indices {
            let name = message.attachments[index].filename
            if name.contains("=?") {
                message.attachments[index].filename = decodeMIMEWords(name)
            }
        }

        var repaired = false
        if let html = message.htmlBody, !html.isEmpty {
            if let fixed = repairUndecoded(html, isHTML: true) {
                let trimmed = fixed.trimmingCharacters(in: .whitespacesAndNewlines)
                message.htmlBody = trimmed
                if let plain = repairUndecoded(message.body, isHTML: false), message.body.contains("\n") {
                    message.body = plain.trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    message.body = plainText(fromHTML: trimmed)
                }
                repaired = true
            } else if let plain = repairUndecoded(message.body, isHTML: false), message.body.contains("\n") {
                message.body = plain.trimmingCharacters(in: .whitespacesAndNewlines)
                repaired = true
            }
        } else if let fixed = repairUndecoded(message.body, isHTML: false) {
            message.body = fixed.trimmingCharacters(in: .whitespacesAndNewlines)
            repaired = true
        }

        // The original headers are gone, so fetch the message again once when it is still on the server.
        if repaired, !uid.hasPrefix("import:") {
            message.mimeVersion = refetchMIMEVersion
        }
    }

    private static func repairUndecoded(_ text: String, isHTML: Bool) -> String? {
        guard text.utf8.count >= 16 else { return nil }
        let bytes = normalizeLineEndings(Data(text.utf8))
        let decoded: [UInt8]
        if looksQuotedPrintable(bytes, isHTML: isHTML) {
            decoded = decodeQuotedPrintable(bytes[...])
        } else if let base64 = looksBase64Body(bytes, isHTML: isHTML) {
            decoded = base64
        } else {
            return nil
        }
        let charset = isHTML ? sniffHTMLCharset(decoded) : ""
        return decodeText(Data(decoded), charset: charset)
    }

    private static func looksQuotedPrintable(_ bytes: [UInt8], isHTML: Bool) -> Bool {
        var escapes = 0
        var equalsEscapes = 0
        var softBreaks = 0
        var longSoftBreaks = 0
        var highPairs = 0
        var highBytes = 0
        var rawHigh = 0
        var rawEquals = 0
        var index = 0
        var lineStart = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x0A {
                lineStart = index + 1
            } else if byte > 0x7F {
                rawHigh += 1
            } else if byte == 0x3D {
                if let next = softBreakEnd(bytes[...], at: index) {
                    softBreaks += 1
                    let length = index - lineStart
                    if length >= 60 && length <= 78 { longSoftBreaks += 1 }
                    index = next
                    lineStart = next
                    continue
                }
                if let value = hexEscape(bytes[...], at: index) {
                    escapes += 1
                    if value == 0x3D { equalsEscapes += 1 }
                    if value >= 0x80 { highBytes += 1 }
                    if value >= 0xC2 && value <= 0xF4, let follow = hexEscape(bytes[...], at: index + 3),
                       follow >= 0x80 && follow <= 0xBF {
                        highPairs += 1
                    }
                    // Quoted-printable uses uppercase hex; lowercase is rare enough to distrust on stored text.
                    if isLowerHex(bytes[index + 1]) || isLowerHex(bytes[index + 2]) {
                        rawEquals += 1
                    }
                    index += 3
                    continue
                }
                rawEquals += 1
            }
            index += 1
        }
        guard rawEquals == 0, rawHigh == 0 else { return false }
        if isHTML {
            if equalsEscapes >= 2 { return true }
            return softBreaks >= 1 && (escapes >= 1 || longSoftBreaks >= 1)
        }
        if longSoftBreaks >= 1 { return true }
        if equalsEscapes >= 2 && (softBreaks >= 1 || escapes >= 3) { return true }
        if highPairs >= 2 || (highPairs >= 1 && softBreaks >= 1) { return true }
        return softBreaks >= 1 && highBytes >= 2
    }

    private static func isLowerHex(_ byte: UInt8) -> Bool {
        byte >= 0x61 && byte <= 0x66
    }

    private static func looksBase64Body(_ bytes: [UInt8], isHTML: Bool) -> [UInt8]? {
        var lines: [Int] = []
        var length = 0
        var total = 0
        for byte in bytes {
            if byte == 0x0A {
                if length > 0 { lines.append(length) }
                length = 0
                continue
            }
            guard isBase64Byte(byte) || byte == 0x3D else { return nil }
            length += 1
            total += 1
        }
        if length > 0 { lines.append(length) }
        guard total >= 24, total % 4 == 0, let width = lines.first else { return nil }
        if lines.count >= 2 {
            guard width >= 40, width <= 120, lines.dropLast().allSatisfy({ $0 == width }) else { return nil }
        } else if !isHTML {
            return nil
        }
        guard let data = decodeBase64(bytes[...]), !data.isEmpty else { return nil }
        let decoded = [UInt8](data)
        var controls = 0
        for byte in decoded where byte < 0x20 && byte != 0x0A && byte != 0x0D && byte != 0x09 {
            controls += 1
        }
        guard controls == 0 else { return nil }
        let text = String(decoding: decoded, as: UTF8.self)
        if isHTML {
            return text.contains("<") && text.contains(">") ? decoded : nil
        }
        let spaces = decoded.filter { $0 == 0x20 }.count
        return spaces >= decoded.count / 20 + 1 ? decoded : nil
    }

    // MARK: - MIME structure

    private struct Entity {
        var headers: [String: String]
        var body: ArraySlice<UInt8>
    }

    private struct MIMEParseResult {
        var plain: String = ""
        var html: String?
        var attachments: [MailAttachment] = []
        var inlineImages: [String: (mime: String, base64: String)] = [:]
        var forwarded: [ArraySlice<UInt8>] = []

        var hasBody: Bool { !plain.isEmpty || html != nil }

        mutating func merge(_ other: MIMEParseResult, concatenate: Bool = false) {
            if plain.isEmpty {
                plain = other.plain
            } else if concatenate, !other.plain.isEmpty {
                plain += "\n\n" + other.plain
            }
            if let otherHTML = other.html {
                if let html {
                    if concatenate { self.html = html + "\n" + otherHTML }
                } else {
                    html = otherHTML
                }
            }
            attachments.append(contentsOf: other.attachments)
            inlineImages.merge(other.inlineImages) { first, _ in first }
            forwarded.append(contentsOf: other.forwarded)
        }
    }

    private static func normalizeLineEndings(_ data: Data) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(data.count)
        let source = [UInt8](data)
        var index = 0
        while index < source.count {
            let byte = source[index]
            if byte == 0x0D {
                out.append(0x0A)
                if index + 1 < source.count, source[index + 1] == 0x0A { index += 1 }
            } else {
                out.append(byte)
            }
            index += 1
        }
        return out
    }

    private static func splitEntity(_ bytes: ArraySlice<UInt8>) -> Entity {
        if bytes.first == 0x0A {
            return Entity(headers: [:], body: bytes.dropFirst())
        }
        var index = bytes.startIndex
        while index + 1 < bytes.endIndex {
            if bytes[index] == 0x0A, bytes[index + 1] == 0x0A {
                let headerText = decodeText(Data(bytes[bytes.startIndex..<index]), charset: "")
                return Entity(headers: parseHeaders(headerText), body: bytes[(index + 2)...])
            }
            index += 1
        }
        return Entity(headers: parseHeaders(decodeText(Data(bytes), charset: "")), body: bytes[bytes.endIndex...])
    }

    private static func decodeBody(headers: [String: String], body: ArraySlice<UInt8>) -> MIMEParseResult {
        var result = parseEntity(headers: headers, body: body, depth: 0)
        if !result.hasBody, let inner = result.forwarded.first {
            let entity = splitEntity(inner)
            let nested = parseEntity(headers: entity.headers, body: entity.body, depth: 1)
            result.merge(nested)
        }
        if var html = result.html {
            html = embedInlineImages(html, images: result.inlineImages)
            result.html = html
            if result.plain.isEmpty {
                result.plain = plainText(fromHTML: html)
            }
        }
        return result
    }

    private static func parseEntity(headers: [String: String], body: ArraySlice<UInt8>, depth: Int) -> MIMEParseResult {
        let contentType = headers["content-type"] ?? ""
        let type = MIMEHeaderValue(contentType)
        let mime = type.value.isEmpty ? "text/plain" : type.value
        let disposition = MIMEHeaderValue(headers["content-disposition"] ?? "")
        let encoding = transferEncoding(headers["content-transfer-encoding"] ?? "")
        let isRoot = depth == 0

        if let boundary = type.parameters["boundary"], !boundary.isEmpty, depth < 20,
           mime.hasPrefix("multipart/") || isRoot {
            return parseMultipart(body: body, boundary: boundary, mime: mime, depth: depth)
        }
        if mime.hasPrefix("multipart/"), depth < 20, let boundary = sniffBoundary(body) {
            return parseMultipart(body: body, boundary: boundary, mime: mime, depth: depth)
        }

        var result = MIMEParseResult()
        let filename = mimeFilename(disposition: disposition, contentType: type)
        let isCalendarPart = mime == "text/calendar" || mime == "application/ics"
            || mime == "application/calendar" || mime == "text/x-vcalendar"
        let isBodyText = mime == "text/plain" || mime == "text/html"
        let data = decodeTransfer(body, encoding: encoding)

        if mime.hasPrefix("image/"), let rawID = headers["content-id"], disposition.value != "attachment" {
            let id = rawID.trimmingCharacters(in: CharacterSet(charactersIn: "<> \t"))
            if !id.isEmpty, !data.isEmpty {
                result.inlineImages[id] = (mime, data.base64EncodedString())
            }
        }

        let isAttachment: Bool
        if isRoot {
            isAttachment = isCalendarPart || (disposition.value == "attachment" && !isBodyText)
                || mime.hasPrefix("image/") || mime.hasPrefix("audio/") || mime.hasPrefix("video/")
                || (mime.hasPrefix("application/") && filename != nil)
        } else {
            isAttachment = disposition.value == "attachment" || isCalendarPart
                || (filename != nil && (!isBodyText || disposition.parameters["filename"] != nil || type.parameters["name"] != nil))
        }
        if isAttachment {
            if let attachmentName = filename ?? optionalAttachmentName(mime) {
                if !data.isEmpty {
                    let inlineOnly = disposition.value == "inline"
                    result.attachments.append(
                        MailAttachment(
                            filename: attachmentName,
                            mimeType: mime,
                            byteCount: data.count,
                            isInline: inlineOnly,
                            contentBase64: data.base64EncodedString()
                        )
                    )
                }
                return result
            }
        }

        if mime == "message/rfc822" || mime == "message/global" {
            let inner = normalizeLineEndings(data)
            if isRoot {
                let entity = splitEntity(inner[...])
                return parseEntity(headers: entity.headers, body: entity.body, depth: depth + 1)
            }
            result.forwarded.append(inner[...])
            return result
        }

        let isHTML = mime == "text/html" || (contentType.isEmpty && isRoot && looksLikeHTML(data))
        let treatAsPlain = mime == "text/plain" || (isRoot && !isHTML)
        guard isHTML || treatAsPlain else { return result }

        var charset = type.parameters["charset"] ?? ""
        if charset.isEmpty && isHTML {
            charset = sniffHTMLCharset(data)
        }
        var text = decodeText(data, charset: charset)
        if !isHTML, type.parameters["format"]?.lowercased() == "flowed" {
            text = unflow(text, deleteSpace: type.parameters["delsp"]?.lowercased() == "yes")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return result }
        if isHTML {
            result.html = trimmed
        } else {
            result.plain = trimmed
        }
        return result
    }

    private static func parseMultipart(body: ArraySlice<UInt8>, boundary: String, mime: String, depth: Int) -> MIMEParseResult {
        var result = MIMEParseResult()
        let parts = multipartSections(body: body, boundary: Array(boundary.utf8))
        // Each alternative replaces the others; mixed bodies can be split around inline images.
        let alternative = mime == "multipart/alternative"
        for part in parts {
            let entity = splitEntity(part)
            let child = parseEntity(headers: entity.headers, body: entity.body, depth: depth + 1)
            if alternative {
                result.merge(child)
            } else {
                result.merge(child, concatenate: mime == "multipart/mixed" && !child.plain.isEmpty && child.html == nil && result.html == nil)
            }
        }
        if parts.isEmpty, depth == 0 {
            result.plain = decodeText(Data(body), charset: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func multipartSections(body: ArraySlice<UInt8>, boundary: [UInt8]) -> [ArraySlice<UInt8>] {
        let delimiter = [0x2D, 0x2D] + boundary
        var sections: [ArraySlice<UInt8>] = []
        var start: Int?
        var lineStart = body.startIndex
        while lineStart < body.endIndex {
            var lineEnd = lineStart
            while lineEnd < body.endIndex, body[lineEnd] != 0x0A { lineEnd += 1 }
            if lineEnd - lineStart >= delimiter.count,
               body[lineStart..<(lineStart + delimiter.count)].elementsEqual(delimiter) {
                var tail = lineStart + delimiter.count
                let closing = tail + 1 < lineEnd && body[tail] == 0x2D && body[tail + 1] == 0x2D
                if closing { tail += 2 }
                let blank = body[tail..<lineEnd].allSatisfy { $0 == 0x20 || $0 == 0x09 }
                if blank {
                    if let start {
                        // The newline before a delimiter belongs to the delimiter.
                        let end = max(start, lineStart - 1)
                        sections.append(body[start..<end])
                    }
                    if closing { return sections }
                    start = min(lineEnd + 1, body.endIndex)
                }
            }
            lineStart = lineEnd + 1
        }
        if let start, start < body.endIndex {
            sections.append(body[start..<body.endIndex])
        }
        return sections
    }

    private static func sniffBoundary(_ body: ArraySlice<UInt8>) -> String? {
        let head = String(decoding: body.prefix(4096), as: UTF8.self)
        for line in head.split(separator: "\n") where line.hasPrefix("--") {
            let candidate = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if !candidate.isEmpty { return candidate }
        }
        return nil
    }

    private static func looksLikeHTML(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(512), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
    }

    private static func unflow(_ text: String, deleteSpace: Bool) -> String {
        var output = ""
        var continued = false
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = Substring(rawLine)
            let quote = line.prefix { $0 == ">" }
            line = line.dropFirst(quote.count)
            if line.first == " " { line = line.dropFirst() }
            let soft = line.last == " " && rawLine != "-- "
            if soft && deleteSpace { line = line.dropLast() }
            if !continued {
                output += quote
                if !quote.isEmpty { output += " " }
            }
            output += line
            continued = soft
            if !soft { output += "\n" }
        }
        return output
    }

    private static func embedInlineImages(_ html: String, images: [String: (mime: String, base64: String)]) -> String {
        guard !images.isEmpty, html.range(of: "cid:", options: .caseInsensitive) != nil else { return html }
        var result = html
        var budget = 6_000_000
        for (id, image) in images.sorted(by: { $0.key.count > $1.key.count }) {
            guard image.base64.utf8.count <= budget else { continue }
            let candidates = [id, id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id]
            for candidate in Set(candidates) {
                let needle = "cid:" + candidate
                guard result.range(of: needle, options: .caseInsensitive) != nil else { continue }
                result = result.replacingOccurrences(
                    of: needle,
                    with: "data:\(image.mime);base64,\(image.base64)",
                    options: .caseInsensitive
                )
                budget -= image.base64.utf8.count
            }
        }
        return result
    }

    private static func mimeFilename(disposition: MIMEHeaderValue, contentType: MIMEHeaderValue) -> String? {
        let candidates = [
            disposition.parameters["filename"],
            disposition.parameters["name"],
            contentType.parameters["filename"],
            contentType.parameters["name"]
        ]
        for case let value? in candidates {
            let cleaned = decodeMIMEWords(value).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }

    private static func optionalAttachmentName(_ mime: String) -> String? {
        switch mime {
        case "text/calendar", "application/ics", "application/calendar", "text/x-vcalendar":
            return "invite.ics"
        case "message/rfc822", "message/global":
            return "message.eml"
        default:
            break
        }
        if mime.hasPrefix("image/") { return "image.\(mime.split(separator: "/").last ?? "bin")" }
        if mime.hasPrefix("application/") { return "attachment.bin" }
        return nil
    }

    // MARK: - Transfer encodings

    private static func transferEncoding(_ value: String) -> String {
        let lower = decodeMIMEWords(value).lowercased()
        if lower.contains("base64") { return "base64" }
        if lower.contains("quoted-printable") { return "quoted-printable" }
        return lower.trimmingCharacters(in: .whitespaces)
    }

    private static func decodeTransfer(_ body: ArraySlice<UInt8>, encoding: String) -> Data {
        switch encoding {
        case "base64":
            return decodeBase64(body) ?? Data(body)
        case "quoted-printable":
            return Data(decodeQuotedPrintable(body))
        default:
            return Data(body)
        }
    }

    private static func isBase64Byte(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39)
            || byte == 0x2B || byte == 0x2F
    }

    private static func decodeBase64(_ bytes: ArraySlice<UInt8>) -> Data? {
        var clean = [UInt8]()
        clean.reserveCapacity(bytes.count + 3)
        for byte in bytes where isBase64Byte(byte) {
            clean.append(byte)
        }
        if clean.isEmpty { return bytes.allSatisfy({ $0 == 0x0A || $0 == 0x20 || $0 == 0x09 }) ? Data() : nil }
        let remainder = clean.count % 4
        if remainder == 1 {
            clean.removeLast()
        } else if remainder > 0 {
            clean.append(contentsOf: repeatElement(0x3D, count: 4 - remainder))
        }
        return Data(base64Encoded: Data(clean))
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }

    private static func hexEscape(_ bytes: ArraySlice<UInt8>, at index: Int) -> UInt8? {
        guard index + 2 < bytes.endIndex, bytes[index] == 0x3D,
              let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2]) else { return nil }
        return high << 4 | low
    }

    /// Index after an `=` soft line break, allowing stray spaces after the `=`.
    private static func softBreakEnd(_ bytes: ArraySlice<UInt8>, at index: Int) -> Int? {
        var next = index + 1
        while next < bytes.endIndex, bytes[next] == 0x20 || bytes[next] == 0x09 { next += 1 }
        guard next < bytes.endIndex, bytes[next] == 0x0A else { return nil }
        return next + 1
    }

    private static func decodeQuotedPrintable(_ bytes: ArraySlice<UInt8>, underscoreIsSpace: Bool = false) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        var index = bytes.startIndex
        while index < bytes.endIndex {
            let byte = bytes[index]
            if byte == 0x3D {
                if let value = hexEscape(bytes, at: index) {
                    out.append(value)
                    index += 3
                    continue
                }
                if let end = softBreakEnd(bytes, at: index) {
                    index = end
                    continue
                }
                if index + 1 == bytes.endIndex, !underscoreIsSpace {
                    // A soft break at the very end of a part.
                    break
                }
            }
            out.append(underscoreIsSpace && byte == 0x5F ? 0x20 : byte)
            index += 1
        }
        return out
    }

    // MARK: - Charsets

    static func decodeText(_ data: Data, charset: String) -> String {
        guard !data.isEmpty else { return "" }
        let name = normalizeCharset(charset)
        var text: String?
        if !name.isEmpty, name != "utf-8", let encoding = encoding(forCharset: name) {
            text = String(data: data, encoding: encoding)
        }
        let decoded = text ?? fallbackText(data)
        let normalized = decoded.utf8.contains(0x0D)
            ? decoded.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            : decoded
        return normalized.hasPrefix("\u{FEFF}") ? String(normalized.dropFirst()) : normalized
    }

    private static func fallbackText(_ data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let western = String(data: data, encoding: .windowsCP1252) { return western }
        return String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self)
    }

    private static func normalizeCharset(_ charset: String) -> String {
        var name = charset.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")).lowercased()
        if let star = name.firstIndex(of: "*") { name = String(name[..<star]) }
        switch name {
        case "utf8", "utf-8", "unicode-1-1-utf-8", "us-ascii", "ascii", "ansi_x3.4-1968", "unknown-8bit", "x-unknown":
            // Mail labelled ASCII often carries UTF-8 or Windows-1252 anyway.
            return "utf-8"
        case "iso-8859-1", "iso8859-1", "iso_8859-1", "latin1", "latin-1", "l1", "cp819",
             "windows-1252", "cp1252", "x-cp1252":
            // Most Latin-1 mail uses the Windows-1252 quotes and dashes.
            return "windows-1252"
        case "gb2312", "gbk", "cp936", "x-gbk", "gb_2312-80", "euc-cn":
            return "gb18030"
        case "ks_c_5601-1987", "cp949", "windows-949":
            return "euc-kr"
        case "x-sjis", "sjis", "ms_kanji", "shift-jis":
            return "shift_jis"
        default:
            return name
        }
    }

    private static let knownCharsets: [String: String.Encoding] = [
        "windows-1250": .windowsCP1250,
        "cp1250": .windowsCP1250,
        "windows-1251": .windowsCP1251,
        "cp1251": .windowsCP1251,
        "windows-1252": .windowsCP1252,
        "windows-1253": .windowsCP1253,
        "cp1253": .windowsCP1253,
        "windows-1254": .windowsCP1254,
        "cp1254": .windowsCP1254,
        "iso-8859-2": .isoLatin2,
        "shift_jis": .shiftJIS,
        "euc-jp": .japaneseEUC,
        "iso-2022-jp": .iso2022JP,
        "macintosh": .macOSRoman,
        "x-mac-roman": .macOSRoman,
        "utf-16": .utf16,
        "utf-16le": .utf16LittleEndian,
        "utf-16be": .utf16BigEndian
    ]

    private static func encoding(forCharset name: String) -> String.Encoding? {
        if let known = knownCharsets[name] { return known }
        #if canImport(Darwin)
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        if cf != kCFStringEncodingInvalidId {
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        }
        #endif
        return nil
    }

    private static let metaCharsetRegex = try? NSRegularExpression(
        pattern: #"charset\s*=\s*["']?\s*([A-Za-z0-9_:.-]+)"#,
        options: .caseInsensitive
    )

    private static func sniffHTMLCharset(_ bytes: [UInt8]) -> String {
        sniffHTMLCharset(Data(bytes))
    }

    private static func sniffHTMLCharset(_ bytes: Data) -> String {
        let head = String(decoding: bytes.prefix(4096), as: UTF8.self)
        guard let regex = metaCharsetRegex,
              let match = regex.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
              let range = Range(match.range(at: 1), in: head) else { return "" }
        let found = String(head[range])
        // Only trust a non-UTF-8 declaration when the bytes are not UTF-8.
        if normalizeCharset(found) != "utf-8", String(data: Data(bytes), encoding: .utf8) != nil {
            return "utf-8"
        }
        return found
    }

    // MARK: - HTML to text

    private static let hiddenHTMLRegex = try? NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->|<(head|style|script|title|xml|template)\b[\s\S]*?</\1\s*>"#,
        options: .caseInsensitive
    )
    private static let breakHTMLRegex = try? NSRegularExpression(
        pattern: #"<br\b[^>]*>|</(p|div|tr|li|h[1-6]|table|blockquote|section|ul|ol)\s*>"#,
        options: .caseInsensitive
    )
    private static let cellHTMLRegex = try? NSRegularExpression(pattern: #"</t[dh]\s*>"#, options: .caseInsensitive)
    private static let tagHTMLRegex = try? NSRegularExpression(pattern: #"<[A-Za-z/!?][^>]*>"#)
    private static let entityRegex = try? NSRegularExpression(pattern: #"&(#[0-9]{1,7}|#[xX][0-9A-Fa-f]{1,6}|[A-Za-z][A-Za-z0-9]{1,10});"#)

    private static func replace(_ regex: NSRegularExpression?, in text: String, with template: String) -> String {
        guard let regex else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: template
        )
    }

    static func plainText(fromHTML html: String) -> String {
        var text = replace(hiddenHTMLRegex, in: html, with: "")
        text = text.replacingOccurrences(of: "\n", with: " ")
        text = replace(breakHTMLRegex, in: text, with: "\n")
        text = replace(cellHTMLRegex, in: text, with: " ")
        text = replace(tagHTMLRegex, in: text, with: "")
        text = decodeEntities(text)
        var lines: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let cleaned = line.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if !cleaned.isEmpty { lines.append(cleaned) }
        }
        return lines.joined(separator: "\n")
    }

    private static let namedEntities: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "zwnj": "", "zwj": "", "shy": "", "ensp": " ", "emsp": " ", "thinsp": " ",
        "mdash": "—", "ndash": "–", "hellip": "…", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "copy": "©", "reg": "®", "trade": "™",
        "bull": "•", "middot": "·", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
        "deg": "°", "times": "×", "laquo": "«", "raquo": "»", "eacute": "é", "egrave": "è",
        "agrave": "à", "uuml": "ü", "ouml": "ö", "auml": "ä", "szlig": "ß", "ccedil": "ç",
        "ntilde": "ñ", "rarr": "→", "larr": "←", "sect": "§", "para": "¶"
    ]

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&"), let regex = entityRegex else { return text }
        let ns = text as NSString
        var output = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let name = ns.substring(with: match.range(at: 1))
            if let decoded = entityValue(name) {
                output += decoded
            } else {
                output += ns.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
        }
        output += ns.substring(from: cursor)
        return output
    }

    private static func entityValue(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32?
            if digits.hasPrefix("x") || digits.hasPrefix("X") {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits)
            }
            guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
            switch scalar.value {
            case 0xA0: return " "
            case 0xAD, 0x200B, 0x200C, 0x200D, 0xFEFF, 0x34F: return ""
            default: return String(Character(scalar))
            }
        }
        return namedEntities[name] ?? namedEntities[name.lowercased()]
    }

    // MARK: - Headers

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
            if lineString.first == " " || lineString.first == "\t", currentKey != nil {
                currentValue += " " + lineString.trimmingCharacters(in: .whitespaces)
                continue
            }
            flush()
            guard let colon = lineString.firstIndex(of: ":") else {
                currentKey = nil
                currentValue = ""
                continue
            }
            currentKey = lineString[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            currentValue = String(lineString[lineString.index(after: colon)...])
        }
        flush()
        return result
    }

    private static let monthNumbers: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
        "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12
    ]

    private static let zoneOffsets: [String: Int] = [
        "ut": 0, "utc": 0, "gmt": 0, "z": 0,
        "est": -5 * 3600, "edt": -4 * 3600, "cst": -6 * 3600, "cdt": -5 * 3600,
        "mst": -7 * 3600, "mdt": -6 * 3600, "pst": -8 * 3600, "pdt": -7 * 3600,
        "cet": 3600, "cest": 7200, "bst": 3600, "jst": 9 * 3600
    ]

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    /// Reads RFC 2822 dates and the `Mon Jan  2 15:04:05 2006` form used by mbox separators.
    private static func parseDate(_ value: String?) -> Date? {
        guard var value, !value.isEmpty else { return nil }
        if let comment = value.firstIndex(of: "(") {
            value = String(value[..<comment])
        }
        let tokens = value
            .split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" })
            .map { String($0) }
        var month: Int?
        var day: Int?
        var year: Int?
        var time: [Int]?
        var offset: Int?

        for token in tokens {
            let lower = token.lowercased()
            if time == nil, token.contains(":"), token.first?.isNumber == true {
                let parts = token.split(separator: ":").compactMap { Int($0.prefix { $0.isNumber }) }
                if parts.count >= 2 { time = parts }
                continue
            }
            if month == nil, lower.count >= 3, let number = monthNumbers[String(lower.prefix(3))] {
                month = number
                continue
            }
            if let sign = token.first, sign == "+" || sign == "-", token.count >= 3 {
                let digits = token.dropFirst().filter(\.isNumber)
                if let number = Int(digits) {
                    let hours = digits.count > 2 ? number / 100 : number
                    let minutes = digits.count > 2 ? number % 100 : 0
                    let seconds = hours * 3600 + minutes * 60
                    offset = sign == "-" ? -seconds : seconds
                }
                continue
            }
            if let zone = zoneOffsets[lower] {
                offset = zone
                continue
            }
            guard let number = Int(token) else { continue }
            if token.count == 4 {
                year = number
            } else if day == nil, (1...31).contains(number) {
                day = number
            } else if year == nil, token.count <= 3 {
                year = number < 50 ? 2000 + number : 1900 + number
            }
        }

        guard let month, let day, let year, (1900...2200).contains(year) else { return nil }
        let clock = time ?? [0, 0]
        guard (0...24).contains(clock[0]), (0...59).contains(clock[1]) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = clock[0]
        components.minute = clock[1]
        components.second = clock.count > 2 ? min(clock[2], 59) : 0
        guard let date = utcCalendar.date(from: components) else { return nil }
        return date.addingTimeInterval(TimeInterval(-(offset ?? 0)))
    }

    /// RFC 2047 encoded words such as =?UTF-8?B?...?= and =?UTF-8?Q?...?=.
    private static let encodedWordRegex = try? NSRegularExpression(pattern: #"=\?([^?\s]+)\?([bqBQ])\?([^?]*)\?="#)

    static func decodeMIMEWords(_ value: String) -> String {
        guard value.contains("=?"), let regex = encodedWordRegex else { return value }
        let ns = value as NSString
        var output = ""
        var cursor = 0
        var pendingCharset = ""
        var pending = Data()

        func flush() {
            guard !pending.isEmpty else { return }
            output += decodeText(pending, charset: pendingCharset)
            pending = Data()
        }

        for match in regex.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            let charset = ns.substring(with: match.range(at: 1))
            let encoding = ns.substring(with: match.range(at: 2)).uppercased()
            let payload = Array(ns.substring(with: match.range(at: 3)).utf8)
            let between = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let decoded: Data
            if encoding == "B" {
                guard let data = decodeBase64(payload[...]) else { continue }
                decoded = data
            } else {
                decoded = Data(decodeQuotedPrintable(payload[...], underscoreIsSpace: true))
            }
            // Whitespace between two encoded words is dropped, and a character may be split across them.
            let adjacent = cursor > 0 && between.allSatisfy(\.isWhitespace)
            if adjacent, charset.lowercased() == pendingCharset.lowercased() {
                pending.append(decoded)
            } else {
                flush()
                if !adjacent { output += between }
                pendingCharset = charset
                pending = decoded
            }
            cursor = match.range.location + match.range.length
        }
        flush()
        output += ns.substring(from: cursor)
        return output
    }

    /// A header such as `text/html; charset="UTF-8"`, including RFC 2231 parameters.
    struct MIMEHeaderValue {
        var value: String
        var parameters: [String: String] = [:]

        init(_ header: String) {
            let segments = Self.split(header)
            value = (segments.first ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            var pieces: [String: [(index: Int, text: String, encoded: Bool)]] = [:]
            for segment in segments.dropFirst() {
                guard let equals = segment.firstIndex(of: "=") else { continue }
                let key = segment[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
                let raw = Self.unquote(segment[segment.index(after: equals)...].trimmingCharacters(in: .whitespaces))
                guard let star = key.firstIndex(of: "*") else {
                    parameters[key] = raw
                    continue
                }
                let base = String(key[..<star])
                var suffix = String(key[key.index(after: star)...])
                let encoded = suffix.isEmpty || suffix.hasSuffix("*")
                if suffix.hasSuffix("*") { suffix.removeLast() }
                let index = Int(suffix) ?? 0
                pieces[base, default: []].append((index, raw, encoded))
            }
            for (base, list) in pieces {
                var charset = ""
                var bytes = Data()
                for (offset, piece) in list.sorted(by: { $0.index < $1.index }).enumerated() {
                    var text = piece.text
                    if offset == 0, piece.encoded {
                        let fields = text.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                        if fields.count == 3 {
                            charset = String(fields[0])
                            text = String(fields[2])
                        }
                    }
                    let source = Array(text.utf8)
                    if piece.encoded {
                        var index = 0
                        while index < source.count {
                            if source[index] == 0x25, index + 2 < source.count,
                               let high = RFC822Parser.hexValue(source[index + 1]),
                               let low = RFC822Parser.hexValue(source[index + 2]) {
                                bytes.append(high << 4 | low)
                                index += 3
                                continue
                            }
                            bytes.append(source[index])
                            index += 1
                        }
                    } else {
                        bytes.append(contentsOf: source)
                    }
                }
                if !bytes.isEmpty {
                    parameters[base] = RFC822Parser.decodeText(bytes, charset: charset)
                }
            }
        }

        private static func split(_ header: String) -> [String] {
            var segments: [String] = []
            var current = ""
            var quoted = false
            for character in header {
                if character == "\"" { quoted.toggle() }
                if character == ";", !quoted {
                    segments.append(current)
                    current = ""
                } else {
                    current.append(character)
                }
            }
            segments.append(current)
            return segments
        }

        private static func unquote(_ text: String) -> String {
            guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else {
                return text.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
        }
    }
}
