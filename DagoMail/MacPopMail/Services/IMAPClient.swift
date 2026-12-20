import Foundation

/// Minimal IMAP client: LOGIN, SELECT INBOX, UID SEARCH, UID FETCH BODY.PEEK[].
/// Prefers IMAPS (implicit TLS, typically port 993). Leaves messages on the server.
enum IMAPClient {
    enum IMAPError: LocalizedError {
        case server(String)
        case unexpected(String)

        var errorDescription: String? {
            switch self {
            case .server(let message): return "IMAP: \(message)"
            case .unexpected(let message): return message
            }
        }
    }

    static func fetchNewMessages(
        host: String,
        port: Int,
        useTLS: Bool,
        username: String,
        password: String,
        knownUIDs: Set<String>
    ) async throws -> [POP3FetchedMessage] {
        try await fetchNewMessages(
            host: host,
            port: port,
            security: useTLS ? .tls : .plain,
            username: username,
            password: password,
            knownUIDs: knownUIDs
        )
    }

    static func fetchNewMessages(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        username: String,
        password: String,
        knownUIDs: Set<String>
    ) async throws -> [POP3FetchedMessage] {
        try await fetchNewMessages(
            host: host,
            port: port,
            security: security,
            username: username,
            password: password,
            accessToken: nil,
            knownUIDs: knownUIDs
        )
    }

    static func fetchNewMessages(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        username: String,
        password: String? = nil,
        accessToken: String?,
        knownUIDs: Set<String>
    ) async throws -> [POP3FetchedMessage] {
        let client = TCPClient()
        var nextTagNumber = 0

        do {
            let connectSecurity: MailSocketSecurity = (security == .tls) ? .tls : .plain
            try await client.connect(host: host, port: port, security: connectSecurity)

            let greeting = try await client.readLine()
            guard greeting.hasPrefix("* OK") || greeting.hasPrefix("* PREAUTH") else {
                throw IMAPError.server(greeting)
            }

            if security == .startTLS {
                nextTagNumber += 1
                try await runCommand(client, tag: tagName(nextTagNumber), command: "STARTTLS")
                try await client.startTLS()
            }

            nextTagNumber += 1
            if let accessToken, !accessToken.isEmpty {
                try await authenticateOAuth(
                    client,
                    tag: tagName(nextTagNumber),
                    username: username,
                    accessToken: accessToken,
                    host: host,
                    port: port
                )
            } else if let password {
                try await runCommand(client, tag: tagName(nextTagNumber), command: "LOGIN \(quote(username)) \(quote(password))")
            } else {
                throw IMAPError.unexpected("Missing IMAP password or OAuth token.")
            }

            nextTagNumber += 1
            try await runCommand(client, tag: tagName(nextTagNumber), command: "SELECT INBOX")

            nextTagNumber += 1
            let searchLines = try await runCommand(client, tag: tagName(nextTagNumber), command: "UID SEARCH ALL")
            let uids = parseSearchUIDs(searchLines)

            var fetched: [POP3FetchedMessage] = []
            for uid in uids {
                let remoteID = "imap:\(uid)"
                if knownUIDs.contains(remoteID) || knownUIDs.contains(uid) {
                    continue
                }

                nextTagNumber += 1
                let chunks = try await runFetch(
                    client,
                    tag: tagName(nextTagNumber),
                    command: "UID FETCH \(uid) (UID BODY.PEEK[])"
                )
                if let raw = extractRFC822(from: chunks) {
                    fetched.append(POP3FetchedMessage(uidl: remoteID, raw: raw))
                }
            }

            nextTagNumber += 1
            _ = try? await runCommand(client, tag: tagName(nextTagNumber), command: "LOGOUT")
            await client.close()
            return fetched
        } catch {
            await client.close()
            throw error
        }
    }

    private static func tagName(_ number: Int) -> String {
        String(format: "A%04d", number)
    }

    /// Microsoft 365 and similar hosts reject IMAP LOGIN (basic auth).
    private static func friendlyAuthMessage(_ rest: String) -> String {
        let lower = rest.lowercased()
        if lower.contains("basic authentication is disabled")
            || lower.contains("auth") && lower.contains("disabled")
            || lower.contains("authenticationfailed")
            || lower.contains("invalid credentials") && lower.contains("oauth") {
            return """
            \(rest) — This mailbox (often Microsoft 365 / Outlook) blocked username+password IMAP. \
            Mac POP Mail only supports basic LOGIN today, not OAuth/Modern Auth. \
            Use an app password if your provider offers one, a host that allows IMAP passwords, \
            or Apple Mail / Thunderbird which can sign in with Microsoft OAuth.
            """
        }
        return rest
    }

    private static func authenticateOAuth(
        _ client: TCPClient,
        tag: String,
        username: String,
        accessToken: String,
        host: String,
        port: Int
    ) async throws {
        let xoauth = MailOAuthSASL.xoauth2Base64(user: username, accessToken: accessToken)
        do {
            try await runCommand(client, tag: tag, command: "AUTHENTICATE XOAUTH2 \(xoauth)")
        } catch {
            // Yahoo documents OAUTHBEARER; retry once with that form.
            let bearer = MailOAuthSASL.oauthBearerBase64(
                user: username,
                accessToken: accessToken,
                host: host,
                port: port
            )
            let retryTag = tag + "B"
            try await runCommand(client, tag: retryTag, command: "AUTHENTICATE OAUTHBEARER \(bearer)")
        }
    }

    @discardableResult
    private static func runCommand(_ client: TCPClient, tag: String, command: String) async throws -> [String] {
        try await client.sendLine("\(tag) \(command)")
        var untagged: [String] = []
        while true {
            let line = try await client.readLine()
            if line.hasPrefix("\(tag) ") {
                let rest = String(line.dropFirst(tag.count + 1))
                if rest.uppercased().hasPrefix("OK") {
                    return untagged
                }
                throw IMAPError.server(friendlyAuthMessage(rest))
            }
            if line.hasPrefix("+") {
                throw IMAPError.unexpected("Unexpected IMAP continuation: \(line)")
            }
            untagged.append(line)
        }
    }

    private static func runFetch(_ client: TCPClient, tag: String, command: String) async throws -> [String] {
        try await client.sendLine("\(tag) \(command)")
        var chunks: [String] = []
        var current = ""

        while true {
            let line = try await client.readLine()

            if line.hasPrefix("\(tag) ") {
                if !current.isEmpty {
                    chunks.append(current)
                }
                let rest = String(line.dropFirst(tag.count + 1))
                if rest.uppercased().hasPrefix("OK") {
                    return chunks
                }
                throw IMAPError.server(rest)
            }

            if let literalSize = literalByteCount(in: line) {
                current += stripLiteralSuffix(from: line)
                let data = try await client.readExact(count: literalSize)
                let text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
                    ?? ""
                current += text
                continue
            }

            if line.hasPrefix("*") {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                current = line + "\n"
            } else {
                current += line + "\n"
            }
        }
    }

    private static func parseSearchUIDs(_ lines: [String]) -> [String] {
        var uids: [String] = []
        for line in lines where line.uppercased().hasPrefix("* SEARCH") {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            for part in parts.dropFirst(2) {
                let token = String(part)
                if Int(token) != nil {
                    uids.append(token)
                }
            }
        }
        return uids
    }

    private static func literalByteCount(in line: String) -> Int? {
        guard let open = line.lastIndex(of: "{"),
              let close = line.lastIndex(of: "}"),
              open < close else {
            return nil
        }
        var sizeText = String(line[line.index(after: open)..<close])
        if sizeText.hasSuffix("+") {
            sizeText.removeLast()
        }
        return Int(sizeText)
    }

    private static func stripLiteralSuffix(from line: String) -> String {
        guard let open = line.lastIndex(of: "{") else { return line + "\n" }
        return String(line[..<open])
    }

    private static func extractRFC822(from chunks: [String]) -> String? {
        for chunk in chunks {
            var text = chunk
            if text.hasPrefix("*") {
                if let nl = text.firstIndex(of: "\n") {
                    text = String(text[text.index(after: nl)...])
                }
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            while text.hasSuffix(")") {
                text = String(text.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let lowered = text.lowercased()
            if lowered.contains("from:") || lowered.contains("subject:") || lowered.contains("date:") {
                return text
            }
        }
        return nil
    }

    private static func quote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
