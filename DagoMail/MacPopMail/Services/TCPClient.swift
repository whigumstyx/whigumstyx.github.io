import Foundation
import Network
import Security

/// Minimal line-oriented TCP/TLS client used by POP3, IMAP, and SMTP.
actor TCPClient {
    private var connection: NWConnection?
    private var buffer = Data()
    private var connectedHost: String = ""

    enum TCPError: LocalizedError {
        case notConnected
        case connectionFailed(String)
        case timeout
        case closed
        case encoding

        var errorDescription: String? {
            switch self {
            case .notConnected: return "Not connected."
            case .connectionFailed(let reason): return "Connection failed: \(reason)"
            case .timeout: return "Network timeout."
            case .closed: return "Connection closed."
            case .encoding: return "Could not encode network data."
            }
        }
    }

    /// Thread-safe one-shot flag for NWConnection callbacks.
    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false

        func mark() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    /// Connect. Use `security: .tls` for implicit TLS, `.plain` (then `startTLS`) for STARTTLS.
    func connect(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        timeout: TimeInterval = 30
    ) async throws {
        let allowInsecure = Self.isLoopback(host)
        let parameters: NWParameters
        switch security {
        case .tls:
            parameters = NWParameters(
                tls: Self.tlsOptions(allowInsecure: allowInsecure),
                tcp: NWProtocolTCP.Options()
            )
        case .plain, .startTLS:
            // STARTTLS begins as plain TCP, then upgrades.
            parameters = .tcp
        }
        parameters.includePeerToPeer = false

        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw TCPError.connectionFailed("Invalid port \(port)")
        }

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        self.connection = connection
        self.connectedHost = host
        self.buffer = Data()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard once.mark() else { return }
                    continuation.resume()
                case .failed(let error):
                    guard once.mark() else { return }
                    continuation.resume(throwing: TCPError.connectionFailed(Self.friendlyConnectError(error, host: host)))
                case .cancelled:
                    guard once.mark() else { return }
                    continuation.resume(throwing: TCPError.closed)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard once.mark() else { return }
                connection.cancel()
                continuation.resume(throwing: TCPError.timeout)
            }
        }
    }

    /// Legacy callers that only know a TLS bool (implicit TLS vs plain).
    func connect(host: String, port: Int, useTLS: Bool, timeout: TimeInterval = 30) async throws {
        try await connect(host: host, port: port, security: useTLS ? .tls : .plain, timeout: timeout)
    }

    /// Upgrade a plain TCP connection to TLS (IMAP/SMTP STARTTLS).
    func startTLS(timeout: TimeInterval = 30) async throws {
        guard let connection else { throw TCPError.notConnected }
        let allowInsecure = Self.isLoopback(connectedHost)
        let options = Self.tlsOptions(allowInsecure: allowInsecure)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = ResumeOnce()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard once.mark() else { return }
                    continuation.resume()
                case .failed(let error):
                    guard once.mark() else { return }
                    continuation.resume(throwing: TCPError.connectionFailed(error.localizedDescription))
                case .cancelled:
                    guard once.mark() else { return }
                    continuation.resume(throwing: TCPError.closed)
                default:
                    break
                }
            }
            connection.startTLS(options)

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard once.mark() else { return }
                continuation.resume(throwing: TCPError.timeout)
            }
        }
    }

    func send(_ string: String) async throws {
        guard let connection else { throw TCPError.notConnected }
        guard let data = string.data(using: .utf8) else { throw TCPError.encoding }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: TCPError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func sendLine(_ line: String) async throws {
        try await send(line + "\r\n")
    }

    /// Reads until a CRLF-terminated line is available.
    func readLine(timeout: TimeInterval = 30) async throws -> String {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let line = try extractLine() {
                return line
            }
            if Date() > deadline {
                throw TCPError.timeout
            }
            try await receiveMore(timeout: max(0.1, deadline.timeIntervalSinceNow))
        }
    }

    /// Reads exactly `count` bytes from the stream (used for IMAP literals).
    func readExact(count: Int, timeout: TimeInterval = 60) async throws -> Data {
        guard count >= 0 else { throw TCPError.encoding }
        if count == 0 { return Data() }
        let deadline = Date().addingTimeInterval(timeout)
        while buffer.count < count {
            if Date() > deadline {
                throw TCPError.timeout
            }
            try await receiveMore(timeout: max(0.1, deadline.timeIntervalSinceNow))
        }
        let end = buffer.index(buffer.startIndex, offsetBy: count)
        let data = buffer.subdata(in: buffer.startIndex..<end)
        buffer.removeSubrange(buffer.startIndex..<end)
        return data
    }

    /// Reads until a line exactly matching `.\r\n` (POP3/SMTP multi-line terminator).
    func readMultiline(timeout: TimeInterval = 60) async throws -> String {
        var lines: [String] = []
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if Date() > deadline {
                throw TCPError.timeout
            }
            let line = try await readLine(timeout: max(0.1, deadline.timeIntervalSinceNow))
            if line == "." {
                break
            }
            if line.hasPrefix(".") {
                lines.append(String(line.dropFirst()))
            } else {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    func close() {
        connection?.cancel()
        connection = nil
        buffer = Data()
        connectedHost = ""
    }

    private func extractLine() throws -> String? {
        guard let range = buffer.range(of: Data([0x0D, 0x0A])) else { return nil }
        let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
        buffer.removeSubrange(buffer.startIndex..<range.upperBound)
        guard let line = String(data: lineData, encoding: .utf8)
                ?? String(data: lineData, encoding: .isoLatin1) else {
            throw TCPError.encoding
        }
        return line
    }

    private func receiveMore(timeout: TimeInterval) async throws {
        guard let connection else { throw TCPError.notConnected }
        let chunk: Data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let once = ResumeOnce()
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                guard once.mark() else { return }
                if let error {
                    continuation.resume(throwing: TCPError.connectionFailed(error.localizedDescription))
                    return
                }
                if isComplete && (data == nil || data?.isEmpty == true) {
                    continuation.resume(throwing: TCPError.closed)
                    return
                }
                continuation.resume(returning: data ?? Data())
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard once.mark() else { return }
                continuation.resume(throwing: TCPError.timeout)
            }
        }
        if !chunk.isEmpty {
            buffer.append(chunk)
        }
    }

    private static func isLoopback(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return h == "127.0.0.1" || h == "localhost" || h == "::1"
    }

    private static func tlsOptions(allowInsecure: Bool) -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        if allowInsecure {
            // Proton Mail Bridge uses a local self-signed certificate.
            sec_protocol_options_set_verify_block(
                options.securityProtocolOptions,
                { _, _, complete in
                    complete(true)
                },
                .global(qos: .userInitiated)
            )
        }
        return options
    }

    private static func friendlyConnectError(_ error: NWError, host: String) -> String {
        let text = error.localizedDescription
        if isLoopback(host),
           text.localizedCaseInsensitiveContains("refused")
            || text.localizedCaseInsensitiveContains("connection reset")
            || text.localizedCaseInsensitiveContains("no route") {
            return """
            \(text) — Nothing is listening on \(host). For Proton Mail, install and open Proton Mail Bridge, \
            leave it running, then use the Bridge password (not your Proton login password).
            """
        }
        return text
    }
}
