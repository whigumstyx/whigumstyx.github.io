import SwiftUI
import WebKit

/// One audio or video file found on the current Browser page.
struct BrowserPageMediaFile: Identifiable, Hashable {
    var id: String { url.absoluteString }
    var url: URL
    var name: String
    var kind: MediaDownloadKind
}

/// Finds downloadable audio and video files on the current Browser page.
@MainActor
final class BrowserPageMediaStore: ObservableObject {
    static let shared = BrowserPageMediaStore()

    @Published private(set) var files: [BrowserPageMediaFile] = []
    @Published private(set) var downloadingID: String?
    @Published private(set) var percent: Double?
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?

    private var scanGeneration = 0
    private var downloadTask: Task<Void, Never>?

    private init() {}

    var percentLabel: String? {
        guard downloadingID != nil else { return nil }
        guard let percent else { return "Downloading…" }
        return "\(Int((percent * 100).rounded()))%"
    }

    func clear() {
        scanGeneration += 1
        files = []
    }

    func scan(webView: WKWebView?, pageURL: URL?) {
        scanGeneration += 1
        let generation = scanGeneration
        var found: [BrowserPageMediaFile] = []
        if let pageURL, let file = Self.file(from: pageURL, hint: "") {
            found.append(file)
        }
        files = found
        guard let webView else { return }
        webView.evaluateJavaScript(Self.scanScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, self.scanGeneration == generation else { return }
                let extra = Self.files(fromJavaScript: result)
                self.files = Self.merged(found, extra)
            }
        }
    }

    func download(_ file: BrowserPageMediaFile) {
        guard downloadingID == nil else { return }
        if MediaDownloadEngine.looksLikePlaylist(file.url) {
            lastError = "This link is a stream playlist. DagoDesk does not download protected streams."
            statusMessage = lastError
            return
        }
        downloadingID = file.id
        percent = 0
        lastError = nil
        statusMessage = "Downloading \(file.name)…"
        let folder = MediaDownloadStore.shared.accessFolder(for: file.kind)
        let kind = file.kind
        let link = file.url.absoluteString
        downloadTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                await MediaDownloadEngine.download(
                    link: link,
                    kind: kind,
                    format: "original",
                    quality: "best",
                    destinationFolder: folder,
                    progress: { fraction in
                        Task { @MainActor in
                            BrowserPageMediaStore.shared.applyProgress(fraction)
                        }
                    }
                )
            }.value
            await MainActor.run {
                self?.finish(outcome, file: file)
            }
        }
    }

    private func applyProgress(_ fraction: Double?) {
        guard downloadingID != nil else { return }
        percent = fraction
        if let fraction {
            statusMessage = "Downloading \(Int((fraction * 100).rounded()))%"
        }
    }

    private func finish(_ outcome: MediaDownloadOutcome, file: BrowserPageMediaFile) {
        downloadingID = nil
        downloadTask = nil
        if let saved = outcome.fileURL {
            percent = 1
            lastError = nil
            statusMessage = "Saved \(saved.lastPathComponent)"
            MediaDownloadStore.shared.recordSuccess(kind: file.kind, source: file.url.absoluteString, file: saved)
        } else {
            percent = nil
            lastError = outcome.error ?? "The download failed."
            statusMessage = lastError
            MediaDownloadStore.shared.recordFailure(
                kind: file.kind,
                source: file.url.absoluteString,
                message: lastError ?? "The download failed."
            )
        }
    }

    private static let scanScript = """
    (function() {
      var found = [];
      function add(url, hint) {
        if (!url) return;
        found.push({url: String(url), hint: hint || ''});
      }
      document.querySelectorAll('audio').forEach(function(el) {
        add(el.currentSrc || el.src, 'audio');
        el.querySelectorAll('source').forEach(function(source) {
          add(source.src, 'audio');
        });
      });
      document.querySelectorAll('video').forEach(function(el) {
        add(el.currentSrc || el.src, 'video');
        el.querySelectorAll('source').forEach(function(source) {
          add(source.src, 'video');
        });
      });
      document.querySelectorAll('a[href]').forEach(function(anchor) {
        add(anchor.href, '');
      });
      return JSON.stringify(found);
    })();
    """

    private static func files(fromJavaScript result: Any?) -> [BrowserPageMediaFile] {
        guard let raw = result as? String,
              let data = raw.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else {
            return []
        }
        var files: [BrowserPageMediaFile] = []
        for row in rows {
            guard let href = row["url"], let url = URL(string: href) else { continue }
            if let file = file(from: url, hint: row["hint"] ?? "") {
                files.append(file)
            }
        }
        return files
    }

    private static func file(from url: URL, hint: String) -> BrowserPageMediaFile? {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "http" || scheme == "https" else { return nil }
        if MediaDownloadEngine.looksLikePlaylist(url) { return nil }
        let kind = kind(for: url, hint: hint)
        guard let kind else { return nil }
        let name = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        let label = name.isEmpty || name == "/" ? url.absoluteString : name
        return BrowserPageMediaFile(url: url, name: label, kind: kind)
    }

    private static func kind(for url: URL, hint: String) -> MediaDownloadKind? {
        let ext = url.pathExtension.lowercased()
        if MediaDownloadEngine.audioExtensions.contains(ext) { return .audio }
        if MediaDownloadEngine.videoExtensions.contains(ext) { return .video }
        if hint == "audio" { return .audio }
        if hint == "video" { return .video }
        return nil
    }

    private static func merged(_ first: [BrowserPageMediaFile], _ second: [BrowserPageMediaFile]) -> [BrowserPageMediaFile] {
        var seen = Set<String>()
        var files: [BrowserPageMediaFile] = []
        for file in first + second where seen.insert(file.id).inserted {
            files.append(file)
        }
        return files
    }
}

/// Toolbar indicator listing audio and video files on the current Browser page.
struct BrowserPageMediaButton: View {
    @ObservedObject private var media = BrowserPageMediaStore.shared
    @State private var showList = false

    var body: some View {
        Button {
            showList.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 14, weight: .semibold))
                Text("\(media.files.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .help("Audio and video files on this page")
        .popover(isPresented: $showList, arrowEdge: .bottom) {
            BrowserPageMediaList()
        }
    }
}

/// Download list for the files found on the current page.
private struct BrowserPageMediaList: View {
    @ObservedObject private var media = BrowserPageMediaStore.shared
    @ObservedObject private var store = MediaDownloadStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Page media")
                .font(.headline)
            Text("Audio saves to \(store.folder(for: .audio).lastPathComponent). Video saves to \(store.folder(for: .video).lastPathComponent).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if media.files.isEmpty {
                Text("No audio or video files found on this page.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(media.files) { file in
                    fileRow(file)
                }
            }
            if let label = media.percentLabel {
                HStack(spacing: 8) {
                    if let percent = media.percent {
                        ProgressView(value: percent)
                        Text(label)
                            .monospacedDigit()
                    } else {
                        ProgressView()
                            .controlSize(.small)
                        Text(label)
                    }
                }
            }
            if let status = media.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(media.lastError == nil ? Color.secondary : Color.red)
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private func fileRow(_ file: BrowserPageMediaFile) -> some View {
        HStack(spacing: 8) {
            Image(systemName: file.kind == .audio ? "waveform" : "film")
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .lineLimit(1)
                Text(file.kind.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Download") {
                media.download(file)
            }
            .disabled(media.downloadingID != nil)
        }
    }
}
