import Foundation

/// Microsoft Graph mail helpers (Inbox read + send) using a delegated access token.
enum GraphMailClient {
    enum GraphError: LocalizedError {
        case http(Int, String)
        case decoding

        var errorDescription: String? {
            switch self {
            case .http(let code, let body):
                return "Microsoft Graph \(code): \(body)"
            case .decoding:
                return "Could not decode Microsoft Graph response."
            }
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
        top: Int = 50
    ) async throws -> [MailMessage] {
        var components = URLComponents(string: "https://graph.microsoft.com/v1.0/me/mailFolders/inbox/messages")!
        components.queryItems = [
            URLQueryItem(name: "$top", value: String(top)),
            URLQueryItem(name: "$orderby", value: "receivedDateTime desc"),
            URLQueryItem(
                name: "$select",
                value: "id,subject,from,toRecipients,ccRecipients,receivedDateTime,body,isRead"
            )
        ]

        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("outlook.body-content-type=\"text\"", forHTTPHeaderField: "Prefer")

        let (data, response) = try await URLSession.shared.data(for: request)
        try throwIfNeeded(data: data, response: response)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let values = root["value"] as? [[String: Any]] else {
            throw GraphError.decoding
        }

        var messages: [MailMessage] = []
        for item in values {
            guard let id = item["id"] as? String else { continue }
            let remote = "graph:\(id)"
            if knownIDs.contains(remote) || knownIDs.contains(id) { continue }

            let subject = item["subject"] as? String ?? ""
            let isRead = item["isRead"] as? Bool ?? false
            let from = formatRecipient(item["from"] as? [String: Any])
            let toList = (item["toRecipients"] as? [[String: Any]] ?? []).map(formatRecipient)
            let bodyObj = item["body"] as? [String: Any]
            let bodyContent = bodyObj?["content"] as? String ?? ""
            let contentType = (bodyObj?["contentType"] as? String)?.lowercased() ?? "text"
            let plainBody = contentType == "html" ? stripHTML(bodyContent) : bodyContent
            let date = parseGraphDate(item["receivedDateTime"] as? String) ?? Date()

            messages.append(
                MailMessage(
                    folder: .inbox,
                    from: from,
                    to: toList.joined(separator: ", "),
                    subject: subject,
                    body: plainBody,
                    date: date,
                    isRead: isRead,
                    popUIDL: remote
                )
            )
        }
        return messages
    }

    static func sendMail(
        accessToken: String,
        subject: String,
        body: String,
        to: String,
        saveToSentItems: Bool = true
    ) async throws {
        let recipients = to
            .split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { address -> [String: Any] in
                ["emailAddress": ["address": address]]
            }

        let payload: [String: Any] = [
            "message": [
                "subject": subject,
                "body": [
                    "contentType": "Text",
                    "content": body
                ],
                "toRecipients": recipients
            ],
            "saveToSentItems": saveToSentItems
        ]

        var request = URLRequest(url: URL(string: "https://graph.microsoft.com/v1.0/me/sendMail")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [])

        let (data, response) = try await URLSession.shared.data(for: request)
        // sendMail returns 202 Accepted with empty body on success
        if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
            return
        }
        try throwIfNeeded(data: data, response: response)
    }

    private static func throwIfNeeded(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard !(200..<300).contains(http.statusCode) else { return }
        let text = String(data: data, encoding: .utf8) ?? ""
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
