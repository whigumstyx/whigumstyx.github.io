import Foundation

enum SMTPClient {
    enum SMTPError: LocalizedError {
        case server(Int, String)
        case unexpected(String)

        var errorDescription: String? {
            switch self {
            case .server(let code, let message):
                return "SMTP \(code): \(message)"
            case .unexpected(let message):
                return message
            }
        }
    }

    static func send(
        host: String,
        port: Int,
        useTLS: Bool,
        username: String,
        password: String,
        from: String,
        to: String,
        subject: String,
        body: String,
        htmlBody: String? = nil,
        displayName: String,
        attachments: [MailAttachment] = []
    ) async throws {
        try await send(
            host: host,
            port: port,
            security: useTLS ? .tls : .plain,
            username: username,
            password: password,
            from: from,
            to: to,
            subject: subject,
            body: body,
            htmlBody: htmlBody,
            displayName: displayName,
            attachments: attachments
        )
    }

    static func send(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        username: String,
        password: String,
        from: String,
        to: String,
        subject: String,
        body: String,
        htmlBody: String? = nil,
        displayName: String,
        attachments: [MailAttachment] = []
    ) async throws {
        try await send(
            host: host,
            port: port,
            security: security,
            username: username,
            password: password,
            accessToken: nil,
            from: from,
            to: to,
            subject: subject,
            body: body,
            htmlBody: htmlBody,
            displayName: displayName,
            attachments: attachments
        )
    }

    static func send(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        username: String,
        password: String? = nil,
        accessToken: String?,
        from: String,
        to: String,
        subject: String,
        body: String,
        htmlBody: String? = nil,
        displayName: String,
        attachments: [MailAttachment] = []
    ) async throws {
        let resolvedHost = Self.bridgeHost(host)
        if Self.isLoopback(resolvedHost), accessToken == nil {
            let modes: [MailSocketSecurity] = security == .tls ? [.tls, .startTLS] : [.startTLS, .tls]
            var ports: [Int] = []
            for candidate in [port, 1025, 1026, 1027, 465] where candidate > 0 && !ports.contains(candidate) {
                ports.append(candidate)
            }
            var lastError: Error?
            for bridgeHost in ["127.0.0.1", "::1"] {
                for candidate in ports {
                    for mode in modes {
                        do {
                            try await sendOnce(
                                host: bridgeHost,
                                port: candidate,
                                security: mode,
                                username: username,
                                password: password,
                                accessToken: nil,
                                from: from,
                                to: to,
                                subject: subject,
                                body: body,
                                htmlBody: htmlBody,
                                displayName: displayName,
                                attachments: attachments
                            )
                            return
                        } catch {
                            lastError = error
                        }
                    }
                }
            }
            throw lastError ?? SMTPError.unexpected("Could not reach Proton Mail Bridge to send.")
        }
        try await sendOnce(
            host: resolvedHost,
            port: port,
            security: security,
            username: username,
            password: password,
            accessToken: accessToken,
            from: from,
            to: to,
            subject: subject,
            body: body,
            htmlBody: htmlBody,
            displayName: displayName,
            attachments: attachments
        )
    }

    private static func sendOnce(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        username: String,
        password: String?,
        accessToken: String?,
        from: String,
        to: String,
        subject: String,
        body: String,
        htmlBody: String?,
        displayName: String,
        attachments: [MailAttachment]
    ) async throws {
        let client = TCPClient()
        do {
            let connectSecurity: MailSocketSecurity = (security == .tls) ? .tls : .plain
            try await client.connect(host: host, port: port, security: connectSecurity)
            try expect(try await client.readLine(), codes: [220])

            // EHLO names cannot contain spaces. The Mac’s display name often does.
            let ehloHost = "localhost"
            try await client.sendLine("EHLO \(ehloHost)")
            try await readEhlo(client)

            if security == .startTLS {
                try await client.sendLine("STARTTLS")
                try expect(try await client.readLine(), codes: [220])
                try await client.startTLS()
                try await client.sendLine("EHLO \(ehloHost)")
                try await readEhlo(client)
            }

            if let accessToken, !accessToken.isEmpty {
                try await authenticateOAuth(
                    client,
                    username: username,
                    accessToken: accessToken,
                    host: host,
                    port: port
                )
            } else if let password {
                try await client.sendLine("AUTH LOGIN")
                try expect(try await client.readLine(), codes: [334])
                try await client.sendLine(Data(username.utf8).base64EncodedString())
                try expect(try await client.readLine(), codes: [334])
                try await client.sendLine(Data(password.utf8).base64EncodedString())
                try expect(try await client.readLine(), codes: [235])
            } else {
                throw SMTPError.unexpected("Missing SMTP password or OAuth token.")
            }

            try await client.sendLine("MAIL FROM:<\(extractAddress(from))>")
            try expect(try await client.readLine(), codes: [250])

            for recipient in splitAddresses(to) {
                try await client.sendLine("RCPT TO:<\(recipient)>")
                try expect(try await client.readLine(), codes: [250, 251])
            }

            try await client.sendLine("DATA")
            try expect(try await client.readLine(), codes: [354])

            let message = buildMessage(
                from: from,
                displayName: displayName,
                to: to,
                subject: subject,
                body: body,
                htmlBody: htmlBody,
                attachments: attachments
            )
            try await client.send(message)
            try await client.sendLine(".")
            try expect(try await client.readLine(), codes: [250])

            try await client.sendLine("QUIT")
            _ = try? await client.readLine()
            await client.close()
        } catch {
            await client.close()
            throw error
        }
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

    private static func buildMessage(
        from: String,
        displayName: String,
        to: String,
        subject: String,
        body: String,
        htmlBody: String?,
        attachments: [MailAttachment]
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        let date = formatter.string(from: Date())
        let fromHeader: String
        if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fromHeader = from
        } else {
            fromHeader = "\"\(displayName)\" <\(extractAddress(from))>"
        }

        let headers = [
            "From: \(fromHeader)",
            "To: \(to)",
            "Subject: \(subject)",
            "Date: \(date)",
            "MIME-Version: 1.0"
        ]

        let normalizedPlain = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let trimmedHTML = htmlBody?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHTML = !(trimmedHTML?.isEmpty ?? true)
        let bodyPart = mimeBodyPart(plain: normalizedPlain, html: hasHTML ? trimmedHTML : nil)

        let fileAttachments = attachments.filter { !$0.contentBase64.isEmpty }
        if fileAttachments.isEmpty {
            return dotStuff((headers + bodyPart + [""]).joined(separator: "\r\n"))
        }

        let boundary = "DagoMail_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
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
            let wrapped = wrapBase64(attachment.contentBase64)
            parts += [
                "--\(boundary)",
                "Content-Type: \(mime); name=\"\(filename)\"",
                "Content-Transfer-Encoding: base64",
                "Content-Disposition: attachment; filename=\"\(filename)\"",
                "",
                wrapped,
                ""
            ]
        }
        parts.append("--\(boundary)--")
        parts.append("")
        return dotStuff(parts.joined(separator: "\r\n"))
    }

    /// Plain-only headers+body, or multipart/alternative when HTML is present.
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
        let normalizedHTML = html
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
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
            normalizedHTML,
            "",
            "--\(boundary)--"
        ]
    }

    private static func sanitizeFilename(_ name: String) -> String {
        name
            .replacingOccurrences(of: "\"", with: "'")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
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

    private static func dotStuff(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let s = String(line)
                return s.hasPrefix(".") ? "." + s : s
            }
            .joined(separator: "\r\n")
    }

    private static func authenticateOAuth(
        _ client: TCPClient,
        username: String,
        accessToken: String,
        host: String,
        port: Int
    ) async throws {
        let xoauth = MailOAuthSASL.xoauth2Base64(user: username, accessToken: accessToken)
        try await client.sendLine("AUTH XOAUTH2 \(xoauth)")
        let first = try await client.readLine()
        let firstCode = Int(first.prefix(3)) ?? -1
        if firstCode == 235 { return }
        if firstCode == 334 {
            // Failure challenge — abort this mechanism, then try OAUTHBEARER.
            try await client.sendLine("*")
            _ = try? await client.readLine()
        }

        let bearer = MailOAuthSASL.oauthBearerBase64(
            user: username,
            accessToken: accessToken,
            host: host,
            port: port
        )
        try await client.sendLine("AUTH OAUTHBEARER \(bearer)")
        try expect(try await client.readLine(), codes: [235])
    }

    private static func readEhlo(_ client: TCPClient) async throws {
        // EHLO replies are multi-line: "250-..." then final "250 ..."
        while true {
            let line = try await client.readLine()
            guard line.count >= 4 else {
                throw SMTPError.unexpected("Malformed EHLO response: \(line)")
            }
            let code = Int(line.prefix(3)) ?? -1
            let sep = line[line.index(line.startIndex, offsetBy: 3)]
            if code != 250 {
                throw SMTPError.server(code, String(line.dropFirst(4)))
            }
            if sep == " " { break }
        }
    }

    private static func expect(_ line: String, codes: [Int]) throws {
        let code = Int(line.prefix(3)) ?? -1
        if codes.contains(code) { return }
        let message = line.count > 4 ? String(line.dropFirst(4)) : line
        throw SMTPError.server(code, message)
    }

    private static func extractAddress(_ value: String) -> String {
        MailAddressParsing.extract(value)
    }

    private static func splitAddresses(_ value: String) -> [String] {
        MailAddressParsing.split(value)
            .map { MailAddressParsing.extract($0) }
            .filter { !$0.isEmpty }
    }
}
