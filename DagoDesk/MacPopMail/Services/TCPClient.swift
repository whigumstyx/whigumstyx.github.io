import Foundation
import Network
import Security

/// Minimal line-oriented TCP/TLS client used by POP3, IMAP, and SMTP.
///
/// Implicit TLS uses `NWConnection`. Plain + STARTTLS use Foundation streams so
/// TLS can be negotiated mid-connection on macOS 14 (NWConnection.startTLS is macOS 15+).
actor TCPClient {
    private var connection: NWConnection?
    private var inputStream: InputStream?
    private var outputStream: OutputStream?
    private let streamQueue = DispatchQueue(label: "com.whigumstyx.MacPopMail.tcpstreams")
    private var buffer = Data()
    private var connectedHost: String = ""
    private var allowInsecureTLS = false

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

    /// InputStream and OutputStream are not Sendable. The stream queue owns each use.
    private final class StreamBox: @unchecked Sendable {
        let input: InputStream?
        let output: OutputStream?

        init(input: InputStream?, output: OutputStream?) {
            self.input = input
            self.output = output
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
        timeout: TimeInterval = 30,
        trustLocalBridge: Bool = false
    ) async throws {
        close()
        guard (1...65535).contains(port) else {
            throw TCPError.connectionFailed("Invalid port \(port)")
        }
        connectedHost = host
        // Only the local Proton Mail Bridge connection may skip certificate checks.
        allowInsecureTLS = trustLocalBridge && Self.isLoopback(host)
        buffer = Data()

        switch security {
        case .tls:
            try await connectNW(host: host, port: port, useTLS: true, timeout: timeout)
        case .plain, .startTLS:
            // Streams so STARTTLS can upgrade later on macOS 14.
            try await connectStreams(host: host, port: port, useTLS: false, timeout: timeout)
        }
    }

    /// Legacy callers that only know a TLS bool (implicit TLS vs plain).
    func connect(host: String, port: Int, useTLS: Bool, timeout: TimeInterval = 30) async throws {
        try await connect(host: host, port: port, security: useTLS ? .tls : .plain, timeout: timeout)
    }

    /// Upgrade a plain TCP connection to TLS (IMAP/SMTP STARTTLS).
    func startTLS(timeout: TimeInterval = 30) async throws {
        // NWConnection cannot upgrade mid-stream on macOS 14 SDKs (startTLS is macOS 15+).
        // Plain / STARTTLS connections always use Foundation streams for that reason.
        guard let input = inputStream, let output = outputStream else {
            throw TCPError.connectionFailed(
                "STARTTLS requires a plain stream connection. Reconnect with STARTTLS or None security."
            )
        }
        let host = connectedHost
        let allowInsecure = allowInsecureTLS
        let streams = StreamBox(input: input, output: output)
        buffer.removeAll(keepingCapacity: true)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            streamQueue.async {
                guard let input = streams.input, let output = streams.output else {
                    continuation.resume(throwing: TCPError.notConnected)
                    return
                }
                let applied = Self.applyStreamTLS(
                    input: input,
                    output: output,
                    host: host,
                    allowInsecure: allowInsecure
                )
                if applied {
                    do {
                        try Self.finishTLSHandshake(input: input, output: output, timeout: timeout)
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }
                }
                if !applied {
                    let message = (input.streamError ?? output.streamError)?.localizedDescription
                        ?? "Could not start TLS on this connection."
                    continuation.resume(throwing: TCPError.connectionFailed(message))
                    return
                }
                continuation.resume()
            }
        }
    }

    func send(_ string: String) async throws {
        guard let data = string.data(using: .utf8) else { throw TCPError.encoding }
        if outputStream != nil {
            try await sendStreams(data)
            return
        }
        guard let connection else { throw TCPError.notConnected }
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

    /// `readMultiline` that keeps the exact bytes of a POP3 message.
    func readMultilineData(timeout: TimeInterval = 60) async throws -> Data {
        var output = Data()
        let deadline = Date().addingTimeInterval(timeout)
        let newline = Data([0x0D, 0x0A])
        var first = true
        while true {
            if Date() > deadline {
                throw TCPError.timeout
            }
            while buffer.range(of: newline) == nil {
                if Date() > deadline {
                    throw TCPError.timeout
                }
                try await receiveMore(timeout: max(0.1, deadline.timeIntervalSinceNow))
            }
            guard let range = buffer.range(of: newline) else { continue }
            let line = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex..<range.upperBound)
            if line.first == 0x2E {
                if line.count == 1 { break }
            }
            if !first { output.append(newline) }
            first = false
            output.append(line.first == 0x2E ? Data(line.dropFirst()) : line)
        }
        return output
    }

    func close() {
        connection?.cancel()
        connection = nil
        inputStream?.close()
        outputStream?.close()
        inputStream = nil
        outputStream = nil
        buffer = Data()
        connectedHost = ""
        allowInsecureTLS = false
    }

    // MARK: - NWConnection (implicit TLS)

    private func connectNW(host: String, port: Int, useTLS: Bool, timeout: TimeInterval) async throws {
        let parameters: NWParameters
        if useTLS {
            parameters = NWParameters(
                tls: Self.tlsOptions(allowInsecure: allowInsecureTLS),
                tcp: NWProtocolTCP.Options()
            )
        } else {
            parameters = .tcp
        }
        parameters.includePeerToPeer = false

        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw TCPError.connectionFailed("Invalid port \(port)")
        }

        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        self.connection = connection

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
                case .waiting(let error) where Self.isLoopback(host):
                    // A closed local port leaves NWConnection waiting until the timeout.
                    guard once.mark() else { return }
                    connection.cancel()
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

    // MARK: - Foundation streams (plain + STARTTLS)

    private func connectStreams(host: String, port: Int, useTLS: Bool, timeout: TimeInterval) async throws {
        var input: InputStream?
        var output: OutputStream?
        Stream.getStreamsToHost(withName: host, port: port, inputStream: &input, outputStream: &output)
        guard let input, let output else {
            throw TCPError.connectionFailed("Could not open TCP streams to \(host):\(port).")
        }

        let allowInsecure = allowInsecureTLS
        let local = Self.isLoopback(host)
        let streams = StreamBox(input: input, output: output)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            streamQueue.async {
                guard let input = streams.input, let output = streams.output else {
                    continuation.resume(throwing: TCPError.notConnected)
                    return
                }
                if useTLS {
                    _ = Self.applyStreamTLS(
                        input: input,
                        output: output,
                        host: host,
                        allowInsecure: allowInsecure
                    )
                }
                input.open()
                output.open()

                let deadline = Date().addingTimeInterval(timeout)
                while true {
                    let inStatus = input.streamStatus
                    let outStatus = output.streamStatus
                    if inStatus == .open && outStatus == .open {
                        continuation.resume()
                        return
                    }
                    if inStatus == .error || outStatus == .error {
                        let message = (input.streamError ?? output.streamError)?.localizedDescription
                            ?? "Stream connection failed."
                        defer {
                            input.close()
                            output.close()
                        }
                        continuation.resume(throwing: TCPError.connectionFailed(
                            local && Self.isRefused(input.streamError ?? output.streamError)
                                ? "\(message) — Nothing is listening on \(host). For Proton Mail, install and open Proton Mail Bridge."
                                : message
                        ))
                        return
                    }
                    if Date() > deadline {
                        input.close()
                        output.close()
                        continuation.resume(throwing: TCPError.timeout)
                        return
                    }
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
        }

        self.inputStream = input
        self.outputStream = output
    }

    private func sendStreams(_ data: Data) async throws {
        guard let output = outputStream else { throw TCPError.notConnected }
        let streams = StreamBox(input: nil, output: output)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            streamQueue.async {
                guard let output = streams.output else {
                    continuation.resume(throwing: TCPError.notConnected)
                    return
                }
                var offset = 0
                let bytes = [UInt8](data)
                var stalledSince: Date?
                while offset < bytes.count {
                    if output.streamStatus == .error || output.streamStatus == .closed {
                        let message = (output.streamError as NSError?)?.localizedDescription ?? "Stream write failed."
                        continuation.resume(throwing: TCPError.connectionFailed(message))
                        return
                    }
                    let written = bytes.withUnsafeBytes { raw -> Int in
                        guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                        return output.write(base.advanced(by: offset), maxLength: bytes.count - offset)
                    }
                    if written < 0 {
                        let message = (output.streamError as NSError?)?.localizedDescription ?? "Stream write failed."
                        continuation.resume(throwing: TCPError.connectionFailed(message))
                        return
                    }
                    if written == 0 {
                        let since = stalledSince ?? Date()
                        stalledSince = since
                        if Date().timeIntervalSince(since) > 30 {
                            continuation.resume(throwing: TCPError.timeout)
                            return
                        }
                        Thread.sleep(forTimeInterval: 0.01)
                        continue
                    }
                    stalledSince = nil
                    offset += written
                }
                continuation.resume()
            }
        }
    }

    private func receiveMore(timeout: TimeInterval) async throws {
        if inputStream != nil {
            try await receiveMoreStreams(timeout: timeout)
            return
        }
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

    private func receiveMoreStreams(timeout: TimeInterval) async throws {
        guard let input = inputStream else { throw TCPError.notConnected }
        let streams = StreamBox(input: input, output: nil)
        let chunk: Data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            streamQueue.async {
                guard let input = streams.input else {
                    continuation.resume(throwing: TCPError.notConnected)
                    return
                }
                let deadline = Date().addingTimeInterval(timeout)
                var scratch = [UInt8](repeating: 0, count: 64 * 1024)
                while true {
                    if input.hasBytesAvailable {
                        let read = input.read(&scratch, maxLength: scratch.count)
                        if read < 0 {
                            let message = (input.streamError as NSError?)?.localizedDescription ?? "Stream read failed."
                            continuation.resume(throwing: TCPError.connectionFailed(message))
                            return
                        }
                        if read == 0 {
                            continuation.resume(throwing: TCPError.closed)
                            return
                        }
                        continuation.resume(returning: Data(scratch[0..<read]))
                        return
                    }
                    if input.streamStatus == .error {
                        let message = (input.streamError as NSError?)?.localizedDescription ?? "Stream read failed."
                        continuation.resume(throwing: TCPError.connectionFailed(message))
                        return
                    }
                    if input.streamStatus == .atEnd || input.streamStatus == .closed {
                        continuation.resume(throwing: TCPError.closed)
                        return
                    }
                    if Date() > deadline {
                        continuation.resume(throwing: TCPError.timeout)
                        return
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
        }
        if !chunk.isEmpty {
            buffer.append(chunk)
        }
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

    /// Enables TLS and sets certificate checks in one call. Setting the security
    /// level after these settings discards them, which made macOS reject Bridge’s
    /// self-signed certificate.
    private static func applyStreamTLS(
        input: InputStream,
        output: OutputStream,
        host: String,
        allowInsecure: Bool
    ) -> Bool {
        var settings: [String: Any] = [
            kCFStreamSSLLevel as String: kCFStreamSocketSecurityLevelNegotiatedSSL
        ]
        if allowInsecure {
            // Proton Mail Bridge uses a self-signed certificate on 127.0.0.1.
            settings[kCFStreamSSLValidatesCertificateChain as String] = kCFBooleanFalse!
            settings[kCFStreamSSLPeerName as String] = kCFNull!
        } else if !host.isEmpty {
            settings[kCFStreamSSLPeerName as String] = host as NSString
        }
        let key = kCFStreamPropertySSLSettings as Stream.PropertyKey
        let dictionary = settings as NSDictionary
        let inputApplied = input.setProperty(dictionary, forKey: key)
        let outputApplied = output.setProperty(dictionary, forKey: key)
        return inputApplied || outputApplied
    }

    /// Polling for space drives the handshake, so certificate errors show up here
    /// and a silent server ends at the timeout.
    private static func finishTLSHandshake(
        input: InputStream,
        output: OutputStream,
        timeout: TimeInterval
    ) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if input.streamStatus == .error || output.streamStatus == .error {
                let message = (input.streamError ?? output.streamError)?.localizedDescription
                    ?? "TLS handshake failed."
                throw TCPError.connectionFailed(message)
            }
            if output.hasSpaceAvailable { return }
            if input.streamStatus == .atEnd || input.streamStatus == .closed {
                throw TCPError.closed
            }
            if Date() > deadline { throw TCPError.timeout }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }

    /// True when nothing is listening on the port.
    static func isRefused(_ error: Error?) -> Bool {
        guard let error else { return false }
        if let tcp = error as? TCPError, case .connectionFailed(let reason) = tcp {
            let lower = reason.lowercased()
            return lower.contains("nothing is listening")
                || lower.contains("refused")
                || lower.contains("error 61")
        }
        let nsError = error as NSError
        return nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ECONNREFUSED)
    }

    private static func isLoopback(_ host: String) -> Bool {
        ProtonBridge.isLoopback(host)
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
        if isLoopback(host), case .posix(let code) = error, code == .ECONNREFUSED {
            return "\(text) — Nothing is listening on \(host). For Proton Mail, install and open Proton Mail Bridge."
        }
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
