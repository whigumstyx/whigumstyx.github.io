import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Built-in multi-track audio editor workspace (Audacity-inspired, native AVFoundation).
struct AudioEditorView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var session = AudioEditorSession.shared
    @State private var isFileDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            transportBar
            Divider().overlay(appearance.themeTemplate.hairline)
            if session.tracks.isEmpty {
                emptyState
            } else {
                trackLaneScroll
            }
        }
        .background(appearance.windowBackground)
        .overlay {
            if isFileDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(appearance.mailboxIconColor.opacity(0.12))
                    )
                    .padding(10)
                    .overlay {
                        Label("Drop audio files to import", systemImage: "square.and.arrow.down")
                            .font(appearance.uiFontHeadline)
                            .padding(12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            session.importDroppedURLs(urls)
        } isTargeted: { targeted in
            isFileDropTargeted = targeted
        }
        .onDisappear {
            session.pause()
        }
    }

    private var chromeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text("Audio Editor")
                .font(appearance.uiFontHeadline)

            Text("Built-in")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)

            if let status = session.statusMessage {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(session.lastError == nil ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Color.red))
                    .lineLimit(1)
                    .help(status)
            }

            Spacer(minLength: 0)

            Button {
                session.importAudio()
            } label: {
                Label("Import…", systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .help("Add audio files as tracks")

            Button {
                session.exportAudio()
            } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.tracks.isEmpty || session.isExporting)
            .help("Export the mix to an audio file")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }

    private var transportBar: some View {
        HStack(spacing: 16) {
            Button {
                session.seekToStart()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.borderless)
            .help("Go to start")

            Button {
                session.stop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.borderless)
            .disabled(session.tracks.isEmpty)
            .help("Stop")

            Button {
                session.togglePlay()
            } label: {
                Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(.borderless)
            .disabled(session.tracks.isEmpty)
            .help(session.isPlaying ? "Pause" : "Play")

            Button {
                session.seekToEnd()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.borderless)
            .help("Go to end")

            EditorDigitalTimeText(text: AudioEditorSession.formatTime(session.playhead))

            EditorDigitalTimeText(text: "/", color: .secondary)

            EditorDigitalTimeText(
                text: AudioEditorSession.formatTime(session.projectDuration),
                color: .secondary
            )

            Spacer(minLength: 0)

            Button {
                session.splitSelectedAtPlayhead()
            } label: {
                Label("Split", systemImage: "scissors")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedTrackID == nil)
            .help("Split the selected track at the playhead")

            Button {
                session.deleteSelectedTrack()
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedTrackID == nil)
            .help("Remove the selected track")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            Text("Audio Editor")
                .font(appearance.uiFontHeadline)
            Text("Import or drop audio files to create waveform tracks — edit, split, and export a mix.")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Import Audio…") { session.importAudio() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var trackLaneScroll: some View {
        VStack(spacing: 0) {
            timeRuler
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(session.tracks) { track in
                        trackRow(track)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var timeRuler: some View {
        GeometryReader { geo in
            let width = max(geo.size.width - AudioTrackRow.sidebarWidth, 1)
            let duration = max(session.projectDuration, 0.1)
            ZStack(alignment: .leading) {
                appearance.themeTemplate.chromeBackground
                HStack(spacing: 0) {
                    Color.clear.frame(width: AudioTrackRow.sidebarWidth)
                    ZStack(alignment: .leading) {
                        ForEach(0..<max(1, Int(duration) + 1), id: \.self) { second in
                            let x = CGFloat(second) / CGFloat(duration) * width
                            Path { path in
                                path.move(to: CGPoint(x: x, y: 4))
                                path.addLine(to: CGPoint(x: x, y: 18))
                            }
                            .stroke(appearance.themeTemplate.hairline, lineWidth: 1)
                            Text("\(second)s")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .position(x: x + 14, y: 10)
                        }
                        playheadLine(height: 22)
                            .offset(x: AudioTrackRow.sidebarWidth)
                    }
                    .frame(width: width, height: 22)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let ratio = min(max(0, value.location.x / width), 1)
                                session.seek(to: Double(ratio) * duration)
                            }
                    )
                }
            }
        }
        .frame(height: 22)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }

    private func trackRow(_ track: AudioTrack) -> some View {
        AudioTrackRow(
            track: track,
            playhead: session.playhead,
            projectDuration: max(session.projectDuration, 0.1),
            selected: session.selectedTrackID == track.id,
            onSelect: { session.selectedTrackID = track.id },
            onToggleMute: { session.toggleMute(track.id) },
            onToggleSolo: { session.toggleSolo(track.id) },
            onGain: { session.setGain(track.id, gain: $0) },
            onSeek: { session.seek(to: $0) }
        )
    }

    private func playheadLine(height: CGFloat) -> some View {
        let duration = max(session.projectDuration, 0.1)
        return GeometryReader { geo in
            let x = CGFloat(session.playhead / duration) * geo.size.width
            Rectangle()
                .fill(Color.red)
                .frame(width: 1.5, height: height)
                .offset(x: x)
        }
    }
}

// MARK: - Track row

private struct AudioTrackRow: View {
    static let sidebarWidth: CGFloat = 168
    static let rowHeight: CGFloat = 96

    let track: AudioTrack
    let playhead: TimeInterval
    let projectDuration: TimeInterval
    let selected: Bool
    var onSelect: () -> Void
    var onToggleMute: () -> Void
    var onToggleSolo: () -> Void
    var onGain: (Float) -> Void
    var onSeek: (TimeInterval) -> Void

    @EnvironmentObject private var appearance: AppearanceSettings

    private var waveBlue: Color {
        Color(red: 0.20, green: 0.45, blue: 0.85)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: Self.sidebarWidth)
            waveform
                .frame(maxWidth: .infinity)
        }
        .frame(height: Self.rowHeight)
        .background(
            selected
                ? appearance.mailboxIconColor.opacity(0.10)
                : appearance.themeTemplate.listBackground
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline.opacity(0.7))
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(track.displayName)
                .font(appearance.uiFont)
                .lineLimit(1)
                .help(track.displayName)

            HStack(spacing: 6) {
                Button(action: onToggleMute) {
                    Text("M")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(track.isMuted ? Color.orange.opacity(0.85) : Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Mute")

                Button(action: onToggleSolo) {
                    Text("S")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(track.isSolo ? Color.green.opacity(0.85) : Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Solo")

                Text(AudioEditorSession.formatTime(track.trimmedDuration))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 4) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { Double(track.gain) },
                        set: { onGain(Float($0)) }
                    ),
                    in: 0...1.5
                )
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(appearance.themeTemplate.chromeBackground.opacity(0.55))
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
    }

    private var waveform: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            ZStack(alignment: .leading) {
                // Audacity-like track plate
                Color(nsColor: .controlBackgroundColor).opacity(
                    appearance.preferredColorScheme == .dark ? 0.25 : 0.65
                )

                WaveformCanvas(peaks: track.peaks, color: waveBlue.opacity(track.isMuted ? 0.35 : 0.9))
                    .padding(.vertical, 8)
                    .opacity(track.isAudible ? 1 : 0.4)

                // Clip extent vs project
                let clipWidth = CGFloat(track.trimmedDuration / projectDuration) * width
                Rectangle()
                    .strokeBorder(waveBlue.opacity(0.45), lineWidth: selected ? 1.5 : 0.5)
                    .frame(width: max(clipWidth, 2), height: height - 4)
                    .padding(.vertical, 2)

                // Playhead
                let x = CGFloat(playhead / projectDuration) * width
                Rectangle()
                    .fill(Color.red)
                    .frame(width: 1.5, height: height)
                    .offset(x: x)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onSelect()
                        let ratio = min(max(0, value.location.x / max(width, 1)), 1)
                        onSeek(Double(ratio) * projectDuration)
                    }
            )
        }
    }
}

private struct WaveformCanvas: View {
    let peaks: [Float]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let samples = peaks.isEmpty ? [Float](repeating: 0.15, count: 64) : peaks
            let midY = size.height / 2
            let step = size.width / CGFloat(max(samples.count - 1, 1))
            var path = Path()
            for (index, peak) in samples.enumerated() {
                let x = CGFloat(index) * step
                let amp = CGFloat(min(max(peak, 0), 1)) * (midY - 2)
                path.move(to: CGPoint(x: x, y: midY - amp))
                path.addLine(to: CGPoint(x: x, y: midY + amp))
            }
            context.stroke(path, with: .color(color), lineWidth: 1.1)
            // Center line
            var center = Path()
            center.move(to: CGPoint(x: 0, y: midY))
            center.addLine(to: CGPoint(x: size.width, y: midY))
            context.stroke(center, with: .color(color.opacity(0.25)), lineWidth: 0.5)
        }
    }
}

// MARK: - Models

struct AudioTrack: Identifiable, Hashable {
    let id: UUID
    var displayName: String
    var sourceURL: URL
    var inPoint: TimeInterval
    var outPoint: TimeInterval
    var gain: Float
    var isMuted: Bool
    var isSolo: Bool
    var peaks: [Float]
    var bookmark: Data?
    /// When true for the current mix, the track contributes to playback.
    var isAudible: Bool

    var trimmedDuration: TimeInterval { max(0, outPoint - inPoint) }

    init(
        id: UUID = UUID(),
        displayName: String,
        sourceURL: URL,
        inPoint: TimeInterval = 0,
        outPoint: TimeInterval,
        gain: Float = 1,
        isMuted: Bool = false,
        isSolo: Bool = false,
        peaks: [Float] = [],
        bookmark: Data? = nil,
        isAudible: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.sourceURL = sourceURL
        self.inPoint = inPoint
        self.outPoint = outPoint
        self.gain = gain
        self.isMuted = isMuted
        self.isSolo = isSolo
        self.peaks = peaks
        self.bookmark = bookmark
        self.isAudible = isAudible
    }
}

// MARK: - Session

@MainActor
final class AudioEditorSession: ObservableObject {
    static let shared = AudioEditorSession()

    @Published private(set) var tracks: [AudioTrack] = []
    @Published var selectedTrackID: UUID?
    @Published private(set) var playhead: TimeInterval = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isExporting = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var observedPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var accessedURLs: [URL] = []
    private var rebuildGeneration = 0

    private init() {}

    var projectDuration: TimeInterval {
        tracks.map(\.trimmedDuration).max() ?? 0
    }

    static func formatTime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let frac = Int((seconds - Double(total)) * 10)
        if h > 0 {
            return String(format: "%d:%02d:%02d.%d", h, m, s, frac)
        }
        return String(format: "%d:%02d.%d", m, s, frac)
    }

    func importAudio() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
        panel.message = "Choose audio files for the Audio Editor"
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }
        Task { await importURLs(panel.urls) }
    }

    /// Finder / app drag-and-drop into the Audio Editor.
    @discardableResult
    func importDroppedURLs(_ urls: [URL]) -> Bool {
        let media = urls.filter(Self.isImportableAudioURL)
        guard !media.isEmpty else {
            statusMessage = "Drop audio files (mp3, wav, m4a…)"
            return false
        }
        Task { await importURLs(media) }
        return true
    }

    private static let importableExtensions: Set<String> = [
        "mp3", "wav", "aiff", "aif", "m4a", "aac", "caf", "flac", "ogg", "wma",
    ]

    private static func isImportableAudioURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if importableExtensions.contains(ext) { return true }
        if let type = UTType(filenameExtension: ext) {
            return type.conforms(to: .audio)
        }
        return false
    }

    private func importURLs(_ urls: [URL]) async {
        lastError = nil
        var added = 0
        for url in urls {
            if url.startAccessingSecurityScopedResource() {
                accessedURLs.append(url)
            }
            let asset = AVURLAsset(url: url)
            do {
                let duration = try await asset.load(.duration).seconds
                guard duration.isFinite, duration > 0 else { continue }
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                guard !audioTracks.isEmpty else {
                    statusMessage = "No audio in \(url.lastPathComponent)"
                    continue
                }
                let bookmark = try? url.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                let peaks = await Self.loadPeaks(url: url, sampleCount: 240)
                let track = AudioTrack(
                    displayName: url.deletingPathExtension().lastPathComponent,
                    sourceURL: url,
                    outPoint: duration,
                    peaks: peaks,
                    bookmark: bookmark
                )
                tracks.append(track)
                refreshAudibleFlags()
                selectedTrackID = track.id
                added += 1
            } catch {
                lastError = error.localizedDescription
                statusMessage = "Could not import \(url.lastPathComponent)"
            }
        }
        if added > 0 {
            statusMessage = "Imported \(added) track\(added == 1 ? "" : "s")"
            lastError = nil
            rebuildPlayer()
        }
    }

    func deleteSelectedTrack() {
        guard let id = selectedTrackID else { return }
        tracks.removeAll { $0.id == id }
        selectedTrackID = tracks.first?.id
        playhead = min(playhead, projectDuration)
        refreshAudibleFlags()
        rebuildPlayer()
        statusMessage = "Removed track"
    }

    func toggleMute(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].isMuted.toggle()
        refreshAudibleFlags()
        rebuildPlayer()
    }

    func toggleSolo(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].isSolo.toggle()
        refreshAudibleFlags()
        rebuildPlayer()
    }

    func setGain(_ id: UUID, gain: Float) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].gain = min(max(gain, 0), 1.5)
        rebuildPlayer()
    }

    func splitSelectedAtPlayhead() {
        guard let id = selectedTrackID,
              let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        let track = tracks[index]
        let local = playhead
        guard local > track.inPoint + 0.05, local < track.outPoint - 0.05 else {
            statusMessage = "Playhead is outside the selected track"
            return
        }
        // Split relative to project time for tracks aligned at time zero.
        let splitAt = min(max(local, track.inPoint + 0.05), track.outPoint - 0.05)
        let leftTrack = AudioTrack(
            displayName: "\(track.displayName) (A)",
            sourceURL: track.sourceURL,
            inPoint: track.inPoint,
            outPoint: splitAt,
            gain: track.gain,
            isMuted: track.isMuted,
            isSolo: track.isSolo,
            peaks: Array(track.peaks.prefix(max(1, track.peaks.count / 2))),
            bookmark: track.bookmark
        )
        let rightTrack = AudioTrack(
            displayName: "\(track.displayName) (B)",
            sourceURL: track.sourceURL,
            inPoint: splitAt,
            outPoint: track.outPoint,
            gain: track.gain,
            isMuted: track.isMuted,
            isSolo: track.isSolo,
            peaks: Array(track.peaks.suffix(max(1, track.peaks.count / 2))),
            bookmark: track.bookmark
        )
        tracks.remove(at: index)
        tracks.insert(contentsOf: [leftTrack, rightTrack], at: index)
        selectedTrackID = rightTrack.id
        refreshAudibleFlags()
        rebuildPlayer()
        statusMessage = "Split at \(Self.formatTime(playhead))"
    }

    private func refreshAudibleFlags() {
        let anySolo = tracks.contains(where: \.isSolo)
        for index in tracks.indices {
            if tracks[index].isMuted {
                tracks[index].isAudible = false
            } else if anySolo {
                tracks[index].isAudible = tracks[index].isSolo
            } else {
                tracks[index].isAudible = true
            }
        }
    }

    func seek(to time: TimeInterval) {
        let clamped = min(max(0, time), max(projectDuration, 0))
        playhead = clamped
        player?.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    func seekToStart() {
        pause()
        seek(to: 0)
    }

    func seekToEnd() {
        pause()
        seek(to: projectDuration)
    }

    func stop() {
        pause()
        seek(to: 0)
    }

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard !tracks.isEmpty else { return }
        if player == nil {
            rebuildPlayer()
        }
        guard let player else { return }
        if playhead >= projectDuration - 0.05 {
            seek(to: 0)
        }
        player.play()
        isPlaying = true
        statusMessage = nil
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func exportAudio() {
        guard !tracks.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Audio]
        panel.nameFieldStringValue = "DagoMail-Audio.m4a"
        panel.canCreateDirectories = true
        panel.message = "Export the audible tracks as an M4A mix"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isExporting = true
        statusMessage = "Exporting…"
        lastError = nil
        pause()

        Task {
            do {
                let composition = try await buildComposition()
                guard let export = AVAssetExportSession(
                    asset: composition,
                    presetName: AVAssetExportPresetAppleM4A
                ) else {
                    throw AudioExportError.sessionUnavailable
                }
                export.outputURL = url
                export.outputFileType = .m4a
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                try await Self.runExport(export)
                await MainActor.run {
                    self.isExporting = false
                    self.statusMessage = "Exported \(url.lastPathComponent)"
                    self.lastError = nil
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.lastError = error.localizedDescription
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    private enum AudioExportError: LocalizedError {
        case sessionUnavailable
        case empty
        case cancelled

        var errorDescription: String? {
            switch self {
            case .sessionUnavailable: return "Could not create an export session."
            case .empty: return "No audible tracks to export."
            case .cancelled: return "Export cancelled."
            }
        }
    }

    private static func runExport(_ export: AVAssetExportSession) async throws {
        let box = ExportSessionBox(export)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            box.session.exportAsynchronously {
                switch box.session.status {
                case .completed:
                    continuation.resume()
                case .cancelled:
                    continuation.resume(throwing: AudioExportError.cancelled)
                default:
                    continuation.resume(
                        throwing: box.session.error
                            ?? NSError(
                                domain: "DagoMail.AudioEditor",
                                code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Export failed"]
                            )
                    )
                }
            }
        }
    }

    private func rebuildPlayer() {
        rebuildGeneration += 1
        let generation = rebuildGeneration
        pause()
        removeTimeObserver()
        player?.replaceCurrentItem(with: nil)
        player = nil
        guard tracks.contains(where: \.isAudible) else { return }
        Task {
            do {
                let composition = try await buildComposition()
                guard generation == self.rebuildGeneration else { return }
                let item = AVPlayerItem(asset: composition)
                let newPlayer = AVPlayer(playerItem: item)
                await MainActor.run {
                    guard generation == self.rebuildGeneration else { return }
                    self.player = newPlayer
                    self.installTimeObserver(on: newPlayer)
                    self.seek(to: min(self.playhead, self.projectDuration))
                }
            } catch {
                await MainActor.run {
                    guard generation == self.rebuildGeneration else { return }
                    self.lastError = error.localizedDescription
                    self.statusMessage = "Could not build mix preview"
                    self.player = nil
                }
            }
        }
    }

    private func buildComposition() async throws -> AVMutableComposition {
        let composition = AVMutableComposition()
        var inserted = false
        for track in tracks where track.isAudible {
            _ = resolveAccess(for: track)
            let asset = AVURLAsset(url: track.sourceURL)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            let inTime = CMTime(seconds: track.inPoint, preferredTimescale: 600)
            let outTime = CMTime(seconds: track.outPoint, preferredTimescale: 600)
            let range = CMTimeRange(start: inTime, end: outTime)
            guard range.duration.seconds > 0 else { continue }
            // One composition track per source so tracks play in parallel (Audacity-style).
            guard let mixTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            try mixTrack.insertTimeRange(range, of: source, at: .zero)
            inserted = true
            _ = track.gain // gain UI reserved for mix parameters in a follow-up
        }
        guard inserted else { throw AudioExportError.empty }
        return composition
    }

    @discardableResult
    private func resolveAccess(for track: AudioTrack) -> Bool {
        if track.sourceURL.startAccessingSecurityScopedResource() {
            if !accessedURLs.contains(track.sourceURL) {
                accessedURLs.append(track.sourceURL)
            }
            return true
        }
        if let data = track.bookmark {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ), url.startAccessingSecurityScopedResource() {
                if !accessedURLs.contains(url) {
                    accessedURLs.append(url)
                }
                return true
            }
        }
        return false
    }

    private func installTimeObserver(on player: AVPlayer) {
        removeTimeObserver()
        observedPlayer = player
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                guard let self, self.observedPlayer != nil else { return }
                self.playhead = seconds
                if seconds >= self.projectDuration - 0.05 {
                    self.pause()
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.observedPlayer != nil else { return }
                self.pause()
                self.seek(to: self.projectDuration)
            }
        }
    }

    private func removeTimeObserver() {
        if let timeObserver, let observedPlayer {
            observedPlayer.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        observedPlayer = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
    }

    /// Downsample absolute sample peaks for waveform drawing.
    private static func loadPeaks(url: URL, sampleCount: Int) async -> [Float] {
        let placeholder: [Float] = (0..<sampleCount).map { i in
            let t = Float(i) / Float(max(sampleCount - 1, 1))
            return 0.12 + 0.2 * abs(sin(t * 18))
        }
        let asset = AVURLAsset(url: url)
        let track: AVAssetTrack?
        do {
            track = try await asset.loadTracks(withMediaType: .audio).first
        } catch {
            return placeholder
        }
        guard let track else { return placeholder }
        let box = PeakLoadBox(asset: asset, track: track)

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let reader = try? AVAssetReader(asset: box.asset) else {
                    continuation.resume(returning: placeholder)
                    return
                }

                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMIsFloatKey: true,
                    AVLinearPCMBitDepthKey: 32,
                    AVLinearPCMIsNonInterleaved: false,
                ]
                let output = AVAssetReaderTrackOutput(track: box.track, outputSettings: settings)
                output.alwaysCopiesSampleData = false
                guard reader.canAdd(output) else {
                    continuation.resume(returning: placeholder)
                    return
                }
                reader.add(output)
                guard reader.startReading() else {
                    continuation.resume(returning: placeholder)
                    return
                }

                var collected: [Float] = []
                collected.reserveCapacity(sampleCount * 8)
                while let sampleBuffer = output.copyNextSampleBuffer() {
                    guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                    let length = CMBlockBufferGetDataLength(block)
                    var data = Data(count: length)
                    data.withUnsafeMutableBytes { raw in
                        if let base = raw.baseAddress {
                            _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                        }
                    }
                    let floatCount = length / MemoryLayout<Float>.size
                    data.withUnsafeBytes { raw in
                        let buffer = raw.bindMemory(to: Float.self)
                        for i in 0..<floatCount {
                            collected.append(abs(buffer[i]))
                        }
                    }
                    if collected.count > sampleCount * 400 { break }
                }

                guard !collected.isEmpty else {
                    continuation.resume(returning: placeholder)
                    return
                }
                var peaks = [Float](repeating: 0, count: sampleCount)
                let bucket = max(collected.count / sampleCount, 1)
                for i in 0..<sampleCount {
                    let start = i * bucket
                    let end = min(start + bucket, collected.count)
                    guard start < end else { continue }
                    var maxVal: Float = 0
                    for j in start..<end {
                        maxVal = max(maxVal, collected[j])
                    }
                    peaks[i] = min(maxVal * 1.8, 1)
                }
                continuation.resume(returning: peaks)
            }
        }
    }
}

/// AVAssetExportSession is not Sendable; the export callback runs on AVFoundation’s queue.
private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}

private final class PeakLoadBox: @unchecked Sendable {
    let asset: AVURLAsset
    let track: AVAssetTrack
    init(asset: AVURLAsset, track: AVAssetTrack) {
        self.asset = asset
        self.track = track
    }
}
