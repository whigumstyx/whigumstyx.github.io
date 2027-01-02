import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Audio workspace with a project tab for each open audio project.
struct AudioEditorView: View {
    @ObservedObject private var projects = AudioProjectStore.shared
    var isWorkspaceVisible: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            AudioProjectTabBar(store: projects)
            AudioEditorPane(session: projects.active, isWorkspaceVisible: isWorkspaceVisible)
                .id(projects.selectedID)
        }
    }
}

/// Built-in multi-track audio editor workspace (Audacity-inspired, native AVFoundation).
struct AudioEditorPane: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject var session: AudioEditorSession
    var isWorkspaceVisible: Bool = true
    @State private var isFileDropTargeted = false
    @State private var isBinClipDropTargeted = false
    private static let binClipDragPrefix = "dagomail-audio-bin:"
    @State private var rowFrames: [UUID: CGRect] = [:]
    @State private var dropInsertIndex: Int?
    @State private var draggingClipID: UUID?
    @State private var isDraggingClip = false
    /// 1 fits the whole timeline in the window. Larger values expand it past the window.
    @State private var timelineZoom: CGFloat = 1
    @State private var timelineScrollX: CGFloat = 0
    @State private var timelineViewportWidth: CGFloat = 1
    @State private var rangeStart: TimeInterval?
    @State private var rangeEnd: TimeInterval?
    @State private var rangeAnchor: TimeInterval?
    @State private var handPanStartScroll: CGFloat?
    @State private var timelineHovering = false
    @State private var optionZoomOut = false
    @State private var handDragging = false
    @State private var clipSnapHold: ClipEdgeSnapHold?
    @State private var audioClipDragMonitor: Any?
    @State private var audioLaneWidth: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            HSplitView {
                projectBin
                    .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        transportBar
                        Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
                        if session.tracks.isEmpty {
                            clipToolsBar
                            emptyState
                        } else {
                            trackLaneScroll
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .overlay {
                        if isBinClipDropTargeted {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(appearance.mailboxIconColor, lineWidth: 2)
                                .padding(4)
                                .allowsHitTesting(false)
                        }
                    }
                    .onDrop(
                        of: [.fileURL, .plainText, .text, .utf8PlainText],
                        isTargeted: $isBinClipDropTargeted
                    ) { providers in
                        if OfficeFilesDrag.loadFiles(providers, then: { _ = AudioProjectStore.shared.openDropped($0) }) { return true }
                        return handleBinClipTimelineDrop(providers)
                    }
                    .layoutPriority(1)
                    AudioEditorEffectsPanel(session: session)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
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
                        Label("Drop audio or video onto the bin and timeline", systemImage: "square.and.arrow.down")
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
            VideoClipToolShortcuts.setVisible(isWorkspaceVisible)
            VideoClipToolShortcuts.closeMenu = { session.clipToolMenuOpen = false }
            startAudioClipDragMonitor()
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            VideoClipToolShortcuts.setVisible(visible)
            if !visible {
                session.clipToolMenuOpen = false
            } else {
                VideoClipToolShortcuts.closeMenu = { session.clipToolMenuOpen = false }
            }
        }
        .onChange(of: session.clipToolMenuOpen) { _, open in
            if isWorkspaceVisible {
                VideoClipToolShortcuts.menuOpen = open
            }
        }
        .onChange(of: session.clipTool) { _, _ in
            session.clipToolMenuOpen = false
            handDragging = false
            refreshTimelineCursor()
        }
        .onReceive(NotificationCenter.default.publisher(for: .videoClipToolFlagsChanged)) { _ in
            optionZoomOut = NSEvent.modifierFlags.contains(.option)
            refreshTimelineCursor()
        }
        .onDisappear {
            session.pause()
            if isWorkspaceVisible {
                VideoClipToolShortcuts.setVisible(false)
                VideoClipToolShortcuts.closeMenu = nil
            }
            session.clipToolMenuOpen = false
            stopAudioClipDragMonitor()
            ClipMoveDragMemory.audio.clear()
        }
        .overlayPreferenceValue(VideoClipToolButtonAnchor.self) { anchor in
            GeometryReader { geo in
                if session.clipToolMenuOpen, let anchor {
                    let button = geo[anchor]
                    let menuWidth: CGFloat = 228
                    let menuHeight: CGFloat = 232
                    let openUp = button.maxY + 6 + menuHeight > geo.size.height - 8
                    let x = min(max(8, button.maxX - menuWidth), geo.size.width - menuWidth - 8)
                    let y = openUp ? max(8, button.minY - menuHeight - 4) : button.maxY + 4
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { session.clipToolMenuOpen = false }
                        VideoClipToolMenu(current: session.clipTool, accent: appearance.mailboxIconColor) { tool in
                            session.clipTool = tool
                            session.clipToolMenuOpen = false
                        }
                        .offset(x: x, y: y)
                    }
                }
            }
            .allowsHitTesting(session.clipToolMenuOpen)
        }
    }

    private var chromeBar: some View {
        HStack(spacing: 10) {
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

            ScrollView(.horizontal, showsIndicators: false) {
                ButtonBarItems(
                    bar: "audio.file",
                    entries: Self.audioFileEntries,
                    spacing: 0,
                    overlap: FolderTabShape.defaultFlare * 2
                ) { id in
                    audioFileButton(id)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .defaultScrollAnchor(.trailing)
        }
        .buttonStyle(OfficeFolderTabButtonStyle())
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
        ButtonBarEntry(id: "new", title: "New"),
        ButtonBarEntry(id: "open", title: "Open…"),
        ButtonBarEntry(id: "import", title: "Import…"),
        ButtonBarEntry(id: "save", title: "Save"),
        ButtonBarEntry(id: "saveAs", title: "Save As…"),
        ButtonBarEntry(id: "savePDF", title: "Save as PDF"),
        ButtonBarEntry(id: "print", title: "Print"),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF"),
        ButtonBarEntry(id: "export", title: "Export")
    ]

    private var audioHasContent: Bool {
        !session.tracks.isEmpty || !session.bin.isEmpty || session.projectURL != nil
    }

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
        case "new":
            Button("New") { AudioProjectStore.shared.addProject() }
        case "open":
            Button("Open…") { AudioProjectStore.shared.openFromPanel() }
                .help("Open an audio project, or import audio or video")
        case "import":
            Button("Import…") { session.importAudio() }
                .help("Add audio files, or the audio track from a video, to the Project Bin")
        case "save":
            Button("Save") { session.save() }
                .disabled(!audioHasContent)
        case "saveAs":
            Button("Save As…") { session.saveAs() }
                .disabled(!audioHasContent)
        case "savePDF":
            Button("Save as PDF") { session.saveAsPDF() }
                .disabled(session.tracks.isEmpty)
        case "print":
            Button("Print") { session.printPreview() }
                .disabled(session.tracks.isEmpty)
        case "printAsPDF":
            Button("Print as PDF") { session.printAsPDF() }
                .disabled(session.tracks.isEmpty)
        case "export":
            Button("Export") { session.exportAudio() }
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

    private var projectBin: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Project Bin")
                    .font(appearance.sidebarTitleFont(.audioProjectBin, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(session.bin.count)")
                    .font(appearance.sidebarListFont(.audioProjectBin, delta: -2))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()

            if session.bin.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.stack")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Import or drop audio files, then drag a bin file onto the timeline.")
                        .font(appearance.sidebarListFont(.audioProjectBin, delta: -2))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Import Media…") { session.importAudio() }
                        .buttonStyle(EmulatorBarButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                List(selection: $session.selectedBinID) {
                    ForEach(session.bin) { clip in
                        HStack(spacing: 8) {
                            Image(systemName: clip.isVideo ? "film" : "waveform")
                                .foregroundStyle(appearance.mailboxIconColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.displayName)
                                    .font(appearance.sidebarListFont(.audioProjectBin))
                                    .lineLimit(1)
                                Text(AudioEditorSession.formatTime(clip.duration))
                                    .font(appearance.sidebarListFont(.audioProjectBin, delta: -2))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .tag(clip.id)
                        .contentShape(Rectangle())
                        .sidebarRowHover()
                        .help("Drag onto the timeline, or double-click to add")
                        .onDrag {
                            makeBinClipDragProvider(clip)
                        }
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
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(session.selectedBinID == nil)

                    Spacer(minLength: 0)

                    Button(role: .destructive) {
                        if let id = session.selectedBinID {
                            session.removeFromBin(id)
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(EmulatorBarButtonStyle())
                    .disabled(session.selectedBinID == nil)
                }
                .padding(10)
            }

            SidebarColumnFontControls(appearance: appearance, column: .audioProjectBin)
        }
        .background(appearance.themeTemplate.listBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
    }

    private func makeBinClipDragProvider(_ clip: AudioBinClip) -> NSItemProvider {
        let provider = NSItemProvider()
        let payload = Self.binClipDragPrefix + clip.id.uuidString
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.plainText.identifier,
            visibility: .all
        ) { completion in
            completion(payload.data(using: .utf8), nil)
            return nil
        }
        provider.suggestedName = clip.displayName
        return provider
    }

    private func handleBinClipTimelineDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.text.identifier)
        }) else {
            return false
        }
        let type = [
            UTType.plainText.identifier,
            UTType.utf8PlainText.identifier,
            UTType.text.identifier,
        ].first { provider.hasItemConformingToTypeIdentifier($0) } ?? UTType.plainText.identifier
        provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
            let raw: String?
            if let data = item as? Data {
                raw = String(data: data, encoding: .utf8)
            } else if let text = item as? String {
                raw = text
            } else if let text = item as? NSString {
                raw = text as String
            } else {
                raw = nil
            }
            guard let raw,
                  raw.hasPrefix(Self.binClipDragPrefix),
                  let id = UUID(uuidString: String(raw.dropFirst(Self.binClipDragPrefix.count)))
            else { return }
            Task { @MainActor in
                session.addBinClipToTimeline(id)
            }
        }
        return true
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
            Text("Drag a Project Bin file here, or drop audio or a video, to add a track. A video uses its audio track only.")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Import…") { session.importAudio() }
                .buttonStyle(EmulatorBarButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var clipToolsBar: some View {
        HStack(spacing: 8) {
            Text("Timeline")
                .font(appearance.uiFontHeadline)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 0)
            clipToolControl
            Button {
                contractTimeline()
            } label: {
                Image(systemName: "minus.magnifyingglass")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(timelineZoom <= 1.001)
            .help("Contract the timeline")
            Button {
                expandTimeline()
            } label: {
                Image(systemName: "plus.magnifyingglass")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(timelineZoom >= 32)
            .help("Expand the timeline")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(appearance.themeTemplate.chromeBackground.opacity(0.55))
    }

    private var clipToolControl: some View {
        Button {
            session.clipToolMenuOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: session.clipTool.symbol)
                Text(session.clipTool.title)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .fixedSize()
        .help("Timeline clip tools (\(session.clipTool.shortcut))")
        .accessibilityLabel("Timeline clip tools, \(session.clipTool.title)")
        .anchorPreference(key: VideoClipToolButtonAnchor.self, value: .bounds) { $0 }
    }

    private var trackLaneScroll: some View {
        VStack(spacing: 0) {
            clipToolsBar
            GeometryReader { geo in
                let sidebar = AudioTrackRow.sidebarWidth
                let viewport = max(geo.size.width - sidebar, 1)
                let laneWidth = viewport * timelineZoom
                let maxScroll = max(0, laneWidth - viewport)
                VStack(spacing: 0) {
                    timeRuler(laneWidth: laneWidth, viewport: viewport, maxScroll: maxScroll)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(session.tracks) { track in
                                trackRow(track, laneWidth: laneWidth, viewport: viewport, maxScroll: maxScroll)
                                    .background(
                                        GeometryReader { rowGeo in
                                            Color.clear.preference(
                                                key: AudioRowFrameKey.self,
                                                value: [track.id: rowGeo.frame(in: .named("audioTrackList"))]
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
                .background(
                    AudioTimelineScrollCatcher(
                        onScroll: { delta in
                            guard timelineZoom > 1.001 else { return }
                            timelineScrollX = min(max(timelineScrollX + delta, 0), maxScroll)
                        },
                        onZoom: { scale, point in
                            let duration = max(session.projectDuration, 0.1)
                            let sidebar = AudioTrackRow.sidebarWidth
                            let laneX = point.x - sidebar
                            let contentX: CGFloat
                            if laneX >= 0 {
                                contentX = laneX + min(timelineScrollX, maxScroll)
                            } else {
                                contentX = CGFloat(session.playhead / duration) * laneWidth
                            }
                            zoomTimeline(
                                around: contentX,
                                scale: scale,
                                laneWidth: laneWidth,
                                viewport: viewport,
                                duration: duration,
                                maxScroll: maxScroll
                            )
                        }
                    )
                )
                .onAppear {
                    timelineViewportWidth = viewport
                    timelineScrollX = min(timelineScrollX, maxScroll)
                }
                .onChange(of: geo.size.width) { _, _ in
                    timelineViewportWidth = viewport
                    timelineScrollX = min(timelineScrollX, maxScroll)
                }
                .onChange(of: timelineZoom) { _, _ in
                    timelineScrollX = min(timelineScrollX, maxScroll)
                }
            }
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

    private func timeRuler(laneWidth: CGFloat, viewport: CGFloat, maxScroll: CGFloat) -> some View {
        let duration = max(session.projectDuration, 0.1)
        let visibleSeconds = duration / max(Double(timelineZoom), 1)
        let tickStep = max(1, Int((visibleSeconds / 12).rounded(.up)))
        return ZStack(alignment: .leading) {
            appearance.themeTemplate.chromeBackground
            HStack(spacing: 0) {
                Color.clear.frame(width: AudioTrackRow.sidebarWidth)
                ZStack(alignment: .leading) {
                    ForEach(Array(stride(from: 0, through: Int(duration.rounded(.up)), by: tickStep)), id: \.self) { second in
                        let x = CGFloat(second) / CGFloat(duration) * laneWidth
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
                    if let rangeStart, let rangeEnd {
                        rangeBand(start: rangeStart, end: rangeEnd, laneWidth: laneWidth, duration: duration, height: 22)
                    }
                    playheadLine(height: 22, laneWidth: laneWidth)
                }
                .frame(width: laneWidth, height: 22, alignment: .leading)
                .offset(x: -min(timelineScrollX, maxScroll))
                .frame(width: viewport, height: 22, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())
                .gesture(timelineLaneGesture(laneWidth: laneWidth, maxScroll: maxScroll, duration: duration, viewport: viewport))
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

    private func trackRow(_ track: AudioTrack, laneWidth: CGFloat, viewport: CGFloat, maxScroll: CGFloat) -> some View {
        AudioTrackRow(
            track: track,
            playhead: session.playhead,
            projectDuration: max(session.projectDuration, 0.1),
            laneWidth: laneWidth,
            viewportWidth: viewport,
            scrollX: min(timelineScrollX, maxScroll),
            clipTool: session.clipTool,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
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
                session.previewClipStart(clipID, start: snappedAudioStart(clipID, rawStart: start, laneWidth: laneWidth))
            },
            onMoveBegan: { clipID, start in
                let memory = ClipMoveDragMemory.audio
                if memory.clipID != clipID {
                    clipSnapHold = nil
                    memory.clear()
                    memory.clipID = clipID
                    memory.originStart = start
                    memory.mouseOriginX = NSEvent.mouseLocation.x
                }
            },
            onTrimClip: { clipID, edge, delta, original in
                session.previewClipTrim(clipID, edge: edge, delta: delta, original: original)
            },
            onSplitClip: { clipID, time in
                session.splitClip(clipID, at: time)
            },
            onLaneDrag: { value, ended in
                handleLaneTool(value, ended: ended, laneWidth: laneWidth, maxScroll: maxScroll, viewport: viewport)
            },
            onCommitClipEdit: {
                session.commitClipEdit()
                clipSnapHold = nil
            },
            onApplyFade: { clipID, payload in
                session.applyFadePayload(payload, to: clipID)
            },
            onPreviewFade: { clipID, fadeIn, duration in
                session.previewFade(clipID, fadeIn: fadeIn, duration: duration)
            },
            onDropEffectOnTrack: { payload in
                session.applyDroppedEffect(payload, toTrack: track.id)
            },
            onDropEffectOnClip: { clipID, payload in
                session.applyDroppedEffect(payload, toClip: clipID)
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

    private func playheadLine(height: CGFloat, laneWidth: CGFloat) -> some View {
        let duration = max(session.projectDuration, 0.1)
        let x = CGFloat(session.playhead / duration) * laneWidth
        return Rectangle()
            .fill(Color.red)
            .frame(width: 1.5, height: height)
            .offset(x: x)
    }

    private func rangeBand(start: TimeInterval, end: TimeInterval, laneWidth: CGFloat, duration: TimeInterval, height: CGFloat) -> some View {
        let lo = min(start, end)
        let hi = max(start, end)
        let x = CGFloat(lo / max(duration, 0.001)) * laneWidth
        let width = max(CGFloat((hi - lo) / max(duration, 0.001)) * laneWidth, 2)
        return Rectangle()
            .fill(Color.yellow.opacity(0.2))
            .overlay(Rectangle().stroke(Color.yellow.opacity(0.75), lineWidth: 1))
            .frame(width: width, height: height)
            .offset(x: x)
            .allowsHitTesting(false)
    }

    private func refreshTimelineCursor() {
        guard timelineHovering else { return }
        VideoClipToolCursor.apply(session.clipTool, optionZoomOut: optionZoomOut, dragging: handDragging)
    }

    private func snappedAudioStart(_ clipID: UUID, rawStart: TimeInterval, laneWidth: CGFloat) -> TimeInterval {
        audioLaneWidth = laneWidth
        let duration = max(session.projectDuration, 0.1)
        let pixelsPerSecond = laneWidth / CGFloat(duration)
        guard let moving = session.tracks.flatMap({ track in track.clips.map { (track.id, $0) } }).first(where: { $0.1.id == clipID }) else {
            return rawStart
        }
        let others = session.tracks.flatMap { track in
            track.clips.map { (id: $0.id, layer: track.id, start: $0.timelineStart, duration: $0.duration) }
        }
        let memory = ClipMoveDragMemory.audio
        let mouseStart: TimeInterval
        if memory.clipID == clipID, let originX = memory.mouseOriginX, pixelsPerSecond > 0 {
            clipSnapHold = memory.hold
            let delta = TimeInterval((NSEvent.mouseLocation.x - originX) / pixelsPerSecond)
            mouseStart = max(0, memory.originStart + delta)
        } else {
            mouseStart = rawStart
        }
        var hold = clipSnapHold
        let snapped = ClipEdgeSnap.snappedStart(
            rawStart: mouseStart,
            duration: moving.1.duration,
            movingID: clipID,
            movingLayer: moving.0,
            others: others,
            threshold: ClipEdgeSnap.threshold(pixelsPerSecond: pixelsPerSecond),
            release: ClipEdgeSnap.release(pixelsPerSecond: pixelsPerSecond),
            hold: &hold
        )
        clipSnapHold = hold
        if memory.clipID == clipID {
            memory.hold = hold
        }
        return snapped
    }

    private func startAudioClipDragMonitor() {
        guard audioClipDragMonitor == nil else { return }
        audioClipDragMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            if ClipMoveDragMemory.audio.clipID != nil {
                DispatchQueue.main.async {
                    finishAudioClipDragFromMouseUp()
                }
            }
            return event
        }
    }

    private func stopAudioClipDragMonitor() {
        if let audioClipDragMonitor {
            NSEvent.removeMonitor(audioClipDragMonitor)
            self.audioClipDragMonitor = nil
        }
    }

    private func finishAudioClipDragFromMouseUp() {
        guard let clipID = ClipMoveDragMemory.audio.clipID else { return }
        let rawStart = ClipMoveDragMemory.audio.originStart
        session.previewClipStart(clipID, start: snappedAudioStart(clipID, rawStart: rawStart, laneWidth: audioLaneWidth))
        session.commitClipEdit()
        clipSnapHold = nil
        ClipMoveDragMemory.audio.clear()
    }

    private func expandTimeline() {
        timelineZoom = min(32, timelineZoom * 1.5)
    }

    private func contractTimeline() {
        timelineZoom = max(1, timelineZoom / 1.5)
        if timelineZoom <= 1.001 {
            timelineZoom = 1
            timelineScrollX = 0
        }
    }

    private func timelineTime(at x: CGFloat, laneWidth: CGFloat, duration: TimeInterval) -> TimeInterval {
        let ratio = min(max(0, x / max(laneWidth, 1)), 1)
        return TimeInterval(ratio) * duration
    }

    private func timelineLaneGesture(laneWidth: CGFloat, maxScroll: CGFloat, duration: TimeInterval, viewport: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                handleLaneTool(value, ended: false, laneWidth: laneWidth, maxScroll: maxScroll, viewport: viewport, duration: duration)
            }
            .onEnded { value in
                handleLaneTool(value, ended: true, laneWidth: laneWidth, maxScroll: maxScroll, viewport: viewport, duration: duration)
            }
    }

    private func handleLaneTool(
        _ value: DragGesture.Value,
        ended: Bool,
        laneWidth: CGFloat,
        maxScroll: CGFloat,
        viewport: CGFloat,
        duration: TimeInterval? = nil
    ) {
        let duration = duration ?? max(session.projectDuration, 0.1)
        let contentX = value.location.x + min(timelineScrollX, maxScroll)
        switch session.clipTool {
        case .select, .trim, .position, .blade:
            if !ended {
                session.seek(to: timelineTime(at: contentX, laneWidth: laneWidth, duration: duration))
            }
        case .range:
            let time = timelineTime(at: contentX, laneWidth: laneWidth, duration: duration)
            if !ended {
                if rangeAnchor == nil {
                    rangeAnchor = timelineTime(at: value.startLocation.x + min(timelineScrollX, maxScroll), laneWidth: laneWidth, duration: duration)
                    rangeStart = rangeAnchor
                }
                rangeEnd = time
            } else {
                if rangeAnchor == nil {
                    rangeStart = time
                    rangeEnd = time
                }
                rangeAnchor = nil
            }
        case .hand:
            if !ended {
                if handPanStartScroll == nil {
                    handPanStartScroll = timelineScrollX
                    handDragging = true
                    refreshTimelineCursor()
                }
                let start = handPanStartScroll ?? timelineScrollX
                timelineScrollX = min(max(start - value.translation.width, 0), maxScroll)
            } else {
                handPanStartScroll = nil
                handDragging = false
                refreshTimelineCursor()
            }
        case .zoom:
            guard ended else { return }
            let moved = abs(value.translation.width) >= 3 || abs(value.translation.height) >= 3
            guard !moved else { return }
            zoomTimeline(
                around: contentX,
                scale: NSEvent.modifierFlags.contains(.option) ? (1 / 1.5) : 1.5,
                laneWidth: laneWidth,
                viewport: viewport,
                duration: duration,
                maxScroll: maxScroll
            )
        }
    }

    private func zoomTimeline(
        around contentX: CGFloat,
        scale: CGFloat,
        laneWidth: CGFloat,
        viewport: CGFloat,
        duration: TimeInterval,
        maxScroll: CGFloat
    ) {
        let oldZoom = timelineZoom
        var next = min(32, max(1, oldZoom * scale))
        if next <= 1.001 { next = 1 }
        let time = timelineTime(at: contentX, laneWidth: laneWidth, duration: duration)
        let viewportX = contentX - timelineScrollX
        timelineZoom = next
        if next <= 1.001 {
            timelineScrollX = 0
            return
        }
        let newLane = viewport * next
        let newContentX = CGFloat(time / max(duration, 0.001)) * newLane
        let newMax = max(0, newLane - viewport)
        timelineScrollX = min(max(newContentX - viewportX, 0), newMax)
        _ = maxScroll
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
    let laneWidth: CGFloat
    let viewportWidth: CGFloat
    let scrollX: CGFloat
    let clipTool: VideoClipTool
    let rangeStart: TimeInterval?
    let rangeEnd: TimeInterval?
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
    var onMoveBegan: (UUID, TimeInterval) -> Void
    var onTrimClip: (UUID, AudioClipTrimEdge, TimeInterval, AudioClip) -> Void
    var onSplitClip: (UUID, TimeInterval) -> Void
    var onLaneDrag: (DragGesture.Value, Bool) -> Void
    var onCommitClipEdit: () -> Void
    var onApplyFade: (UUID, String) -> Bool
    var onPreviewFade: (UUID, Bool, TimeInterval) -> Void
    var onDropEffectOnTrack: (String) -> Bool
    var onDropEffectOnClip: (UUID, String) -> Bool
    @State private var trackEffectTargeted = false
    @State private var clipEffectTargetedID: UUID?
    @State private var horizontalClipDrag = false
    @State private var clipDragOrigin: TimeInterval = 0
    @State private var trimDrag: (id: UUID, edge: AudioClipTrimEdge, original: AudioClip)?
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
                .frame(width: viewportWidth, alignment: .leading)
                .clipped()
        }
        .frame(height: Self.rowHeight)
        .background(
            selectedTrack
                ? appearance.mailboxIconColor.opacity(0.10)
                : appearance.themeTemplate.listBackground
        )
        .overlay {
            if trackEffectTargeted {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, lineWidth: 2)
                    .background(appearance.mailboxIconColor.opacity(0.12))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline.opacity(0.7))
                .frame(height: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelectTrack)
        .onDrop(of: [.plainText, .utf8PlainText, .text], isTargeted: $trackEffectTargeted) { providers in
            loadAudioEffectPayload(providers) { payload in
                _ = onDropEffectOnTrack(payload)
            }
        }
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
        .overlay(alignment: .topTrailing) {
            DocumentTabSaveDot(tabID: track.id, kind: .audioTrack)
                .frame(width: 14, height: 14)
                .padding(.top, 2)
                .padding(.trailing, 1)
                .help("Drag to save this track, or drop it on the Video tab")
        }
        .lineShadow(.right)
    }

    private var waveform: some View {
        GeometryReader { geo in
            let width = max(laneWidth, 1)
            let height = geo.size.height
            ZStack(alignment: .leading) {
                Color(nsColor: .controlBackgroundColor).opacity(
                    appearance.preferredColorScheme == .dark ? 0.25 : 0.65
                )

                ForEach(track.clips) { clip in
                    clipView(clip, laneWidth: width, laneHeight: height)
                }

                if clipTool.allowsFadeAndOverlap {
                    ForEach(overlapPairs()) { pair in
                        overlapWidthHandle(pair, laneWidth: width, laneHeight: height)
                    }
                }

                ForEach(splitLineXs(laneWidth: width), id: \.self) { x in
                    Rectangle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 2, height: height - 6)
                        .offset(x: x - 1)
                        .allowsHitTesting(false)
                }

                if let rangeStart, let rangeEnd {
                    let lo = min(rangeStart, rangeEnd)
                    let hi = max(rangeStart, rangeEnd)
                    Rectangle()
                        .fill(Color.yellow.opacity(0.2))
                        .overlay(Rectangle().stroke(Color.yellow.opacity(0.75), lineWidth: 1))
                        .frame(width: max(CGFloat((hi - lo) / max(projectDuration, 0.001)) * width, 2), height: height)
                        .offset(x: CGFloat(lo / max(projectDuration, 0.001)) * width)
                        .allowsHitTesting(false)
                }

                let x = CGFloat(playhead / projectDuration) * width
                Rectangle()
                    .fill(Color.red)
                    .frame(width: 1.5, height: height)
                    .offset(x: x)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: height, alignment: .leading)
            .offset(x: -scrollX)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !clipTool.clipsAcceptHits || clipTool == .blade else {
                            if clipTool.usesPlayheadScrub {
                                let contentX = value.location.x + scrollX
                                let ratio = min(max(0, contentX / width), 1)
                                onSeek(TimeInterval(ratio) * projectDuration)
                            }
                            return
                        }
                        onLaneDrag(value, false)
                    }
                    .onEnded { value in
                        guard !clipTool.clipsAcceptHits else { return }
                        onLaneDrag(value, true)
                    }
            )
            .onHover { hovering in
                if hovering {
                    VideoClipToolCursor.apply(clipTool, optionZoomOut: NSEvent.modifierFlags.contains(.option))
                } else {
                    NSCursor.arrow.set()
                }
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
        .overlay {
            if clipTool.allowsClipTrim {
                HStack(spacing: 0) {
                    clipEdgeHandle(clip, edge: .start, clipWidth: clipWidth, laneHeight: laneHeight, laneWidth: laneWidth)
                    Spacer(minLength: 0)
                    clipEdgeHandle(clip, edge: .end, clipWidth: clipWidth, laneHeight: laneHeight, laneWidth: laneWidth)
                }
            }
        }
        .offset(x: startX)
        .contentShape(Rectangle())
        .allowsHitTesting(clipTool.clipsAcceptHits)
        .overlay {
            if clipEffectTargetedID == clip.id {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, lineWidth: 3)
                    .background(appearance.mailboxIconColor.opacity(0.18))
                    .allowsHitTesting(false)
            }
        }
        .fadeOrFileDrop(
            fade: { payload in
                if AudioEffectDrag.kind(from: payload) != nil {
                    _ = onDropEffectOnClip(clip.id, payload)
                } else if payload.hasPrefix("dagomail-audio-bin:"),
                          let id = UUID(uuidString: String(payload.dropFirst("dagomail-audio-bin:".count))) {
                    AudioProjectStore.shared.active.addBinClipToTimeline(id)
                } else {
                    _ = onApplyFade(clip.id, payload)
                }
            },
            files: { _ = AudioProjectStore.shared.openDropped($0) }
        )
        .onDrop(of: [.plainText, .utf8PlainText, .text], isTargeted: Binding(
            get: { clipEffectTargetedID == clip.id },
            set: { targeted in
                if targeted {
                    clipEffectTargetedID = clip.id
                } else if clipEffectTargetedID == clip.id {
                    clipEffectTargetedID = nil
                }
            }
        )) { providers in
            loadAudioEffectPayload(providers) { payload in
                _ = onDropEffectOnClip(clip.id, payload)
            }
        }
        .gesture(
            SpatialTapGesture()
                .onEnded { event in
                    if clipTool == .blade {
                        let ratio = min(max(0, event.location.x / max(clipWidth, 1)), 1)
                        onSplitClip(clip.id, clip.timelineStart + Double(ratio) * clip.duration)
                        return
                    }
                    guard clipTool.allowsClipSelectTap else { return }
                    onSelectClip(clip.id)
                    let ratio = min(max(0, event.location.x / max(clipWidth, 1)), 1)
                    onSeek(clip.timelineStart + Double(ratio) * clip.duration)
                }
        )
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("audioTrackList"))
                .onChanged { value in
                    guard clipTool.allowsClipMove else { return }
                    let sideways = abs(value.translation.width) >= abs(value.translation.height)
                    if !horizontalClipDrag, sideways, abs(value.translation.height) < 12 {
                        horizontalClipDrag = true
                        clipDragOrigin = clip.timelineStart
                        onSelectClip(clip.id)
                        onMoveBegan(clip.id, clip.timelineStart)
                    }
                    if horizontalClipDrag || ClipMoveDragMemory.audio.clipID == clip.id {
                        horizontalClipDrag = true
                        let origin = ClipMoveDragMemory.audio.clipID == clip.id ? ClipMoveDragMemory.audio.originStart : clipDragOrigin
                        let delta = TimeInterval(value.translation.width / max(laneWidth, 1)) * projectDuration
                        onMoveClip(clip.id, max(0, origin + delta))
                    } else if abs(value.translation.height) >= 10 {
                        onClipDragChanged(clip.id, value.location.y)
                    }
                }
                .onEnded { _ in
                    guard clipTool.allowsClipMove else { return }
                    if NSEvent.pressedMouseButtons & 0x1 != 0 {
                        return
                    }
                    if horizontalClipDrag || ClipMoveDragMemory.audio.clipID == clip.id {
                        onCommitClipEdit()
                        ClipMoveDragMemory.audio.clear()
                    } else {
                        onClipDragEnded()
                    }
                    horizontalClipDrag = false
                }
        )
    }

    private func clipEdgeHandle(
        _ clip: AudioClip,
        edge: AudioClipTrimEdge,
        clipWidth: CGFloat,
        laneHeight: CGFloat,
        laneWidth: CGFloat
    ) -> some View {
        Rectangle()
            .fill(waveBlue.opacity(selectedClipID == clip.id ? 0.95 : 0.55))
            .frame(width: 8, height: max(laneHeight - 16, 16))
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if trimDrag?.id != clip.id || trimDrag?.edge != edge {
                            trimDrag = (clip.id, edge, clip)
                            onSelectClip(clip.id)
                        }
                        guard let drag = trimDrag else { return }
                        let delta = TimeInterval(value.translation.width / max(laneWidth, 1)) * projectDuration
                        onTrimClip(clip.id, edge, delta, drag.original)
                    }
                    .onEnded { _ in
                        if trimDrag != nil { onCommitClipEdit() }
                        trimDrag = nil
                    }
            )
            .help(edge == .start ? "Drag to shorten or lengthen the start" : "Drag to shorten or lengthen the end")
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
        .allowsHitTesting((fadeInWidth > 2 || fadeOutWidth > 2) && clipTool.allowsFadeAndOverlap)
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

@discardableResult
private func loadAudioEffectPayload(_ providers: [NSItemProvider], then apply: @escaping @MainActor (String) -> Void) -> Bool {
    guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
    _ = provider.loadObject(ofClass: NSString.self) { payload, _ in
        guard let payload = payload as? String, AudioEffectDrag.kind(from: payload) != nil else { return }
        Task { @MainActor in apply(payload) }
    }
    return true
}

enum AudioClipTrimEdge {
    case start
    case end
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
    var effects: [AudioEditorAppliedEffect] = []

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
    /// Project Bin file this track came from. Nil on older projects until they are opened.
    var binClipID: UUID?
    var effects: [AudioEditorAppliedEffect] = []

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
        isAudible: Bool = true,
        binClipID: UUID? = nil,
        effects: [AudioEditorAppliedEffect] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.clips = clips
        self.gain = gain
        self.speakerMutedGain = speakerMutedGain
        self.isMuted = isMuted
        self.isSolo = isSolo
        self.isAudible = isAudible
        self.binClipID = binClipID
        self.effects = effects
    }
}

/// A file sitting in the Audio Project Bin. Timeline tracks point back to this file.
struct AudioBinClip: Identifiable, Hashable {
    let id: UUID
    let url: URL
    let displayName: String
    let duration: TimeInterval
    /// True when the source is a video used for its audio track.
    let isVideo: Bool
    /// Security-scoped bookmark so sandbox can reopen the file.
    let bookmark: Data?
    var peaks: [Float]

    init(
        id: UUID = UUID(),
        url: URL,
        displayName: String,
        duration: TimeInterval,
        isVideo: Bool,
        bookmark: Data?,
        peaks: [Float] = []
    ) {
        self.id = id
        self.url = url
        self.displayName = displayName
        self.duration = duration
        self.isVideo = isVideo
        self.bookmark = bookmark
        self.peaks = peaks
    }
}

// MARK: - Session

@MainActor
final class AudioEditorSession: ObservableObject, OfficeClosableDocument {
    static var shared: AudioEditorSession { AudioProjectStore.shared.active }

    @Published private(set) var bin: [AudioBinClip] = [] {
        didSet { refreshDirty() }
    }
    @Published private(set) var tracks: [AudioTrack] = [] {
        didSet { refreshDirty() }
    }
    /// Scales every track in the mix together. 1 is the unchanged mix.
    @Published private(set) var masterGain: Float = 1 {
        didSet { refreshDirty() }
    }
    @Published var selectedBinID: UUID?
    @Published var selectedTrackID: UUID?
    @Published var selectedClipID: UUID?
    @Published var clipTool: VideoClipTool = .select
    @Published var clipToolMenuOpen = false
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
    private var effectBoxes: [CMPersistentTrackID: AudioEditorEffectBox] = [:]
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
        Task { await importURLs(panel.urls, placeOnTimeline: false) }
    }

    /// Finder / app drag-and-drop into the Audio Editor.
    /// Timeline-capable files land in the Project Bin and on the timeline together.
    @discardableResult
    func importDroppedURLs(_ urls: [URL]) -> Bool {
        let media = urls.filter(Self.isImportableAudioURL)
        guard !media.isEmpty else {
            statusMessage = "Drop audio files, or a video with an audio track"
            return false
        }
        Task { await importURLs(media, placeOnTimeline: true) }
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

    private func importURLs(_ urls: [URL], placeOnTimeline: Bool) async {
        lastError = nil
        var added = 0
        var placed = 0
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
                let isVideo = !videoTracks.isEmpty
                if isVideo {
                    strippedVideo += 1
                }
                let bookmark = try? url.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                let sampleCount = min(8192, max(2048, Int(duration * 80)))
                let peaks = await Self.loadPeaks(url: url, duration: duration, sampleCount: sampleCount)
                let clip = AudioBinClip(
                    url: url,
                    displayName: url.deletingPathExtension().lastPathComponent,
                    duration: duration,
                    isVideo: isVideo,
                    bookmark: bookmark,
                    peaks: peaks
                )
                bin.append(clip)
                selectedBinID = clip.id
                added += 1
                if placeOnTimeline {
                    placeBinClipOnTimeline(clip)
                    placed += 1
                }
            } catch {
                lastError = error.localizedDescription
                statusMessage = "Could not import \(url.lastPathComponent)"
            }
        }
        if added > 0 {
            if placed > 0 {
                if strippedVideo > 0 {
                    statusMessage = "Imported \(added) file\(added == 1 ? "" : "s") to the bin and timeline — used the audio track from \(strippedVideo) video\(strippedVideo == 1 ? "" : "s")"
                } else {
                    statusMessage = "Imported \(added) file\(added == 1 ? "" : "s") to the bin and timeline"
                }
            } else if strippedVideo > 0 {
                statusMessage = "Imported \(added) file\(added == 1 ? "" : "s") to the Project Bin — used the audio track from \(strippedVideo) video\(strippedVideo == 1 ? "" : "s")"
            } else {
                statusMessage = "Imported \(added) file\(added == 1 ? "" : "s") to the Project Bin"
            }
            lastError = nil
            if placed > 0 { rebuildPlayer() }
            if showBar { TransferStatus.succeed(statusMessage ?? "Imported audio") }
        } else if showBar {
            TransferStatus.fail("Couldn’t import audio", detail: lastError ?? statusMessage ?? "No files were added.")
        }
    }

    func removeFromBin(_ id: UUID) {
        bin.removeAll { $0.id == id }
        tracks.removeAll { $0.binClipID == id }
        if selectedBinID == id { selectedBinID = nil }
        if let selected = selectedTrackID, !tracks.contains(where: { $0.id == selected }) {
            selectedTrackID = tracks.first?.id
            selectedClipID = tracks.first?.clips.first?.id
        }
        playhead = min(playhead, projectDuration)
        refreshAudibleFlags()
        rebuildPlayer()
        statusMessage = "Removed from Project Bin"
    }

    func addSelectedBinToTimeline() {
        guard let id = selectedBinID else { return }
        addBinClipToTimeline(id)
    }

    func addBinClipToTimeline(_ binID: UUID) {
        guard let clip = bin.first(where: { $0.id == binID }) else { return }
        Task { await placeBinClipEnsuringPeaks(clip) }
    }

    private func placeBinClipEnsuringPeaks(_ clip: AudioBinClip) async {
        var ready = clip
        if ready.peaks.isEmpty {
            let sampleCount = min(8192, max(2048, Int(clip.duration * 80)))
            ready.peaks = await Self.loadPeaks(url: clip.url, duration: clip.duration, sampleCount: sampleCount)
            if let index = bin.firstIndex(where: { $0.id == clip.id }) {
                bin[index].peaks = ready.peaks
            }
        }
        placeBinClipOnTimeline(ready)
        rebuildPlayer()
    }

    /// A bin file starts at time 0 on its own track. Adding the same file again adds another track.
    @discardableResult
    private func placeBinClipOnTimeline(_ clip: AudioBinClip) -> AudioTrack {
        _ = resolveAccess(url: clip.url, bookmark: clip.bookmark)
        let audioClip = AudioClip(
            sourceURL: clip.url,
            outPoint: clip.duration,
            sourceDuration: clip.duration,
            peaks: clip.peaks,
            bookmark: clip.bookmark
        )
        let track = AudioTrack(
            displayName: clip.displayName,
            clips: [audioClip],
            binClipID: clip.id
        )
        tracks.append(track)
        refreshAudibleFlags()
        selectedTrackID = track.id
        selectedClipID = audioClip.id
        selectedBinID = clip.id
        statusMessage = "Added “\(clip.displayName)” to the timeline"
        lastError = nil
        return track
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

    func previewClipTrim(_ clipID: UUID, edge: AudioClipTrimEdge, delta: TimeInterval, original: AudioClip) {
        guard let location = clipLocation(clipID) else { return }
        let minDuration: TimeInterval = 0.1
        var clip = original
        switch edge {
        case .start:
            let earliestStart = max(0, original.timelineStart - original.inPoint)
            let latestStart = original.timelineStart + original.duration - minDuration
            let start = min(max(original.timelineStart + delta, earliestStart), latestStart)
            let shift = start - original.timelineStart
            clip.timelineStart = start
            clip.inPoint = original.inPoint + shift
        case .end:
            let minOut = original.inPoint + minDuration
            clip.outPoint = min(max(original.outPoint + delta, minOut), max(minOut, original.sourceDuration))
        }
        tracks[location.track].clips[location.clip] = clip
        clampFades(track: location.track, clip: location.clip)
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

    var canApplyEffect: Bool {
        selectedTrackID != nil || selectedClipID != nil || !tracks.isEmpty
    }

    var selectedAppliedEffects: [AudioEditorAppliedEffect] {
        if let clipID = selectedClipID, let location = clipLocation(clipID) {
            return tracks[location.track].clips[location.clip].effects
        }
        if let trackID = selectedTrackID, let track = tracks.first(where: { $0.id == trackID }) {
            return track.effects
        }
        return []
    }

    func applyEffect(_ kind: AudioEditorEffectKind) {
        if let trackID = selectedTrackID ?? tracks.first?.id {
            addEffect(kind, toTrack: trackID)
            return
        }
        statusMessage = "Select a track to apply \(kind.rawValue)"
    }

    @discardableResult
    func applyDroppedEffect(_ payload: String, toTrack trackID: UUID) -> Bool {
        guard let kind = AudioEffectDrag.kind(from: payload) else { return false }
        addEffect(kind, toTrack: trackID)
        return true
    }

    @discardableResult
    func applyDroppedEffect(_ payload: String, toClip clipID: UUID) -> Bool {
        guard let kind = AudioEffectDrag.kind(from: payload),
              let location = clipLocation(clipID) else { return false }
        addEffect(kind, toClipAt: location)
        return true
    }

    func setEffectEnabled(_ id: UUID, enabled: Bool) {
        if mutateEffect(id, { $0.isEnabled = enabled }) {
            refreshEffectsAfterChange()
            statusMessage = enabled ? "Effect on" : "Effect off"
        }
    }

    func removeEffect(_ id: UUID) {
        var removed = false
        for trackIndex in tracks.indices {
            if let index = tracks[trackIndex].effects.firstIndex(where: { $0.id == id }) {
                tracks[trackIndex].effects.remove(at: index)
                removed = true
            }
            for clipIndex in tracks[trackIndex].clips.indices {
                if let index = tracks[trackIndex].clips[clipIndex].effects.firstIndex(where: { $0.id == id }) {
                    tracks[trackIndex].clips[clipIndex].effects.remove(at: index)
                    removed = true
                }
            }
        }
        if removed {
            refreshEffectsAfterChange()
            statusMessage = "Removed effect"
        }
    }

    private func addEffect(_ kind: AudioEditorEffectKind, toTrack trackID: UUID) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        if let existing = tracks[index].effects.firstIndex(where: { $0.kind == kind }) {
            tracks[index].effects[existing].isEnabled = true
        } else {
            tracks[index].effects.append(AudioEditorAppliedEffect(kind: kind))
        }
        selectedTrackID = trackID
        refreshEffectsAfterChange()
        statusMessage = "Added \(kind.rawValue) to \(tracks[index].displayName)"
    }

    private func addEffect(_ kind: AudioEditorEffectKind, toClipAt location: (track: Int, clip: Int)) {
        if let existing = tracks[location.track].clips[location.clip].effects.firstIndex(where: { $0.kind == kind }) {
            tracks[location.track].clips[location.clip].effects[existing].isEnabled = true
        } else {
            tracks[location.track].clips[location.clip].effects.append(AudioEditorAppliedEffect(kind: kind))
        }
        selectedTrackID = tracks[location.track].id
        selectedClipID = tracks[location.track].clips[location.clip].id
        refreshEffectsAfterChange()
        statusMessage = "Added \(kind.rawValue) to the audio file"
    }

    @discardableResult
    private func mutateEffect(_ id: UUID, _ body: (inout AudioEditorAppliedEffect) -> Void) -> Bool {
        for trackIndex in tracks.indices {
            if let index = tracks[trackIndex].effects.firstIndex(where: { $0.id == id }) {
                body(&tracks[trackIndex].effects[index])
                return true
            }
            for clipIndex in tracks[trackIndex].clips.indices {
                if let index = tracks[trackIndex].clips[clipIndex].effects.firstIndex(where: { $0.id == id }) {
                    body(&tracks[trackIndex].clips[clipIndex].effects[index])
                    return true
                }
            }
        }
        return false
    }

    private func refreshEffectsAfterChange() {
        refreshEffectBoxes()
        if player == nil {
            rebuildPlayer()
        } else {
            applyMix()
        }
    }

    private func refreshEffectBoxes() {
        for lane in mixLanes {
            guard let track = tracks.first(where: { $0.id == lane.trackID }) else { continue }
            let box = effectBoxes[lane.compositionTrackID] ?? AudioEditorEffectBox()
            let windows = lane.clipIDs.compactMap { clipID -> AudioEditorClipEffectWindow? in
                guard let clip = track.clips.first(where: { $0.id == clipID }) else { return nil }
                return AudioEditorClipEffectWindow(start: clip.timelineStart, duration: clip.duration, effects: clip.effects)
            }
            box.update(trackEffects: track.effects, clipWindows: windows)
            effectBoxes[lane.compositionTrackID] = box
        }
    }

    private var hasEnabledEffects: Bool {
        tracks.contains { track in
            track.effects.contains(where: \.isEnabled)
                || track.clips.contains { $0.effects.contains(where: \.isEnabled) }
        }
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
        splitClip(clips[clipIndex].id, at: playhead, edgeMessage: "Playhead is too close to a clip edge")
    }

    func splitClip(_ clipID: UUID, at time: TimeInterval, edgeMessage: String = "Click farther from a clip edge to split") {
        guard let location = clipLocation(clipID) else { return }
        let clip = tracks[location.track].clips[location.clip]
        let local = time - clip.timelineStart
        guard local > 0.05, local < clip.duration - 0.05 else {
            statusMessage = edgeMessage
            return
        }
        let splitSource = clip.inPoint + local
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
        left.effects = clip.effects
        var right = AudioClip(
            sourceURL: clip.sourceURL,
            inPoint: splitSource,
            outPoint: clip.outPoint,
            timelineStart: clip.timelineStart + local,
            sourceDuration: clip.sourceDuration,
            peaks: clip.peaks,
            bookmark: clip.bookmark
        )
        right.fadeOut = min(clip.fadeOut, right.duration)
        right.effects = clip.effects
        tracks[location.track].clips.remove(at: location.clip)
        tracks[location.track].clips.insert(contentsOf: [left, right], at: location.clip)
        selectedClipID = right.id
        selectedTrackID = tracks[location.track].id
        rebuildPlayer()
        statusMessage = "Split at \(Self.formatTime(time))"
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
            isSolo: source.isSolo,
            binClipID: source.binClipID,
            effects: source.effects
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
                if hasEnabledEffects {
                    mixLanes = built.lanes
                    refreshEffectBoxes()
                    try await exportProcessedMix(built: built, to: url)
                } else {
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
                }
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
        effectBoxes = [:]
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
                    self.refreshEffectBoxes()
                    newPlayer.currentItem?.audioMix = self.makeAudioMix(lanes: built.lanes)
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

    /// Mix for one bounced track: clip fades and the track’s current volume, without mute, solo, or master.
    private func makeTrackAudioMix(lanes: [AudioMixLane], trackID: UUID) -> AVMutableAudioMix {
        let mix = AVMutableAudioMix()
        guard let track = tracks.first(where: { $0.id == trackID }) else { return mix }
        let volume = track.isSpeakerMuted ? 0 : track.gain
        var inputs: [AVAudioMixInputParameters] = []
        for lane in lanes where lane.trackID == trackID {
            let params = AVMutableAudioMixInputParameters()
            params.trackID = lane.compositionTrackID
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
            if let box = effectBoxes[lane.compositionTrackID], box.needsProcessing {
                AudioEditorAudioTap.attach(box, to: params)
            }
            inputs.append(params)
        }
        mix.inputParameters = inputs
        return mix
    }

    private func exportProcessedMix(built: BuiltComposition, to url: URL) async throws {
        let duration = max(built.composition.duration.seconds, projectDuration)
        let anySolo = tracks.contains(where: \.isSolo)
        var lanes: [(urlTrackID: CMPersistentTrackID, box: AudioEditorEffectBox, volumeAt: (TimeInterval) -> Float)] = []
        for lane in built.lanes {
            guard let track = tracks.first(where: { $0.id == lane.trackID }) else { continue }
            let box = effectBoxes[lane.compositionTrackID] ?? AudioEditorEffectBox()
            let audible: Bool
            if track.isMuted {
                audible = false
            } else if anySolo {
                audible = track.isSolo
            } else {
                audible = true
            }
            let volume = audible ? track.gain * masterGain : 0
            let peers = track.clips.map { ($0.id, $0.timelineStart, $0.duration) }
            let clips = lane.clipIDs.compactMap { id in track.clips.first(where: { $0.id == id }) }
            lanes.append((
                lane.compositionTrackID,
                box,
                { time in
                    var level: Float = 0
                    for clip in clips {
                        let start = clip.timelineStart
                        let end = start + clip.duration
                        guard time >= start, time < end else { continue }
                        let fades = Self.fadeDurations(
                            start: start,
                            duration: clip.duration,
                            fadeIn: clip.fadeIn,
                            fadeOut: clip.fadeOut,
                            peers: peers,
                            id: clip.id
                        )
                        var clipLevel = volume
                        let local = time - start
                        if fades.fadeIn > 0.02, local < fades.fadeIn {
                            clipLevel *= Float(max(local / fades.fadeIn, 0))
                        }
                        let remaining = clip.duration - local
                        if fades.fadeOut > 0.02, remaining < fades.fadeOut {
                            clipLevel *= Float(max(remaining / fades.fadeOut, 0))
                        }
                        level = max(level, clipLevel)
                    }
                    return level
                }
            ))
        }
        try await AudioEditorEffectExport.writeMix(
            lanes: lanes,
            asset: built.composition,
            duration: duration,
            to: url
        )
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

    private func buildComposition(onlyTrackID: UUID? = nil) async throws -> BuiltComposition {
        let composition = AVMutableComposition()
        var lanes: [AudioMixLane] = []
        var inserted = false
        for track in tracks {
            if let onlyTrackID, track.id != onlyTrackID { continue }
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
        resolveAccess(url: clip.sourceURL, bookmark: clip.bookmark)
    }

    @discardableResult
    private func resolveAccess(url: URL, bookmark: Data?) -> Bool {
        if url.startAccessingSecurityScopedResource() {
            if !accessedURLs.contains(url) {
                accessedURLs.append(url)
            }
            return true
        }
        if let data = bookmark {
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
        _ = duration
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: audioFilePeaks(url: url, sampleCount: sampleCount) ?? placeholder)
            }
        }
    }

    /// Read waveform peaks with AVAudioFile so import does not stall in AVAssetReader.
    private static func audioFilePeaks(url: URL, sampleCount: Int) -> [Float]? {
        guard sampleCount > 0, let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let total = Int(file.length)
        guard total > 0 else { return nil }
        let framesPerBucket = max(1, total / sampleCount)
        var peaks = [Float](repeating: 0, count: sampleCount)
        let chunk: AVAudioFrameCount = 4096
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }
        var frameIndex = 0
        while file.framePosition < file.length {
            do {
                try file.read(into: buffer)
            } catch {
                break
            }
            let frames = Int(buffer.frameLength)
            guard frames > 0, let channels = buffer.floatChannelData else { break }
            let channelCount = Int(format.channelCount)
            for i in 0..<frames {
                var maxVal: Float = 0
                for channel in 0..<channelCount {
                    maxVal = max(maxVal, abs(channels[channel][i]))
                }
                let bucket = min(sampleCount - 1, frameIndex / framesPerBucket)
                peaks[bucket] = max(peaks[bucket], maxVal)
                frameIndex += 1
            }
        }
        guard frameIndex > 0 else { return nil }
        for i in 0..<sampleCount {
            peaks[i] = min(peaks[i] * 1.8, 1)
        }
        return peaks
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
        !bin.isEmpty || !tracks.isEmpty || projectURL != nil
    }

    func newEmptyProject() {
        loadingProject = true
        pause()
        bin = []
        tracks = []
        masterGain = 1
        selectedBinID = nil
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

    /// Bounce this track as it currently sounds and write that file into a Files folder.
    func saveTrackIntoFolder(_ trackID: UUID, folder: URL) {
        guard let track = tracks.first(where: { $0.id == trackID }) else { return }
        let destination = folder.appendingPathComponent(Self.trackAudioFileName(track.displayName))
        statusMessage = "Saving \(track.displayName)…"
        lastError = nil
        Task {
            do {
                try await renderTrackAudio(trackID, to: destination)
                await MainActor.run {
                    self.lastError = nil
                    self.statusMessage = "Saved \(destination.lastPathComponent)."
                    NotificationCenter.default.post(name: .dagoMailOfficeFilesChanged, object: nil)
                }
            } catch {
                await MainActor.run {
                    self.lastError = error.localizedDescription
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    /// Bounce this track and put that file in the current Video Project Bin.
    func placeTrackInVideoBin(_ trackID: UUID) {
        guard let track = tracks.first(where: { $0.id == trackID }) else { return }
        statusMessage = "Adding \(track.displayName) to the Video bin…"
        lastError = nil
        Task {
            do {
                let url = try await writeTrackAudioCopy(trackID)
                let added = await VideoEditorSession.shared.addAudioFileToBin(url)
                await MainActor.run {
                    if added {
                        self.lastError = nil
                        self.statusMessage = "Added \(track.displayName) to the Video Project Bin"
                    } else {
                        self.lastError = "The Video Editor could not read that track"
                        self.statusMessage = self.lastError
                    }
                }
            } catch {
                await MainActor.run {
                    self.lastError = error.localizedDescription
                    self.statusMessage = error.localizedDescription
                }
            }
        }
    }

    private static func trackAudioFileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Audio Track" : trimmed
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = base.components(separatedBy: invalid).joined(separator: "-")
        return cleaned + ".m4a"
    }

    private func writeTrackAudioCopy(_ trackID: UUID) async throws -> URL {
        guard let track = tracks.first(where: { $0.id == trackID }) else {
            throw AudioExportError.empty
        }
        let folder = DagoDeskStorage.applicationSupportRoot()
            .appendingPathComponent("VideoAudio", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileName = Self.trackAudioFileName(track.displayName)
        let stem = (fileName as NSString).deletingPathExtension
        var destination = folder.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(8)).m4a")
        }
        try await renderTrackAudio(trackID, to: destination)
        return destination
    }

    /// Render one track with its current clips, fades, and volume.
    private func renderTrackAudio(_ trackID: UUID, to url: URL) async throws {
        let built = try await buildComposition(onlyTrackID: trackID)
        guard let export = AVAssetExportSession(
            asset: built.composition,
            presetName: AVAssetExportPresetAppleM4A
        ) else {
            throw AudioExportError.sessionUnavailable
        }
        export.outputURL = url
        export.outputFileType = .m4a
        export.audioMix = makeTrackAudioMix(lanes: built.lanes, trackID: trackID)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try await Self.runExport(export)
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

    func saveAsPDF() {
        writeProjectViewPDF(panelMessage: "Save this audio project view as a PDF")
    }

    func printAsPDF() {
        writeProjectViewPDF(panelMessage: "Print this audio project view as a PDF")
    }

    func printPreview() {
        guard let image = projectViewImage() else {
            statusMessage = "The audio project view could not be printed."
            lastError = statusMessage
            return
        }
        let view = NSImageView(frame: NSRect(origin: .zero, size: image.size))
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        let operation = NSPrintOperation(view: view)
        operation.jobTitle = projectName
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }

    private func writeProjectViewPDF(panelMessage: String) {
        let suggested = ((projectName as NSString).deletingPathExtension) + ".pdf"
        guard let image = projectViewImage(), let data = Self.pdfData(from: image) else {
            statusMessage = "The audio project view could not be saved as a PDF."
            lastError = statusMessage
            return
        }
        OfficePDFExport.saveAndOpen(suggestedName: suggested, message: panelMessage) { url in
            let wrote = (try? data.write(to: url, options: .atomic)) != nil
            statusMessage = wrote ? "Saved \(url.lastPathComponent)" : "Could not save \(url.lastPathComponent)"
            lastError = wrote ? nil : statusMessage
            return wrote
        }
    }

    /// Renders the current tracks and waveforms as a printable project view.
    private func projectViewImage() -> NSImage? {
        guard !tracks.isEmpty else { return nil }
        let width: CGFloat = 960
        let nameWidth: CGFloat = 148
        let rowHeight: CGFloat = 84
        let headerHeight: CGFloat = 40
        let height = headerHeight + CGFloat(tracks.count) * rowHeight
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath.fill(NSRect(x: 0, y: 0, width: width, height: height))

        let title = projectName as NSString
        title.draw(
            at: NSPoint(x: 16, y: height - 28),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
                .foregroundColor: NSColor.black
            ]
        )

        let duration = max(projectDuration, 0.001)
        let laneWidth = width - nameWidth - 24
        for (index, track) in tracks.enumerated() {
            let rowTop = height - headerHeight - CGFloat(index) * rowHeight
            let rowRect = NSRect(x: 12, y: rowTop - rowHeight + 6, width: width - 24, height: rowHeight - 10)
            NSColor(calibratedWhite: 0.94, alpha: 1).setFill()
            NSBezierPath(roundedRect: rowRect, xRadius: 6, yRadius: 6).fill()

            (track.displayName as NSString).draw(
                in: NSRect(x: 20, y: rowRect.midY - 8, width: nameWidth - 16, height: 18),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: NSColor.black
                ]
            )

            let waveOriginX = 12 + nameWidth
            let midY = rowRect.midY
            let maxAmp = rowRect.height * 0.38
            NSColor(calibratedRed: 0.12, green: 0.45, blue: 0.92, alpha: 1).setStroke()
            for clip in track.clips {
                let peaks = clip.displayPeaks
                guard !peaks.isEmpty, clip.duration > 0 else { continue }
                let clipX = waveOriginX + CGFloat(clip.timelineStart / duration) * laneWidth
                let clipW = max(CGFloat(clip.duration / duration) * laneWidth, 1)
                let path = NSBezierPath()
                path.lineWidth = 1
                let last = max(peaks.count - 1, 1)
                for (peakIndex, peak) in peaks.enumerated() {
                    let x = clipX + clipW * CGFloat(peakIndex) / CGFloat(last)
                    let amp = CGFloat(min(max(peak, 0), 1)) * maxAmp
                    path.move(to: NSPoint(x: x, y: midY - amp))
                    path.line(to: NSPoint(x: x, y: midY + amp))
                }
                path.stroke()
            }
        }
        image.unlockFocus()
        return image
    }

    private static func pdfData(from image: NSImage) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let out = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        guard let consumer = CGDataConsumer(data: out as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        context.draw(cgImage, in: box)
        context.endPDFPage()
        context.closePDF()
        return out.length > 0 ? out as Data : nil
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
            bin: bin.map {
                AudioProjectFile.BinClip(
                    id: $0.id,
                    path: $0.url.path,
                    displayName: $0.displayName,
                    duration: $0.duration,
                    isVideo: $0.isVideo,
                    bookmark: $0.bookmark
                )
            },
            tracks: tracks.map { track in
                AudioProjectFile.Track(
                    id: track.id,
                    displayName: track.displayName,
                    gain: track.gain,
                    speakerMutedGain: track.speakerMutedGain,
                    isMuted: track.isMuted,
                    isSolo: track.isSolo,
                    binClipID: track.binClipID,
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
                            fadeOut: clip.fadeOut,
                            effects: clip.effects
                        )
                    },
                    effects: track.effects
                )
            }
        )
    }

    private func apply(_ file: AudioProjectFile) async {
        loadingProject = true
        pause()
        var restoredBin: [AudioBinClip] = (file.bin ?? []).map { clip in
            let url = resolvedMediaURL(path: clip.path, bookmark: clip.bookmark)
            return AudioBinClip(
                id: clip.id,
                url: url,
                displayName: clip.displayName,
                duration: clip.duration,
                isVideo: clip.isVideo,
                bookmark: clip.bookmark
            )
        }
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
                restoredClip.effects = clip.effects ?? []
                clips.append(restoredClip)
            }
            var binClipID = track.binClipID
            if binClipID == nil || !restoredBin.contains(where: { $0.id == binClipID }) {
                if let first = clips.first {
                    if let existing = restoredBin.first(where: { $0.url.path == first.sourceURL.path }) {
                        binClipID = existing.id
                    } else {
                        let item = AudioBinClip(
                            url: first.sourceURL,
                            displayName: track.displayName,
                            duration: first.sourceDuration,
                            isVideo: false,
                            bookmark: first.bookmark,
                            peaks: first.peaks
                        )
                        restoredBin.append(item)
                        binClipID = item.id
                    }
                }
            } else if let binClipID, let index = restoredBin.firstIndex(where: { $0.id == binClipID }),
                      restoredBin[index].peaks.isEmpty, let first = clips.first {
                restoredBin[index].peaks = first.peaks
            }
            restored.append(
                AudioTrack(
                    id: track.id,
                    displayName: track.displayName,
                    clips: clips,
                    gain: track.gain,
                    speakerMutedGain: track.speakerMutedGain,
                    isMuted: track.isMuted,
                    isSolo: track.isSolo,
                    binClipID: binClipID,
                    effects: track.effects ?? []
                )
            )
        }
        bin = restoredBin
        tracks = restored
        masterGain = file.masterGain
        selectedBinID = bin.first?.id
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

/// Horizontal trackpad swipes pan an audio timeline that extends past its window.
/// Vertical wheel or trackpad scroll, and a pinch, zoom the timeline.
private struct AudioTimelineScrollCatcher: NSViewRepresentable {
    var onScroll: (CGFloat) -> Void
    var onZoom: (CGFloat, CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onScroll = onScroll
        view.onZoom = onZoom
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onScroll = onScroll
        nsView.onZoom = onZoom
    }

    static func dismantleNSView(_ nsView: CatcherView, coordinator: ()) {
        nsView.removeMonitor()
    }

    final class CatcherView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        var onZoom: ((CGFloat, CGPoint) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                removeMonitor()
            } else {
                installMonitor()
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] event in
                guard let self, self.window != nil, !self.isHiddenOrHasHiddenAncestor else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                if event.type == .magnify {
                    let magnification = event.magnification
                    guard abs(magnification) > 0.0001 else { return event }
                    self.onZoom?(max(0.5, 1 + magnification), point)
                    return nil
                }
                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                if abs(dx) > abs(dy), abs(dx) > 0.1 {
                    self.onScroll?(-dx)
                    return nil
                }
                guard abs(dy) > 0.1 else { return event }
                let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
                let scale = pow(1.01, dy * unit)
                self.onZoom?(scale, point)
                return nil
            }
        }

        deinit {
            removeMonitor()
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

/// Saved audio project. Media stays in its original files.
struct AudioProjectFile: Codable {
    static let projectExtension = "ddaudio"
    static let projectType = UTType(exportedAs: "com.whigumstyx.MacPopMail.audio-project", conformingTo: .data)

    var masterGain: Float
    var playhead: TimeInterval
    /// Missing on projects saved before the Audio Project Bin existed.
    var bin: [BinClip]?
    var tracks: [Track]

    struct BinClip: Codable {
        var id: UUID
        var path: String
        var displayName: String
        var duration: TimeInterval
        var isVideo: Bool
        var bookmark: Data?
    }

    struct Track: Codable {
        var id: UUID
        var displayName: String
        var gain: Float
        var speakerMutedGain: Float?
        var isMuted: Bool
        var isSolo: Bool
        var binClipID: UUID?
        var clips: [Clip]
        var effects: [AudioEditorAppliedEffect]?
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
        var effects: [AudioEditorAppliedEffect]?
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

    func session(containingTrack trackID: UUID) -> AudioEditorSession? {
        if active.tracks.contains(where: { $0.id == trackID }) { return active }
        return tabs.first(where: { $0.session.tracks.contains(where: { $0.id == trackID }) })?.session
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

    /// Opens a new empty project tab. The current project stays open.
    func addProject() {
        active.prepareForClose()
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
        panel.message = "Choose an audio project, or audio and video files"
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
        let _ = active.projectURL
        DocumentTabBar(
            items: store.tabs.map { tab in
                DocumentTabItem(
                    id: tab.id,
                    title: tab.session.projectName,
                    systemImage: "waveform",
                    dirty: tab.session.isDirty,
                    saved: tab.session.projectURL != nil && !tab.session.isDirty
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
