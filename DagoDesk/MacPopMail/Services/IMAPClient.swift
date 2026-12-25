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
        let resolvedHost = Self.bridgeHost(host)
        guard Self.isLoopback(resolvedHost), accessToken == nil else {
            return try await fetchOnce(
                host: resolvedHost,
                port: port,
                security: security,
                username: username,
                password: password,
                accessToken: accessToken,
                knownUIDs: knownUIDs,
                timeout: 30
            )
        }

        // Bridge can be on STARTTLS or SSL, on 127.0.0.1 or ::1, and it may have moved off 1143.
        let modes: [MailSocketSecurity] = security == .tls ? [.tls, .startTLS] : [.startTLS, .tls]
        let hosts = ["127.0.0.1", "::1"]
        var ports: [Int] = []
        for candidate in [port, 1143, 1144, 1145, 1146, 993] where candidate > 0 && !ports.contains(candidate) {
            ports.append(candidate)
        }
        var lastError: Error?
        for bridgeHost in hosts {
            for candidate in ports {
                for mode in modes {
                    do {
                        return try await fetchOnce(
                            host: bridgeHost,
                            port: candidate,
                            security: mode,
                            username: username,
                            password: password,
                            accessToken: nil,
                            knownUIDs: knownUIDs,
                            timeout: 20
                        )
                    } catch {
                        lastError = error
                        if Self.isAuthFailure(error) {
                            throw Self.protonFailure(error)
                        }
                    }
                }
            }
        }
        throw Self.protonFailure(lastError ?? IMAPError.unexpected("Could not reach Proton Mail Bridge."))
    }

    private static func fetchOnce(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        username: String,
        password: String?,
        accessToken: String?,
        knownUIDs: Set<String>,
        timeout: TimeInterval
    ) async throws -> [POP3FetchedMessage] {
        let client = TCPClient()
        var nextTagNumber = 0

        do {
            let connectSecurity: MailSocketSecurity = (security == .tls) ? .tls : .plain
            try await client.connect(host: host, port: port, security: connectSecurity, timeout: timeout)

            let greeting = try await client.readLine(timeout: timeout)
            guard greeting.hasPrefix("* OK") || greeting.hasPrefix("* PREAUTH") else {
                throw IMAPError.server(greeting)
            }

            if security == .startTLS {
                nextTagNumber += 1
                try await runCommand(client, tag: tagName(nextTagNumber), command: "STARTTLS", timeout: timeout)
                try await client.startTLS(timeout: timeout)
                nextTagNumber += 1
                _ = try await runCommand(client, tag: tagName(nextTagNumber), command: "CAPABILITY", timeout: timeout)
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
                // Proton Mail Bridge on macOS accepts LOGIN. SASL PLAIN has failed
                // against current Bridge builds, so Bridge signs in with LOGIN first.
                if Self.isLoopback(host) {
                    do {
                        try await runCommand(
                            client,
                            tag: tagName(nextTagNumber),
                            command: "LOGIN \(quote(username)) \(quote(password))",
                            timeout: timeout
                        )
                    } catch {
                        nextTagNumber += 1
                        try await authenticatePlain(
                            client,
                            tag: tagName(nextTagNumber),
                            username: username,
                            password: password
                        )
                    }
                } else {
                    do {
                        try await runCommand(
                            client,
                            tag: tagName(nextTagNumber),
                            command: "LOGIN \(quote(username)) \(quote(password))",
                            timeout: timeout
                        )
                    } catch {
                        nextTagNumber += 1
                        try await authenticatePlain(
                            client,
                            tag: tagName(nextTagNumber),
                            username: username,
                            password: password
                        )
                    }
                }
            } else {
                throw IMAPError.unexpected("Missing IMAP password or OAuth token.")
            }

            nextTagNumber += 1
            try await runCommand(client, tag: tagName(nextTagNumber), command: "SELECT INBOX", timeout: timeout)

            nextTagNumber += 1
            let searchLines = try await runCommand(client, tag: tagName(nextTagNumber), command: "UID SEARCH ALL", timeout: max(timeout, 30))
            let uids = parseSearchUIDs(searchLines)
                .sorted { (Int($0) ?? 0) > (Int($1) ?? 0) }

            var fetched: [POP3FetchedMessage] = []
            // Newest first, and only a page at a time. One slow Bridge decrypt must not
            // throw away every message already downloaded in this check.
            let pending = uids.filter { uid in
                let remoteID = "imap:\(uid)"
                return !knownUIDs.contains(remoteID) && !knownUIDs.contains(uid)
            }
            for uid in pending.prefix(80) {
                let remoteID = "imap:\(uid)"
                nextTagNumber += 1
                do {
                    var raw = try await fetchMessageBody(
                        client,
                        tag: tagName(nextTagNumber),
                        uid: uid,
                        item: "BODY.PEEK[]",
                        timeout: max(timeout, 90)
                    )
                    if raw == nil {
                        nextTagNumber += 1
                        raw = try await fetchMessageBody(
                            client,
                            tag: tagName(nextTagNumber),
                            uid: uid,
                            item: "RFC822",
                            timeout: max(timeout, 90)
                        )
                    }
                    if let raw {
                        fetched.append(POP3FetchedMessage(uidl: remoteID, raw: raw))
                    }
                } catch {
                    if fetched.isEmpty { throw error }
                    break
                }
            }
            if fetched.isEmpty, !pending.isEmpty {
                throw IMAPError.unexpected("Bridge listed \(pending.count) message\(pending.count == 1 ? "" : "s"), but DagoDesk could not read them.")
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
    private static func runCommand(
        _ client: TCPClient,
        tag: String,
        command: String,
        timeout: TimeInterval = 30
    ) async throws -> [String] {
        try await client.sendLine("\(tag) \(command)")
        var untagged: [String] = []
        while true {
            let line = try await client.readLine(timeout: timeout)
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

    private static func fetchMessageBody(
        _ client: TCPClient,
        tag: String,
        uid: String,
        item: String,
        timeout: TimeInterval
    ) async throws -> String? {
        let chunks = try await runFetch(
            client,
            tag: tag,
            command: "UID FETCH \(uid) (UID \(item))",
            timeout: timeout
        )
        return extractRFC822(from: chunks)
    }

    private static func runFetch(
        _ client: TCPClient,
        tag: String,
        command: String,
        timeout: TimeInterval = 30
    ) async throws -> [String] {
        try await client.sendLine("\(tag) \(command)")
        var chunks: [String] = []
        var current = ""

        while true {
            let line = try await client.readLine(timeout: timeout)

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
                let data = try await client.readExact(count: literalSize, timeout: max(timeout, 90))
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
            if text.contains(":"), text.count > 20 {
                return text
            }
        }
        return nil
    }

    private static func bridgeHost(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == "localhost" || lower == "::1" { return "127.0.0.1" }
        return trimmed
    }

    private static func isLoopback(_ host: String) -> Bool {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "127.0.0.1" || lower == "localhost" || lower == "::1"
    }

    private static func isAuthFailure(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        guard text.hasPrefix("imap:") else { return false }
        return text.contains("invalid credentials")
            || text.contains("authentication failed")
            || text.contains("authenticationfailed")
            || text.contains("login failed")
            || text.contains("invalid login")
            || text.contains("invalid username")
            || text.contains("password")
            || (text.contains("authenticate") && text.contains("fail"))
    }

    private static func protonFailure(_ error: Error) -> Error {
        IMAPError.unexpected(
            "\(error.localizedDescription) — Proton Mail Bridge: leave Bridge open, copy the password from Bridge Mailbox details, and match the IMAP port shown there."
        )
    }

    private static func authenticatePlain(
        _ client: TCPClient,
        tag: String,
        username: String,
        password: String
    ) async throws {
        try await client.sendLine("\(tag) AUTHENTICATE PLAIN")
        while true {
            let line = try await client.readLine()
            if line.hasPrefix("+") { break }
            if line.hasPrefix("\(tag) ") {
                throw IMAPError.server(String(line.dropFirst(tag.count + 1)))
            }
        }
        let token = Data("\0\(username)\0\(password)".utf8).base64EncodedString()
        try await client.sendLine(token)
        while true {
            let line = try await client.readLine()
            if line.hasPrefix("\(tag) ") {
                let rest = String(line.dropFirst(tag.count + 1))
                if rest.uppercased().hasPrefix("OK") { return }
                throw IMAPError.server(friendlyAuthMessage(rest))
            }
        }
    }

    private static func quote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
