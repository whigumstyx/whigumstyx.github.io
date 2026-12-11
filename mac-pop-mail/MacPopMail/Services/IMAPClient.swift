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
        let client = TCPClient()
        var tagCounter = 0

        func nextTag() -> String {
            tagCounter += 1
            return String(format: "A%04d", tagCounter)
        }

        do {
            try await client.connect(host: host, port: port, useTLS: useTLS)

            // Greeting: "* OK ..." or "* PREAUTH ..."
            let greeting = try await client.readLine()
            guard greeting.hasPrefix("* OK") || greeting.hasPrefix("* PREAUTH") else {
                throw IMAPError.server(greeting)
            }

            try await runCommand(client, tag: nextTag(), command: "LOGIN \(quote(username)) \(quote(password))")
            try await runCommand(client, tag: nextTag(), command: "SELECT INBOX")

            let searchLines = try await runCommand(client, tag: nextTag(), command: "UID SEARCH ALL")
            var uids: [String] = []
            for line in searchLines where line.uppercased().hasPrefix("* SEARCH") {
                let parts = line.split(whereSeparator: { $0.isWhitespace })
                for part in parts.dropFirst(2) {
                    let token = String(part)
                    if Int(token) != nil {
                        uids.append(token)
                    }
                }
            }

            var fetched: [POP3FetchedMessage] = []
            for uid in uids {
                let remoteID = "imap:\(uid)"
                if knownUIDs.contains(remoteID) || knownUIDs.contains(uid) { continue }

                let (untagged, _) = try await runFetch(
                    client,
                    tag: nextTag(),
                    command: "UID FETCH \(uid) (UID BODY.PEEK[])"
                )
                if let raw = extractRFC822(from: untagged) {
                    fetched.append(POP3FetchedMessage(uidl: remoteID, raw: raw))
                }
            }

            _ = try? await runCommand(client, tag: nextTag(), command: "LOGOUT")
            await client.close()
            return fetched
        } catch {
            await client.close()
            throw error
        }
    }

    /// Runs a simple tagged command and returns untagged lines (excludes the final tagged line).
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
                throw IMAPError.server(rest)
            }
            if line.hasPrefix("+") {
                // Continuation not expected for these commands.
                throw IMAPError.unexpected("Unexpected IMAP continuation: \(line)")
            }
            untagged.append(line)
        }
    }

    /// FETCH may include `{size}` literals spanning binary/text after the size line.
    private static func runFetch(
        _ client: TCPClient,
        tag: String,
        command: String
    ) async throws -> (rawChunks: [String], tagged: String) {
        try await client.sendLine("\(tag) \(command)")
        var chunks: [String] = []
        var current = ""

        while true {
            let line = try await client.readLine()

            if line.hasPrefix("\(tag) ") {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                let rest = String(line.dropFirst(tag.count + 1))
                if rest.uppercased().hasPrefix("OK") {
                    return (chunks, line)
                }
                throw IMAPError.server(rest)
            }

            // Literal: ends with {n} or {n+}
            if let literalSize = literalByteCount(in: line) {
                let prefix = stripLiteralSuffix(from: line)
                current += prefix
                let data = try await client.readExact(count: literalSize)
                let text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
                    ?? ""
                current += text
                // After a literal, IMAP continues the same line content; often next read is ")" etc.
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

    private static func literalByteCount(in line: String) -> Int? {
        guard let open = line.lastIndex(of: "{"), let close = line.lastIndex(of: "}"), open < close else {
            return nil
        }
        var sizeText = String(line[line.index(after: open)..<close])
        if sizeText.hasSuffix("+") {
            sizeText = String(sizeText.dropLast())
        }
        return Int(sizeText)
    }

    private static func stripLiteralSuffix(from line: String) -> String {
        guard let open = line.lastIndex(of: "{") else { return line + "\n" }
        return String(line[..<open])
    }

    private static func extractRFC822(from chunks: [String]) -> String? {
        // Prefer content that looks like an RFC822 message (headers + blank line).
        for chunk in chunks {
            if let range = chunk.range(of: "\r\n\r\n") ?? chunk.range(of: "\n\n") {
                // If the chunk includes the FETCH wrapper before headers, find Date:/From:/Subject:
                if let headerStart = chunk.range(of: "\nReturn-Path:", options: [.caseInsensitive])
                    ?? chunk.range(of: "\nReceived:", options: [.caseInsensitive])
                    ?? chunk.range(of: "\nFrom:", options: [.caseInsensitive])
                    ?? chunk.range(of: "From:", options: [.caseInsensitive]) {
                    let start = headerStart.lowerBound == chunk.startIndex
                        ? chunk.startIndex
                        : (chunk[headerStart.lowerBound] == "\n"
                           ? chunk.index(after: headerStart.lowerBound)
                           : headerStart.lowerBound)
                    var body = String(chunk[start...])
                    // Trim trailing FETCH closers
                    if let end = body.range(of: "\n)", options: .backwards) {
                        // only trim if it looks like FETCH terminator near the end
                        let tail = body[end.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                        if tail == ")" || tail.hasPrefix(")") {
                            body = String(body[..<end.lowerBound])
                        }
                    }
                    return body.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                // Fallback: everything after first blank line's preceding headers block
                _ = range
            }

            if chunk.contains("BODY[]") || chunk.contains("BODY.PEEK[]") || chunk.contains("RFC822") {
                // Strip first line (FETCH meta) if present
                var lines = chunk.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                if let first = lines.first, first.hasPrefix("*") {
                    lines.removeFirst()
                }
                var text = lines.joined(separator: "\n")
                if text.hasSuffix(")") {
                    text = String(text.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if text.contains("From:") || text.contains("from:") {
                    return text
                }
            }
        }
        return chunks.last.map {
            var text = $0
            if text.hasPrefix("*") {
                if let nl = text.firstIndex(of: "\n") {
                    text = String(text[text.index(after: nl)...])
                }
            }
            return text.trimmingCharacters(in: CharacterSet(charactersIn: ")\n\r "))
        }
    }

    private static func quote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
