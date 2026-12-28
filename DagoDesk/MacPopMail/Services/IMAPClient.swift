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
        let resolvedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ProtonBridge.isLoopback(resolvedHost), accessToken == nil else {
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

        // Bridge may use STARTTLS or SSL. Only a failure before sign-in tries again,
        // because Bridge locks the account after a few failed logins.
        var bestError: Error?
        var bestStage = -1
        for candidate in ProtonBridge.ports(startingWith: port, defaultPort: ProtonBridge.imapPort) {
            for mode in ProtonBridge.securityModes(startingWith: security) {
                let progress = BridgeProgress()
                do {
                    return try await fetchOnce(
                        host: ProtonBridge.host,
                        port: candidate,
                        security: mode,
                        username: username,
                        password: password,
                        accessToken: nil,
                        knownUIDs: knownUIDs,
                        timeout: 20,
                        bridge: progress
                    )
                } catch {
                    if progress.stage >= BridgeProgress.signingIn {
                        throw Self.protonFailure(error)
                    }
                    if progress.stage > bestStage {
                        bestStage = progress.stage
                        bestError = error
                    }
                    if progress.stage == BridgeProgress.connecting,
                       mode == .startTLS || TCPClient.isRefused(error) { break }
                }
            }
            // Something answered on this port, so do not wander to another one.
            if bestStage > BridgeProgress.connecting { break }
        }
        throw Self.protonFailure(bestError ?? IMAPError.unexpected("Could not reach Proton Mail Bridge."))
    }

    /// How far one Bridge connection attempt got.
    private final class BridgeProgress: @unchecked Sendable {
        static let connecting = 0
        static let greeting = 1
        static let securing = 2
        static let signingIn = 3
        var stage = BridgeProgress.connecting
    }

    private static func fetchOnce(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        username: String,
        password: String?,
        accessToken: String?,
        knownUIDs: Set<String>,
        timeout: TimeInterval,
        bridge: BridgeProgress? = nil
    ) async throws -> [POP3FetchedMessage] {
        let client = TCPClient()
        var nextTagNumber = 0
        // Bridge answers at once on the right mode. The wrong mode can stall silently.
        let handshakeTimeout: TimeInterval = bridge == nil ? timeout : 8

        do {
            let connectSecurity: MailSocketSecurity = (security == .tls) ? .tls : .plain
            try await client.connect(
                host: host,
                port: port,
                security: connectSecurity,
                timeout: handshakeTimeout,
                trustLocalBridge: bridge != nil
            )
            bridge?.stage = BridgeProgress.greeting

            let greeting = try await client.readLine(timeout: handshakeTimeout)
            guard greeting.hasPrefix("* OK") || greeting.hasPrefix("* PREAUTH") else {
                throw IMAPError.server(greeting)
            }
            bridge?.stage = BridgeProgress.securing

            if security == .startTLS {
                nextTagNumber += 1
                try await runCommand(client, tag: tagName(nextTagNumber), command: "STARTTLS", timeout: handshakeTimeout)
                try await client.startTLS(timeout: handshakeTimeout)
                nextTagNumber += 1
                _ = try await runCommand(client, tag: tagName(nextTagNumber), command: "CAPABILITY", timeout: handshakeTimeout)
            }

            bridge?.stage = BridgeProgress.signingIn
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
                if bridge != nil {
                    // Bridge always accepts LOGIN. Its fallback AUTHENTICATE can be
                    // switched off, and a second attempt counts toward Bridge's lockout.
                    do {
                        try await runCommand(
                            client,
                            tag: tagName(nextTagNumber),
                            command: "LOGIN \(quote(username)) \(quote(password))",
                            timeout: timeout
                        )
                    } catch IMAPError.server(let reason) {
                        throw IMAPError.unexpected("Bridge sign-in failed: \(reason)")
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
            _ = try? await runCommand(client, tag: tagName(nextTagNumber), command: "LOGOUT", timeout: bridge == nil ? 30 : 5)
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
        let command = "UID FETCH \(uid) (UID \(item))"
        // Keep exactly the literal bytes so IMAP framing after the message is not saved with it.
        try await client.sendLine("\(tag) \(command)")
        var body: String?
        while true {
            let line = try await client.readLine(timeout: timeout)
            if line.hasPrefix("\(tag) ") {
                let rest = String(line.dropFirst(tag.count + 1))
                if rest.uppercased().hasPrefix("OK") {
                    return body
                }
                throw IMAPError.server(rest)
            }
            if let literalSize = literalByteCount(in: line) {
                let data = try await client.readExact(count: literalSize, timeout: max(timeout, 90))
                let text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
                    ?? ""
                if body == nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    body = text
                }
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
              open < close,
              line.hasSuffix("}") else {
            return nil
        }
        var sizeText = String(line[line.index(after: open)..<close])
        if sizeText.hasSuffix("+") {
            sizeText.removeLast()
        }
        return Int(sizeText)
    }

    private static func protonFailure(_ error: Error) -> Error {
        let text = error.localizedDescription
        if ProtonBridge.isRateLimited(text) {
            return IMAPError.unexpected(
                "\(text). Proton Mail Bridge pauses sign-ins after several failed attempts. Wait a few minutes, or quit and reopen Bridge, then try again."
            )
        }
        if text.contains("Nothing is listening") {
            return IMAPError.unexpected(text)
        }
        return IMAPError.unexpected(
            "\(text). Proton Mail Bridge: leave Bridge open, copy the username and password from Bridge Mailbox details, and match the IMAP port shown there."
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
