import CryptoKit
import Darwin
import Foundation

/// yt-dlp and ffmpeg copies a sandboxed DagoDesk can run. Homebrew and other
/// paths outside the app and its container are ignored.
actor MediaDownloadHelpers {
    static let shared = MediaDownloadHelpers()

    struct Prepared {
        var python: URL
        var ytDlp: URL
        var ffmpeg: URL?
        var fetchedYtDlp: Bool
    }

    private let ytDlpDownload = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp")!
    private let ytDlpSums = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS")!

    func ytDlpIfPresent() -> URL? {
        storedScript()
    }

    func ffmpegIfPresent() -> URL? {
        bundledTool(directory: "DagoDeskFFmpeg", name: "ffmpeg")
    }

    /// Bundled Python and ffmpeg can start inside the sandbox. The official yt-dlp
    /// zipimport is downloaded on first use. The macOS yt-dlp binary cannot start
    /// in the App Sandbox because its loader needs a System V semaphore.
    func prepare(
        needsMerge: Bool,
        progress: @escaping @Sendable (Double?) -> Void,
        status: @escaping @Sendable (String) -> Void
    ) async throws -> Prepared {
        _ = needsMerge
        guard let python = bundledTool(directory: "DagoDeskPython/bin", name: "python3") else {
            throw HelperError.message("DagoDesk is missing the Python it uses to run yt-dlp.")
        }
        var fetchedYtDlp = false
        let ytDlp: URL
        if let existing = storedScript(), scriptLooksReady(existing) {
            ytDlp = existing
        } else {
            status("Preparing yt-dlp…")
            progress(nil)
            ytDlp = try await installYtDlp(python: python, progress: progress, status: status)
            fetchedYtDlp = true
        }
        return Prepared(python: python, ytDlp: ytDlp, ffmpeg: ffmpegIfPresent(), fetchedYtDlp: fetchedYtDlp)
    }

    private func helpersDirectory() throws -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let directory = support
            .appendingPathComponent("DagoDesk", isDirectory: true)
            .appendingPathComponent("DownloadHelpers", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func bundledTool(directory: String, name: String) -> URL? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let url = resources.appendingPathComponent(directory, isDirectory: true).appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path), hasExecuteBit(url.path) else { return nil }
        return url
    }

    private func storedScript() -> URL? {
        guard let directory = try? helpersDirectory() else { return nil }
        let candidate = directory.appendingPathComponent("yt-dlp")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    private func scriptLooksReady(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let prefix = handle.readData(ofLength: 2)
        return prefix == Data("#!".utf8) || prefix.starts(with: Data([0x50, 0x4B]))
    }

    private func hasExecuteBit(_ path: String) -> Bool {
        var info = stat()
        guard stat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IXUSR) != 0
    }

    private func installYtDlp(
        python: URL,
        progress: @escaping @Sendable (Double?) -> Void,
        status: @escaping @Sendable (String) -> Void
    ) async throws -> URL {
        let sumsData = try await downloadData(from: ytDlpSums)
        guard let sumsText = String(data: sumsData, encoding: .utf8),
              let expected = checksum(named: "yt-dlp", in: sumsText) else {
            throw HelperError.message("The yt-dlp checksum list could not be read.")
        }
        let temporary = try await downloadFile(from: ytDlpDownload, progress: progress, status: status, label: "Preparing yt-dlp")
        let digest = sha256Hex(of: temporary.data)
        guard digest == expected else {
            throw HelperError.message("The downloaded yt-dlp did not match the official checksum.")
        }
        let destination = try helpersDirectory().appendingPathComponent("yt-dlp")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try temporary.data.write(to: destination, options: .atomic)
        try smokeCheck(python: python, script: destination)
        return destination
    }

    private func downloadData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw HelperError.message("The helper download failed.")
        }
        return data
    }

    private func downloadFile(
        from url: URL,
        progress: @escaping @Sendable (Double?) -> Void,
        status: @escaping @Sendable (String) -> Void,
        label: String
    ) async throws -> (data: Data, responseURL: URL?) {
        let downloader = HelperFileDownloader()
        let result = try await downloader.download(from: url) { fraction in
            progress(fraction)
            if let fraction {
                status("\(label) \(Int((fraction * 100).rounded()))%")
            } else {
                status("\(label)…")
            }
        }
        if Task.isCancelled {
            throw CancellationError()
        }
        return result
    }

    private func checksum(named name: String, in sums: String) -> String? {
        for line in sums.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2 else { continue }
            if parts[1] == name || parts[1] == "*\(name)" {
                return String(parts[0]).lowercased()
            }
        }
        return nil
    }

    private func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func smokeCheck(python: URL, script: URL) throws {
        let process = Process()
        process.executableURL = python
        process.arguments = [script.path, "--version"]
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        environment["PYTHONNOUSERSITE"] = "1"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            throw HelperError.message("yt-dlp could not be started: \(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(45)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if process.isRunning {
            process.terminate()
            throw HelperError.message("yt-dlp did not start in time.")
        }
        if process.terminationStatus != 0 {
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let detail = output.split(separator: "\n").last.map(String.init) ?? "exit \(process.terminationStatus)"
            throw HelperError.message("yt-dlp could not run: \(detail)")
        }
    }
}

private enum HelperError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// Downloads one helper into memory and reports percent complete.
/// A data task is used so the bytes can be written as a new file without a quarantine flag.
private final class HelperFileDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<(data: Data, responseURL: URL?), Error>?
    private var session: URLSession?
    private var progress: (@Sendable (Double?) -> Void)?
    private var finished = false
    private var responseURL: URL?
    private var expected: Int64 = -1
    private var collected = Data()
    private var statusCode = 0

    func download(from url: URL, progress: @escaping @Sendable (Double?) -> Void) async throws -> (data: Data, responseURL: URL?) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.progress = progress
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 60
                configuration.timeoutIntervalForResource = 60 * 20
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                self.session = session
                session.dataTask(with: url).resume()
            }
        } onCancel: {
            self.session?.invalidateAndCancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        responseURL = response.url
        expected = response.expectedContentLength
        statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        collected.append(data)
        if expected > 0 {
            progress?(min(1, Double(collected.count) / Double(expected)))
        } else {
            progress?(nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
            return
        }
        if !(200..<300).contains(statusCode) {
            finish(.failure(HelperError.message("The helper download failed with status \(statusCode).")))
            return
        }
        finish(.success((collected, responseURL)))
    }

    private func finish(_ result: Result<(data: Data, responseURL: URL?), Error>) {
        guard !finished else { return }
        finished = true
        progress = nil
        session?.finishTasksAndInvalidate()
        session = nil
        continuation?.resume(with: result)
        continuation = nil
    }
}
