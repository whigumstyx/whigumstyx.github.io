import Foundation

/// Result of one download started from the Download page.
struct MediaDownloadOutcome {
    var fileURL: URL?
    var error: String?
    var note: String?
}

/// Direct media files and page links. Page links use a yt-dlp the sandboxed app can run.
/// Copy-protected streams are refused. Work stays off the main thread.
enum MediaDownloadEngine {
    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "wav", "aiff", "aif", "caf", "flac", "ogg", "opus", "wma"
    ]
    static let videoExtensions: Set<String> = [
        "mp4", "m4v", "mov", "avi", "mkv", "webm", "mpeg", "mpg"
    ]

    static func ytDlpURL() async -> URL? {
        await MediaDownloadHelpers.shared.ytDlpIfPresent()
    }

    static func ffmpegAvailable() async -> Bool {
        await MediaDownloadHelpers.shared.ffmpegIfPresent() != nil
    }

    static func isDirectMediaURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return audioExtensions.contains(ext) || videoExtensions.contains(ext)
    }

    static func looksLikePlaylist(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "m3u8" || ext == "mpd" || ext == "m3u"
    }

    static func download(
        link: String,
        kind: MediaDownloadKind,
        format: String,
        quality: String,
        destinationFolder: URL,
        progress: @escaping @Sendable (Double?) -> Void,
        status: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> MediaDownloadOutcome {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return MediaDownloadOutcome(error: "Enter an http or https media link.")
        }
        if Task.isCancelled {
            return MediaDownloadOutcome(error: "The download was cancelled.")
        }

        do {
            try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        } catch {
            return MediaDownloadOutcome(error: "The download folder could not be opened.")
        }

        if isDirectMediaURL(url) || looksLikePlaylist(url) {
            if looksLikePlaylist(url) {
                return MediaDownloadOutcome(error: "This link is a stream playlist. DagoDesk does not download protected streams.")
            }
            return await downloadDirect(url: url, kind: kind, folder: destinationFolder, progress: progress)
        }

        if let probed = await probeDirectMedia(url) {
            return await downloadDirect(url: probed, kind: kind, folder: destinationFolder, progress: progress)
        }

        let needsMerge = pageLinkNeedsMerge(kind: kind, format: format)
        let helpers: MediaDownloadHelpers.Prepared
        do {
            helpers = try await MediaDownloadHelpers.shared.prepare(
                needsMerge: needsMerge,
                progress: progress,
                status: status
            )
        } catch is CancellationError {
            return MediaDownloadOutcome(error: "The download was cancelled.")
        } catch {
            return MediaDownloadOutcome(error: error.localizedDescription)
        }
        status("Downloading…")
        progress(nil)
        return await downloadWithYtDlp(
            url: url,
            kind: kind,
            format: format,
            quality: quality,
            folder: destinationFolder,
            python: helpers.python,
            script: helpers.ytDlp,
            ffmpeg: helpers.ffmpeg,
            progress: progress
        )
    }

    private static func downloadDirect(
        url: URL,
        kind: MediaDownloadKind,
        folder: URL,
        progress: @escaping @Sendable (Double?) -> Void
    ) async -> MediaDownloadOutcome {
        let downloader = DirectFileDownloader()
        do {
            let temporary = try await downloader.download(from: url, progress: progress)
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: temporary)
                return MediaDownloadOutcome(error: "The download was cancelled.")
            }
            if isHTMLFile(temporary) {
                try? FileManager.default.removeItem(at: temporary)
                return MediaDownloadOutcome(error: "That link opened a web page, not a media file.")
            }
            let name = preferredFileName(from: url, fallbackExtension: kind == .audio ? "m4a" : "mp4")
            let destination = uniqueFile(in: folder, preferredName: name)
            try FileManager.default.moveItem(at: temporary, to: destination)
            progress(1)
            return MediaDownloadOutcome(fileURL: destination)
        } catch is CancellationError {
            return MediaDownloadOutcome(error: "The download was cancelled.")
        } catch {
            return MediaDownloadOutcome(error: error.localizedDescription)
        }
    }

    private static func probeDirectMedia(_ url: URL) async -> URL? {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 20
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) else {
                return nil
            }
            let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if type.contains("text/html") || type.contains("application/json") {
                return nil
            }
            if type.hasPrefix("audio/") || type.hasPrefix("video/") {
                return http.url ?? url
            }
            if let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
               let named = fileName(fromDisposition: disposition) {
                let ext = (named as NSString).pathExtension.lowercased()
                if audioExtensions.contains(ext) || videoExtensions.contains(ext) {
                    return http.url ?? url
                }
            }
            return nil
        } catch {
            return nil
        }
    }

    private static func downloadWithYtDlp(
        url: URL,
        kind: MediaDownloadKind,
        format: String,
        quality: String,
        folder: URL,
        python: URL,
        script: URL,
        ffmpeg: URL?,
        progress: @escaping @Sendable (Double?) -> Void
    ) async -> MediaDownloadOutcome {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDeskDownload-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            return MediaDownloadOutcome(error: "A temporary folder could not be created.")
        }
        defer { try? FileManager.default.removeItem(at: staging) }

        var arguments = [
            script.path,
            "--no-playlist",
            "--newline",
            "--no-mtime",
            "--no-overwrites",
            "--no-update",
            "-o", staging.appendingPathComponent("%(title).180B.%(ext)s").path
        ]
        var note: String?
        if let ffmpeg {
            arguments += ["--ffmpeg-location", ffmpeg.deletingLastPathComponent().path]
        }
        if kind == .audio {
            if ffmpeg != nil {
                arguments += ["-x"]
                if format != "original", format != "best" {
                    arguments += ["--audio-format", format]
                }
                arguments += ["-f", "bestaudio/best"]
            } else {
                arguments += ["-f", "ba[ext=m4a]/bestaudio/best"]
                if format != "original", format != "best" {
                    note = "ffmpeg was not available, so the original audio format was saved."
                }
            }
        } else if ffmpeg != nil {
            let height = qualityHeight(quality)
            if let height {
                arguments += ["-f", "bv*[vcodec^=avc1][height<=\(height)]+ba[acodec^=mp4a]/bv*[height<=\(height)]+ba/b[height<=\(height)]/b"]
            } else {
                arguments += ["-f", "bv*[vcodec^=avc1]+ba[acodec^=mp4a]/bv*+ba/b"]
            }
            arguments += ["--merge-output-format", "mp4"]
        } else {
            let height = qualityHeight(quality)
            if let height {
                arguments += ["-f", "b[height<=\(height)]/b"]
            } else {
                arguments += ["-f", "b"]
            }
        }
        arguments.append(url.absoluteString)

        let runner = YtDlpProcess()
        let result = await runner.run(
            executable: python,
            arguments: arguments,
            helperDirectory: script.deletingLastPathComponent(),
            progress: progress
        )
        if Task.isCancelled {
            return MediaDownloadOutcome(error: "The download was cancelled.")
        }
        if let message = protectedStreamMessage(in: result.output) {
            return MediaDownloadOutcome(error: message)
        }
        if result.status != 0 {
            return MediaDownloadOutcome(error: ytDlpFailureMessage(in: result.output))
        }
        guard let produced = newestMediaFile(in: staging, kind: kind) else {
            return MediaDownloadOutcome(error: "yt-dlp finished without writing a media file.")
        }
        if ffmpeg == nil, kind == .video {
            let saved = produced.pathExtension.isEmpty ? produced.lastPathComponent : produced.pathExtension
            note = "ffmpeg was not available, so a single-file \(saved) was saved."
        }
        let destination = uniqueFile(in: folder, preferredName: produced.lastPathComponent)
        do {
            try FileManager.default.moveItem(at: produced, to: destination)
            progress(1)
            return MediaDownloadOutcome(fileURL: destination, note: note)
        } catch {
            return MediaDownloadOutcome(error: "The downloaded file could not be saved in the download folder.")
        }
    }

    private static func pageLinkNeedsMerge(kind: MediaDownloadKind, format: String) -> Bool {
        _ = kind
        _ = format
        return true
    }

    private static func qualityHeight(_ quality: String) -> Int? {
        switch quality {
        case "1080": return 1080
        case "720": return 720
        case "480": return 480
        default: return nil
        }
    }

    private static func protectedStreamMessage(in output: String) -> String? {
        let lower = output.lowercased()
        let markers = [
            "drm", "widevine", "this video is protected", "protected by",
            "encrypted", "copyright protection"
        ]
        if markers.contains(where: { lower.contains($0) }) {
            return "This site only offers a protected stream. DagoDesk does not download copy-protected media."
        }
        return nil
    }

    private static func newestMediaFile(in folder: URL, kind: MediaDownloadKind) -> URL? {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let media = items.filter { kind.lists($0) || isDirectMediaURL($0) }
        return media.max { lhs, rhs in
            let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left < right
        }
    }

    private static func uniqueFile(in folder: URL, preferredName: String) -> URL {
        let cleaned = MediaDownloadStore.sanitizedFileName(preferredName)
        let base = (cleaned as NSString).deletingPathExtension
        let ext = (cleaned as NSString).pathExtension
        var candidate = folder.appendingPathComponent(cleaned)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = folder.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    private static func preferredFileName(from url: URL, fallbackExtension: String) -> String {
        let name = url.lastPathComponent
        if !url.pathExtension.isEmpty { return name }
        return "download.\(fallbackExtension)"
    }

    private static func fileName(fromDisposition disposition: String) -> String? {
        let parts = disposition.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        for part in parts where part.lowercased().hasPrefix("filename=") {
            var value = String(part.dropFirst("filename=".count))
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !value.isEmpty { return value }
        }
        return nil
    }

    private static func isHTMLFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 64)
        guard let text = String(data: data, encoding: .utf8)?.lowercased() else { return false }
        return text.contains("<html") || text.contains("<!doctype html")
    }

    private static func ytDlpFailureMessage(in output: String) -> String {
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let error = lines.last(where: { $0.contains("ERROR:") }) {
            return error
        }
        let useful = lines.filter { !$0.contains("[PYI-") && !$0.hasPrefix("[download]") }
        return useful.last ?? lines.last ?? "yt-dlp could not download that link."
    }
}

/// URLSession download with percent complete. The session is closed when the download ends.
private final class DirectFileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var progress: (@Sendable (Double?) -> Void)?
    private var finished = false

    func download(from url: URL, progress: @escaping @Sendable (Double?) -> Void) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                self.progress = progress
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 60
                configuration.timeoutIntervalForResource = 60 * 30
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                self.session = session
                session.downloadTask(with: url).resume()
            }
        } onCancel: {
            self.session?.invalidateAndCancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > 0 {
            progress?(min(1, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        } else {
            progress?(nil)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDeskDirect-\(UUID().uuidString)")
            .appendingPathExtension(location.pathExtension)
        do {
            if FileManager.default.fileExists(atPath: copy.path) {
                try FileManager.default.removeItem(at: copy)
            }
            try FileManager.default.copyItem(at: location, to: copy)
            finish(.success(copy))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard !finished else { return }
        finished = true
        progress = nil
        session?.finishTasksAndInvalidate()
        session = nil
        continuation?.resume(with: result)
        continuation = nil
    }
}

/// Runs yt-dlp and reads percent complete from its output. Handlers are cleared when the process ends.
private final class YtDlpProcess: @unchecked Sendable {
    struct Result {
        var status: Int32
        var output: String
    }

    private var process: Process?
    private var collected = ""
    private let lock = NSLock()

    func run(
        executable: URL,
        arguments: [String],
        helperDirectory: URL,
        progress: @escaping @Sendable (Double?) -> Void
    ) async -> Result {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                var environment = ProcessInfo.processInfo.environment
                let extra = helperDirectory.path + ":/usr/bin:/bin"
                environment["PATH"] = extra + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
                environment["PYTHONDONTWRITEBYTECODE"] = "1"
                environment["PYTHONNOUSERSITE"] = "1"
                process.environment = environment
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                self.process = process
                pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                    let data = handle.availableData
                    guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
                    self?.append(text)
                    if let fraction = Self.fraction(in: text) {
                        progress(fraction)
                    }
                }
                process.terminationHandler = { finished in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let leftover = pipe.fileHandleForReading.readDataToEndOfFile()
                    if let text = String(data: leftover, encoding: .utf8), !text.isEmpty {
                        self.append(text)
                    }
                    continuation.resume(returning: Result(status: finished.terminationStatus, output: self.snapshot()))
                }
                do {
                    try process.run()
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(returning: Result(status: 1, output: error.localizedDescription))
                }
            }
        } onCancel: {
            self.process?.terminate()
        }
    }

    private func append(_ text: String) {
        lock.lock()
        collected += text
        lock.unlock()
    }

    private func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        return collected
    }

    private static func fraction(in text: String) -> Double? {
        let pattern = #"\[download\]\s+(\d+(?:\.\d+)?)%"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.matches(in: text, range: range).last,
              let percentRange = Range(match.range(at: 1), in: text),
              let value = Double(text[percentRange]) else { return nil }
        return min(1, max(0, value / 100))
    }
}
