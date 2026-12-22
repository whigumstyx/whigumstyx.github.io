import AppKit
import AVFoundation
import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// Built-in timeline video editor workspace (Kdenlive-inspired, native AVFoundation).
struct VideoEditorView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var session = VideoEditorSession.shared
    @State private var isFileDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            HSplitView {
                projectBin
                    .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)
                VStack(spacing: 0) {
                    previewPane
                        .frame(minHeight: 180)
                    Divider().overlay(appearance.themeTemplate.hairline)
                    transportBar
                    Divider().overlay(appearance.themeTemplate.hairline)
                    timelinePane
                        .frame(minHeight: 160)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                        Label("Drop video or audio onto the bin and timeline", systemImage: "square.and.arrow.down")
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
            Image(systemName: "film")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text("Video Editor")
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
                session.importMedia()
            } label: {
                Label("Import…", systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .help("Add video or audio clips to the project bin")

            Button {
                session.exportMovie()
            } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.timeline.isEmpty || session.isExporting)
            .help("Render the timeline to a movie file")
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

    private var projectBin: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Project Bin")
                    .font(appearance.uiFontHeadline)
                Spacer(minLength: 0)
                Text("\(session.bin.count)")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().overlay(appearance.themeTemplate.hairline)

            if session.bin.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Import or drop video/audio files to start editing.")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Import Media…") { session.importMedia() }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                List(selection: $session.selectedBinID) {
                    ForEach(session.bin) { clip in
                        HStack(spacing: 8) {
                            Image(systemName: clip.isAudioOnly ? "waveform" : "film")
                                .foregroundStyle(appearance.mailboxIconColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.displayName)
                                    .lineLimit(1)
                                Text(VideoEditorSession.formatTime(clip.duration))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .tag(clip.id)
                        .contextMenu {
                            Button("Add to Timeline") {
                                session.addBinClipToTimeline(clip.id)
                            }
                            Button("Remove from Bin", role: .destructive) {
                                session.removeFromBin(clip.id)
                            }
                        }
                        .onTapGesture(count: 2) {
                            session.addBinClipToTimeline(clip.id)
                        }
                    }
                }
                .listStyle(.sidebar)

                HStack {
                    Button {
                        session.addSelectedBinToTimeline()
                    } label: {
                        Label("Add to Timeline", systemImage: "plus.rectangle.on.rectangle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(session.selectedBinID == nil)

                    Spacer(minLength: 0)

                    Button(role: .destructive) {
                        if let id = session.selectedBinID {
                            session.removeFromBin(id)
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .disabled(session.selectedBinID == nil)
                }
                .padding(10)
            }
        }
        .background(appearance.themeTemplate.listBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
    }

    private var previewPane: some View {
        ZStack {
            appearance.themeTemplate.readerBackground
            if let player = session.player {
                // AVPlayerView shows upright frames; don't use SwiftUI VideoPlayer.disabled
                // which can swallow events and leave a frozen first frame on composition assets.
                VideoEditorPlayerView(player: player)
                    .allowsHitTesting(false)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(session.timeline.isEmpty ? "Preview" : "Building preview…")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .clipShape(Rectangle())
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
                session.togglePlay()
            } label: {
                Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(.borderless)
            .disabled(session.timeline.isEmpty)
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

            EditorDigitalTimeText(text: VideoEditorSession.formatTime(session.playhead))

            EditorDigitalTimeText(text: "/", color: .secondary)

            EditorDigitalTimeText(
                text: VideoEditorSession.formatTime(session.timelineDuration),
                color: .secondary
            )

            Spacer(minLength: 0)

            Button {
                session.splitAtPlayhead()
            } label: {
                Label("Split", systemImage: "scissors")
            }
            .buttonStyle(.borderless)
            .disabled(session.timeline.isEmpty)
            .help("Split the clip under the playhead")

            Button {
                session.deleteSelectedTimelineClip()
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedTimelineID == nil)
            .help("Remove the selected timeline clip")

            Button {
                session.moveSelectedTimelineClip(by: -1)
            } label: {
                Image(systemName: "arrow.left")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedTimelineID == nil)
            .help("Move clip earlier")

            Button {
                session.moveSelectedTimelineClip(by: 1)
            } label: {
                Image(systemName: "arrow.right")
            }
            .buttonStyle(.borderless)
            .disabled(session.selectedTimelineID == nil)
            .help("Move clip later")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var timelinePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Timeline")
                    .font(appearance.uiFontHeadline)
                Spacer(minLength: 0)
                Text("V1")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            GeometryReader { geo in
                let width = max(geo.size.width - 24, 1)
                let duration = max(session.timelineDuration, 0.001)
                let pixelsPerSecond = width / duration

                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))

                    // Ruler ticks (cap count for long timelines)
                    let tickStep = max(1, Int((duration / 40).rounded(.up)))
                    let tickSeconds = Array(stride(from: 0, through: Int(duration.rounded(.up)), by: tickStep))
                    ForEach(tickSeconds, id: \.self) { second in
                        let x = CGFloat(second) * pixelsPerSecond
                        Path { path in
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: 10))
                        }
                        .stroke(appearance.themeTemplate.hairline.opacity(0.8), lineWidth: 1)
                        .offset(x: 12, y: 4)

                        Text("\(second)s")
                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .offset(x: 14 + x, y: 12)
                    }

                    // Clips
                    HStack(spacing: 2) {
                        ForEach(session.timeline) { item in
                            let clipWidth = max(CGFloat(item.trimmedDuration) * pixelsPerSecond - 2, 28)
                            timelineClipChip(item, width: clipWidth)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 28)
                    .padding(.bottom, 12)

                    // Playhead
                    Rectangle()
                        .fill(Color.red.opacity(0.9))
                        .frame(width: 2)
                        .offset(x: 12 + CGFloat(session.playhead) * pixelsPerSecond)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let x = min(max(value.location.x - 12, 0), width)
                            session.seek(to: TimeInterval(x / pixelsPerSecond))
                        }
                )
            }
            .padding(.bottom, 8)
            .padding(.horizontal, 4)
        }
        .background(appearance.themeTemplate.chromeBackground.opacity(0.55))
    }

    private func timelineClipChip(_ item: VideoTimelineItem, width: CGFloat) -> some View {
        let selected = session.selectedTimelineID == item.id
        return Button {
            session.selectedTimelineID = item.id
            session.seek(to: session.startTime(of: item.id) ?? session.playhead)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(VideoEditorSession.formatTime(item.trimmedDuration))
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(width: width, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        selected
                            ? appearance.mailboxIconColor.opacity(0.35)
                            : appearance.mailboxIconColor.opacity(0.18)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        selected ? appearance.mailboxIconColor : appearance.themeTemplate.hairline,
                        lineWidth: selected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Split at Playhead") { session.splitAtPlayhead() }
            Button("Delete", role: .destructive) {
                session.selectedTimelineID = item.id
                session.deleteSelectedTimelineClip()
            }
        }
    }
}

// MARK: - Models

struct VideoBinClip: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let displayName: String
    let duration: TimeInterval
    let isAudioOnly: Bool
    /// Security-scoped bookmark so sandbox can reopen the file.
    let bookmark: Data?

    init(id: UUID = UUID(), url: URL, displayName: String, duration: TimeInterval, isAudioOnly: Bool, bookmark: Data?) {
        self.id = id
        self.url = url
        self.displayName = displayName
        self.duration = duration
        self.isAudioOnly = isAudioOnly
        self.bookmark = bookmark
    }
}

struct VideoTimelineItem: Identifiable, Equatable {
    let id: UUID
    let binClipID: UUID
    let displayName: String
    let sourceURL: URL
    /// Trim start inside the source media.
    var inPoint: TimeInterval
    /// Trim end inside the source media.
    var outPoint: TimeInterval
    let bookmark: Data?

    var trimmedDuration: TimeInterval { max(0, outPoint - inPoint) }

    init(
        id: UUID = UUID(),
        binClipID: UUID,
        displayName: String,
        sourceURL: URL,
        inPoint: TimeInterval,
        outPoint: TimeInterval,
        bookmark: Data?
    ) {
        self.id = id
        self.binClipID = binClipID
        self.displayName = displayName
        self.sourceURL = sourceURL
        self.inPoint = inPoint
        self.outPoint = outPoint
        self.bookmark = bookmark
    }
}

// MARK: - Session

@MainActor
final class VideoEditorSession: ObservableObject {
    static let shared = VideoEditorSession()

    @Published private(set) var bin: [VideoBinClip] = []
    @Published private(set) var timeline: [VideoTimelineItem] = []
    @Published var selectedBinID: UUID?
    @Published var selectedTimelineID: UUID?
    @Published private(set) var playhead: TimeInterval = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isExporting = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?
    @Published private(set) var player: AVPlayer?

    private var timeObserver: Any?
    /// Player that owns `timeObserver` (must match for removeTimeObserver).
    private var observedPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var accessedURLs: [URL] = []
    /// Serializes async preview rebuilds so overlapping Tasks cannot double-remove observers.
    private var rebuildGeneration = 0

    private init() {}

    var timelineDuration: TimeInterval {
        timeline.reduce(0) { $0 + $1.trimmedDuration }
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

    func importMedia() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .audio, .mp3, .wav]
        panel.message = "Choose video or audio clips for the Video Editor"
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }

        Task { await importURLs(panel.urls, placeOnTimeline: false) }
    }

    /// Finder / app drag-and-drop into the Video Editor.
    /// Timeline-capable files land in the Project Bin and on the timeline together.
    @discardableResult
    func importDroppedURLs(_ urls: [URL]) -> Bool {
        let media = urls.filter(Self.isImportableMediaURL)
        guard !media.isEmpty else {
            statusMessage = "Drop video or audio files"
            return false
        }
        Task { await importURLs(media, placeOnTimeline: true) }
        return true
    }

    private static let importableExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "mpeg", "mpg", "m4a", "mp3", "wav", "aiff", "aif", "aac", "caf",
    ]

    private static func isImportableMediaURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if importableExtensions.contains(ext) { return true }
        if let type = UTType(filenameExtension: ext) {
            return type.conforms(to: .audiovisualContent) || type.conforms(to: .audio) || type.conforms(to: .movie)
        }
        return false
    }

    private func importURLs(_ urls: [URL], placeOnTimeline: Bool) async {
        lastError = nil
        var added = 0
        var placed = 0
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            if accessed {
                accessedURLs.append(url)
            }
            defer {
                // Keep access for the session lifetime via accessedURLs; do not stop here.
            }

            let asset = AVURLAsset(url: url)
            do {
                let duration = try await asset.load(.duration).seconds
                guard duration.isFinite, duration > 0 else { continue }
                let tracks = try await asset.loadTracks(withMediaType: .video)
                let isAudioOnly = tracks.isEmpty
                let bookmark = try? url.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                let clip = VideoBinClip(
                    url: url,
                    displayName: url.deletingPathExtension().lastPathComponent,
                    duration: duration,
                    isAudioOnly: isAudioOnly,
                    bookmark: bookmark
                )
                bin.append(clip)
                selectedBinID = clip.id
                added += 1
                if placeOnTimeline {
                    let item = VideoTimelineItem(
                        binClipID: clip.id,
                        displayName: clip.displayName,
                        sourceURL: clip.url,
                        inPoint: 0,
                        outPoint: clip.duration,
                        bookmark: clip.bookmark
                    )
                    timeline.append(item)
                    selectedTimelineID = item.id
                    placed += 1
                }
            } catch {
                lastError = error.localizedDescription
                statusMessage = "Could not import \(url.lastPathComponent)"
            }
        }
        if added > 0 {
            if placed > 0 {
                statusMessage = "Imported \(added) clip\(added == 1 ? "" : "s") to the bin and timeline"
                rebuildPlayerComposition()
            } else {
                statusMessage = "Imported \(added) clip\(added == 1 ? "" : "s")"
            }
            lastError = nil
        }
    }

    func removeFromBin(_ id: UUID) {
        bin.removeAll { $0.id == id }
        timeline.removeAll { $0.binClipID == id }
        if selectedBinID == id { selectedBinID = nil }
        rebuildPlayerComposition()
    }

    func addSelectedBinToTimeline() {
        guard let id = selectedBinID else { return }
        addBinClipToTimeline(id)
    }

    func addBinClipToTimeline(_ binID: UUID) {
        guard let clip = bin.first(where: { $0.id == binID }) else { return }
        let item = VideoTimelineItem(
            binClipID: clip.id,
            displayName: clip.displayName,
            sourceURL: clip.url,
            inPoint: 0,
            outPoint: clip.duration,
            bookmark: clip.bookmark
        )
        timeline.append(item)
        selectedTimelineID = item.id
        statusMessage = "Added “\(clip.displayName)” to timeline"
        lastError = nil
        rebuildPlayerComposition()
    }

    func deleteSelectedTimelineClip() {
        guard let id = selectedTimelineID else { return }
        timeline.removeAll { $0.id == id }
        selectedTimelineID = nil
        playhead = min(playhead, timelineDuration)
        rebuildPlayerComposition()
        statusMessage = "Removed clip from timeline"
    }

    func moveSelectedTimelineClip(by offset: Int) {
        guard let id = selectedTimelineID,
              let index = timeline.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard timeline.indices.contains(target) else { return }
        timeline.swapAt(index, target)
        rebuildPlayerComposition()
    }

    func splitAtPlayhead() {
        guard let index = timelineIndex(at: playhead) else {
            statusMessage = "Move the playhead onto a clip to split"
            return
        }
        let item = timeline[index]
        let start = startTime(of: item.id) ?? 0
        let local = playhead - start
        guard local > 0.05, local < item.trimmedDuration - 0.05 else {
            statusMessage = "Playhead is too close to a clip edge"
            return
        }
        let splitSource = item.inPoint + local
        var left = item
        left.outPoint = splitSource
        let right = VideoTimelineItem(
            binClipID: item.binClipID,
            displayName: item.displayName,
            sourceURL: item.sourceURL,
            inPoint: splitSource,
            outPoint: item.outPoint,
            bookmark: item.bookmark
        )
        timeline.remove(at: index)
        timeline.insert(contentsOf: [left, right], at: index)
        selectedTimelineID = right.id
        statusMessage = "Split at \(Self.formatTime(playhead))"
        rebuildPlayerComposition()
    }

    func startTime(of id: UUID) -> TimeInterval? {
        var t: TimeInterval = 0
        for item in timeline {
            if item.id == id { return t }
            t += item.trimmedDuration
        }
        return nil
    }

    private func timelineIndex(at time: TimeInterval) -> Int? {
        var t: TimeInterval = 0
        for (index, item) in timeline.enumerated() {
            let end = t + item.trimmedDuration
            if time >= t && time < end { return index }
            t = end
        }
        if let last = timeline.indices.last, abs(time - timelineDuration) < 0.02 {
            return last
        }
        return nil
    }

    func seek(to time: TimeInterval) {
        let clamped = min(max(0, time), max(timelineDuration, 0))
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
        seek(to: timelineDuration)
    }

    func togglePlay() {
        if isPlaying {
            pause()
        } else {
            Task { await play() }
        }
    }

    func play() async {
        guard !timeline.isEmpty else {
            statusMessage = "Add a clip to the timeline first"
            return
        }
        if player == nil {
            await rebuildPlayerCompositionAsync()
        }
        guard let player else {
            statusMessage = lastError ?? "Preview isn’t ready — try Add to Timeline again"
            return
        }
        if playhead >= timelineDuration - 0.05 {
            seek(to: 0)
        }
        // Ensure the item is ready before playing (fixes silent no-op after rebuild).
        if player.currentItem?.status == .failed {
            await rebuildPlayerCompositionAsync()
            guard let player = self.player else { return }
            player.play()
            isPlaying = true
            statusMessage = nil
            return
        }
        player.play()
        isPlaying = true
        statusMessage = nil
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func exportMovie() {
        guard !timeline.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "DagoMail-Edit.mp4"
        panel.canCreateDirectories = true
        panel.message = "Export the timeline as an MP4 movie"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isExporting = true
        statusMessage = "Exporting…"
        lastError = nil
        pause()

        Task {
            do {
                let built = try await buildComposition()
                guard let export = AVAssetExportSession(
                    asset: built.composition,
                    presetName: AVAssetExportPresetHighestQuality
                ) else {
                    throw ExportError.sessionUnavailable
                }
                export.outputURL = url
                export.outputFileType = .mp4
                export.videoComposition = built.videoComposition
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

    private enum ExportError: LocalizedError {
        case sessionUnavailable
        case emptyTimeline
        case cancelled

        var errorDescription: String? {
            switch self {
            case .sessionUnavailable: return "Could not create an export session."
            case .emptyTimeline: return "Timeline is empty."
            case .cancelled: return "Export cancelled."
            }
        }
    }

    /// macOS 14–compatible wrapper around `exportAsynchronously`.
    private static func runExport(_ export: AVAssetExportSession) async throws {
        let box = ExportSessionBox(export)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            box.session.exportAsynchronously {
                switch box.session.status {
                case .completed:
                    continuation.resume()
                case .cancelled:
                    continuation.resume(throwing: ExportError.cancelled)
                default:
                    continuation.resume(
                        throwing: box.session.error
                            ?? NSError(
                                domain: "DagoMail.VideoEditor",
                                code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Export failed"]
                            )
                    )
                }
            }
        }
    }

    private func rebuildPlayerComposition() {
        Task { await rebuildPlayerCompositionAsync() }
    }

    @discardableResult
    private func rebuildPlayerCompositionAsync() async -> Bool {
        rebuildGeneration += 1
        let generation = rebuildGeneration

        pause()
        tearDownPlayer()

        guard !timeline.isEmpty else {
            playhead = 0
            return false
        }

        do {
            let built = try await buildComposition()
            guard generation == rebuildGeneration else { return false }

            let item = AVPlayerItem(asset: built.composition)
            if let videoComposition = built.videoComposition,
               videoComposition.renderSize.width >= 2,
               videoComposition.renderSize.height >= 2 {
                item.videoComposition = videoComposition
            }
            let newPlayer = AVPlayer(playerItem: item)
            guard generation == rebuildGeneration else { return false }

            self.player = newPlayer
            self.installTimeObserver(on: newPlayer)
            self.seek(to: min(self.playhead, self.timelineDuration))
            self.lastError = nil
            return true
        } catch {
            guard generation == rebuildGeneration else { return false }
            self.lastError = error.localizedDescription
            self.statusMessage = "Could not build preview: \(error.localizedDescription)"
            tearDownPlayer()
            return false
        }
    }

    private func tearDownPlayer() {
        removeTimeObserver()
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
    }

    private struct BuiltComposition {
        let composition: AVMutableComposition
        let videoComposition: AVMutableVideoComposition?
    }

    private func buildComposition() async throws -> BuiltComposition {
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ),
        let audioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw ExportError.emptyTimeline
        }

        var cursor = CMTime.zero
        var renderSize = CGSize(width: 1280, height: 720)
        var hasVideo = false
        // One layer instruction for the composition track; setTransform at each clip start.
        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        var pendingTransforms: [(CMTime, CGAffineTransform, CGSize)] = []

        for item in timeline {
            let fileURL = resolveAccessibleURL(for: item) ?? item.sourceURL
            let asset = AVURLAsset(url: fileURL)
            let inTime = CMTime(seconds: item.inPoint, preferredTimescale: 600)
            let outTime = CMTime(seconds: item.outPoint, preferredTimescale: 600)
            let range = CMTimeRange(start: inTime, end: outTime)
            guard range.duration.seconds > 0 else { continue }

            if let sourceVideo = try await asset.loadTracks(withMediaType: .video).first {
                try videoTrack.insertTimeRange(range, of: sourceVideo, at: cursor)

                // Phone clips often store pixels rotated; bake preferredTransform so preview
                // and export are upright instead of sideways.
                let preferred = try await sourceVideo.load(.preferredTransform)
                let natural = try await sourceVideo.load(.naturalSize)
                let upright = Self.uprightRenderSize(naturalSize: natural, preferredTransform: preferred)
                if !hasVideo {
                    renderSize = upright
                } else {
                    renderSize = CGSize(
                        width: max(renderSize.width, upright.width),
                        height: max(renderSize.height, upright.height)
                    )
                }
                pendingTransforms.append((cursor, preferred, natural))
                hasVideo = true
            }
            if let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first {
                try audioTrack.insertTimeRange(range, of: sourceAudio, at: cursor)
            }
            cursor = cursor + range.duration
        }

        if cursor == .zero {
            throw ExportError.emptyTimeline
        }

        var videoComposition: AVMutableVideoComposition?
        // 0×0 renderSize crashes the video compositor (EXC_BAD_ACCESS in a decoder Task).
        let safeWidth = max(renderSize.width.rounded(), 16)
        let safeHeight = max(renderSize.height.rounded(), 16)
        let safeRender = CGSize(width: safeWidth, height: safeHeight)

        if hasVideo, safeWidth >= 2, safeHeight >= 2, !pendingTransforms.isEmpty {
            for (at, preferred, natural) in pendingTransforms {
                let fixup = Self.uprightTransform(
                    naturalSize: natural,
                    preferredTransform: preferred,
                    renderSize: safeRender
                )
                layerInstruction.setTransform(fixup, at: at)
            }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: cursor)
            instruction.layerInstructions = [layerInstruction]
            let vc = AVMutableVideoComposition()
            vc.instructions = [instruction]
            vc.renderSize = safeRender
            vc.frameDuration = CMTime(value: 1, timescale: 30)
            videoComposition = vc
        }

        return BuiltComposition(composition: composition, videoComposition: videoComposition)
    }

    /// Display size after applying the track’s preferred orientation.
    private static func uprightRenderSize(naturalSize: CGSize, preferredTransform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        let w = abs(rect.width)
        let h = abs(rect.height)
        if w < 2 || h < 2 {
            // Fall back when metadata is missing — still avoid 0×0 compositions.
            return CGSize(width: max(naturalSize.width, 1280), height: max(naturalSize.height, 720))
        }
        return CGSize(width: w, height: h)
    }

    /// Transform that places the oriented frame into `renderSize` (origin top-left of render).
    private static func uprightTransform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        renderSize: CGSize
    ) -> CGAffineTransform {
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        var transform = preferredTransform
        // preferredTransform can leave the frame in negative coordinates — shift into view.
        transform = transform.concatenating(
            CGAffineTransform(translationX: -oriented.origin.x, y: -oriented.origin.y)
        )
        let upright = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        if upright.width > 0.1, upright.height > 0.1 {
            let scale = min(renderSize.width / upright.width, renderSize.height / upright.height)
            let scaledW = upright.width * scale
            let scaledH = upright.height * scale
            let tx = (renderSize.width - scaledW) / 2
            let ty = (renderSize.height - scaledH) / 2
            transform = transform
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: tx, y: ty))
        }
        return transform
    }

    /// Security-scoped URL to read for a timeline clip (bookmark preferred).
    private func resolveAccessibleURL(for item: VideoTimelineItem) -> URL? {
        if item.sourceURL.startAccessingSecurityScopedResource() {
            if !accessedURLs.contains(item.sourceURL) {
                accessedURLs.append(item.sourceURL)
            }
            return item.sourceURL
        }
        guard let bookmark = item.bookmark else {
            // Non-sandbox / already-readable path
            if FileManager.default.isReadableFile(atPath: item.sourceURL.path) {
                return item.sourceURL
            }
            return nil
        }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        if url.startAccessingSecurityScopedResource() {
            if !accessedURLs.contains(url) {
                accessedURLs.append(url)
            }
            return url
        }
        return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
    }

    private func installTimeObserver(on player: AVPlayer) {
        removeTimeObserver()
        observedPlayer = player
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Ignore callbacks after the observed player was torn down.
                guard self.observedPlayer != nil else { return }
                self.playhead = seconds
                if seconds >= self.timelineDuration - 0.04 {
                    self.pause()
                    self.playhead = self.timelineDuration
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
                self.seek(to: self.timelineDuration)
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
}

// MARK: - Preview player

/// Thin AVPlayerView wrapper so composition previews actually paint frames on macOS.
private struct VideoEditorPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}

/// AVAssetExportSession is not Sendable; the export callback runs on AVFoundation’s queue.
private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}
