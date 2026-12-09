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
        displayName: String
    ) async throws {
        let client = TCPClient()
        do {
            try await client.connect(host: host, port: port, useTLS: useTLS)
            try await expect(await client.readLine(), codes: [220])

            let ehloHost = Host.current().localizedName ?? "localhost"
            try await client.sendLine("EHLO \(ehloHost)")
            try await readEhlo(client)

            // AUTH LOGIN (base64)
            try await client.sendLine("AUTH LOGIN")
            try await expect(await client.readLine(), codes: [334])
            try await client.sendLine(Data(username.utf8).base64EncodedString())
            try await expect(await client.readLine(), codes: [334])
            try await client.sendLine(Data(password.utf8).base64EncodedString())
            try await expect(await client.readLine(), codes: [235])

            try await client.sendLine("MAIL FROM:<\(extractAddress(from))>")
            try await expect(await client.readLine(), codes: [250])

            for recipient in splitAddresses(to) {
                try await client.sendLine("RCPT TO:<\(recipient)>")
                try await expect(await client.readLine(), codes: [250, 251])
            }

            try await client.sendLine("DATA")
            try await expect(await client.readLine(), codes: [354])

            let message = buildMessage(
                from: from,
                displayName: displayName,
                to: to,
                subject: subject,
                body: body
            )
            try await client.send(message)
            try await client.sendLine(".")
            try await expect(await client.readLine(), codes: [250])

            try await client.sendLine("QUIT")
            _ = try? await client.readLine()
            await client.close()
        } catch {
            await client.close()
            throw error
        }
    }

    private static func buildMessage(
        from: String,
        displayName: String,
        to: String,
        subject: String,
        body: String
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
        let stuffedBody = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let s = String(line)
                return s.hasPrefix(".") ? "." + s : s
            }
            .joined(separator: "\r\n")

        return [
            "From: \(fromHeader)",
            "To: \(to)",
            "Subject: \(subject)",
            "Date: \(date)",
            "MIME-Version: 1.0",
            "Content-Type: text/plain; charset=utf-8",
            "Content-Transfer-Encoding: 8bit",
            "",
            stuffedBody,
            ""
        ].joined(separator: "\r\n")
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
        if let start = value.firstIndex(of: "<"), let end = value.firstIndex(of: ">"), start < end {
            return String(value[value.index(after: start)..<end])
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitAddresses(_ value: String) -> [String] {
        value
            .split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { extractAddress(String($0).trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.isEmpty }
    }
}
