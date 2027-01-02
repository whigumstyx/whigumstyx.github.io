import Combine
import Foundation

/// Download page state: link, audio or video, format, progress, and the last result.
@MainActor
final class MediaDownloadSession: ObservableObject {
    static let shared = MediaDownloadSession()

    @Published var link = ""
    @Published var kind: MediaDownloadKind = .audio
    @Published var audioFormat = "original"
    @Published var videoFormat = "original"
    @Published var videoQuality = "best"
    @Published private(set) var isDownloading = false
    @Published private(set) var percent: Double?
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?
    @Published private(set) var lastFile: URL?

    private var task: Task<Void, Never>?

    private init() {}

    var formatChoices: [(id: String, title: String)] {
        if kind == .audio {
            return [
                ("original", "Original"),
                ("mp3", "MP3"),
                ("m4a", "M4A"),
                ("wav", "WAV")
            ]
        }
        return [
            ("original", "Original"),
            ("mp4", "MP4")
        ]
    }

    var qualityChoices: [(id: String, title: String)] {
        [
            ("best", "Best"),
            ("1080", "1080p"),
            ("720", "720p"),
            ("480", "480p")
        ]
    }

    var selectedFormat: String {
        get { kind == .audio ? audioFormat : videoFormat }
        set {
            if kind == .audio { audioFormat = newValue } else { videoFormat = newValue }
        }
    }

    var showsFormatChoices: Bool {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return true }
        return !MediaDownloadEngine.isDirectMediaURL(url)
    }

    var percentLabel: String? {
        guard let percent else { return isDownloading ? "Downloading…" : nil }
        return "\(Int((percent * 100).rounded()))%"
    }

    func start() {
        guard !isDownloading else { return }
        let source = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else {
            lastError = "Paste a media link first."
            statusMessage = lastError
            return
        }
        isDownloading = true
        percent = 0
        lastError = nil
        lastFile = nil
        statusMessage = "Starting download…"
        let kind = self.kind
        let format = selectedFormat
        let quality = videoQuality
        let folder = MediaDownloadStore.shared.accessFolder(for: kind)
        task = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                await MediaDownloadEngine.download(
                    link: source,
                    kind: kind,
                    format: format,
                    quality: quality,
                    destinationFolder: folder,
                    progress: { fraction in
                        Task { @MainActor in
                            MediaDownloadSession.shared.applyProgress(fraction)
                        }
                    },
                    status: { message in
                        Task { @MainActor in
                            MediaDownloadSession.shared.applyStatus(message)
                        }
                    }
                )
            }.value
            await MainActor.run {
                self?.finish(outcome, kind: kind, source: source)
            }
        }
    }

    func cancel() {
        task?.cancel()
        statusMessage = "Cancelling…"
    }

    private func applyProgress(_ fraction: Double?) {
        guard isDownloading else { return }
        percent = fraction
        if let statusMessage, statusMessage.hasPrefix("Preparing") {
            return
        }
        if let fraction {
            statusMessage = "Downloading \(Int((fraction * 100).rounded()))%"
        } else {
            statusMessage = "Downloading…"
        }
    }

    private func applyStatus(_ message: String) {
        guard isDownloading else { return }
        statusMessage = message
    }

    private func finish(_ outcome: MediaDownloadOutcome, kind: MediaDownloadKind, source: String) {
        isDownloading = false
        task = nil
        if let file = outcome.fileURL {
            percent = 1
            lastFile = file
            lastError = nil
            if let note = outcome.note, !note.isEmpty {
                statusMessage = "Saved \(file.lastPathComponent). \(note)"
            } else {
                statusMessage = "Saved \(file.lastPathComponent)"
            }
            MediaDownloadStore.shared.recordSuccess(kind: kind, source: source, file: file)
        } else {
            percent = nil
            lastFile = nil
            lastError = outcome.error ?? "The download failed."
            statusMessage = lastError
            MediaDownloadStore.shared.recordFailure(kind: kind, source: source, message: lastError ?? "The download failed.")
        }
    }
}
