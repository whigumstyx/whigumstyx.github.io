import Foundation

/// Microsoft Graph mail helpers (Inbox read + send) using a delegated access token.
enum GraphMailClient {
    enum GraphError: LocalizedError {
        case http(Int, String)
        case notFound(String)
        case decoding

        var errorDescription: String? {
            switch self {
            case .http(let code, let body):
                return "Microsoft Graph \(code): \(body)"
            case .notFound:
                return "That message is no longer on the server."
            case .decoding:
                return "Could not decode Microsoft Graph response."
            }
        }

        var isNotFound: Bool {
            if case .notFound = self { return true }
            if case .http(404, _) = self { return true }
            return false
        }
    }

    static func fetchProfile(accessToken: String) async throws -> (email: String, displayName: String) {
        var request = URLRequest(url: URL(string: "https://graph.microsoft.com/v1.0/me?$select=displayName,mail,userPrincipalName")!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(data: data, response: response)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GraphError.decoding
        }
        let email = (json["mail"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let upn = (json["userPrincipalName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (json["displayName"] as? String) ?? ""
        let address = (email?.isEmpty == false ? email : upn) ?? ""
        return (address, name)
    }

    /// Fetches recent Inbox messages not already in `knownIDs` (Graph message ids, optionally prefixed).
    static func fetchNewInboxMessages(
        accessToken: String,
        knownIDs: Set<String>,
        accountID: UUID? = nil,
        top: Int = 50
    ) async throws -> [MailMessage] {
        let values = try await listInbox(accessToken: accessToken, top: top)
        var messages: [MailMessage] = []
        for item in values {
            guard let id = item["id"] as? String else { continue }
            let remote = "graph:\(id)"
            if knownIDs.contains(remote) || knownIDs.contains(id) { continue }
            if let message = try await makeMailMessage(from: item, accessToken: accessToken, accountID: accountID) {
                messages.append(message)
            }
        }
        return messages
    }

    /// Re-downloads Graph messages that need HTML and/or file attachments.
    static func refreshPlainGraphMessages(
        accessToken: String,
        messages: [MailMessage],
        limit: Int = 40
    ) async throws -> [MailMessage] {
        var updated: [MailMessage] = []
        for message in messages.prefix(limit) {
            let needsHTML = !message.hasHTML
            let needsAttachments = message.needsAttachmentRefresh
            let needsRecipients = message.to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard needsHTML || needsAttachments || needsRecipients,
                  let remote = message.popUIDL,
                  remote.hasPrefix("graph:") else { continue }
            let graphID = String(remote.dropFirst("graph:".count))
            do {
                if let refreshed = try await fetchSingleMessage(id: graphID, accessToken: accessToken) {
                    var merged = refreshed
                    merged.id = message.id
                    merged.folder = message.folder
                    merged.isRead = message.isRead
                    merged.flagColor = message.flagColor
                    merged.accountID = message.accountID ?? refreshed.accountID
                    // Keep prior attachments if a re-fetch returned none.
                    if merged.attachments.isEmpty, !message.attachments.isEmpty {
                        merged.attachments = message.attachments
                        merged.remoteHasAttachments = true
                    }
                    merged.attachmentsProbed = true
                    updated.append(merged)
                }
            } catch let error as GraphError where error.isNotFound {
                // Deleted/moved on the server — stop retrying this message.
                var marked = message
                marked.attachmentsProbed = true
                marked.remoteHasAttachments = !marked.viewableAttachments.isEmpty
                updated.append(marked)
            } catch {
                // Skip other per-message refresh failures; keep Check Mail useful.
                continue
            }
        }
        return updated
    }

    static func sendMail(
        accessToken: String,
        subject: String,
        body: String,
        htmlBody: String? = nil,
        to: String,
        attachments: [MailAttachment] = [],
        saveToSentItems: Bool = true
    ) async throws {
        let recipients: [[String: Any]] = MailAddressParsing.split(to).compactMap { part in
            let address = MailAddressParsing.extract(part)
            guard !address.isEmpty else { return nil }
            var emailAddress: [String: Any] = ["address": address]
            if let name = MailAddressParsing.displayName(from: part) {
                emailAddress["name"] = name
            }
            return ["emailAddress": emailAddress]
        }

        let trimmedHTML = htmlBody?.trimmingCharacters(in: .whitespacesAndNewlines)
        let useHTML = !(trimmedHTML?.isEmpty ?? true)
        var message: [String: Any] = [
            "subject": subject,
            "body": [
                "contentType": useHTML ? "HTML" : "Text",
                "content": useHTML ? (trimmedHTML ?? body) : body
            ],
            "toRecipients": recipients
        ]

        let graphAttachments: [[String: Any]] = attachments.compactMap { attachment in
            guard !attachment.contentBase64.isEmpty else { return nil }
            return [
                "@odata.type": "#microsoft.graph.fileAttachment",
                "name": attachment.filename,
                "contentType": attachment.mimeType.isEmpty ? "application/octet-stream" : attachment.mimeType,
                "contentBytes": attachment.contentBase64
            ]
        }
        if !graphAttachments.isEmpty {
            message["attachments"] = graphAttachments
        }

        let payload: [String: Any] = [
            "message": message,
            "saveToSentItems": saveToSentItems
        ]

        var request = URLRequest(url: URL(string: "https://graph.microsoft.com/v1.0/me/sendMail")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
            return
        }
        try throwIfNeeded(data: data, response: response)
    }

    // MARK: - Private

    private static func listInbox(accessToken: String, top: Int) async throws -> [[String: Any]] {
        var components = URLComponents(string: "https://graph.microsoft.com/v1.0/me/mailFolders/inbox/messages")!
        components.queryItems = [
            URLQueryItem(name: "$top", value: String(top)),
            URLQueryItem(name: "$orderby", value: "receivedDateTime desc"),
            URLQueryItem(
                name: "$select",
                value: "id,subject,from,toRecipients,ccRecipients,replyTo,receivedDateTime,body,isRead,hasAttachments,internetMessageHeaders,internetMessageId,conversationId"
            )
        ]

        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        // Prefer HTML so images/layout survive (plain Prefer was stripping them).
        request.setValue("outlook.body-content-type=\"html\"", forHTTPHeaderField: "Prefer")

        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(data: data, response: response)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = root["value"] as? [[String: Any]] else {
            throw GraphError.decoding
        }
        return values
    }

    private static func fetchSingleMessage(id: String, accessToken: String) async throws -> MailMessage? {
        let encodedID = percentEncodePath(id)
        var components = URLComponents(string: "https://graph.microsoft.com/v1.0/me/messages/\(encodedID)")!
        components.queryItems = [
            URLQueryItem(
                name: "$select",
                value: "id,subject,from,toRecipients,ccRecipients,replyTo,receivedDateTime,body,isRead,hasAttachments,internetMessageHeaders,internetMessageId,conversationId"
            )
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("outlook.body-content-type=\"html\"", forHTTPHeaderField: "Prefer")
        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(data: data, response: response)
        guard let item = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GraphError.decoding
        }
        return try await makeMailMessage(from: item, accessToken: accessToken, accountID: nil)
    }

    private static func makeMailMessage(
        from item: [String: Any],
        accessToken: String,
        accountID: UUID?
    ) async throws -> MailMessage? {
        guard let id = item["id"] as? String else { return nil }
        let remote = "graph:\(id)"
        let subject = item["subject"] as? String ?? ""
        let isRead = item["isRead"] as? Bool ?? false
        let from = formatRecipient(item["from"] as? [String: Any])
        let toList = recipientList(item["toRecipients"])
        let ccList = recipientList(item["ccRecipients"])
        let replyToList = recipientList(item["replyTo"])
        let bodyObj = item["body"] as? [String: Any]
        var bodyContent = bodyObj?["content"] as? String ?? ""
        let contentType = (bodyObj?["contentType"] as? String)?.lowercased() ?? "text"
        let date = parseGraphDate(item["receivedDateTime"] as? String) ?? Date()

        var htmlBody: String?
        var plainBody: String
        if contentType == "html" {
            if bodyContent.localizedCaseInsensitiveContains("cid:") {
                bodyContent = try await embedInlineAttachments(
                    messageID: id,
                    html: bodyContent,
                    accessToken: accessToken
                )
            }
            htmlBody = bodyContent
            plainBody = stripHTML(bodyContent)
        } else {
            plainBody = bodyContent
            htmlBody = nil
        }

        let graphSaysAttachments = item["hasAttachments"] as? Bool ?? false
        // Always list attachments — Graph's hasAttachments flag is often wrong for real files.
        let attachments = try await fetchFileAttachments(messageID: id, accessToken: accessToken)
        let listMeta = mailingListMeta(from: item["internetMessageHeaders"])
        let conversationId = (item["conversationId"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let internetMessageId = (item["internetMessageId"] as? String)
            ?? listMeta.messageID

        return MailMessage(
            folder: .inbox,
            from: from,
            to: MailAddressParsing.joined(toList),
            cc: MailAddressParsing.joined(ccList),
            replyTo: MailAddressParsing.joined(replyToList),
            listId: listMeta.listId,
            listUnsubscribe: listMeta.listUnsubscribe,
            mailingListHint: listMeta.mailingListHint,
            subject: subject,
            body: plainBody,
            htmlBody: htmlBody,
            date: date,
            isRead: isRead,
            popUIDL: remote,
            attachments: attachments,
            remoteHasAttachments: graphSaysAttachments || !attachments.isEmpty,
            attachmentsProbed: true,
            rfcMessageID: internetMessageId,
            inReplyTo: listMeta.inReplyTo,
            references: listMeta.references,
            conversationId: conversationId,
            accountID: accountID
        )
    }

    private static func mailingListMeta(from raw: Any?) -> (
        listId: String,
        listUnsubscribe: String,
        mailingListHint: Bool,
        messageID: String,
        inReplyTo: String,
        references: String
    ) {
        guard let headers = raw as? [[String: Any]] else {
            return ("", "", false, "", "", "")
        }
        var map: [String: String] = [:]
        for header in headers {
            guard let name = (header["name"] as? String)?.lowercased(),
                  let value = header["value"] as? String else { continue }
            map[name] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let listId = map["list-id"] ?? ""
        let listUnsubscribe = map["list-unsubscribe"] ?? ""
        let precedence = (map["precedence"] ?? "").lowercased()
        let hint = precedence == "list" || precedence == "bulk"
        return (
            listId,
            listUnsubscribe,
            hint,
            map["message-id"] ?? "",
            map["in-reply-to"] ?? "",
            map["references"] ?? ""
        )
    }

    private static func recipientList(_ raw: Any?) -> [String] {
        guard let values = raw as? [[String: Any]] else { return [] }
        return values.map { formatRecipient($0) }.filter { !$0.isEmpty }
    }

    private static func fetchFileAttachments(messageID: String, accessToken: String) async throws -> [MailAttachment] {
        let encodedID = percentEncodePath(messageID)
        var request = URLRequest(
            url: URL(string: "https://graph.microsoft.com/v1.0/me/messages/\(encodedID)/attachments")!
        )
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(data: data, response: response)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = root["value"] as? [[String: Any]] else {
            return []
        }

        var result: [MailAttachment] = []
        for attachment in values {
            let isInline = attachment["isInline"] as? Bool ?? false
            let contentId = (attachment["contentId"] as? String ?? "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            let odataType = (attachment["@odata.type"] as? String) ?? ""
            let mime = (attachment["contentType"] as? String) ?? "application/octet-stream"
            let name = attachment["name"] as? String ?? "attachment"

            // Skip reference / item attachments that cannot be downloaded as files.
            if odataType.contains("referenceAttachment") || odataType.contains("itemAttachment") {
                continue
            }
            if !odataType.isEmpty,
               !odataType.contains("fileAttachment"),
               attachment["contentBytes"] == nil,
               attachment["id"] == nil {
                continue
            }

            // Pure CID inline images belong in the HTML body, not the attachments list.
            let hideAsInlineImage = isInline && !contentId.isEmpty && mime.lowercased().hasPrefix("image/")
            if hideAsInlineImage { continue }

            var bytes = attachment["contentBytes"] as? String
            if bytes == nil || bytes?.isEmpty == true,
               let attachmentID = attachment["id"] as? String {
                bytes = try? await downloadAttachmentValue(
                    messageID: messageID,
                    attachmentID: attachmentID,
                    accessToken: accessToken
                )
            }
            guard let bytes, !bytes.isEmpty else { continue }

            let size = attachment["size"] as? Int
            result.append(
                MailAttachment(
                    filename: name,
                    mimeType: mime,
                    byteCount: size,
                    isInline: isInline && !contentId.isEmpty,
                    contentBase64: bytes
                )
            )
        }
        return result
    }

    private static func downloadAttachmentValue(
        messageID: String,
        attachmentID: String,
        accessToken: String
    ) async throws -> String? {
        let encodedMessage = percentEncodePath(messageID)
        let encodedAttachment = percentEncodePath(attachmentID)
        var request = URLRequest(
            url: URL(string: "https://graph.microsoft.com/v1.0/me/messages/\(encodedMessage)/attachments/\(encodedAttachment)/$value")!
        )
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(data: data, response: response)
        guard !data.isEmpty else { return nil }
        return data.base64EncodedString()
    }

    private static func embedInlineAttachments(
        messageID: String,
        html: String,
        accessToken: String
    ) async throws -> String {
        let encodedID = percentEncodePath(messageID)
        var request = URLRequest(
            url: URL(string: "https://graph.microsoft.com/v1.0/me/messages/\(encodedID)/attachments")!
        )
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(data: data, response: response)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = root["value"] as? [[String: Any]] else {
            return html
        }

        var result = html
        let angleBrackets = CharacterSet(charactersIn: "<>")
        for attachment in values {
            let isInline = attachment["isInline"] as? Bool ?? false
            guard let contentId = attachment["contentId"] as? String,
                  let bytes = attachment["contentBytes"] as? String,
                  !contentId.isEmpty,
                  !bytes.isEmpty else { continue }
            let cleaned = contentId.trimmingCharacters(in: angleBrackets)
            // Prefer inline attachments; still allow cid matches even if flag missing.
            if !isInline,
               !result.localizedCaseInsensitiveContains("cid:\(cleaned)"),
               !result.localizedCaseInsensitiveContains("cid:\(contentId)") {
                continue
            }
            let mime = attachment["contentType"] as? String ?? "application/octet-stream"
            let dataURL = "data:\(mime);base64,\(bytes)"
            let candidates = [
                "cid:\(cleaned)",
                "cid:\(contentId)",
                "CID:\(cleaned)",
                "CID:\(contentId)"
            ]
            for cid in candidates {
                result = result.replacingOccurrences(of: "\"\(cid)\"", with: "\"\(dataURL)\"")
                result = result.replacingOccurrences(of: "'\(cid)'", with: "'\(dataURL)'")
                result = result.replacingOccurrences(of: "=\(cid)", with: "=\(dataURL)")
            }
        }
        return result
    }

    private static func percentEncodePath(_ value: String) -> String {
        // Graph ids often include `=`, `/`, `+` — encode everything except unreserved chars.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func throwIfNeeded(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard !(200..<300).contains(http.statusCode) else { return }
        let text = String(data: data, encoding: .utf8) ?? ""
        if http.statusCode == 404 || text.localizedCaseInsensitiveContains("ErrorItemNotFound") {
            throw GraphError.notFound(text)
        }
        throw GraphError.http(http.statusCode, text)
    }

    private static func formatRecipient(_ wrapper: [String: Any]?) -> String {
        guard let email = wrapper?["emailAddress"] as? [String: Any] else { return "" }
        let address = email["address"] as? String ?? ""
        let name = email["name"] as? String ?? ""
        if name.isEmpty { return address }
        if address.isEmpty { return name }
        return "\(name) <\(address)>"
    }

    private static func parseGraphDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    private static func stripHTML(_ html: String) -> String {
        var text = html
        let patterns = [
            ("(?i)<br\\s*/?>", "\n"),
            ("(?i)</p>", "\n\n"),
            ("(?i)<[^>]+>", "")
        ]
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
            }
        }
        return text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
