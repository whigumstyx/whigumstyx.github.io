import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Audio workspace with a project tab for each open audio project.
struct AudioEditorView: View {
    @ObservedObject private var projects = AudioProjectStore.shared

    var body: some View {
        VStack(spacing: 0) {
            AudioProjectTabBar(store: projects)
            AudioEditorPane(session: projects.active)
                .id(projects.selectedID)
        }
    }
}

/// Built-in multi-track audio editor workspace (Audacity-inspired, native AVFoundation).
struct AudioEditorPane: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject var session: AudioEditorSession
    @State private var isFileDropTargeted = false
    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var dropInsertIndex: Int?
    @State private var draggingClipID: UUID?
    @State private var isDraggingClip = false

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            transportBar
            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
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
                        Label("Drop audio or video files to import", systemImage: "square.and.arrow.down")
                            .font(appearance.uiFontHeadline)
                            .padding(12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            AudioProjectStore.shared.openDropped(urls)
        } isTargeted: { targeted in
            isFileDropTargeted = targeted
        }
        .onAppear {
            session.editorWasShown = true
        }
        .onDisappear {
            session.pause()
        }
    }

    private var chromeBar: some View {
        WrappingBarLayout(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text(session.projectName)
                .font(appearance.uiFontHeadline)
                .lineLimit(1)

            if session.isDirty {
                Text("Edited")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }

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

            WrappingBarGap()

            ButtonBarItems(bar: "audio.file", entries: Self.audioFileEntries, spacing: 8) { id in
                audioFileButton(id)
            }
        }
        .customizableButtonBar("audio.file", title: "Audio File Buttons", entries: Self.audioFileEntries)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
        .lineShadow()
    }

    private static let audioFileEntries = [
        ButtonBarEntry(id: "import", title: "Import…"),
        ButtonBarEntry(id: "export", title: "Export…")
    ]

    private static let audioTransportEntries = [
        ButtonBarEntry(id: "start", title: "Go to start"),
        ButtonBarEntry(id: "stop", title: "Stop"),
        ButtonBarEntry(id: "play", title: "Play"),
        ButtonBarEntry(id: "end", title: "Go to end")
    ]

    private static let audioEditEntries = [
        ButtonBarEntry(id: "split", title: "Split"),
        ButtonBarEntry(id: "delete", title: "Delete")
    ]

    @ViewBuilder
    private func audioFileButton(_ id: String) -> some View {
        switch id {
        case "import":
            Button { session.importAudio() } label: {
                Label("Import…", systemImage: "plus")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Add audio files, or the audio track from a video, as tracks")
        case "export":
            Button { session.exportAudio() } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.tracks.isEmpty || session.isExporting)
            .help("Export the mix to an audio file, with an option to send a copy to the Video Editor")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func audioTransportButton(_ id: String) -> some View {
        switch id {
        case "start":
            Button { session.seekToStart() } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Go to start")
        case "stop":
            Button { session.stop() } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.tracks.isEmpty)
            .help("Stop")
        case "play":
            Button { session.togglePlay() } label: {
                Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.tracks.isEmpty)
            .help(session.isPlaying ? "Pause (Space)" : "Play (Space)")
        case "end":
            Button { session.seekToEnd() } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Go to end")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func audioEditButton(_ id: String) -> some View {
        switch id {
        case "split":
            Button { session.splitSelectedAtPlayhead() } label: {
                Label("Split", systemImage: "scissors")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.selectedTrackID == nil)
            .help("Split the selected waveform at the playhead")
        case "delete":
            Button { session.deleteSelectedTrack() } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.selectedTrackID == nil)
            .help("Remove the selected track")
        default:
            EmptyView()
        }
    }

    private var transportBar: some View {
        WrappingBarLayout(spacing: 16) {
            ButtonBarItems(bar: "audio.transport", entries: Self.audioTransportEntries, spacing: 16, wraps: true) { id in
                audioTransportButton(id)
            }

            HStack(spacing: 16) {
                EditorDigitalTimeText(text: AudioEditorSession.formatTime(session.playhead))

                EditorDigitalTimeText(text: "/", color: .secondary)

                EditorDigitalTimeText(
                    text: AudioEditorSession.formatTime(session.projectDuration),
                    color: .secondary
                )
            }

            WrappingBarGap()

            fadeEffectChip(title: "Fade In", payload: AudioFadeDrag.fadeIn)
            fadeEffectChip(title: "Fade Out", payload: AudioFadeDrag.fadeOut)

            HStack(spacing: 6) {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: { Double(session.masterGain) },
                        set: { session.setMasterGain(Float($0)) }
                    ),
                    in: 0...1.5
                )
                .frame(width: 110)
                Text("Master")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }
            .help("Master volume for the whole mix")

            ButtonBarItems(bar: "audio.edit", entries: Self.audioEditEntries, spacing: 16, wraps: true) { id in
                audioEditButton(id)
            }
            .customizableButtonBar("audio.edit", title: "Audio Edit Buttons", entries: Self.audioEditEntries)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("audio.transport", title: "Audio Playback Buttons", entries: Self.audioTransportEntries)
    }

    private func fadeEffectChip(title: String, payload: String) -> some View {
        Text(title)
            .font(appearance.uiFontCaption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(appearance.mailboxIconColor.opacity(0.16))
            )
            .onDrag { NSItemProvider(object: payload as NSString) }
            .help("Drag onto a clip")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
            Text("Audio Editor")
                .font(appearance.uiFontHeadline)
            Text("Import or drop audio files, or a video, to create waveform tracks. A video uses its audio track only.")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Import…") { session.importAudio() }
                .buttonStyle(EmulatorBarButtonStyle())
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
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: AudioRowFrameKey.self,
                                        value: [track.id: geo.frame(in: .named("audioTrackList"))]
                                    )
                                }
                            )
                    }
                }
                .coordinateSpace(name: "audioTrackList")
                .onPreferenceChange(AudioRowFrameKey.self) { rowFrames = $0 }
                .overlay(alignment: .topLeading) {
                    if let y = dropLineY {
                        dropInsertionLine
                            .offset(y: y - 1.5)
                    }
                }
            }
            .scrollDisabled(isDraggingClip)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dropInsertionLine: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: AudioTrackRow.sidebarWidth)
            Rectangle()
                .fill(appearance.mailboxIconColor)
                .frame(height: 3)
                .shadow(color: appearance.mailboxIconColor.opacity(0.7), radius: 2, y: 0)
        }
        .allowsHitTesting(false)
    }

    private var dropLineY: CGFloat? {
        guard let index = dropInsertIndex else { return nil }
        let ordered = session.tracks.compactMap { track -> (UUID, CGRect)? in
            guard let frame = rowFrames[track.id] else { return nil }
            return (track.id, frame)
        }
        .sorted { $0.1.minY < $1.1.minY }
        guard !ordered.isEmpty else { return nil }
        if index <= 0 { return ordered[0].1.minY }
        if index >= ordered.count { return ordered[ordered.count - 1].1.maxY }
        return (ordered[index - 1].1.maxY + ordered[index].1.minY) / 2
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
        .lineShadow()
    }

    private func trackRow(_ track: AudioTrack) -> some View {
        AudioTrackRow(
            track: track,
            playhead: session.playhead,
            projectDuration: max(session.projectDuration, 0.1),
            selectedTrack: session.selectedTrackID == track.id,
            selectedClipID: session.selectedClipID,
            draggingClipID: draggingClipID,
            onSelectTrack: { session.selectedTrackID = track.id },
            onSelectClip: { clipID in
                session.selectedTrackID = track.id
                session.selectedClipID = clipID
            },
            onToggleMute: { session.toggleMute(track.id) },
            onToggleSolo: { session.toggleSolo(track.id) },
            onGain: { session.setGain(track.id, gain: $0) },
            onToggleSpeaker: { session.toggleSpeaker(track.id) },
            onRename: { session.renameTrack(track.id, to: $0) },
            onSeek: { session.seek(to: $0) },
            onClipDragChanged: { clipID, locationY in
                draggingClipID = clipID
                isDraggingClip = true
                session.selectedTrackID = track.id
                session.selectedClipID = clipID
                dropInsertIndex = insertionIndex(forY: locationY)
            },
            onClipDragEnded: {
                if let clipID = draggingClipID, let index = dropInsertIndex {
                    session.moveClip(clipID, insertRowAt: index)
                }
                draggingClipID = nil
                dropInsertIndex = nil
                isDraggingClip = false
            },
            onMoveClip: { clipID, start in
                session.previewClipStart(clipID, start: start)
            },
            onCommitClipEdit: { session.commitClipEdit() },
            onApplyFade: { clipID, payload in
                session.applyFadePayload(payload, to: clipID)
            },
            onPreviewFade: { clipID, fadeIn, duration in
                session.previewFade(clipID, fadeIn: fadeIn, duration: duration)
            }
        )
    }

    private func insertionIndex(forY y: CGFloat) -> Int {
        let ordered = session.tracks.compactMap { track -> CGRect? in rowFrames[track.id] }
            .sorted { $0.minY < $1.minY }
        guard !ordered.isEmpty else { return 0 }
        for (index, frame) in ordered.enumerated() {
            if y < frame.midY { return index }
        }
        return ordered.count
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

private struct AudioRowFrameKey: PreferenceKey {
    static var defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

// MARK: - Track row

private struct AudioTrackRow: View {
    static let sidebarWidth: CGFloat = 228
    static let rowHeight: CGFloat = 124

    let track: AudioTrack
    let playhead: TimeInterval
    let projectDuration: TimeInterval
    let selectedTrack: Bool
    let selectedClipID: UUID?
    let draggingClipID: UUID?
    var onSelectTrack: () -> Void
    var onSelectClip: (UUID) -> Void
    var onToggleMute: () -> Void
    var onToggleSolo: () -> Void
    var onGain: (Float) -> Void
    var onToggleSpeaker: () -> Void
    var onRename: (String) -> Void
    var onSeek: (TimeInterval) -> Void
    var onClipDragChanged: (UUID, CGFloat) -> Void
    var onClipDragEnded: () -> Void
    var onMoveClip: (UUID, TimeInterval) -> Void
    var onCommitClipEdit: () -> Void
    var onApplyFade: (UUID, String) -> Bool
    var onPreviewFade: (UUID, Bool, TimeInterval) -> Void
    @State private var horizontalClipDrag = false
    @State private var clipDragOrigin: TimeInterval = 0
    @State private var fadeDrag: (id: UUID, fadeIn: Bool, original: TimeInterval)?
    @State private var overlapDrag: (laterID: UUID, originalStart: TimeInterval)?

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
            selectedTrack
                ? appearance.mailboxIconColor.opacity(0.10)
                : appearance.themeTemplate.listBackground
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline.opacity(0.7))
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelectTrack)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Channel name", text: Binding(
                get: { track.displayName },
                set: { onRename($0) }
            ))
            .textFieldStyle(.roundedBorder)
            .font(appearance.uiFont)
            .help("Channel name")

            HStack(spacing: 8) {
                Button(action: onToggleMute) {
                    Text("M")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 36, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(track.isMuted ? Color.orange.opacity(0.85) : Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Mute")

                Button(action: onToggleSolo) {
                    Text("S")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 36, height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(track.isSolo ? Color.green.opacity(0.85) : Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Solo")

                EditorDigitalTimeText(
                    text: AudioEditorSession.formatTime(track.timelineEnd),
                    color: .secondary,
                    digitHeight: 18
                )
            }

            HStack(spacing: 8) {
                Button(action: onToggleSpeaker) {
                    Image(systemName: track.isSpeakerMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(track.isSpeakerMuted ? Color.orange : Color.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(track.isSpeakerMuted ? "Restore channel volume" : "Turn channel sound off")
                Slider(
                    value: Binding(
                        get: { Double(track.gain) },
                        set: { onGain(Float($0)) }
                    ),
                    in: 0...1.5
                )
                .controlSize(.regular)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(appearance.themeTemplate.chromeBackground.opacity(0.55))
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
        .lineShadow(.right)
    }

    private var waveform: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = geo.size.height
            ZStack(alignment: .leading) {
                Color(nsColor: .controlBackgroundColor).opacity(
                    appearance.preferredColorScheme == .dark ? 0.25 : 0.65
                )

                ForEach(track.clips) { clip in
                    clipView(clip, laneWidth: width, laneHeight: height)
                }

                ForEach(overlapPairs()) { pair in
                    overlapWidthHandle(pair, laneWidth: width, laneHeight: height)
                }

                ForEach(splitLineXs(laneWidth: width), id: \.self) { x in
                    Rectangle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 2, height: height - 6)
                        .offset(x: x - 1)
                        .allowsHitTesting(false)
                }

                let x = CGFloat(playhead / projectDuration) * width
                Rectangle()
                    .fill(Color.red)
                    .frame(width: 1.5, height: height)
                    .offset(x: x)
                    .allowsHitTesting(false)
            }
        }
    }

    private func splitLineXs(laneWidth: CGFloat) -> [CGFloat] {
        let ordered = track.clips.sorted { $0.timelineStart < $1.timelineStart }
        guard ordered.count > 1 else { return [] }
        var xs: [CGFloat] = []
        for index in 0..<(ordered.count - 1) {
            let left = ordered[index]
            let right = ordered[index + 1]
            let leftEnd = left.timelineStart + left.duration
            if abs(right.timelineStart - leftEnd) < 0.02 {
                xs.append(CGFloat(leftEnd / projectDuration) * laneWidth)
            }
        }
        return xs
    }

    private func clipView(_ clip: AudioClip, laneWidth: CGFloat, laneHeight: CGFloat) -> some View {
        let startX = CGFloat(clip.timelineStart / projectDuration) * laneWidth
        let clipWidth = max(CGFloat(clip.duration / projectDuration) * laneWidth, 3)
        let selected = selectedClipID == clip.id
        return ZStack {
            WaveformCanvas(
                peaks: clip.displayPeaks,
                color: waveBlue.opacity(track.isMuted ? 0.35 : 0.9)
            )
            .padding(.vertical, 8)
            .opacity(track.isAudible ? 1 : 0.4)

            Rectangle()
                .strokeBorder(waveBlue.opacity(selected ? 0.95 : 0.45), lineWidth: selected ? 2 : 0.5)
        }
        .frame(width: clipWidth, height: laneHeight - 4)
        .padding(.vertical, 2)
        .opacity(draggingClipID == clip.id ? 0.45 : 1)
        .overlay { audioFadeMarks(clip, clipWidth: clipWidth, laneHeight: laneHeight) }
        .offset(x: startX)
        .contentShape(Rectangle())
        .fadeOrFileDrop(
            fade: { _ = onApplyFade(clip.id, $0) },
            files: { _ = AudioProjectStore.shared.openDropped($0) }
        )
        .gesture(
            SpatialTapGesture()
                .onEnded { event in
                    onSelectClip(clip.id)
                    let ratio = min(max(0, event.location.x / max(clipWidth, 1)), 1)
                    onSeek(clip.timelineStart + Double(ratio) * clip.duration)
                }
        )
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("audioTrackList"))
                .onChanged { value in
                    let sideways = abs(value.translation.width) >= abs(value.translation.height)
                    if !horizontalClipDrag, sideways, abs(value.translation.height) < 12 {
                        horizontalClipDrag = true
                        clipDragOrigin = clip.timelineStart
                        onSelectClip(clip.id)
                    }
                    if horizontalClipDrag {
                        let delta = TimeInterval(value.translation.width / max(laneWidth, 1)) * projectDuration
                        onMoveClip(clip.id, max(0, clipDragOrigin + delta))
                    } else if abs(value.translation.height) >= 10 {
                        onClipDragChanged(clip.id, value.location.y)
                    }
                }
                .onEnded { _ in
                    if horizontalClipDrag {
                        onCommitClipEdit()
                    } else {
                        onClipDragEnded()
                    }
                    horizontalClipDrag = false
                }
        )
    }

    private func audioFadeMarks(_ clip: AudioClip, clipWidth: CGFloat, laneHeight: CGFloat) -> some View {
        let fades = displayedFades(for: clip)
        let fadeInWidth = min(clipWidth, CGFloat(fades.fadeIn / max(clip.duration, 0.001)) * clipWidth)
        let fadeOutWidth = min(clipWidth, CGFloat(fades.fadeOut / max(clip.duration, 0.001)) * clipWidth)
        return ZStack(alignment: .leading) {
            if fadeInWidth > 2 {
                AudioFadeWedge(leading: true)
                    .fill(Color.white.opacity(0.28))
                    .frame(width: fadeInWidth, height: laneHeight - 8)
                audioFadeHandle(clip, fadeIn: true, x: fadeInWidth, clipWidth: clipWidth, laneHeight: laneHeight)
            }
            if fadeOutWidth > 2 {
                AudioFadeWedge(leading: false)
                    .fill(Color.white.opacity(0.28))
                    .frame(width: fadeOutWidth, height: laneHeight - 8)
                    .offset(x: clipWidth - fadeOutWidth)
                audioFadeHandle(clip, fadeIn: false, x: clipWidth - fadeOutWidth, clipWidth: clipWidth, laneHeight: laneHeight)
            }
        }
        .frame(width: clipWidth, height: laneHeight, alignment: .leading)
        .allowsHitTesting(fadeInWidth > 2 || fadeOutWidth > 2)
    }

    private func audioFadeHandle(
        _ clip: AudioClip,
        fadeIn: Bool,
        x: CGFloat,
        clipWidth: CGFloat,
        laneHeight: CGFloat
    ) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.95))
            .frame(width: 3, height: max(laneHeight - 16, 12))
            .offset(x: x - 1.5)
            .contentShape(Rectangle().inset(by: -4))
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if fadeDrag?.id != clip.id || fadeDrag?.fadeIn != fadeIn {
                            fadeDrag = (clip.id, fadeIn, fadeIn ? clip.fadeIn : clip.fadeOut)
                        }
                        guard let drag = fadeDrag else { return }
                        let delta = TimeInterval(value.translation.width / max(clipWidth, 1)) * clip.duration
                        let next = fadeIn ? drag.original + delta : drag.original - delta
                        onPreviewFade(clip.id, fadeIn, next)
                    }
                    .onEnded { _ in
                        if fadeDrag != nil { onCommitClipEdit() }
                        fadeDrag = nil
                    }
            )
    }

    private func displayedFades(for clip: AudioClip) -> (fadeIn: TimeInterval, fadeOut: TimeInterval) {
        AudioEditorSession.fadeDurations(
            start: clip.timelineStart,
            duration: clip.duration,
            fadeIn: clip.fadeIn,
            fadeOut: clip.fadeOut,
            peers: track.clips.map { ($0.id, $0.timelineStart, $0.duration) },
            id: clip.id
        )
    }

    private func overlapPairs() -> [AudioClipOverlap] {
        let ordered = track.clips.sorted { $0.timelineStart < $1.timelineStart }
        var pairs: [AudioClipOverlap] = []
        for index in ordered.indices {
            for other in ordered.suffix(from: index + 1) {
                let left = ordered[index]
                let right = other
                let earlier = left.timelineStart <= right.timelineStart ? left : right
                let later = earlier.id == left.id ? right : left
                let overlapEnd = min(earlier.timelineStart + earlier.duration, later.timelineStart + later.duration)
                if overlapEnd - later.timelineStart > 0.02 {
                    pairs.append(
                        AudioClipOverlap(
                            earlierID: earlier.id,
                            laterID: later.id,
                            start: later.timelineStart,
                            end: overlapEnd
                        )
                    )
                }
            }
        }
        return pairs
    }

    private func overlapWidthHandle(_ pair: AudioClipOverlap, laneWidth: CGFloat, laneHeight: CGFloat) -> some View {
        let width = max(CGFloat((pair.end - pair.start) / projectDuration) * laneWidth, 8)
        let x = CGFloat(pair.start / projectDuration) * laneWidth
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(Color.orange.opacity(0.28))
                .frame(width: width, height: laneHeight - 8)
            Rectangle()
                .fill(Color.orange)
                .frame(width: 4, height: laneHeight - 6)
        }
        .offset(x: x)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if overlapDrag?.laterID != pair.laterID {
                        let start = track.clips.first(where: { $0.id == pair.laterID })?.timelineStart ?? pair.start
                        overlapDrag = (pair.laterID, start)
                    }
                    guard let drag = overlapDrag else { return }
                    let delta = TimeInterval(value.translation.width / max(laneWidth, 1)) * projectDuration
                    onMoveClip(drag.laterID, max(0, drag.originalStart + delta))
                }
                .onEnded { _ in
                    if overlapDrag != nil { onCommitClipEdit() }
                    overlapDrag = nil
                }
        )
        .help("Drag to change how much these clips overlap")
    }
}

private struct WaveformCanvas: View {
    let peaks: [Float]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let samples = peaks.isEmpty ? [Float](repeating: 0.15, count: 64) : peaks
            let midY = size.height / 2
            let step = size.width / CGFloat(max(samples.count, 1))
            var path = Path()
            for (index, peak) in samples.enumerated() {
                let x = CGFloat(index) * step + step * 0.5
                let amp = CGFloat(min(max(peak, 0), 1)) * (midY - 2)
                path.move(to: CGPoint(x: x, y: midY - amp))
                path.addLine(to: CGPoint(x: x, y: midY + amp))
            }
            context.stroke(path, with: .color(color), lineWidth: max(0.7, min(1.15, step * 0.85)))
            var center = Path()
            center.move(to: CGPoint(x: 0, y: midY))
            center.addLine(to: CGPoint(x: size.width, y: midY))
            context.stroke(center, with: .color(color.opacity(0.25)), lineWidth: 0.5)
        }
    }
}

enum AudioFadeDrag {
    static let fadeIn = "dagomail-fade:in"
    static let fadeOut = "dagomail-fade:out"
}

struct AudioClipOverlap: Identifiable {
    var earlierID: UUID
    var laterID: UUID
    var start: TimeInterval
    var end: TimeInterval
    var id: String { "\(earlierID.uuidString)-\(laterID.uuidString)" }
}

struct AudioFadeWedge: Shape {
    var leading: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if leading {
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        } else {
            path.move(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Models

struct AudioClip: Identifiable, Hashable {
    let id: UUID
    var sourceURL: URL
    var inPoint: TimeInterval
    var outPoint: TimeInterval
    var timelineStart: TimeInterval
    var sourceDuration: TimeInterval
    var peaks: [Float]
    var bookmark: Data?
    var fadeIn: TimeInterval = 0
    var fadeOut: TimeInterval = 0

    var duration: TimeInterval { max(0, outPoint - inPoint) }

    var displayPeaks: [Float] {
        guard !peaks.isEmpty, sourceDuration > 0 else { return peaks }
        let start = min(peaks.count - 1, max(0, Int((inPoint / sourceDuration) * Double(peaks.count))))
        let end = min(peaks.count, max(start + 1, Int((outPoint / sourceDuration) * Double(peaks.count))))
        return Array(peaks[start..<end])
    }

    init(
        id: UUID = UUID(),
        sourceURL: URL,
        inPoint: TimeInterval = 0,
        outPoint: TimeInterval,
        timelineStart: TimeInterval = 0,
        sourceDuration: TimeInterval,
        peaks: [Float] = [],
        bookmark: Data? = nil
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.inPoint = inPoint
        self.outPoint = outPoint
        self.timelineStart = timelineStart
        self.sourceDuration = sourceDuration
        self.peaks = peaks
        self.bookmark = bookmark
    }
}

struct AudioTrack: Identifiable, Hashable {
    let id: UUID
    var displayName: String
    var clips: [AudioClip]
    var gain: Float
    /// Volume saved when the speaker icon turns the channel off. Nil while the speaker is on.
    var speakerMutedGain: Float?
    var isMuted: Bool
    var isSolo: Bool

    var isSpeakerMuted: Bool { speakerMutedGain != nil }
    /// When true for the current mix, the track contributes to playback.
    var isAudible: Bool

    var timelineEnd: TimeInterval {
        clips.map { $0.timelineStart + $0.duration }.max() ?? 0
    }

    init(
        id: UUID = UUID(),
        displayName: String,
        clips: [AudioClip],
        gain: Float = 1,
        speakerMutedGain: Float? = nil,
        isMuted: Bool = false,
        isSolo: Bool = false,
        isAudible: Bool = true
    ) {
        self.id = id
        self.displayName = displayName
        self.clips = clips
        self.gain = gain
        self.speakerMutedGain = speakerMutedGain
        self.isMuted = isMuted
        self.isSolo = isSolo
        self.isAudible = isAudible
    }
}

// MARK: - Session

@MainActor
final class AudioEditorSession: ObservableObject, OfficeClosableDocument {
    static var shared: AudioEditorSession { AudioProjectStore.shared.active }

    @Published private(set) var tracks: [AudioTrack] = [] {
        didSet { refreshDirty() }
    }
    /// Scales every track in the mix together. 1 is the unchanged mix.
    @Published private(set) var masterGain: Float = 1 {
        didSet { refreshDirty() }
    }
    @Published var selectedTrackID: UUID?
    @Published var selectedClipID: UUID?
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
    private var mixLanes: [AudioMixLane] = []
    @Published var projectURL: URL?
    @Published var projectName = "Untitled Project"
    @Published var isDirty = false
    var editorWasShown = false
    var statusIsError: Bool {
        get { lastError != nil }
        set { if !newValue { lastError = nil } }
    }
    private var savedSnapshot: Data?
    private var loadingProject = false

    init() {
        savedSnapshot = projectSnapshot()
    }

    private func refreshDirty() {
        guard !loadingProject else { return }
        isDirty = projectSnapshot() != savedSnapshot
    }

    var projectDuration: TimeInterval {
        tracks.map(\.timelineEnd).max() ?? 0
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
        panel.allowedContentTypes = [
            .audio, .mp3, .wav, .aiff, .mpeg4Audio,
            .movie, .mpeg4Movie, .quickTimeMovie, .audiovisualContent,
        ]
        panel.message = "Choose audio files, or video files to use their audio track"
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }
        Task { await importURLs(panel.urls) }
    }

    /// Finder / app drag-and-drop into the Audio Editor.
    @discardableResult
    func importDroppedURLs(_ urls: [URL]) -> Bool {
        let media = urls.filter(Self.isImportableAudioURL)
        guard !media.isEmpty else {
            statusMessage = "Drop audio files, or a video with an audio track"
            return false
        }
        Task { await importURLs(media) }
        return true
    }

    private static let importableExtensions: Set<String> = [
        "mp3", "wav", "aiff", "aif", "m4a", "aac", "caf", "flac", "ogg", "wma",
        "mp4", "mov", "m4v", "avi", "mkv", "mpeg", "mpg",
    ]

    private static func isImportableAudioURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if importableExtensions.contains(ext) { return true }
        if let type = UTType(filenameExtension: ext) {
            return type.conforms(to: .audio)
                || type.conforms(to: .movie)
                || type.conforms(to: .audiovisualContent)
        }
        return false
    }

    private func importURLs(_ urls: [URL]) async {
        lastError = nil
        var added = 0
        var strippedVideo = 0
        let showBar = TransferStatusController.showsImport(fileCount: urls.count, noticeable: true)
        if showBar {
            TransferStatus.beginImport(
                title: "Importing audio…",
                detail: TransferStatusController.count(urls.count, "file"),
                fraction: urls.isEmpty ? nil : 0
            )
        }
        for (index, url) in urls.enumerated() {
            if showBar {
                TransferStatus.step(
                    title: "Importing \(url.lastPathComponent)…",
                    detail: "\(index + 1) of \(urls.count)",
                    done: index,
                    total: urls.count
                )
            }
            if url.startAccessingSecurityScopedResource() {
                accessedURLs.append(url)
            }
            let asset = AVURLAsset(url: url)
            do {
                let duration = try await asset.load(.duration).seconds
                guard duration.isFinite, duration > 0 else { continue }
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                let videoTracks = try await asset.loadTracks(withMediaType: .video)
                guard !audioTracks.isEmpty else {
                    statusMessage = videoTracks.isEmpty
                        ? "No audio in \(url.lastPathComponent)"
                        : "No audio track in \(url.lastPathComponent)"
                    continue
                }
                // Video files contribute only their audio track.
                if !videoTracks.isEmpty {
                    strippedVideo += 1
                }
                let bookmark = try? url.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                let sampleCount = min(8192, max(2048, Int(duration * 80)))
                let peaks = await Self.loadPeaks(url: url, duration: duration, sampleCount: sampleCount)
                let clip = AudioClip(
                    sourceURL: url,
                    outPoint: duration,
                    sourceDuration: duration,
                    peaks: peaks,
                    bookmark: bookmark
                )
                let track = AudioTrack(
                    displayName: url.deletingPathExtension().lastPathComponent,
                    clips: [clip]
                )
                tracks.append(track)
                refreshAudibleFlags()
                selectedTrackID = track.id
                selectedClipID = clip.id
                added += 1
            } catch {
                lastError = error.localizedDescription
                statusMessage = "Could not import \(url.lastPathComponent)"
            }
        }
        if added > 0 {
            if strippedVideo > 0 {
                statusMessage = "Imported \(added) track\(added == 1 ? "" : "s") — used the audio track from \(strippedVideo) video\(strippedVideo == 1 ? "" : "s")"
            } else {
                statusMessage = "Imported \(added) track\(added == 1 ? "" : "s")"
            }
            lastError = nil
            rebuildPlayer()
            if showBar { TransferStatus.succeed(statusMessage ?? "Imported tracks") }
        } else if showBar {
            TransferStatus.fail("Couldn’t import audio", detail: lastError ?? statusMessage ?? "No tracks were added.")
        }
    }

    func deleteSelectedTrack() {
        guard let id = selectedTrackID else { return }
        tracks.removeAll { $0.id == id }
        selectedTrackID = tracks.first?.id
        selectedClipID = tracks.first?.clips.first?.id
        playhead = min(playhead, projectDuration)
        refreshAudibleFlags()
        rebuildPlayer()
        statusMessage = "Removed track"
    }

    func toggleMute(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].isMuted.toggle()
        refreshAudibleFlags()
        applyMix()
    }

    func toggleSolo(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].isSolo.toggle()
        refreshAudibleFlags()
        applyMix()
    }

    func renameTrack(_ id: UUID, to name: String) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        tracks[index].displayName = name
    }

    func setGain(_ id: UUID, gain: Float) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        let next = min(max(gain, 0), 1.5)
        // A slider refresh can echo the silenced value. Keep the saved volume until the slider moves.
        if tracks[index].speakerMutedGain != nil, next == 0, tracks[index].gain == 0 {
            return
        }
        tracks[index].gain = next
        // Moving the slider chooses a new level, so the speaker restore point is no longer used.
        tracks[index].speakerMutedGain = nil
        applyMix()
    }

    /// Speaker icon: silence the channel, then restore the volume it had before.
    func setMasterGain(_ gain: Float) {
        masterGain = min(max(gain, 0), 1.5)
        applyMix()
    }

    func previewClipStart(_ clipID: UUID, start: TimeInterval) {
        guard let location = clipLocation(clipID) else { return }
        tracks[location.track].clips[location.clip].timelineStart = max(0, start)
    }

    func commitClipEdit() {
        rebuildPlayer()
    }

    @discardableResult
    func applyFadePayload(_ payload: String, to clipID: UUID) -> Bool {
        guard let location = clipLocation(clipID) else { return false }
        let duration = tracks[location.track].clips[location.clip].duration
        let fade = min(max(duration * 0.25, 0.2), max(duration - 0.05, 0))
        guard fade > 0.05 else { return false }
        if payload == AudioFadeDrag.fadeIn {
            let fadeOut = tracks[location.track].clips[location.clip].fadeOut
            tracks[location.track].clips[location.clip].fadeIn = min(fade, max(0, duration - fadeOut))
            statusMessage = "Added fade in"
        } else if payload == AudioFadeDrag.fadeOut {
            let fadeIn = tracks[location.track].clips[location.clip].fadeIn
            tracks[location.track].clips[location.clip].fadeOut = min(fade, max(0, duration - fadeIn))
            statusMessage = "Added fade out"
        } else {
            return false
        }
        selectedClipID = clipID
        rebuildPlayer()
        return true
    }

    func previewFade(_ clipID: UUID, fadeIn: Bool, duration: TimeInterval) {
        guard let location = clipLocation(clipID) else { return }
        if fadeIn {
            tracks[location.track].clips[location.clip].fadeIn = duration
        } else {
            tracks[location.track].clips[location.clip].fadeOut = duration
        }
        clampFades(track: location.track, clip: location.clip)
    }

    private func clipLocation(_ clipID: UUID) -> (track: Int, clip: Int)? {
        for trackIndex in tracks.indices {
            if let clipIndex = tracks[trackIndex].clips.firstIndex(where: { $0.id == clipID }) {
                return (trackIndex, clipIndex)
            }
        }
        return nil
    }

    private func clampFades(track: Int, clip: Int) {
        let duration = tracks[track].clips[clip].duration
        tracks[track].clips[clip].fadeIn = min(max(tracks[track].clips[clip].fadeIn, 0), duration)
        tracks[track].clips[clip].fadeOut = min(
            max(tracks[track].clips[clip].fadeOut, 0),
            max(0, duration - tracks[track].clips[clip].fadeIn)
        )
    }

    static func fadeDurations(
        start: TimeInterval,
        duration: TimeInterval,
        fadeIn: TimeInterval,
        fadeOut: TimeInterval,
        peers: [(UUID, TimeInterval, TimeInterval)],
        id: UUID
    ) -> (fadeIn: TimeInterval, fadeOut: TimeInterval) {
        let end = start + duration
        var incoming = max(0, fadeIn)
        var outgoing = max(0, fadeOut)
        for peer in peers where peer.0 != id {
            let overlap = min(end, peer.1 + peer.2) - max(start, peer.1)
            guard overlap > 0.02 else { continue }
            if peer.1 <= start + 0.001 { incoming = max(incoming, overlap) }
            if peer.1 + peer.2 >= end - 0.001 { outgoing = max(outgoing, overlap) }
        }
        if incoming + outgoing > duration, incoming + outgoing > 0 {
            let scale = duration / (incoming + outgoing)
            incoming *= scale
            outgoing *= scale
        }
        return (incoming, outgoing)
    }

    func toggleSpeaker(_ id: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        if let saved = tracks[index].speakerMutedGain {
            tracks[index].gain = saved
            tracks[index].speakerMutedGain = nil
        } else {
            tracks[index].speakerMutedGain = tracks[index].gain
            tracks[index].gain = 0
        }
        applyMix()
    }

    func splitSelectedAtPlayhead() {
        guard let trackID = selectedTrackID,
              let trackIndex = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        let clips = tracks[trackIndex].clips
        let clipIndex: Int?
        if let selectedClipID,
           let index = clips.firstIndex(where: { $0.id == selectedClipID }),
           playhead > clips[index].timelineStart + 0.05,
           playhead < clips[index].timelineStart + clips[index].duration - 0.05 {
            clipIndex = index
        } else {
            clipIndex = clips.firstIndex(where: {
                playhead > $0.timelineStart + 0.05 && playhead < $0.timelineStart + $0.duration - 0.05
            })
        }
        guard let clipIndex else {
            statusMessage = "Playhead is outside the selected waveform"
            return
        }
        let clip = clips[clipIndex]
        let local = playhead - clip.timelineStart
        let splitSource = min(max(clip.inPoint + local, clip.inPoint + 0.05), clip.outPoint - 0.05)
        var left = AudioClip(
            sourceURL: clip.sourceURL,
            inPoint: clip.inPoint,
            outPoint: splitSource,
            timelineStart: clip.timelineStart,
            sourceDuration: clip.sourceDuration,
            peaks: clip.peaks,
            bookmark: clip.bookmark
        )
        left.fadeIn = min(clip.fadeIn, left.duration)
        var right = AudioClip(
            sourceURL: clip.sourceURL,
            inPoint: splitSource,
            outPoint: clip.outPoint,
            timelineStart: clip.timelineStart + (splitSource - clip.inPoint),
            sourceDuration: clip.sourceDuration,
            peaks: clip.peaks,
            bookmark: clip.bookmark
        )
        right.fadeOut = min(clip.fadeOut, right.duration)
        tracks[trackIndex].clips.remove(at: clipIndex)
        tracks[trackIndex].clips.insert(contentsOf: [left, right], at: clipIndex)
        selectedClipID = right.id
        rebuildPlayer()
        statusMessage = "Split at \(Self.formatTime(playhead))"
    }

    func moveClip(_ clipID: UUID, insertRowAt rawIndex: Int) {
        guard let sourceIndex = tracks.firstIndex(where: { $0.clips.contains(where: { $0.id == clipID }) }),
              let clipIndex = tracks[sourceIndex].clips.firstIndex(where: { $0.id == clipID }) else { return }

        // Dropping onto the source row's own edges is a no-op when that clip is the whole row.
        if tracks[sourceIndex].clips.count == 1,
           rawIndex == sourceIndex || rawIndex == sourceIndex + 1 {
            statusMessage = "Drag the section between rows, or above / below a row"
            return
        }

        let clip = tracks[sourceIndex].clips.remove(at: clipIndex)
        let source = tracks[sourceIndex]
        var insertAt = min(max(0, rawIndex), tracks.count)
        if tracks[sourceIndex].clips.isEmpty {
            tracks.remove(at: sourceIndex)
            if sourceIndex < insertAt { insertAt -= 1 }
        }
        insertAt = min(max(0, insertAt), tracks.count)
        let newTrack = AudioTrack(
            displayName: source.displayName,
            clips: [clip],
            gain: source.gain,
            speakerMutedGain: source.speakerMutedGain,
            isMuted: source.isMuted,
            isSolo: source.isSolo
        )
        tracks.insert(newTrack, at: insertAt)
        selectedTrackID = newTrack.id
        selectedClipID = clip.id
        refreshAudibleFlags()
        rebuildPlayer()
        statusMessage = "Moved section to a new row"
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
        applyMix()
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func exportAudio() {
        guard !tracks.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Audio]
        panel.nameFieldStringValue = "DagoDesk-Audio.m4a"
        panel.canCreateDirectories = true
        panel.message = "Export the audible tracks as an M4A mix"
        let sendToVideo = NSButton(
            checkboxWithTitle: "Send a copy to the Video Editor",
            target: nil,
            action: nil
        )
        sendToVideo.state = .off
        sendToVideo.toolTip = "Add the exported audio to the Video Editor as its own channel"
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        sendToVideo.frame = NSRect(x: 4, y: 4, width: 312, height: 20)
        accessory.addSubview(sendToVideo)
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let alsoSendToVideo = sendToVideo.state == .on

        isExporting = true
        statusMessage = "Exporting…"
        lastError = nil
        pause()
        TransferStatus.beginExport(title: "Exporting audio…", detail: url.lastPathComponent, fraction: nil)

        Task {
            do {
                let built = try await buildComposition()
                guard let export = AVAssetExportSession(
                    asset: built.composition,
                    presetName: AVAssetExportPresetAppleM4A
                ) else {
                    throw AudioExportError.sessionUnavailable
                }
                export.outputURL = url
                export.outputFileType = .m4a
                export.audioMix = makeAudioMix(lanes: built.lanes)
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                let progress = TransferExportProgress.poll(export, title: "Exporting audio…", detail: url.lastPathComponent)
                defer { progress.cancel() }
                try await Self.runExport(export)
                var videoCopyError: String?
                if alsoSendToVideo {
                    do {
                        let copy = try Self.copyExportedAudioForVideo(url)
                        let added = await VideoEditorSession.shared.placeAudioFileOnTimeline(copy)
                        if !added {
                            videoCopyError = "the Video Editor could not read the copy"
                        }
                    } catch {
                        videoCopyError = error.localizedDescription
                    }
                }
                await MainActor.run {
                    self.isExporting = false
                    NotificationCenter.default.post(name: .dagoMailOfficeFilesChanged, object: nil)
                    if let videoCopyError {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        self.lastError = videoCopyError
                        self.statusMessage = "Exported \(url.lastPathComponent), but the Video Editor copy failed: \(videoCopyError)"
                        TransferStatus.fail("Exported audio with a Video Editor error", detail: videoCopyError)
                    } else if alsoSendToVideo {
                        self.lastError = nil
                        self.statusMessage = "Exported \(url.lastPathComponent) and added a copy to a Video channel"
                        TransferStatus.succeed(self.statusMessage ?? "Exported audio")
                        NotificationCenter.default.post(name: .dagoMailOpenVideoEditor, object: nil)
                    } else {
                        self.lastError = nil
                        self.statusMessage = "Exported \(url.lastPathComponent)"
                        TransferStatus.succeed("Exported \(url.lastPathComponent)")
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.lastError = error.localizedDescription
                    TransferStatus.fail("Couldn’t export audio", detail: error.localizedDescription)
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    /// Keep a separate file for the Video Editor so moving the export does not break the channel.
    private static func copyExportedAudioForVideo(_ source: URL) throws -> URL {
        let folder = DagoDeskStorage.applicationSupportRoot()
            .appendingPathComponent("VideoAudio", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = source.deletingPathExtension().lastPathComponent
        var destination = folder.appendingPathComponent(source.lastPathComponent)
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(8)).m4a")
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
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
                                domain: "DagoDesk.AudioEditor",
                                code: 1,
                                userInfo: [NSLocalizedDescriptionKey: "Export failed"]
                            )
                    )
                }
            }
        }
    }

    private func rebuildPlayer() {
        let shouldResume = isPlaying
        rebuildGeneration += 1
        let generation = rebuildGeneration
        player?.pause()
        isPlaying = false
        removeTimeObserver()
        player?.replaceCurrentItem(with: nil)
        player = nil
        mixLanes = []
        guard tracks.contains(where: { !$0.clips.isEmpty }) else { return }
        Task {
            do {
                let built = try await buildComposition()
                guard generation == self.rebuildGeneration else { return }
                let item = AVPlayerItem(asset: built.composition)
                item.audioMix = makeAudioMix(lanes: built.lanes)
                let newPlayer = AVPlayer(playerItem: item)
                await MainActor.run {
                    guard generation == self.rebuildGeneration else { return }
                    self.mixLanes = built.lanes
                    self.player = newPlayer
                    self.installTimeObserver(on: newPlayer)
                    self.seek(to: min(self.playhead, self.projectDuration))
                    if shouldResume {
                        newPlayer.play()
                        self.isPlaying = true
                    }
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

    private func applyMix() {
        guard let item = player?.currentItem else { return }
        item.audioMix = makeAudioMix(lanes: mixLanes)
    }

    private func makeAudioMix(lanes: [AudioMixLane]) -> AVMutableAudioMix {
        let mix = AVMutableAudioMix()
        let anySolo = tracks.contains(where: \.isSolo)
        var inputs: [AVAudioMixInputParameters] = []
        for lane in lanes {
            guard let track = tracks.first(where: { $0.id == lane.trackID }) else { continue }
            let params = AVMutableAudioMixInputParameters()
            params.trackID = lane.compositionTrackID
            let audible: Bool
            if track.isMuted {
                audible = false
            } else if anySolo {
                audible = track.isSolo
            } else {
                audible = true
            }
            let volume = audible ? track.gain * masterGain : 0
            params.setVolume(0, at: .zero)
            let peers = track.clips.map { ($0.id, $0.timelineStart, $0.duration) }
            for clipID in lane.clipIDs {
                guard let clip = track.clips.first(where: { $0.id == clipID }) else { continue }
                let fades = Self.fadeDurations(
                    start: clip.timelineStart,
                    duration: clip.duration,
                    fadeIn: clip.fadeIn,
                    fadeOut: clip.fadeOut,
                    peers: peers,
                    id: clip.id
                )
                applyVolumeFades(
                    params,
                    start: clip.timelineStart,
                    duration: clip.duration,
                    fadeIn: fades.fadeIn,
                    fadeOut: fades.fadeOut,
                    volume: volume
                )
            }
            inputs.append(params)
        }
        mix.inputParameters = inputs
        return mix
    }

    private func applyVolumeFades(
        _ params: AVMutableAudioMixInputParameters,
        start: TimeInterval,
        duration: TimeInterval,
        fadeIn: TimeInterval,
        fadeOut: TimeInterval,
        volume: Float
    ) {
        let end = start + duration
        if fadeIn > 0.02 {
            params.setVolumeRamp(
                fromStartVolume: 0,
                toEndVolume: volume,
                timeRange: CMTimeRange(
                    start: CMTime(seconds: start, preferredTimescale: 600),
                    end: CMTime(seconds: start + fadeIn, preferredTimescale: 600)
                )
            )
        } else {
            params.setVolume(volume, at: CMTime(seconds: start, preferredTimescale: 600))
        }
        if fadeOut > 0.02 {
            params.setVolumeRamp(
                fromStartVolume: volume,
                toEndVolume: 0,
                timeRange: CMTimeRange(
                    start: CMTime(seconds: max(0, end - fadeOut), preferredTimescale: 600),
                    end: CMTime(seconds: end, preferredTimescale: 600)
                )
            )
        } else {
            params.setVolume(0, at: CMTime(seconds: end, preferredTimescale: 600))
        }
    }

    private struct AudioMixLane {
        let trackID: UUID
        let compositionTrackID: CMPersistentTrackID
        let clipIDs: [UUID]
    }

    private struct BuiltComposition {
        let composition: AVMutableComposition
        let lanes: [AudioMixLane]
    }

    private func buildComposition() async throws -> BuiltComposition {
        let composition = AVMutableComposition()
        var lanes: [AudioMixLane] = []
        var inserted = false
        for track in tracks {
            guard !track.clips.isEmpty else { continue }
            let groups = Self.compositionLanes(track.clips)
            for group in groups {
                guard let mixTrack = composition.addMutableTrack(
                    withMediaType: .audio,
                    preferredTrackID: kCMPersistentTrackID_Invalid
                ) else { continue }
                var clipIDs: [UUID] = []
                for clip in group {
                    _ = resolveAccess(for: clip)
                    let asset = AVURLAsset(url: clip.sourceURL)
                    guard let source = try await asset.loadTracks(withMediaType: .audio).first else { continue }
                    let inTime = CMTime(seconds: clip.inPoint, preferredTimescale: 600)
                    let outTime = CMTime(seconds: clip.outPoint, preferredTimescale: 600)
                    let range = CMTimeRange(start: inTime, end: outTime)
                    guard range.duration.seconds > 0 else { continue }
                    let at = CMTime(seconds: clip.timelineStart, preferredTimescale: 600)
                    try mixTrack.insertTimeRange(range, of: source, at: at)
                    clipIDs.append(clip.id)
                    inserted = true
                }
                if !clipIDs.isEmpty {
                    lanes.append(
                        AudioMixLane(trackID: track.id, compositionTrackID: mixTrack.trackID, clipIDs: clipIDs)
                    )
                }
            }
        }
        guard inserted else { throw AudioExportError.empty }
        return BuiltComposition(composition: composition, lanes: lanes)
    }

    private static func compositionLanes(_ clips: [AudioClip]) -> [[AudioClip]] {
        var lanes: [[AudioClip]] = []
        for clip in clips.sorted(by: { $0.timelineStart < $1.timelineStart }) {
            let clipEnd = clip.timelineStart + clip.duration
            if let index = lanes.firstIndex(where: { lane in
                !lane.contains { other in
                    let otherEnd = other.timelineStart + other.duration
                    return clip.timelineStart < otherEnd - 0.001 && clipEnd > other.timelineStart + 0.001
                }
            }) {
                lanes[index].append(clip)
            } else {
                lanes.append([clip])
            }
        }
        return lanes
    }

    @discardableResult
    private func resolveAccess(for clip: AudioClip) -> Bool {
        if clip.sourceURL.startAccessingSecurityScopedResource() {
            if !accessedURLs.contains(clip.sourceURL) {
                accessedURLs.append(clip.sourceURL)
            }
            return true
        }
        if let data = clip.bookmark {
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

    /// Stream absolute sample peaks for waveform drawing.
    private static func loadPeaks(url: URL, duration: TimeInterval, sampleCount: Int) async -> [Float] {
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
        _ = duration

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

                var peaks = [Float](repeating: 0, count: sampleCount)
                var sampleIndex = 0
                // Stereo float PCM is typical; bucket by running sample count and rebucket if needed.
                var collectedMaxima: [Float] = []
                collectedMaxima.reserveCapacity(sampleCount * 4)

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
                        var localMax: Float = 0
                        for i in 0..<floatCount {
                            localMax = max(localMax, abs(buffer[i]))
                            sampleIndex += 1
                            // Keep a dense envelope, then fold into the display buckets.
                            if sampleIndex % 32 == 0 {
                                collectedMaxima.append(localMax)
                                localMax = 0
                            }
                        }
                        if localMax > 0 {
                            collectedMaxima.append(localMax)
                        }
                    }
                }

                guard !collectedMaxima.isEmpty else {
                    continuation.resume(returning: placeholder)
                    return
                }
                let bucket = max(collectedMaxima.count / sampleCount, 1)
                for i in 0..<sampleCount {
                    let start = i * bucket
                    let end = min(start + bucket, collectedMaxima.count)
                    guard start < end else { continue }
                    var maxVal: Float = 0
                    for j in start..<end {
                        maxVal = max(maxVal, collectedMaxima[j])
                    }
                    peaks[i] = min(maxVal * 1.8, 1)
                }
                continuation.resume(returning: peaks)
            }
        }
    }

    var closePromptName: String { projectName }
    var closeSaveError: String? { lastError ?? statusMessage }
    var hasUnsavedChanges: Bool { isDirty }

    func prepareForClose() {
        pause()
    }

    func discardUnsavedChanges() {
        isDirty = false
        savedSnapshot = projectSnapshot()
    }

    var hasProjectContent: Bool {
        !tracks.isEmpty || projectURL != nil
    }

    func newEmptyProject() {
        loadingProject = true
        pause()
        tracks = []
        masterGain = 1
        selectedTrackID = nil
        selectedClipID = nil
        playhead = 0
        projectURL = nil
        projectName = "Untitled Project"
        statusMessage = "New audio project."
        lastError = nil
        loadingProject = false
        savedSnapshot = projectSnapshot()
        isDirty = false
        rebuildPlayer()
    }

    func save() {
        let suggested = projectFileName()
        guard let chosen = OfficeSaveFolder.shared.saveURL(fileURL: projectURL, suggestedName: suggested) else {
            guard OfficeSaveFolder.shared.chooseFolder() != nil else { return }
            save()
            return
        }
        guard let url = OfficeSaveFolder.shared.lastingSaveURL(chosen, suggestedName: suggested) else { return }
        writeProject(to: url)
    }

    func saveAs(folder: URL? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [AudioProjectFile.projectType]
        panel.nameFieldStringValue = projectFileName()
        panel.canCreateDirectories = true
        panel.message = "Save this audio project. Export still renders the mix."
        OfficeSaveFolder.shared.prepareSavePanel(panel, folder: folder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeProject(to: url)
    }

    func saveIntoFolder(_ folder: URL) {
        DocumentTabSaveDrag.shared.end()
        let destination = folder.appendingPathComponent(projectFileName())
        if projectURL == nil {
            saveAs(folder: folder)
            return
        }
        writeProject(to: destination)
    }

    func openProject(at url: URL) async -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(AudioProjectFile.self, from: data) else {
            statusMessage = "\(url.lastPathComponent) could not be opened."
            lastError = statusMessage
            return false
        }
        await apply(file)
        projectURL = url
        projectName = url.lastPathComponent
        savedSnapshot = projectSnapshot()
        isDirty = false
        statusMessage = "Opened \(url.lastPathComponent)"
        lastError = nil
        return true
    }

    private func projectFileName() -> String {
        let base = (projectName as NSString).deletingPathExtension
        let stem = base.isEmpty || base == "Untitled Project" ? "Project" : base
        return stem + "." + AudioProjectFile.projectExtension
    }

    @discardableResult
    private func writeProject(to url: URL) -> Bool {
        guard let data = encodedProject() else {
            statusMessage = "The audio project could not be saved."
            lastError = statusMessage
            return false
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            try data.write(to: url, options: .atomic)
            projectURL = url
            projectName = url.lastPathComponent
            savedSnapshot = projectSnapshot()
            isDirty = false
            statusMessage = "Saved \(url.lastPathComponent)"
            lastError = nil
            OfficeSaveFolder.shared.noteSaved(url)
            return true
        } catch {
            statusMessage = error.localizedDescription
            lastError = statusMessage
            return false
        }
    }

    private func encodedProject() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(makeProjectFile())
    }

    private func projectSnapshot() -> Data? {
        encodedProject()
    }

    private func makeProjectFile() -> AudioProjectFile {
        AudioProjectFile(
            masterGain: masterGain,
            playhead: playhead,
            tracks: tracks.map { track in
                AudioProjectFile.Track(
                    id: track.id,
                    displayName: track.displayName,
                    gain: track.gain,
                    speakerMutedGain: track.speakerMutedGain,
                    isMuted: track.isMuted,
                    isSolo: track.isSolo,
                    clips: track.clips.map { clip in
                        AudioProjectFile.Clip(
                            id: clip.id,
                            path: clip.sourceURL.path,
                            inPoint: clip.inPoint,
                            outPoint: clip.outPoint,
                            timelineStart: clip.timelineStart,
                            sourceDuration: clip.sourceDuration,
                            bookmark: clip.bookmark,
                            fadeIn: clip.fadeIn,
                            fadeOut: clip.fadeOut
                        )
                    }
                )
            }
        )
    }

    private func apply(_ file: AudioProjectFile) async {
        loadingProject = true
        pause()
        var restored: [AudioTrack] = []
        for track in file.tracks {
            var clips: [AudioClip] = []
            for clip in track.clips {
                let url = resolvedMediaURL(path: clip.path, bookmark: clip.bookmark)
                let sampleCount = min(8192, max(2048, Int(clip.sourceDuration * 80)))
                let peaks = await Self.loadPeaks(url: url, duration: clip.sourceDuration, sampleCount: sampleCount)
                var restoredClip = AudioClip(
                    id: clip.id,
                    sourceURL: url,
                    inPoint: clip.inPoint,
                    outPoint: clip.outPoint,
                    timelineStart: clip.timelineStart,
                    sourceDuration: clip.sourceDuration,
                    peaks: peaks,
                    bookmark: clip.bookmark
                )
                restoredClip.fadeIn = clip.fadeIn
                restoredClip.fadeOut = clip.fadeOut
                clips.append(restoredClip)
            }
            restored.append(
                AudioTrack(
                    id: track.id,
                    displayName: track.displayName,
                    clips: clips,
                    gain: track.gain,
                    speakerMutedGain: track.speakerMutedGain,
                    isMuted: track.isMuted,
                    isSolo: track.isSolo
                )
            )
        }
        tracks = restored
        masterGain = file.masterGain
        selectedTrackID = tracks.first?.id
        selectedClipID = tracks.first?.clips.first?.id
        playhead = min(max(0, file.playhead), projectDuration)
        refreshAudibleFlags()
        loadingProject = false
        rebuildPlayer()
    }

    private func resolvedMediaURL(path: String, bookmark: Data?) -> URL {
        if let bookmark {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                if url.startAccessingSecurityScopedResource() {
                    accessedURLs.append(url)
                }
                return url
            }
        }
        let url = URL(fileURLWithPath: path)
        if url.startAccessingSecurityScopedResource() {
            accessedURLs.append(url)
        }
        return url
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

/// Saved audio project. Media stays in its original files.
struct AudioProjectFile: Codable {
    static let projectExtension = "ddaudio"
    static let projectType = UTType(exportedAs: "com.whigumstyx.MacPopMail.audio-project", conformingTo: .data)

    var masterGain: Float
    var playhead: TimeInterval
    var tracks: [Track]

    struct Track: Codable {
        var id: UUID
        var displayName: String
        var gain: Float
        var speakerMutedGain: Float?
        var isMuted: Bool
        var isSolo: Bool
        var clips: [Clip]
    }

    struct Clip: Codable {
        var id: UUID
        var path: String
        var inPoint: TimeInterval
        var outPoint: TimeInterval
        var timelineStart: TimeInterval
        var sourceDuration: TimeInterval
        var bookmark: Data?
        var fadeIn: TimeInterval
        var fadeOut: TimeInterval
    }
}

struct AudioProjectTab: Identifiable {
    let id: UUID
    let session: AudioEditorSession
}

/// Open audio projects. Each tab keeps its own tracks.
@MainActor
final class AudioProjectStore: ObservableObject {
    private static var instance: AudioProjectStore?

    static var shared: AudioProjectStore {
        if let instance { return instance }
        let store = AudioProjectStore()
        instance = store
        return store
    }

    static var existing: AudioProjectStore? { instance }

    @Published private(set) var tabs: [AudioProjectTab]
    @Published var selectedID: UUID

    var active: AudioEditorSession {
        tabs.first(where: { $0.id == selectedID })?.session ?? tabs[0].session
    }

    private init() {
        let session = AudioEditorSession()
        let tab = AudioProjectTab(id: UUID(), session: session)
        tabs = [tab]
        selectedID = tab.id
    }

    func select(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        guard id != selectedID else { return }
        active.pause()
        selectedID = id
    }

    func addProject() {
        active.prepareForClose()
        if !active.hasProjectContent && !active.isDirty {
            active.newEmptyProject()
            objectWillChange.send()
            return
        }
        let session = AudioEditorSession()
        session.newEmptyProject()
        let tab = AudioProjectTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
    }

    func close(_ id: UUID) {
        guard let closing = tabs.first(where: { $0.id == id })?.session else { return }
        guard OfficeClosePrompt.confirmClose(closing, reveal: { select(id) }) else { return }
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        closing.pause()
        tabs.remove(at: index)
        if tabs.isEmpty {
            let session = AudioEditorSession()
            session.newEmptyProject()
            let tab = AudioProjectTab(id: UUID(), session: session)
            tabs = [tab]
            selectedID = tab.id
        } else if selectedID == id {
            selectedID = tabs[min(index, tabs.count - 1)].id
        }
    }

    func openFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            AudioProjectFile.projectType,
            .audio, .mp3, .wav, .aiff, .mpeg4Audio,
            .movie, .mpeg4Movie, .quickTimeMovie, .audiovisualContent
        ]
        panel.message = "Choose an audio project, or audio files"
        panel.prompt = "Open"
        guard panel.runModal() == .OK else { return }
        openDropped(panel.urls)
    }

    @discardableResult
    func openOrImport(_ url: URL) -> Bool {
        openDropped([url])
    }

    @discardableResult
    func openDropped(_ urls: [URL]) -> Bool {
        let projects = urls.filter { $0.pathExtension.lowercased() == AudioProjectFile.projectExtension }
        let media = urls.filter { $0.pathExtension.lowercased() != AudioProjectFile.projectExtension }
        var opened = false
        for url in projects {
            Task { opened = await openProject(url) || opened }
        }
        if !media.isEmpty {
            opened = active.importDroppedURLs(media) || opened
        }
        if !projects.isEmpty { return true }
        return opened
    }

    @discardableResult
    func openProject(_ url: URL) async -> Bool {
        if let existing = tabs.first(where: { $0.session.projectURL?.standardizedFileURL == url.standardizedFileURL }) {
            selectedID = existing.id
            return true
        }
        if !active.hasProjectContent && active.projectURL == nil {
            return await active.openProject(at: url)
        }
        let session = AudioEditorSession()
        guard await session.openProject(at: url) else { return false }
        let tab = AudioProjectTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
        return true
    }
}

/// Blue folder tabs for open audio projects.
struct AudioProjectTabBar: View {
    @ObservedObject var store: AudioProjectStore
    @ObservedObject private var active: AudioEditorSession

    init(store: AudioProjectStore) {
        self.store = store
        _active = ObservedObject(wrappedValue: store.active)
    }

    var body: some View {
        let _ = active.projectName
        let _ = active.isDirty
        DocumentTabBar(
            items: store.tabs.map { tab in
                DocumentTabItem(
                    id: tab.id,
                    title: tab.session.projectName,
                    systemImage: "waveform",
                    dirty: tab.session.isDirty
                )
            },
            selectedID: store.selectedID,
            onSelect: { store.select($0) },
            onClose: { store.close($0) },
            onAdd: { store.addProject() },
            addTitle: "Add New Project",
            saveDrag: .audio
        )
    }
}
