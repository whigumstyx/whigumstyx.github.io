import AppKit
import AVFoundation
import AVKit
import CoreVideo
import SwiftUI
import UniformTypeIdentifiers

/// Video workspace with a project tab for each open video project.
struct VideoEditorView: View {
    @ObservedObject private var projects = VideoProjectStore.shared
    var isWorkspaceVisible: Bool = true

    var body: some View {
        VStack(spacing: 0) {
            VideoProjectTabBar(store: projects)
            VideoEditorPane(session: projects.active, isWorkspaceVisible: isWorkspaceVisible)
                .id(projects.selectedID)
        }
    }
}

/// Built-in timeline video editor workspace (Kdenlive-inspired, native AVFoundation).
struct VideoEditorPane: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject var session: VideoEditorSession
    var isWorkspaceVisible: Bool = true
    @State private var isFileDropTargeted = false
    @State private var isBinClipDropTargeted = false
    private static let binClipDragPrefix = "dagomail-video-bin:"
    @State private var channelResizeBases: [UUID: CGFloat] = [:]
    @State private var clipEdit: TimelineClipEdit?
    @State private var clipChannelDrop: ClipChannelDrop?
    @State private var frozenTimelineDuration: TimeInterval?
    /// 1 fits the whole timeline in the window. Larger values expand it past the window.
    @State private var timelineZoom: CGFloat = 1
    @State private var timelineScrollX: CGFloat = 0
    @State private var timelineViewportWidth: CGFloat = 1
    @State private var playheadDragActive = false
    @State private var playheadDragViewportX: CGFloat = 0
    @State private var playheadEdgeDirection: CGFloat = 0
    @State private var fadeHandleDrag: FadeHandleDrag?
    @State private var overlapDrag: OverlapDrag?
    @State private var dissolveLengthDrag: DissolveLengthDrag?
    @State private var effectDropClipID: UUID?
    @State private var effectDropCutID: String?
    @State private var effectDropBinID: UUID?
    @State private var isPreviewEffectDropTargeted = false
    @State private var timelineRangeStart: TimeInterval?
    @State private var timelineRangeEnd: TimeInterval?
    @State private var rangeDragAnchor: TimeInterval?
    @State private var handPanStartScroll: CGFloat?
    @State private var timelineHovering = false
    @State private var optionZoomOut = false
    @State private var handDragging = false
    @State private var clipSnapHold: ClipEdgeSnapHold?
    @State private var clipDragMouseOriginX: CGFloat?
    @State private var clipDragFinishMonitor: Any?
    @State private var lastTimelineLabelWidth: CGFloat = 168
    @State private var lastTimelineTrackWidth: CGFloat = 1
    @State private var lastTimelinePixelsPerSecond: CGFloat = 1
    @State private var lastTimelineMaxScroll: CGFloat = 0
    @State private var previewEffectTargeted = false
    @State private var binEffectTarget: UUID?
    @State private var clipEffectTarget: UUID?

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            HStack(spacing: 0) {
                HSplitView {
                    VStack(spacing: 0) {
                        projectBin
                            .frame(minHeight: 120, idealHeight: 168, maxHeight: 220)
                        Divider().overlay(appearance.themeTemplate.hairline)
                        VideoTitleGeneratorBrowser(session: session)
                            .frame(minHeight: 240)
                    }
                    .frame(minWidth: 188, idealWidth: 220, maxWidth: 280)
                    VStack(spacing: 0) {
                        previewPane
                            .frame(minHeight: 180)
                        Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
                        transportBar
                        Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
                        timelinePane
                            .frame(minHeight: 220)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .innerLineShadow(.right, inset: 0)
                    .layoutPriority(1)
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

                VideoInspectorPanel(session: session)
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
                        Label("Drop video or audio onto the bin and timeline", systemImage: "square.and.arrow.down")
                            .font(appearance.uiFontHeadline)
                            .padding(12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            VideoProjectStore.shared.openDropped(urls)
        } isTargeted: { targeted in
            isFileDropTargeted = targeted
        }
        .onAppear {
            session.editorWasShown = true
            VideoClipToolShortcuts.setVisible(isWorkspaceVisible)
            VideoClipToolShortcuts.closeMenu = { session.clipToolMenuOpen = false }
            startClipDragFinishMonitor()
        }
        .onChange(of: isWorkspaceVisible) { _, visible in
            VideoClipToolShortcuts.setVisible(visible)
            if !visible {
                session.clipToolMenuOpen = false
            }
        }
        .onChange(of: session.clipToolMenuOpen) { _, open in
            VideoClipToolShortcuts.menuOpen = open
        }
        .onChange(of: session.clipTool) { _, _ in
            clipEdit = nil
            clipChannelDrop = nil
            frozenTimelineDuration = nil
            ClipMoveDragMemory.video.clear()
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
            VideoClipToolShortcuts.setVisible(false)
            VideoClipToolShortcuts.closeMenu = nil
            session.clipToolMenuOpen = false
            stopClipDragFinishMonitor()
            ClipMoveDragMemory.video.clear()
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
            Image(systemName: "film")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text(session.projectName)
                .font(appearance.uiFontHeadline)
                .lineLimit(1)

            Text("Built-in")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)

            if session.isDirty {
                Text("Edited")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
            }

            if let status = session.statusMessage {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(session.lastError == nil ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Color.red))
                    .lineLimit(1)
                    .help(status)
            }

            fadeEffectChip(title: "Fade In", payload: FadeDrag.fadeIn)
            fadeEffectChip(title: "Fade Out", payload: FadeDrag.fadeOut)
            fadeEffectChip(title: "Cross Dissolve", payload: TransitionDrag.crossDissolve)
            titleTextFields

            ScrollView(.horizontal, showsIndicators: false) {
                ButtonBarItems(
                    bar: "video.file",
                    entries: Self.videoFileEntries,
                    spacing: 0,
                    overlap: FolderTabShape.defaultFlare * 2
                ) { id in
                    videoFileButton(id)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
            .defaultScrollAnchor(.trailing)
        }
        .buttonStyle(OfficeFolderTabButtonStyle())
        .customizableButtonBar("video.file", title: "Video File Buttons", entries: Self.videoFileEntries)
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

    private var projectBin: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Project Bin")
                    .font(appearance.sidebarTitleFont(.videoProjectBin, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(session.bin.count)")
                    .font(appearance.sidebarListFont(.videoProjectBin, delta: -2))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().overlay(appearance.themeTemplate.hairline).lineShadow()

            if session.bin.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("Import or drop video/audio files, then drag a bin file onto the timeline.")
                        .font(appearance.sidebarListFont(.videoProjectBin, delta: -2))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Import Media…") { session.importMedia() }
                        .buttonStyle(EmulatorBarButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                List(selection: $session.selectedBinID) {
                    ForEach(session.bin) { clip in
                        HStack(spacing: 8) {
                            Image(systemName: clip.generated == nil ? (clip.isStillImage ? "photo" : (clip.isAudioOnly ? "waveform" : "film")) : (clip.generated?.isTitle == true ? "textformat" : "circle.circle"))
                                .foregroundStyle(appearance.mailboxIconColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clip.displayName)
                                    .font(appearance.sidebarListFont(.videoProjectBin))
                                    .lineLimit(1)
                                Text(clip.isStillImage ? "PNG" : VideoEditorSession.formatTime(clip.duration))
                                    .font(appearance.sidebarListFont(.videoProjectBin, delta: -2))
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
                        .overlay {
                            if effectDropBinID == clip.id || binEffectTarget == clip.id {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(appearance.mailboxIconColor, lineWidth: 2)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(appearance.mailboxIconColor.opacity(0.16))
                                    )
                                    .allowsHitTesting(false)
                            }
                        }
                        .onDrop(
                            of: [.plainText, .utf8PlainText, .text],
                            isTargeted: binDropTargetBinding(clip.id)
                        ) { providers in
                            let generated = handleGeneratedDrop(providers, ontoBinFile: clip.id)
                            let effect = handleEffectDrop(providers) { payload in
                                _ = session.applyTransitionPayload(payload, toBinClip: clip.id)
                            }
                            let videoEffect = loadVideoEffectPayload(providers) { payload in
                                session.applyEffectPayload(payload, toBin: clip.id)
                            }
                            return generated || effect || videoEffect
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

            SidebarColumnFontControls(appearance: appearance, column: .videoProjectBin)
        }
        .background(appearance.themeTemplate.listBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
    }

    private var previewPane: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                appearance.themeTemplate.readerBackground
                if session.timeline.isEmpty {
                    previewPlaceholder("Preview")
                } else if session.channelPlayers.isEmpty && session.player == nil && !session.hasGeneratedClips {
                    previewPlaceholder("Building preview…")
                } else {
                    // First channel is the base layer; later channels stack on top.
                    // An inactive channel stays visible at 50% opacity instead of hiding.
                    ForEach(session.channelOrder, id: \.self) { channelID in
                        let active = session.selectedChannelID == nil || session.selectedChannelID == channelID
                        if let image = session.generatedPreviewImage(for: channelID) {
                            GeneratedChannelLayer(
                                channelID: channelID,
                                image: image,
                                canvas: geo.size,
                                layout: session.layout(for: channelID),
                                effects: session.previewEffects(for: channelID),
                                selected: session.selectedChannelID == channelID,
                                accent: appearance.mailboxIconColor,
                                onSelect: { session.selectChannel(channelID) },
                                onChange: { session.updateLayout($0) }
                            )
                            .opacity(active ? 1 : 0.5)
                        } else if let player = session.channelPlayers[channelID] {
                            PreviewChannelLayer(
                                channelID: channelID,
                                player: player,
                                canvas: geo.size,
                                layout: session.layout(for: channelID),
                                effects: session.previewEffects(for: channelID),
                                selected: session.selectedChannelID == channelID,
                                accent: appearance.mailboxIconColor,
                                onSelect: { session.selectChannel(channelID) },
                                onChange: { session.updateLayout($0) },
                                onMaskChange: { center, size in
                                    session.updateSelectedShapeMask(center: center, size: size)
                                },
                                onMaskPoint: { index, point in
                                    session.moveShapeMaskPoint(index, to: point)
                                }
                            )
                            .opacity(active ? 1 : 0.5)
                        }
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .overlay {
                if previewEffectTargeted {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(appearance.mailboxIconColor, lineWidth: 3)
                        .padding(4)
                }
            }
            .onDrop(of: [.plainText, .utf8PlainText, .text], isTargeted: $previewEffectTargeted) { providers in
                loadVideoEffectPayload(providers) { payload in
                    session.applyEffectPayloadToPreview(payload)
                }
            }
        }
        .clipShape(Rectangle())
        .overlay {
            if isPreviewEffectDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, lineWidth: 3)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(appearance.mailboxIconColor.opacity(0.12))
                    )
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: [.fileURL, .plainText, .utf8PlainText, .text],
            isTargeted: $isPreviewEffectDropTargeted
        ) { providers in
            if OfficeFilesDrag.loadFiles(providers, then: { _ = VideoProjectStore.shared.openDropped($0) }) { return true }
            let generated = handleGeneratedDrop(providers, ontoBinFile: nil)
            let effect = handleEffectDrop(providers) { payload in
                _ = session.applyTransitionPayload(payload, toPreview: true)
            }
            let videoEffect = loadVideoEffectPayload(providers) { payload in
                session.applyEffectPayloadToPreview(payload)
            }
            return generated || effect || videoEffect
        }
    }

    private func loadVideoEffectPayload(_ providers: [NSItemProvider], then handle: @escaping @MainActor (String) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { payload, _ in
            guard let payload = payload as? String, VideoEffectDrag.parse(payload) != nil else { return }
            Task { @MainActor in handle(payload) }
        }
        return true
    }

    private func previewPlaceholder(_ title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "play.rectangle")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private static let videoFileEntries = [
        ButtonBarEntry(id: "new", title: "New"),
        ButtonBarEntry(id: "open", title: "Open…"),
        ButtonBarEntry(id: "save", title: "Save"),
        ButtonBarEntry(id: "saveAs", title: "Save As…"),
        ButtonBarEntry(id: "savePDF", title: "Save as PDF"),
        ButtonBarEntry(id: "print", title: "Print"),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF"),
        ButtonBarEntry(id: "export", title: "Export")
    ]

    private static let videoTransportEntries = [
        ButtonBarEntry(id: "start", title: "Go to start"),
        ButtonBarEntry(id: "play", title: "Play"),
        ButtonBarEntry(id: "end", title: "Go to end")
    ]

    private static let videoEditEntries = [
        ButtonBarEntry(id: "split", title: "Split"),
        ButtonBarEntry(id: "delete", title: "Delete"),
        ButtonBarEntry(id: "up", title: "Move channel up"),
        ButtonBarEntry(id: "down", title: "Move channel down")
    ]

    private var videoHasContent: Bool {
        !session.bin.isEmpty || !session.timeline.isEmpty || session.projectURL != nil
    }

    @ViewBuilder
    private func videoFileButton(_ id: String) -> some View {
        switch id {
        case "new":
            Button("New") { VideoProjectStore.shared.addProject() }
        case "open":
            Button("Open…") { VideoProjectStore.shared.openFromPanel() }
                .help("Open a video project, or import video or audio")
        case "save":
            Button("Save") { session.save() }
                .disabled(!videoHasContent)
        case "saveAs":
            Button("Save As…") { session.saveAs() }
                .disabled(!videoHasContent)
        case "savePDF":
            Button("Save as PDF") { session.saveAsPDF() }
                .disabled(session.timeline.isEmpty)
        case "print":
            Button("Print") { session.printPreview() }
                .disabled(session.timeline.isEmpty)
        case "printAsPDF":
            Button("Print as PDF") { session.printAsPDF() }
                .disabled(session.timeline.isEmpty)
        case "export":
            Button("Export") { session.exportMovie() }
                .disabled(session.timeline.isEmpty || session.isExporting)
                .help("Render the timeline to a movie file")
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func videoTransportButton(_ id: String) -> some View {
        switch id {
        case "start":
            Button { session.seekToStart() } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Go to start")
        case "play":
            Button { session.togglePlay() } label: {
                Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .semibold))
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.timeline.isEmpty)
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
    private func videoEditButton(_ id: String) -> some View {
        switch id {
        case "split":
            Button { session.splitAtPlayhead() } label: {
                Label("Split", systemImage: "scissors")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.timeline.isEmpty)
            .help("Split the clip under the playhead")
        case "delete":
            Button { session.deleteSelectedTimelineClip() } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.selectedTimelineID == nil)
            .help("Remove the selected timeline clip")
        case "up":
            Button { session.moveSelectedTimelineClip(by: -1) } label: {
                Image(systemName: "arrow.up")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.selectedTimelineID == nil)
            .help("Move this channel up")
        case "down":
            Button { session.moveSelectedTimelineClip(by: 1) } label: {
                Image(systemName: "arrow.down")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(session.selectedTimelineID == nil)
            .help("Move this channel down")
        default:
            EmptyView()
        }
    }

    private var transportBar: some View {
        WrappingBarLayout(spacing: 16) {
            ButtonBarItems(bar: "video.transport", entries: Self.videoTransportEntries, spacing: 16, wraps: true) { id in
                videoTransportButton(id)
            }

            HStack(spacing: 16) {
                EditorDigitalTimeText(text: VideoEditorSession.formatTime(session.playhead))

                EditorDigitalTimeText(text: "/", color: .secondary)

                EditorDigitalTimeText(
                    text: VideoEditorSession.formatTime(session.timelineDuration),
                    color: .secondary
                )
            }

            WrappingBarGap()

            ButtonBarItems(bar: "video.edit", entries: Self.videoEditEntries, spacing: 16, wraps: true) { id in
                videoEditButton(id)
            }
            .customizableButtonBar("video.edit", title: "Video Edit Buttons", entries: Self.videoEditEntries)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("video.transport", title: "Video Playback Buttons", entries: Self.videoTransportEntries)
    }

    private var timelinePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Timeline")
                    .font(appearance.uiFontHeadline)
                    .lineLimit(1)
                    .fixedSize()
                Picker("Font", selection: $appearance.timelineFontName) {
                    ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .frame(minWidth: 60, idealWidth: 148, maxWidth: 148)
                .help("Timeline font")

                Picker("Size", selection: $appearance.timelineFontSize) {
                    ForEach(AppearanceSettings.timelineSizes, id: \.self) { size in
                        Text("\(Int(size))").tag(size)
                    }
                }
                .labelsHidden()
                .frame(width: 64)
                .help("Timeline font size")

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

                Text(session.channelOrder.isEmpty ? "No channels" : "\(session.channelOrder.count) channel\(session.channelOrder.count == 1 ? "" : "s")")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .zIndex(session.clipToolMenuOpen ? 4 : 0)

            GeometryReader { geo in
                let labelWidth = max(168, CGFloat(appearance.timelineFontSize) * 12)
                let viewportTrackWidth = max(geo.size.width - labelWidth - 24, 1)
                let duration = max(frozenTimelineDuration ?? session.timelineDuration, 0.001)
                let trackWidth = viewportTrackWidth * timelineZoom
                let pixelsPerSecond = trackWidth / duration
                let contentWidth = labelWidth + 24 + trackWidth
                let maxScroll = max(0, contentWidth - geo.size.width)
                let rowsHeight = session.channelOrder.reduce(CGFloat(0)) { partial, channelID in
                    partial + session.rowHeight(for: channelID) + 10
                }
                let visibleSeconds = duration / max(Double(timelineZoom), 1)
                let tickStep = max(1, Int((visibleSeconds / 12).rounded(.up)))
                let tickSeconds = Array(stride(from: 0, through: Int(duration.rounded(.up)), by: tickStep))

                ScrollView(.vertical) {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))

                        ForEach(tickSeconds, id: \.self) { second in
                            let x = CGFloat(second) * pixelsPerSecond
                            Path { path in
                                path.move(to: CGPoint(x: x, y: 0))
                                path.addLine(to: CGPoint(x: x, y: 10))
                            }
                            .stroke(appearance.themeTemplate.hairline.opacity(0.8), lineWidth: 1)
                            .offset(x: labelWidth + 12, y: 4)

                            Text("\(second)s")
                                .font(appearance.timelineCaptionFont.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .offset(x: labelWidth + 14 + x, y: 12)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            if session.channelOrder.isEmpty {
                                Text("Drag a Project Bin file here, or drop a video or audio file, to add a channel")
                                    .font(appearance.font(named: appearance.timelineFontName, size: 14))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 12)
                                    .padding(.top, 32)
                            } else {
                                ForEach(Array(session.channelOrder.enumerated()), id: \.element) { index, channelID in
                                    if clipChannelDrop == .insert(index) {
                                        channelInsertLine
                                    }
                                    timelineChannelRow(
                                        channelID: channelID,
                                        index: index,
                                        labelWidth: labelWidth,
                                        pixelsPerSecond: pixelsPerSecond,
                                        rowHeight: session.rowHeight(for: channelID)
                                    )
                                }
                                if clipChannelDrop == .insert(session.channelOrder.count) {
                                    channelInsertLine
                                }
                            }
                        }
                        .padding(.top, 28)
                        .padding(.bottom, 10)
                        .padding(.horizontal, 8)

                        if let rangeStart = timelineRangeStart, let rangeEnd = timelineRangeEnd {
                            let lo = min(rangeStart, rangeEnd)
                            let hi = max(rangeStart, rangeEnd)
                            Rectangle()
                                .fill(Color.yellow.opacity(0.2))
                                .overlay(
                                    Rectangle()
                                        .stroke(Color.yellow.opacity(0.75), lineWidth: 1)
                                )
                                .frame(width: max(CGFloat(hi - lo) * pixelsPerSecond, 2))
                                .frame(maxHeight: .infinity)
                                .offset(x: labelWidth + 12 + CGFloat(lo) * pixelsPerSecond)
                                .allowsHitTesting(false)
                        }

                        Rectangle()
                            .fill(Color.red.opacity(0.9))
                            .frame(width: 2)
                            .frame(maxHeight: .infinity)
                            .offset(x: labelWidth + 12 + CGFloat(session.playhead) * pixelsPerSecond)
                            .allowsHitTesting(false)
                    }
                    .frame(width: contentWidth, alignment: .leading)
                    .frame(minHeight: max(geo.size.height, 28 + max(rowsHeight, 64) + 16))
                    .contentShape(Rectangle())
                    .gesture(
                        timelineToolGesture(
                            labelWidth: labelWidth,
                            trackWidth: trackWidth,
                            pixelsPerSecond: pixelsPerSecond,
                            maxScroll: maxScroll,
                            viewportWidth: geo.size.width
                        )
                    )
                    .onHover { hovering in
                        timelineHovering = hovering
                        optionZoomOut = NSEvent.modifierFlags.contains(.option)
                        if hovering {
                            refreshTimelineCursor()
                        } else {
                            NSCursor.arrow.set()
                        }
                    }
                    .offset(x: -min(timelineScrollX, maxScroll))
                    .frame(width: geo.size.width, alignment: .leading)
                    .clipped()
                }
                .background(
                    TimelineHorizontalScrollCatcher(
                        onScroll: { delta in
                            guard timelineZoom > 1.001 else { return }
                            timelineScrollX = min(max(timelineScrollX + delta, 0), maxScroll)
                        },
                        onZoom: { scale, point in
                            let contentX: CGFloat
                            if point.x >= labelWidth {
                                contentX = point.x + min(timelineScrollX, maxScroll)
                            } else {
                                contentX = labelWidth + 12 + CGFloat(session.playhead) * pixelsPerSecond
                            }
                            zoomTimeline(
                                around: contentX,
                                scale: scale,
                                labelWidth: labelWidth,
                                viewportWidth: geo.size.width
                            )
                        }
                    )
                )
                .onAppear {
                    timelineViewportWidth = geo.size.width
                    timelineScrollX = min(timelineScrollX, maxScroll)
                    rememberTimelineLayout(
                        labelWidth: labelWidth,
                        trackWidth: trackWidth,
                        pixelsPerSecond: pixelsPerSecond,
                        maxScroll: maxScroll
                    )
                }
                .onChange(of: geo.size.width) { _, newWidth in
                    timelineViewportWidth = newWidth
                    let nextTrack = max(newWidth - labelWidth - 24, 1) * timelineZoom
                    let nextMax = max(0, labelWidth + 24 + nextTrack - newWidth)
                    timelineScrollX = min(timelineScrollX, nextMax)
                    rememberTimelineLayout(
                        labelWidth: labelWidth,
                        trackWidth: nextTrack,
                        pixelsPerSecond: nextTrack / duration,
                        maxScroll: nextMax
                    )
                }
                .onChange(of: timelineZoom) { _, _ in
                    timelineScrollX = min(timelineScrollX, maxScroll)
                    rememberTimelineLayout(
                        labelWidth: labelWidth,
                        trackWidth: trackWidth,
                        pixelsPerSecond: pixelsPerSecond,
                        maxScroll: maxScroll
                    )
                }
                .background {
                    if playheadDragActive && playheadEdgeDirection != 0 {
                        Color.clear
                            .onReceive(Timer.publish(every: 0.03, on: .main, in: .common).autoconnect()) { _ in
                                scrollTimelineForPlayheadEdge(
                                    labelWidth: labelWidth,
                                    trackWidth: trackWidth,
                                    pixelsPerSecond: pixelsPerSecond,
                                    viewportWidth: geo.size.width,
                                    maxScroll: maxScroll
                                )
                            }
                    }
                }
            }
            .padding(.bottom, 8)
            .padding(.horizontal, 4)
        }
        .background(appearance.themeTemplate.chromeBackground.opacity(0.55))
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
            if OfficeFilesDrag.loadFiles(providers, then: { _ = VideoProjectStore.shared.openDropped($0) }) { return true }
            if handleGeneratedDrop(providers, ontoBinFile: nil) { return true }
            return handleBinClipTimelineDrop(providers)
        }
    }

    private var clipToolHelp: String {
        switch session.clipTool {
        case .select:
            return "Click to select this clip. Drag sideways to move it. Drag onto another channel to place it there, or onto the line between channels to make a new channel. Drag either edge to shorten or lengthen it."
        case .trim:
            return "Click to select this clip. Drag either edge to shorten or lengthen it."
        case .position:
            return "Drag this clip to a new time or channel. A gap stays where the clip was."
        case .blade:
            return "Click this clip to split it at the click point."
        case .range, .zoom, .hand:
            return session.clipTool.title
        }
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

    private func refreshTimelineCursor() {
        guard timelineHovering else { return }
        VideoClipToolCursor.apply(session.clipTool, optionZoomOut: optionZoomOut, dragging: handDragging)
    }

    private func rememberTimelineLayout(
        labelWidth: CGFloat,
        trackWidth: CGFloat,
        pixelsPerSecond: CGFloat,
        maxScroll: CGFloat
    ) {
        lastTimelineLabelWidth = labelWidth
        lastTimelineTrackWidth = trackWidth
        lastTimelinePixelsPerSecond = pixelsPerSecond
        lastTimelineMaxScroll = maxScroll
    }

    private func timelineTime(at contentX: CGFloat, labelWidth: CGFloat, trackWidth: CGFloat, pixelsPerSecond: CGFloat) -> TimeInterval {
        let x = min(max(contentX - labelWidth - 12, 0), trackWidth)
        return TimeInterval(x / max(pixelsPerSecond, 0.001))
    }

    private func timelineToolGesture(
        labelWidth: CGFloat,
        trackWidth: CGFloat,
        pixelsPerSecond: CGFloat,
        maxScroll: CGFloat,
        viewportWidth: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard clipEdit == nil else { return }
                switch session.clipTool {
                case .select, .trim, .position, .blade:
                    guard value.startLocation.x > labelWidth + 16 else { return }
                    playheadDragActive = true
                    let viewportX = value.location.x - timelineScrollX
                    playheadDragViewportX = viewportX
                    updatePlayheadEdgeDirection(
                        viewportX: viewportX,
                        viewportWidth: viewportWidth,
                        maxScroll: maxScroll
                    )
                    session.seek(to: timelineTime(
                        at: value.location.x,
                        labelWidth: labelWidth,
                        trackWidth: trackWidth,
                        pixelsPerSecond: pixelsPerSecond
                    ))
                case .range:
                    guard value.startLocation.x > labelWidth + 16 else { return }
                    let time = timelineTime(
                        at: value.location.x,
                        labelWidth: labelWidth,
                        trackWidth: trackWidth,
                        pixelsPerSecond: pixelsPerSecond
                    )
                    if rangeDragAnchor == nil {
                        rangeDragAnchor = timelineTime(
                            at: value.startLocation.x,
                            labelWidth: labelWidth,
                            trackWidth: trackWidth,
                            pixelsPerSecond: pixelsPerSecond
                        )
                        timelineRangeStart = rangeDragAnchor
                    }
                    timelineRangeEnd = time
                case .hand:
                    if handPanStartScroll == nil {
                        handPanStartScroll = timelineScrollX
                        handDragging = true
                        refreshTimelineCursor()
                    }
                    let start = handPanStartScroll ?? timelineScrollX
                    timelineScrollX = min(max(start - value.translation.width, 0), maxScroll)
                case .zoom:
                    break
                }
            }
            .onEnded { value in
                switch session.clipTool {
                case .select, .trim, .position, .blade:
                    playheadDragActive = false
                    playheadEdgeDirection = 0
                case .range:
                    if rangeDragAnchor == nil, value.startLocation.x > labelWidth + 16 {
                        let time = timelineTime(
                            at: value.location.x,
                            labelWidth: labelWidth,
                            trackWidth: trackWidth,
                            pixelsPerSecond: pixelsPerSecond
                        )
                        timelineRangeStart = time
                        timelineRangeEnd = time
                    }
                    rangeDragAnchor = nil
                case .hand:
                    handPanStartScroll = nil
                    handDragging = false
                    refreshTimelineCursor()
                case .zoom:
                    let moved = abs(value.translation.width) >= 3 || abs(value.translation.height) >= 3
                    guard !moved, value.startLocation.x > labelWidth + 16 else { return }
                    let zoomOut = NSEvent.modifierFlags.contains(.option)
                    zoomTimeline(
                        around: value.location.x,
                        scale: zoomOut ? (1 / 1.5) : 1.5,
                        labelWidth: labelWidth,
                        viewportWidth: viewportWidth
                    )
                }
            }
    }

    private func zoomTimeline(around contentX: CGFloat, scale: CGFloat, labelWidth: CGFloat, viewportWidth: CGFloat) {
        let duration = max(frozenTimelineDuration ?? session.timelineDuration, 0.001)
        let oldZoom = timelineZoom
        var next = min(32, max(1, oldZoom * scale))
        if next <= 1.001 { next = 1 }
        let viewportTrack = max(viewportWidth - labelWidth - 24, 1)
        let oldTrack = viewportTrack * oldZoom
        let newTrack = viewportTrack * next
        let oldPPS = oldTrack / CGFloat(duration)
        let time = timelineTime(
            at: contentX,
            labelWidth: labelWidth,
            trackWidth: oldTrack,
            pixelsPerSecond: oldPPS
        )
        let viewportX = contentX - timelineScrollX
        timelineZoom = next
        if next <= 1.001 {
            timelineScrollX = 0
            return
        }
        let newPPS = newTrack / CGFloat(duration)
        let newContentX = labelWidth + 12 + CGFloat(time) * newPPS
        let newMax = max(0, labelWidth + 24 + newTrack - viewportWidth)
        timelineScrollX = min(max(newContentX - viewportX, 0), newMax)
    }

    private func makeBinClipDragProvider(_ clip: VideoBinClip) -> NSItemProvider {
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

    private func updatePlayheadEdgeDirection(viewportX: CGFloat, viewportWidth: CGFloat, maxScroll: CGFloat) {
        let edge: CGFloat = 36
        guard timelineZoom > 1.001, maxScroll > 0 else {
            playheadEdgeDirection = 0
            return
        }
        if viewportX >= viewportWidth - edge, timelineScrollX < maxScroll - 0.5 {
            playheadEdgeDirection = 1
        } else if viewportX <= edge, timelineScrollX > 0.5 {
            playheadEdgeDirection = -1
        } else {
            playheadEdgeDirection = 0
        }
    }

    private func scrollTimelineForPlayheadEdge(
        labelWidth: CGFloat,
        trackWidth: CGFloat,
        pixelsPerSecond: CGFloat,
        viewportWidth: CGFloat,
        maxScroll: CGFloat
    ) {
        guard playheadDragActive, playheadEdgeDirection != 0, clipEdit == nil else { return }
        let next = min(max(timelineScrollX + playheadEdgeDirection * 16, 0), maxScroll)
        guard abs(next - timelineScrollX) > 0.1 else {
            playheadEdgeDirection = 0
            return
        }
        timelineScrollX = next
        // Pointer stays at the window edge, so the time under it moves opposite the drag.
        let contentX = playheadDragViewportX + timelineScrollX
        let trackX = min(max(contentX - labelWidth - 12, 0), trackWidth)
        session.seek(to: TimeInterval(trackX / max(pixelsPerSecond, 0.001)))
        if timelineScrollX <= 0.5 || timelineScrollX >= maxScroll - 0.5 {
            playheadEdgeDirection = 0
        }
        _ = viewportWidth
    }

    private func timelineChannelRow(
        channelID: UUID,
        index: Int,
        labelWidth: CGFloat,
        pixelsPerSecond: CGFloat,
        rowHeight: CGFloat
    ) -> some View {
        let items = session.timeline
            .filter { $0.channelID == channelID }
            .sorted { $0.timelineStart < $1.timelineStart }
        let selected = session.selectedChannelID == channelID
        let dropTarget = clipChannelDrop == .existing(channelID)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(channelLabel(channelID: channelID, index: index))
                            .font(appearance.timelineCaptionFont)
                            .foregroundStyle(.secondary)
                        TextField("Channel name", text: Binding(
                            get: { session.channelDisplayName(for: channelID) },
                            set: { session.setChannelName($0, for: channelID) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(appearance.timelineFont)
                        .help("Channel name")
                    }
                    channelVideoPreview(channelID: channelID, height: max(rowHeight - 28, 24))
                }
                .frame(width: labelWidth, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                    ForEach(items) { item in
                        let clipWidth = max(CGFloat(item.trimmedDuration) * pixelsPerSecond, 28)
                        timelineClipChip(
                            item,
                            width: clipWidth,
                            height: max(rowHeight - 10, 36),
                            pixelsPerSecond: pixelsPerSecond
                        )
                        .offset(x: CGFloat(item.timelineStart) * pixelsPerSecond)
                    }
                    if session.clipTool.allowsFadeAndOverlap {
                        ForEach(overlapPairs(in: items)) { pair in
                            overlapWidthHandle(pair, pixelsPerSecond: pixelsPerSecond, rowHeight: rowHeight)
                        }
                    }
                    ForEach(neighborPairs(in: items), id: \.laterID) { pair in
                        crossDissolveSlot(pair, pixelsPerSecond: pixelsPerSecond, rowHeight: rowHeight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: rowHeight)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: rowHeight)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        dropTarget
                            ? appearance.mailboxIconColor
                            : (selected ? appearance.mailboxIconColor.opacity(0.8) : Color.clear),
                        lineWidth: dropTarget ? 2 : 1
                    )
            )

            channelResizeHandle(channelID: channelID, rowHeight: rowHeight)
        }
    }

    @ViewBuilder
    private func channelVideoPreview(channelID: UUID, height: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.black.opacity(0.82))
            if let image = session.generatedPreviewImage(for: channelID) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if let player = session.channelRowPlayers[channelID] {
                VideoEditorPlayerView(player: player)
                    .allowsHitTesting(false)
            } else if let image = session.channelThumbnails[channelID] {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if channelIsAudioOnly(channelID) {
                Image(systemName: "waveform")
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "film")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .opacity(session.selectedChannelID == nil || session.selectedChannelID == channelID ? 1 : 0.5)
    }

    private func channelResizeHandle(channelID: UUID, rowHeight: CGFloat) -> some View {
        Rectangle()
            .fill(appearance.themeTemplate.hairline.opacity(0.7))
            .frame(height: 6)
            .overlay(
                Capsule()
                    .fill(Color.secondary.opacity(0.7))
                    .frame(width: 28, height: 3)
            )
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let base = channelResizeBases[channelID] ?? rowHeight
                        if channelResizeBases[channelID] == nil {
                            channelResizeBases[channelID] = rowHeight
                        }
                        session.setRowHeight(base + value.translation.height, for: channelID)
                    }
                    .onEnded { _ in
                        channelResizeBases[channelID] = nil
                    }
            )
            .help("Drag to resize this channel’s video")
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeUpDown.push()
                } else {
                    NSCursor.pop()
                }
            }
    }

    private var channelInsertLine: some View {
        Rectangle()
            .fill(appearance.mailboxIconColor)
            .frame(height: 3)
            .padding(.horizontal, 4)
    }

    private func channelIsAudioOnly(_ channelID: UUID) -> Bool {
        let items = session.timeline.filter { $0.channelID == channelID }
        guard !items.isEmpty else { return false }
        return items.allSatisfy { item in
            session.itemIsAudioOnly(item)
        }
    }

    private func channelLabel(channelID: UUID, index: Int) -> String {
        channelIsAudioOnly(channelID) ? "A\(index + 1)" : "V\(index + 1)"
    }

    private func timelineClipChip(
        _ item: VideoTimelineItem,
        width: CGFloat,
        height: CGFloat,
        pixelsPerSecond: CGFloat
    ) -> some View {
        let selected = session.selectedTimelineID == item.id
        let handleWidth: CGFloat = 8
        return ZStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName)
                    .font(appearance.timelineFont)
                    .lineLimit(1)
                Text(VideoEditorSession.formatTime(item.trimmedDuration))
                    .font(appearance.timelineCaptionFont.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: width, height: height, alignment: .leading)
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
            .contentShape(Rectangle())
            .highPriorityGesture(clipBodyGesture(item, pixelsPerSecond: pixelsPerSecond))

            if session.clipTool.allowsClipTrim {
                HStack(spacing: 0) {
                    clipEdgeHandle(item, mode: .trimStart, width: handleWidth, height: height, pixelsPerSecond: pixelsPerSecond)
                    Spacer(minLength: 0)
                    clipEdgeHandle(item, mode: .trimEnd, width: handleWidth, height: height, pixelsPerSecond: pixelsPerSecond)
                }
                .frame(width: width, height: height)
            }
        }
        .frame(width: width, height: height)
        .allowsHitTesting(session.clipTool.clipsAcceptHits)
        .onTapGesture {
            guard session.clipTool.allowsClipSelectTap else { return }
            session.selectedTimelineID = item.id
            session.selectChannel(item.channelID)
            session.seek(to: session.startTime(of: item.id) ?? session.playhead)
        }
        .overlay { fadeMarks(item, width: width, height: height, pixelsPerSecond: pixelsPerSecond) }
        .overlay {
            if effectDropClipID == item.id || clipEffectTarget == item.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, lineWidth: 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(appearance.mailboxIconColor.opacity(0.2))
                    )
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.plainText, .utf8PlainText, .text], isTargeted: Binding(
            get: { clipEffectTarget == item.id },
            set: { clipEffectTarget = $0 ? item.id : (clipEffectTarget == item.id ? nil : clipEffectTarget) }
        )) { providers in
            loadVideoEffectPayload(providers) { payload in
                session.applyEffectPayload(payload, toTimeline: item.id)
            }
        }
        .fadeOrFileDrop(
            isTargeted: clipDropTargetBinding(item.id),
            fade: { payload in
                if session.applyEffectPayload(payload, toTimeline: item.id) { return }
                if payload.hasPrefix(Self.binClipDragPrefix),
                   let id = UUID(uuidString: String(payload.dropFirst(Self.binClipDragPrefix.count))) {
                    session.addBinClipToTimeline(id)
                } else if VideoGeneratedDrag.itemID(from: payload) != nil {
                    session.addGeneratedPayload(payload, ontoTimelineClip: item.id)
                } else if payload == TransitionDrag.crossDissolve {
                    _ = session.applyCrossDissolve(toClip: item.id)
                } else {
                    _ = session.applyFadePayload(payload, to: item.id)
                }
            },
            files: { _ = VideoProjectStore.shared.openDropped($0) }
        )
        .help(clipToolHelp)
        .contextMenu {
            Button("Split at Playhead") { session.splitAtPlayhead() }
            if session.canDetachAudio(from: item.id) {
                Button("Detach Audio") {
                    session.selectedTimelineID = item.id
                    session.detachAudio(from: item.id)
                }
            }
            Button("Delete", role: .destructive) {
                session.selectedTimelineID = item.id
                session.deleteSelectedTimelineClip()
            }
        }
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
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor.opacity(0.7), lineWidth: 1)
            )
            .onDrag { NSItemProvider(object: payload as NSString) }
            .help(payload == TransitionDrag.crossDissolve
                  ? "Drag onto a clip, the cut between two clips, the video, or a file"
                  : "Drag onto a clip")
    }

    @ViewBuilder
    private var titleTextFields: some View {
        if let item = session.selectedTimelineItem, item.generated?.isTitle == true {
            TextField("Title text", text: Binding(
                get: { session.selectedTimelineItem?.generated?.text ?? "" },
                set: { session.updateSelectedGeneratedText($0, secondary: nil) }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 120, idealWidth: 180, maxWidth: 220)
            .help("Change the title text")
            if item.generated?.itemID == "title.lower-third.name"
                || item.generated?.itemID == "title.bumper.opener"
                || item.generated?.itemID == "title.social.handle" {
                TextField("Second line", text: Binding(
                    get: { session.selectedTimelineItem?.generated?.secondaryText ?? "" },
                    set: { session.updateSelectedGeneratedText(nil, secondary: $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 90, idealWidth: 140, maxWidth: 180)
                .help("Change the second line")
            }
        }
    }

    private func handleGeneratedDrop(_ providers: [NSItemProvider], ontoBinFile binID: UUID?) -> Bool {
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
            guard let raw, VideoGeneratedDrag.itemID(from: raw) != nil else { return }
            Task { @MainActor in
                session.addGeneratedPayload(raw, ontoBinFile: binID)
            }
        }
        return true
    }

    private func fadeMarks(
        _ item: VideoTimelineItem,
        width: CGFloat,
        height: CGFloat,
        pixelsPerSecond: CGFloat
    ) -> some View {
        let fades = session.displayedFades(for: item)
        let fadeInWidth = min(width, CGFloat(fades.fadeIn) * pixelsPerSecond)
        let fadeOutWidth = min(width, CGFloat(fades.fadeOut) * pixelsPerSecond)
        return ZStack(alignment: .leading) {
            if fadeInWidth > 2 {
                FadeWedge(leading: true)
                    .fill(Color.white.opacity(0.22))
                    .frame(width: fadeInWidth, height: height)
                fadeHandle(item, fadeIn: true, x: fadeInWidth, height: height, pixelsPerSecond: pixelsPerSecond)
            }
            if fadeOutWidth > 2 {
                FadeWedge(leading: false)
                    .fill(Color.white.opacity(0.22))
                    .frame(width: fadeOutWidth, height: height)
                    .offset(x: width - fadeOutWidth)
                fadeHandle(item, fadeIn: false, x: width - fadeOutWidth, height: height, pixelsPerSecond: pixelsPerSecond)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .allowsHitTesting((fadeInWidth > 2 || fadeOutWidth > 2) && session.clipTool.allowsFadeAndOverlap)
    }

    private func fadeHandle(
        _ item: VideoTimelineItem,
        fadeIn: Bool,
        x: CGFloat,
        height: CGFloat,
        pixelsPerSecond: CGFloat
    ) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.9))
            .frame(width: 3, height: max(height - 8, 12))
            .offset(x: x - 1.5)
            .contentShape(Rectangle().inset(by: -4))
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if fadeHandleDrag?.id != item.id || fadeHandleDrag?.fadeIn != fadeIn {
                            fadeHandleDrag = FadeHandleDrag(
                                id: item.id,
                                fadeIn: fadeIn,
                                original: fadeIn ? item.fadeIn : item.fadeOut
                            )
                        }
                        guard let drag = fadeHandleDrag else { return }
                        let delta = TimeInterval(value.translation.width / max(pixelsPerSecond, 0.001))
                        let next = fadeIn ? drag.original + delta : drag.original - delta
                        session.previewFade(item.id, fadeIn: fadeIn, duration: next)
                    }
                    .onEnded { _ in
                        if fadeHandleDrag != nil {
                            session.commitClipEdit()
                        }
                        fadeHandleDrag = nil
                    }
            )
            .help(fadeIn ? "Drag to change the fade-in length" : "Drag to change the fade-out length")
    }

    private func overlapPairs(in items: [VideoTimelineItem]) -> [ClipOverlap] {
        var pairs: [ClipOverlap] = []
        for index in items.indices {
            for other in items.suffix(from: index + 1) {
                let left = items[index]
                let right = other
                let earlier = left.timelineStart <= right.timelineStart ? left : right
                let later = earlier.id == left.id ? right : left
                let overlapStart = later.timelineStart
                let overlapEnd = min(
                    earlier.timelineStart + earlier.trimmedDuration,
                    later.timelineStart + later.trimmedDuration
                )
                if overlapEnd - overlapStart > 0.02 {
                    pairs.append(ClipOverlap(earlierID: earlier.id, laterID: later.id, start: overlapStart, end: overlapEnd))
                }
            }
        }
        return pairs
    }

    private func overlapWidthHandle(_ pair: ClipOverlap, pixelsPerSecond: CGFloat, rowHeight: CGFloat) -> some View {
        let width = max(CGFloat(pair.end - pair.start) * pixelsPerSecond, 8)
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(Color.orange.opacity(0.28))
                .frame(width: width, height: max(rowHeight - 8, 20))
            Rectangle()
                .fill(Color.orange)
                .frame(width: 4, height: max(rowHeight - 6, 22))
        }
        .offset(x: CGFloat(pair.start) * pixelsPerSecond)
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    if overlapDrag?.laterID != pair.laterID {
                        overlapDrag = OverlapDrag(
                            laterID: pair.laterID,
                            originalStart: session.startTime(of: pair.laterID) ?? pair.start
                        )
                    }
                    guard let drag = overlapDrag else { return }
                    let delta = TimeInterval(value.translation.width / max(pixelsPerSecond, 0.001))
                    session.previewOverlapStart(drag.laterID, start: drag.originalStart + delta)
                }
                .onEnded { _ in
                    if overlapDrag != nil {
                        session.commitClipEdit()
                    }
                    overlapDrag = nil
                }
        )
        .help("Drag to change how much these clips overlap")
    }

    private func neighborPairs(in items: [VideoTimelineItem]) -> [ClipNeighborPair] {
        let sorted = items.sorted { $0.timelineStart < $1.timelineStart }
        guard sorted.count >= 2 else { return [] }
        return (0..<(sorted.count - 1)).map { index in
            ClipNeighborPair(earlierID: sorted[index].id, laterID: sorted[index + 1].id)
        }
    }

    private func crossDissolveSlot(
        _ pair: ClipNeighborPair,
        pixelsPerSecond: CGFloat,
        rowHeight: CGFloat
    ) -> some View {
        let earlier = session.timeline.first { $0.id == pair.earlierID }
        let later = session.timeline.first { $0.id == pair.laterID }
        let dissolve = session.crossDissolve(earlierID: pair.earlierID, laterID: pair.laterID)
        let earlierEnd = (earlier?.timelineStart ?? 0) + (earlier?.trimmedDuration ?? 0)
        let laterStart = later?.timelineStart ?? earlierEnd
        let overlap = max(0, earlierEnd - laterStart)
        // Keep the empty cut target narrow. A full-overlap slot would cover the clips and block moving them.
        let start = dissolve != nil ? laterStart : max(laterStart - 0.08, earlier?.timelineStart ?? laterStart)
        let duration = dissolve?.duration ?? 0.22
        let width = max(CGFloat(duration) * pixelsPerSecond, 28)
        let height = max(rowHeight - 14, 22)
        let cutID = pair.id
        return ZStack(alignment: .leading) {
            if dissolve != nil {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.purple.opacity(0.42))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.85), lineWidth: 1)
                    )
                Text("Cross Dissolve")
                    .font(appearance.timelineCaptionFont)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .foregroundStyle(.white)
                dissolveLengthHandle(pair, edge: .start, height: height, pixelsPerSecond: pixelsPerSecond)
                dissolveLengthHandle(pair, edge: .end, x: width, height: height, pixelsPerSecond: pixelsPerSecond)
            } else {
                Rectangle()
                    .fill(effectDropCutID == cutID ? appearance.mailboxIconColor.opacity(0.45) : Color.clear)
            }
            if effectDropCutID == cutID {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(appearance.mailboxIconColor, lineWidth: 3)
            }
        }
        .frame(width: width, height: height)
        .offset(x: CGFloat(start) * pixelsPerSecond)
        .contentShape(Rectangle())
        .onDrop(
            of: [.plainText, .utf8PlainText, .text],
            isTargeted: cutDropTargetBinding(cutID)
        ) { providers in
            handleEffectDrop(providers) { payload in
                guard payload == TransitionDrag.crossDissolve else { return }
                _ = session.applyCrossDissolve(earlierID: pair.earlierID, laterID: pair.laterID)
            }
        }
        .contextMenu {
            if dissolve != nil {
                Button("Remove Cross Dissolve") {
                    session.removeCrossDissolve(earlierID: pair.earlierID, laterID: pair.laterID)
                }
            }
        }
        .help(dissolve == nil
              ? "Drop Cross Dissolve between these clips"
              : "Cross Dissolve. Drag an edge to change its length. Right-click to remove it.")
        .allowsHitTesting(session.clipTool.allowsFadeAndOverlap || dissolve != nil)
    }

    private func dissolveLengthHandle(
        _ pair: ClipNeighborPair,
        edge: DissolveLengthDrag.Edge,
        x: CGFloat = 0,
        height: CGFloat,
        pixelsPerSecond: CGFloat
    ) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.95))
            .frame(width: 8, height: max(height - 6, 14))
            .offset(x: x - 4)
            .contentShape(Rectangle().inset(by: -8))
            .highPriorityGesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dissolveLengthDrag?.laterID != pair.laterID || dissolveLengthDrag?.edge != edge {
                            dissolveLengthDrag = DissolveLengthDrag(
                                earlierID: pair.earlierID,
                                laterID: pair.laterID,
                                edge: edge,
                                originalDuration: session.crossDissolve(earlierID: pair.earlierID, laterID: pair.laterID)?.duration ?? 0,
                                originalLaterStart: session.startTime(of: pair.laterID) ?? 0,
                                followerStarts: session.channelFollowerStarts(after: pair.laterID)
                            )
                        }
                        guard let drag = dissolveLengthDrag else { return }
                        let delta = TimeInterval(value.translation.width / max(pixelsPerSecond, 0.001))
                        let next = edge == .end ? drag.originalDuration + delta : drag.originalDuration - delta
                        session.previewCrossDissolveLength(drag, duration: next)
                    }
                    .onEnded { _ in
                        if dissolveLengthDrag != nil {
                            session.commitClipEdit()
                        }
                        dissolveLengthDrag = nil
                    }
            )
            .help("Drag to change the Cross Dissolve length")
    }

    private func clipDropTargetBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { effectDropClipID == id },
            set: { targeted in
                if targeted {
                    effectDropClipID = id
                } else if effectDropClipID == id {
                    effectDropClipID = nil
                }
            }
        )
    }

    private func cutDropTargetBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { effectDropCutID == id },
            set: { targeted in
                if targeted {
                    effectDropCutID = id
                } else if effectDropCutID == id {
                    effectDropCutID = nil
                }
            }
        )
    }

    private func binDropTargetBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { effectDropBinID == id },
            set: { targeted in
                if targeted {
                    effectDropBinID = id
                } else if effectDropBinID == id {
                    effectDropBinID = nil
                }
            }
        )
    }

    private func handleEffectDrop(_ providers: [NSItemProvider], apply: @escaping @MainActor (String) -> Void) -> Bool {
        guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { payload, _ in
            guard let payload = payload as? String else { return }
            Task { @MainActor in apply(payload) }
        }
        return true
    }

    private func clipEdgeHandle(
        _ item: VideoTimelineItem,
        mode: TimelineClipEdit.Mode,
        width: CGFloat,
        height: CGFloat,
        pixelsPerSecond: CGFloat
    ) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(appearance.mailboxIconColor.opacity(session.selectedTimelineID == item.id ? 0.95 : 0.55))
            .frame(width: width, height: max(height - 10, 16))
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .highPriorityGesture(clipDragGesture(item, mode: mode, pixelsPerSecond: pixelsPerSecond))
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .help(mode == .trimStart ? "Drag to shorten or lengthen the start" : "Drag to shorten or lengthen the end")
    }

    private func clipBodyGesture(
        _ item: VideoTimelineItem,
        pixelsPerSecond: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: session.clipTool == .blade ? 0 : 2)
            .onChanged { value in
                guard session.clipTool.allowsClipMove else { return }
                clipDragChanged(item, mode: .move, pixelsPerSecond: pixelsPerSecond, value: value)
            }
            .onEnded { value in
                if session.clipTool == .blade {
                    let local = min(max(value.location.x, 0), max(CGFloat(item.trimmedDuration) * pixelsPerSecond, 28))
                    let time = item.timelineStart + TimeInterval(local / max(pixelsPerSecond, 0.001))
                    session.splitClip(item.id, at: time)
                    return
                }
                guard session.clipTool.allowsClipMove else {
                    if session.clipTool.allowsClipSelectTap {
                        session.selectedTimelineID = item.id
                        session.selectChannel(item.channelID)
                    }
                    return
                }
                clipDragEnded(item, mode: .move, pixelsPerSecond: pixelsPerSecond, value: value)
            }
    }

    private func clipDragGesture(
        _ item: VideoTimelineItem,
        mode: TimelineClipEdit.Mode,
        pixelsPerSecond: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                clipDragChanged(item, mode: mode, pixelsPerSecond: pixelsPerSecond, value: value)
            }
            .onEnded { value in
                clipDragEnded(item, mode: mode, pixelsPerSecond: pixelsPerSecond, value: value)
            }
    }

    private func clipDragChanged(
        _ item: VideoTimelineItem,
        mode: TimelineClipEdit.Mode,
        pixelsPerSecond: CGFloat,
        value: DragGesture.Value
    ) {
        let memory = ClipMoveDragMemory.video
        if memory.videoEdit?.id == item.id, memory.videoEdit?.mode == mode, let saved = memory.videoEdit {
            clipEdit = saved
            clipDragMouseOriginX = memory.mouseOriginX
            clipSnapHold = memory.hold
        } else if clipEdit?.id != item.id || clipEdit?.mode != mode {
            let edit = TimelineClipEdit(id: item.id, mode: mode, original: item)
            clipEdit = edit
            frozenTimelineDuration = max(session.timelineDuration, 0.001)
            session.selectedTimelineID = item.id
            session.selectChannel(item.channelID)
            clipSnapHold = nil
            clipDragMouseOriginX = NSEvent.mouseLocation.x
            memory.videoEdit = edit
            memory.mouseOriginX = clipDragMouseOriginX
            memory.hold = nil
        }
        guard let edit = clipEdit else { return }
        let rawDelta = clipDragDelta(value, pixelsPerSecond: pixelsPerSecond, mode: mode)
        let delta = snappedMoveDelta(edit, rawDelta: rawDelta, pixelsPerSecond: pixelsPerSecond)
        session.previewClipEdit(edit, deltaSeconds: delta)
        memory.hold = clipSnapHold
        memory.lastTranslationY = value.translation.height
        if mode == .move {
            clipChannelDrop = channelDrop(for: item, translationY: value.translation.height)
        }
    }

    private func clipDragEnded(
        _ item: VideoTimelineItem,
        mode: TimelineClipEdit.Mode,
        pixelsPerSecond: CGFloat,
        value: DragGesture.Value
    ) {
        if NSEvent.pressedMouseButtons & 0x1 != 0 {
            return
        }
        guard clipEdit != nil || ClipMoveDragMemory.video.videoEdit != nil else { return }
        let rawDelta = clipDragDelta(value, pixelsPerSecond: pixelsPerSecond, mode: mode)
        let moved = abs(rawDelta * TimeInterval(pixelsPerSecond)) >= 2 || (mode == .move && abs(value.translation.height) >= 8)
        if moved, let edit = clipEdit {
            let delta = snappedMoveDelta(edit, rawDelta: rawDelta, pixelsPerSecond: pixelsPerSecond)
            session.previewClipEdit(edit, deltaSeconds: delta)
            if mode == .move {
                let drop = channelDrop(for: item, translationY: value.translation.height)
                session.finishClipMove(edit, drop: drop)
            } else {
                session.commitClipEdit()
            }
        } else {
            session.selectedTimelineID = item.id
            session.selectChannel(item.channelID)
            session.seek(to: session.startTime(of: item.id) ?? session.playhead)
        }
        clipEdit = nil
        clipChannelDrop = nil
        frozenTimelineDuration = nil
        clipSnapHold = nil
        clipDragMouseOriginX = nil
        ClipMoveDragMemory.video.clear()
    }

    private func startClipDragFinishMonitor() {
        guard clipDragFinishMonitor == nil else { return }
        clipDragFinishMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
            if ClipMoveDragMemory.video.videoEdit != nil {
                DispatchQueue.main.async {
                    finishClipDragFromMouseUp()
                }
            }
            return event
        }
    }

    private func stopClipDragFinishMonitor() {
        if let clipDragFinishMonitor {
            NSEvent.removeMonitor(clipDragFinishMonitor)
            self.clipDragFinishMonitor = nil
        }
    }

    private func finishClipDragFromMouseUp() {
        guard let edit = ClipMoveDragMemory.video.videoEdit ?? clipEdit else { return }
        let item = edit.original
        let pps = lastTimelinePixelsPerSecond
        let rawDelta = moveDeltaFromMouse(edit.mode, pixelsPerSecond: pps, translationWidth: 0)
        let height = ClipMoveDragMemory.video.lastTranslationY
        let moved = abs(rawDelta * TimeInterval(pps)) >= 2 || (edit.mode == .move && abs(height) >= 8)
        if moved {
            let delta = snappedMoveDelta(edit, rawDelta: rawDelta, pixelsPerSecond: pps)
            session.previewClipEdit(edit, deltaSeconds: delta)
            if edit.mode == .move {
                session.finishClipMove(edit, drop: clipChannelDrop ?? channelDrop(for: item, translationY: height))
            } else {
                session.commitClipEdit()
            }
        }
        clipEdit = nil
        clipChannelDrop = nil
        frozenTimelineDuration = nil
        clipSnapHold = nil
        clipDragMouseOriginX = nil
        ClipMoveDragMemory.video.clear()
    }

    private func clipDragDelta(
        _ value: DragGesture.Value,
        pixelsPerSecond: CGFloat,
        mode: TimelineClipEdit.Mode
    ) -> TimeInterval {
        moveDeltaFromMouse(mode, pixelsPerSecond: pixelsPerSecond, translationWidth: value.translation.width)
    }

    private func moveDeltaFromMouse(
        _ mode: TimelineClipEdit.Mode,
        pixelsPerSecond: CGFloat,
        translationWidth: CGFloat
    ) -> TimeInterval {
        let origin = clipDragMouseOriginX ?? ClipMoveDragMemory.video.mouseOriginX
        if mode == .move, let origin {
            return TimeInterval((NSEvent.mouseLocation.x - origin) / max(pixelsPerSecond, 0.001))
        }
        return TimeInterval(translationWidth / max(pixelsPerSecond, 0.001))
    }

    private func snappedMoveDelta(
        _ edit: TimelineClipEdit,
        rawDelta: TimeInterval,
        pixelsPerSecond: CGFloat
    ) -> TimeInterval {
        guard edit.mode == .move else { return rawDelta }
        let rawStart = max(0, edit.original.timelineStart + rawDelta)
        let others = session.timeline.map {
            (id: $0.id, layer: $0.channelID, start: $0.timelineStart, duration: $0.trimmedDuration)
        }
        let snapped = ClipEdgeSnap.snappedStart(
            rawStart: rawStart,
            duration: edit.original.trimmedDuration,
            movingID: edit.id,
            movingLayer: edit.original.channelID,
            others: others,
            threshold: ClipEdgeSnap.threshold(pixelsPerSecond: pixelsPerSecond),
            release: ClipEdgeSnap.release(pixelsPerSecond: pixelsPerSecond),
            hold: &clipSnapHold
        )
        return snapped - edit.original.timelineStart
    }

    private func channelDrop(for item: VideoTimelineItem, translationY: CGFloat) -> ClipChannelDrop {
        let order = session.channelOrder
        guard let source = order.firstIndex(of: item.channelID), !order.isEmpty else {
            return .existing(item.channelID)
        }
        var tops: [CGFloat] = []
        var y: CGFloat = 0
        for channelID in order {
            tops.append(y)
            y += session.rowHeight(for: channelID) + 12
        }
        let sourceMid = tops[source] + session.rowHeight(for: order[source]) / 2
        let pointer = sourceMid + translationY
        let edge: CGFloat = 10
        if pointer <= tops[0] + edge {
            return .insert(0)
        }
        for index in order.indices {
            let top = tops[index]
            let bottom = top + session.rowHeight(for: order[index])
            if index > 0, pointer >= top - edge, pointer <= top + edge {
                return .insert(index)
            }
            if pointer >= bottom - edge, pointer <= bottom + edge {
                return .insert(index + 1)
            }
            if pointer > top + edge, pointer < bottom - edge {
                return .existing(order[index])
            }
        }
        return .insert(order.count)
    }
}

/// Where a dragged timeline clip will land.
enum ClipChannelDrop: Equatable {
    case existing(UUID)
    case insert(Int)
}

// MARK: - Models

struct VideoBinClip: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let displayName: String
    let duration: TimeInterval
    let isAudioOnly: Bool
    /// True when the source file has an audio track that can be detached.
    let hasAudio: Bool
    /// A PNG still from Photo. The bin keeps the PNG; the timeline uses a short movie.
    let isStillImage: Bool
    /// Security-scoped bookmark so sandbox can reopen the file.
    let bookmark: Data?
    /// Title or generator drawing instructions. Nil for imported media.
    var generated: VideoGeneratedSpec?
    /// Effect stored on a bin file before it is placed, or kept with the file.
    var pendingEffects: VideoClipEffects? = nil

    init(
        id: UUID = UUID(),
        url: URL,
        displayName: String,
        duration: TimeInterval,
        isAudioOnly: Bool,
        hasAudio: Bool,
        isStillImage: Bool = false,
        bookmark: Data?,
        generated: VideoGeneratedSpec? = nil
    ) {
        self.id = id
        self.url = url
        self.displayName = displayName
        self.duration = duration
        self.isAudioOnly = isAudioOnly
        self.hasAudio = hasAudio
        self.isStillImage = isStillImage
        self.bookmark = bookmark
        self.generated = generated
    }
}

struct VideoTimelineItem: Identifiable, Equatable {
    let id: UUID
    let binClipID: UUID
    /// Channel row that holds this clip. Starts as the bin file, then follows drags.
    var channelID: UUID
    let displayName: String
    var sourceURL: URL
    /// Trim start inside the source media.
    var inPoint: TimeInterval
    /// Trim end inside the source media.
    var outPoint: TimeInterval
    /// Start of this clip on its channel.
    var timelineStart: TimeInterval
    let bookmark: Data?
    var fadeIn: TimeInterval = 0
    var fadeOut: TimeInterval = 0
    var effects = VideoClipEffects()
    /// After Detach Audio, the video clip keeps the picture and drops the sound.
    var includesAudio: Bool = true
    /// Detached audio clips play sound from a video file without the picture.
    var includesVideo: Bool = true
    /// Title or generator drawing instructions. Nil for imported media.
    var generated: VideoGeneratedSpec?

    var sourceDuration: TimeInterval { max(0, outPoint - inPoint) }
    var playbackRate: Double { effects.playbackRate }
    /// Length of this clip on the timeline after rate conform.
    var trimmedDuration: TimeInterval { sourceDuration / playbackRate }

    func sourceTime(atTimelineOffset local: TimeInterval) -> TimeInterval {
        inPoint + max(0, local) * playbackRate
    }

    init(
        id: UUID = UUID(),
        binClipID: UUID,
        displayName: String,
        sourceURL: URL,
        inPoint: TimeInterval,
        outPoint: TimeInterval,
        timelineStart: TimeInterval = 0,
        channelID: UUID? = nil,
        bookmark: Data?,
        includesAudio: Bool = true,
        includesVideo: Bool = true
    ) {
        self.id = id
        self.binClipID = binClipID
        self.channelID = channelID ?? binClipID
        self.displayName = displayName
        self.sourceURL = sourceURL
        self.inPoint = inPoint
        self.outPoint = outPoint
        self.timelineStart = timelineStart
        self.bookmark = bookmark
        self.includesAudio = includesAudio
        self.includesVideo = includesVideo
    }
}

enum FadeDrag {
    static let fadeIn = "dagomail-fade:in"
    static let fadeOut = "dagomail-fade:out"
}

enum TransitionDrag {
    static let crossDissolve = "dagodesk-transition:cross-dissolve"
}

struct VideoCrossDissolve: Identifiable, Equatable {
    var id: UUID
    var earlierID: UUID
    var laterID: UUID
    var duration: TimeInterval
}

struct ClipNeighborPair: Equatable {
    var earlierID: UUID
    var laterID: UUID
    var id: String { "\(earlierID.uuidString)-\(laterID.uuidString)" }
}

struct DissolveLengthDrag: Equatable {
    enum Edge: Equatable {
        case start
        case end
    }

    var earlierID: UUID
    var laterID: UUID
    var edge: Edge
    var originalDuration: TimeInterval
    var originalLaterStart: TimeInterval
    var followerStarts: [UUID: TimeInterval]
}

struct FadeHandleDrag: Equatable {
    var id: UUID
    var fadeIn: Bool
    var original: TimeInterval
}

struct OverlapDrag: Equatable {
    var laterID: UUID
    var originalStart: TimeInterval
}

struct ClipOverlap: Identifiable, Equatable {
    var earlierID: UUID
    var laterID: UUID
    var start: TimeInterval
    var end: TimeInterval
    var id: String { "\(earlierID.uuidString)-\(laterID.uuidString)" }
}

/// Fade shading drawn on a clip. Leading wedge is the fade in.
struct FadeWedge: Shape {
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

/// In-progress move or edge-trim of one timeline clip. Trim changes source in/out, not speed.
struct TimelineClipEdit: Equatable {
    enum Mode: Equatable {
        case move
        case trimStart
        case trimEnd
    }

    var id: UUID
    var mode: Mode
    var original: VideoTimelineItem
}

/// Preview placement for one timeline channel, in unit coordinates of the canvas.
struct VideoChannelLayout: Equatable {
    var channelID: UUID
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
    var rowHeight: CGFloat

    static func base(channelID: UUID) -> VideoChannelLayout {
        VideoChannelLayout(channelID: channelID, x: 0, y: 0, width: 1, height: 1, rowHeight: 78)
    }

    static func pictureInPicture(channelID: UUID, index: Int) -> VideoChannelLayout {
        let size: CGFloat = 0.34
        let nudge = CGFloat(max(index - 1, 0)) * 0.04
        return VideoChannelLayout(
            channelID: channelID,
            x: max(0.02, 1 - size - 0.04 - nudge),
            y: max(0.02, 1 - size - 0.04 - nudge),
            width: size,
            height: size,
            rowHeight: 78
        )
    }

    mutating func clamp() {
        width = min(max(width, 0.12), 1)
        height = min(max(height, 0.12), 1)
        x = min(max(x, 0), 1 - width)
        y = min(max(y, 0), 1 - height)
        rowHeight = min(max(rowHeight, 52), 220)
    }
}

// MARK: - Session

@MainActor
final class VideoEditorSession: ObservableObject, OfficeClosableDocument {
    static var shared: VideoEditorSession { VideoProjectStore.shared.active }

    @Published private(set) var bin: [VideoBinClip] = [] {
        didSet { refreshDirty() }
    }
    @Published private(set) var timeline: [VideoTimelineItem] = [] {
        didSet { refreshDirty() }
    }
    /// User-placed Cross Dissolve transitions between neighboring clips.
    @Published private(set) var crossDissolves: [VideoCrossDissolve] = [] {
        didSet { refreshDirty() }
    }
    /// Timeline channel rows. A clip can move to another row or onto a new one.
    @Published private(set) var channelOrder: [UUID] = [] {
        didSet { refreshDirty() }
    }
    @Published private(set) var channelLayouts: [UUID: VideoChannelLayout] = [:] {
        didSet { refreshDirty() }
    }
    @Published private(set) var channelPlayers: [UUID: AVPlayer] = [:]
    /// Separate players so each timeline row can show the same channel video live.
    @Published private(set) var channelRowPlayers: [UUID: AVPlayer] = [:]
    @Published private(set) var channelThumbnails: [UUID: NSImage] = [:]
    @Published private(set) var channelNames: [UUID: String] = [:] {
        didSet { refreshDirty() }
    }
    @Published var selectedBinID: UUID?
    @Published var selectedTimelineID: UUID?
    @Published var selectedChannelID: UUID?
    @Published var clipTool: VideoClipTool = .select
    @Published var clipToolMenuOpen = false
    @Published private(set) var playhead: TimeInterval = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isExporting = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?
    /// Mixed timeline audio and clock. Video layers use `channelPlayers`.
    @Published private(set) var player: AVPlayer?
    @Published private(set) var inspectorMetadata = VideoClipMetadata()
    @Published private(set) var inspectorWaveform: [Float] = []
    @Published private(set) var hasEffectsPreset = VideoClipEffects.loadPreset() != nil
    private let audioEffectBox = VideoAudioEffectBox()
    private var metadataGeneration = 0

    private var timeObserver: Any?
    /// Player that owns `timeObserver` (must match for removeTimeObserver).
    private var observedPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var accessedURLs: [URL] = []
    /// Serializes async preview rebuilds so overlapping Tasks cannot double-remove observers.
    private var rebuildGeneration = 0
    private var thumbnailGeneration = 0
    private var lastThumbnailRefresh: TimeInterval = -1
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

    var timelineDuration: TimeInterval {
        timeline.map { $0.timelineStart + $0.trimmedDuration }.max() ?? 0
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

    /// Place an audio file from the Audio Editor onto its own timeline channel.
    @discardableResult
    func placeAudioFileOnTimeline(_ url: URL) async -> Bool {
        let before = bin.count
        await importURLs([url], placeOnTimeline: true)
        return bin.count > before
    }

    /// Add an audio file from an Audio timeline track to the Project Bin only.
    @discardableResult
    func addAudioFileToBin(_ url: URL) async -> Bool {
        let before = bin.count
        await importURLs([url], placeOnTimeline: false)
        return bin.count > before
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
        let showBar = TransferStatusController.showsImport(fileCount: urls.count, noticeable: true)
        if showBar {
            TransferStatus.beginImport(
                title: "Importing video…",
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
                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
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
                    hasAudio: !audioTracks.isEmpty,
                    bookmark: bookmark
                )
                bin.append(clip)
                selectedBinID = clip.id
                added += 1
                if placeOnTimeline {
                    let item = placeClipOnTimeline(from: clip)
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
            if showBar { TransferStatus.succeed(statusMessage ?? "Imported clips") }
        } else if showBar {
            TransferStatus.fail("Couldn’t import video", detail: lastError ?? "No clips were added.")
        }
    }

    func removeFromBin(_ id: UUID) {
        bin.removeAll { $0.id == id }
        timeline.removeAll { $0.binClipID == id }
        pruneEmptyChannels()
        if selectedBinID == id { selectedBinID = nil }
        if let selected = selectedTimelineID, !timeline.contains(where: { $0.id == selected }) {
            selectedTimelineID = nil
        }
        playhead = min(playhead, timelineDuration)
        rebuildPlayerComposition()
    }

    func addSelectedBinToTimeline() {
        guard let id = selectedBinID else { return }
        addBinClipToTimeline(id)
    }

    func addBinClipToTimeline(_ binID: UUID) {
        guard let clip = bin.first(where: { $0.id == binID }) else { return }
        if clip.isStillImage {
            Task { await addStillClipToTimeline(clip) }
            return
        }
        let item = placeClipOnTimeline(from: clip)
        selectedTimelineID = item.id
        statusMessage = "Added “\(clip.displayName)” to its own channel"
        lastError = nil
        rebuildPlayerComposition()
    }

    /// Puts a Photo PNG in the Project Bin. The Video tab can stay closed until the user opens it.
    func addPhotoPNG(_ url: URL, displayName: String) {
        let clip = VideoBinClip(
            url: url,
            displayName: displayName,
            duration: VideoStillMovie.duration,
            isAudioOnly: false,
            hasAudio: false,
            isStillImage: true,
            bookmark: nil
        )
        bin.append(clip)
        selectedBinID = clip.id
        statusMessage = "Added \(url.lastPathComponent) to the Project Bin"
        lastError = nil
    }

    private func addStillClipToTimeline(_ clip: VideoBinClip) async {
        do {
            let movie = try await VideoStillMovie.ensureMovie(from: clip.url)
            let item = placeClipOnTimeline(from: clip, sourceURL: movie)
            selectedTimelineID = item.id
            statusMessage = "Added “\(clip.displayName)” to its own channel"
            lastError = nil
            rebuildPlayerComposition()
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Could not add \(clip.displayName) to the timeline"
        }
    }

    var hasGeneratedClips: Bool {
        timeline.contains { $0.generated != nil }
    }

    func generatedPreviewImage(for channelID: UUID) -> NSImage? {
        let items = timeline.filter { $0.channelID == channelID && $0.generated != nil && $0.includesVideo }
        guard let item = items.first(where: {
            playhead >= $0.timelineStart && playhead < $0.timelineStart + $0.trimmedDuration
        }) ?? items.last(where: {
            abs(playhead - timelineDuration) < 0.05
                && abs(($0.timelineStart + $0.trimmedDuration) - timelineDuration) < 0.05
        }), let spec = item.generated else {
            return nil
        }
        let local = item.sourceTime(atTimelineOffset: max(0, playhead - item.timelineStart))
        return VideoTitleGeneratorRender.previewImage(
            spec: spec,
            time: local,
            duration: max(item.outPoint, VideoTitleGeneratorCatalog.movieDuration)
        )
    }

    func addGeneratedItem(_ itemID: String, ontoBinFile binID: UUID? = nil, ontoTimelineClip clipID: UUID? = nil) {
        Task { await placeGeneratedItem(itemID, ontoBinFile: binID, ontoTimelineClip: clipID) }
    }

    func addGeneratedPayload(_ payload: String, ontoBinFile binID: UUID? = nil, ontoTimelineClip clipID: UUID? = nil) {
        guard let itemID = VideoGeneratedDrag.itemID(from: payload) else { return }
        addGeneratedItem(itemID, ontoBinFile: binID, ontoTimelineClip: clipID)
    }

    func updateSelectedGeneratedText(_ text: String?, secondary: String?) {
        guard let id = selectedTimelineID,
              let index = timeline.firstIndex(where: { $0.id == id }),
              var spec = timeline[index].generated,
              spec.isTitle else { return }
        if let text { spec.text = text }
        if let secondary { spec.secondaryText = secondary }
        timeline[index].generated = spec
        if let binIndex = bin.firstIndex(where: { $0.id == timeline[index].binClipID }) {
            var clip = bin[binIndex]
            clip.generated = spec
            bin[binIndex] = clip
        }
        for other in timeline.indices where timeline[other].binClipID == timeline[index].binClipID {
            timeline[other].generated = spec
        }
        statusMessage = "Updated title text"
        scheduleGeneratedRewrite(binClipID: timeline[index].binClipID)
    }

    private var generatedRewriteTasks: [UUID: Task<Void, Never>] = [:]

    private func scheduleGeneratedRewrite(binClipID: UUID) {
        generatedRewriteTasks[binClipID]?.cancel()
        generatedRewriteTasks[binClipID] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await self?.rewriteGeneratedMovie(binClipID: binClipID)
        }
    }

    private func placeGeneratedItem(
        _ itemID: String,
        ontoBinFile binID: UUID?,
        ontoTimelineClip clipID: UUID?
    ) async {
        guard let libraryItem = VideoTitleGeneratorCatalog.item(id: itemID) else { return }
        statusMessage = "Drawing \(libraryItem.name)…"
        lastError = nil
        let spec = libraryItem.makeSpec()
        do {
            let url = try await writeGeneratedMovie(spec: spec)
            let clip = VideoBinClip(
                url: url,
                displayName: libraryItem.name,
                duration: VideoTitleGeneratorCatalog.movieDuration,
                isAudioOnly: false,
                hasAudio: false,
                isStillImage: false,
                bookmark: nil,
                generated: spec
            )
            bin.append(clip)
            selectedBinID = clip.id

            var start = playhead
            if let clipID, let host = timeline.first(where: { $0.id == clipID }) {
                start = host.timelineStart
            } else if let binID {
                if let host = timeline.first(where: { $0.binClipID == binID }) {
                    start = host.timelineStart
                } else if bin.contains(where: { $0.id == binID }) {
                    addBinClipToTimeline(binID)
                    start = timeline.first(where: { $0.binClipID == binID })?.timelineStart ?? 0
                }
            }

            let channelID = UUID()
            channelOrder.append(channelID)
            channelNames[channelID] = libraryItem.name
            channelLayouts[channelID] = .base(channelID: channelID)
            var placed = VideoTimelineItem(
                binClipID: clip.id,
                displayName: libraryItem.name,
                sourceURL: url,
                inPoint: 0,
                outPoint: clip.duration,
                timelineStart: max(0, start),
                channelID: channelID,
                bookmark: nil,
                includesAudio: false,
                includesVideo: true
            )
            placed.generated = spec
            timeline.append(placed)
            selectedTimelineID = placed.id
            selectedChannelID = channelID
            statusMessage = "Added “\(libraryItem.name)” to the timeline"
            lastError = nil
            rebuildPlayerComposition()
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Could not add \(libraryItem.name)"
        }
    }

    private func writeGeneratedMovie(spec: VideoGeneratedSpec) async throws -> URL {
        let url = VideoTitleGeneratorRender.cacheFolder()
            .appendingPathComponent("\(UUID().uuidString).mov")
        try await Task.detached(priority: .userInitiated) {
            try VideoTitleGeneratorRender.writeMovie(spec: spec, to: url)
        }.value
        return url
    }

    private func rewriteGeneratedMovie(binClipID: UUID) async {
        guard let clip = bin.first(where: { $0.id == binClipID }), let spec = clip.generated else { return }
        do {
            let url = try await writeGeneratedMovie(spec: spec)
            if let binIndex = bin.firstIndex(where: { $0.id == binClipID }) {
                let current = bin[binIndex]
                bin[binIndex] = VideoBinClip(
                    id: current.id,
                    url: url,
                    displayName: current.displayName,
                    duration: current.duration,
                    isAudioOnly: current.isAudioOnly,
                    hasAudio: current.hasAudio,
                    isStillImage: current.isStillImage,
                    bookmark: current.bookmark,
                    generated: spec
                )
            }
            for index in timeline.indices where timeline[index].binClipID == binClipID {
                timeline[index].sourceURL = url
                timeline[index].generated = spec
            }
            rebuildPlayerComposition()
        } catch {
            lastError = error.localizedDescription
            statusMessage = "Could not redraw the title"
        }
    }

    private func restoreGeneratedMedia() async {
        for index in bin.indices {
            guard let spec = bin[index].generated else { continue }
            do {
                let url = try await writeGeneratedMovie(spec: spec)
                let current = bin[index]
                bin[index] = VideoBinClip(
                    id: current.id,
                    url: url,
                    displayName: current.displayName,
                    duration: current.duration,
                    isAudioOnly: false,
                    hasAudio: false,
                    isStillImage: false,
                    bookmark: nil,
                    generated: spec
                )
                for itemIndex in timeline.indices where timeline[itemIndex].binClipID == current.id {
                    timeline[itemIndex].sourceURL = url
                    timeline[itemIndex].generated = spec
                }
            } catch {
                lastError = error.localizedDescription
            }
        }
        rebuildPlayerComposition()
    }

    func deleteSelectedTimelineClip() {
        guard let id = selectedTimelineID else { return }
        timeline.removeAll { $0.id == id }
        pruneEmptyChannels()
        selectedTimelineID = nil
        playhead = min(playhead, timelineDuration)
        rebuildPlayerComposition()
        statusMessage = "Removed clip from timeline"
    }

    /// Live preview of a move or edge trim. Does not rebuild playback until `commitClipEdit()`.
    func previewClipEdit(_ edit: TimelineClipEdit, deltaSeconds: TimeInterval) {
        guard let index = timeline.firstIndex(where: { $0.id == edit.id }) else { return }
        let original = edit.original
        let sourceDuration = sourceDuration(for: original)
        let minDuration: TimeInterval = 0.1
        var item = original
        switch edit.mode {
        case .move:
            // Clips on the same channel may overlap. The overlap handle sets that width.
            item.timelineStart = max(0, original.timelineStart + deltaSeconds)
        case .trimStart:
            // Right edge stays put. Dragging left reveals earlier source; dragging right hides the head.
            let rate = original.playbackRate
            let earliestStart = max(0, original.timelineStart - original.inPoint / rate)
            let latestStart = original.timelineStart + original.trimmedDuration - minDuration
            let start = min(max(original.timelineStart + deltaSeconds, earliestStart), latestStart)
            let shift = start - original.timelineStart
            item.timelineStart = start
            item.inPoint = original.inPoint + shift * rate
        case .trimEnd:
            // Left edge stays put. Timeline drag maps back to source time through the clip rate.
            let rate = original.playbackRate
            let minOut = original.inPoint + minDuration * rate
            item.outPoint = min(max(original.outPoint + deltaSeconds * rate, minOut), max(minOut, sourceDuration))
        }
        clampFades(&item)
        timeline[index] = item
        playhead = min(playhead, max(timelineDuration, 0))
    }

    func commitClipEdit() {
        playhead = min(playhead, timelineDuration)
        reconcileCrossDissolves()
        rebuildPlayerComposition()
        statusMessage = "Updated clip on its channel"
    }

    @discardableResult
    func applyFadePayload(_ payload: String, to id: UUID) -> Bool {
        guard let index = timeline.firstIndex(where: { $0.id == id }) else { return false }
        let duration = timeline[index].trimmedDuration
        let fade = min(max(duration * 0.25, 0.2), max(duration - 0.05, 0))
        guard fade > 0.05 else { return false }
        if payload == FadeDrag.fadeIn {
            timeline[index].fadeIn = min(fade, max(0, duration - timeline[index].fadeOut))
            statusMessage = "Added fade in"
        } else if payload == FadeDrag.fadeOut {
            timeline[index].fadeOut = min(fade, max(0, duration - timeline[index].fadeIn))
            statusMessage = "Added fade out"
        } else {
            return false
        }
        selectedTimelineID = id
        rebuildPlayerComposition()
        return true
    }

    func crossDissolve(earlierID: UUID, laterID: UUID) -> VideoCrossDissolve? {
        crossDissolves.first { $0.earlierID == earlierID && $0.laterID == laterID }
    }

    func channelFollowerStarts(after laterID: UUID) -> [UUID: TimeInterval] {
        guard let later = timeline.first(where: { $0.id == laterID }) else { return [:] }
        var starts: [UUID: TimeInterval] = [:]
        for item in timeline where item.channelID == later.channelID && item.id != laterID {
            if item.timelineStart + 0.001 >= later.timelineStart {
                starts[item.id] = item.timelineStart
            }
        }
        return starts
    }

    @discardableResult
    func applyTransitionPayload(_ payload: String, toBinClip binID: UUID) -> Bool {
        guard payload == TransitionDrag.crossDissolve else { return false }
        return applyCrossDissolve(toBinClip: binID)
    }

    @discardableResult
    func applyTransitionPayload(_ payload: String, toPreview: Bool) -> Bool {
        guard toPreview, payload == TransitionDrag.crossDissolve else { return false }
        return applyCrossDissolveAtPlayhead()
    }

    @discardableResult
    func applyCrossDissolve(toBinClip binID: UUID) -> Bool {
        let clips = timeline.filter { $0.binClipID == binID }.sorted { $0.timelineStart < $1.timelineStart }
        if clips.isEmpty {
            addBinClipToTimeline(binID)
        }
        let placed = timeline.filter { $0.binClipID == binID }.sorted { $0.timelineStart < $1.timelineStart }
        if let last = placed.last, applyCrossDissolve(toClip: last.id) {
            return true
        }
        statusMessage = "Place a neighboring clip on the same track, then drop Cross Dissolve on the file"
        return false
    }

    @discardableResult
    func applyCrossDissolveAtPlayhead() -> Bool {
        let time = playhead
        if let channelID = selectedChannelID ?? channelOrder.first {
            let items = timeline.filter { $0.channelID == channelID }.sorted { $0.timelineStart < $1.timelineStart }
            if items.count >= 2 {
                for index in 0..<(items.count - 1) {
                    let earlier = items[index]
                    let later = items[index + 1]
                    let cut = later.timelineStart
                    let earlierEnd = earlier.timelineStart + earlier.trimmedDuration
                    if time + 0.12 >= min(cut, earlierEnd) && time - 0.12 <= max(cut, earlierEnd) {
                        return applyCrossDissolve(earlierID: earlier.id, laterID: later.id)
                    }
                }
            }
        }
        if let clip = timelineClip(at: time) {
            return applyCrossDissolve(toClip: clip.id)
        }
        statusMessage = "Drop Cross Dissolve on a clip, a cut, or a file"
        return false
    }

    @discardableResult
    func applyCrossDissolve(toClip id: UUID) -> Bool {
        guard let item = timeline.first(where: { $0.id == id }) else { return false }
        let peers = timeline
            .filter { $0.channelID == item.channelID }
            .sorted { $0.timelineStart < $1.timelineStart }
        guard let index = peers.firstIndex(where: { $0.id == id }) else { return false }
        if index + 1 < peers.count {
            return applyCrossDissolve(earlierID: id, laterID: peers[index + 1].id)
        }
        if index > 0 {
            return applyCrossDissolve(earlierID: peers[index - 1].id, laterID: id)
        }
        statusMessage = "Cross Dissolve needs two neighboring clips on the same track"
        return false
    }

    @discardableResult
    func applyCrossDissolve(earlierID: UUID, laterID: UUID) -> Bool {
        guard let earlier = timeline.first(where: { $0.id == earlierID }),
              let later = timeline.first(where: { $0.id == laterID }),
              earlier.channelID == later.channelID else {
            statusMessage = "Cross Dissolve needs two neighboring clips on the same track"
            return false
        }
        let currentOverlap = max(0, earlier.timelineStart + earlier.trimmedDuration - later.timelineStart)
        let duration = clampedCrossDissolveDuration(
            max(defaultCrossDissolveDuration(earlier: earlier, later: later), currentOverlap),
            earlier: earlier,
            laterID: later.id,
            laterStart: later.timelineStart
        )
        guard duration > 0.05 else {
            statusMessage = "Those clips are too short for Cross Dissolve"
            return false
        }
        setCrossDissolveOverlap(earlier: earlier, later: later, duration: duration)
        if let index = crossDissolves.firstIndex(where: { $0.earlierID == earlierID && $0.laterID == laterID }) {
            crossDissolves[index].duration = duration
        } else {
            crossDissolves.append(
                VideoCrossDissolve(id: UUID(), earlierID: earlierID, laterID: laterID, duration: duration)
            )
        }
        selectedTimelineID = laterID
        statusMessage = "Added Cross Dissolve"
        lastError = nil
        rebuildPlayerComposition()
        return true
    }

    func previewCrossDissolveLength(_ drag: DissolveLengthDrag, duration: TimeInterval) {
        guard let earlier = timeline.first(where: { $0.id == drag.earlierID }),
              timeline.contains(where: { $0.id == drag.laterID }) else { return }
        let clamped = clampedCrossDissolveDuration(duration, earlier: earlier, laterID: drag.laterID, laterStart: drag.originalLaterStart)
        let earlierEnd = earlier.timelineStart + earlier.trimmedDuration
        let targetStart = max(0, earlierEnd - clamped)
        let delta = targetStart - drag.originalLaterStart
        if let index = timeline.firstIndex(where: { $0.id == drag.laterID }) {
            timeline[index].timelineStart = max(0, drag.originalLaterStart + delta)
        }
        for (id, start) in drag.followerStarts {
            if let index = timeline.firstIndex(where: { $0.id == id }) {
                timeline[index].timelineStart = max(0, start + delta)
            }
        }
        if let index = crossDissolves.firstIndex(where: { $0.earlierID == drag.earlierID && $0.laterID == drag.laterID }) {
            crossDissolves[index].duration = clamped
        }
    }

    func removeCrossDissolve(earlierID: UUID, laterID: UUID) {
        guard let earlier = timeline.first(where: { $0.id == earlierID }),
              let laterIndex = timeline.firstIndex(where: { $0.id == laterID }) else {
            crossDissolves.removeAll { $0.earlierID == earlierID && $0.laterID == laterID }
            return
        }
        let later = timeline[laterIndex]
        let followers = channelFollowerStarts(after: laterID)
        let targetStart = earlier.timelineStart + earlier.trimmedDuration
        let delta = targetStart - later.timelineStart
        timeline[laterIndex].timelineStart = max(0, later.timelineStart + delta)
        for (id, start) in followers {
            if let index = timeline.firstIndex(where: { $0.id == id }) {
                timeline[index].timelineStart = max(0, start + delta)
            }
        }
        crossDissolves.removeAll { $0.earlierID == earlierID && $0.laterID == laterID }
        statusMessage = "Removed Cross Dissolve"
        rebuildPlayerComposition()
    }

    private func defaultCrossDissolveDuration(earlier: VideoTimelineItem, later: VideoTimelineItem) -> TimeInterval {
        let shortest = min(earlier.trimmedDuration, later.trimmedDuration)
        let preferred = min(1.0, max(0.2, shortest * 0.25))
        return clampedCrossDissolveDuration(preferred, earlier: earlier, laterID: later.id, laterStart: later.timelineStart)
    }

    private func clampedCrossDissolveDuration(
        _ duration: TimeInterval,
        earlier: VideoTimelineItem,
        laterID: UUID,
        laterStart: TimeInterval
    ) -> TimeInterval {
        guard let later = timeline.first(where: { $0.id == laterID }) else { return 0 }
        let maxByClips = min(earlier.trimmedDuration, later.trimmedDuration) - 0.05
        let currentOverlap = max(0, earlier.timelineStart + earlier.trimmedDuration - laterStart)
        let maxByStart = laterStart + currentOverlap
        let upper = min(maxByClips, maxByStart)
        guard upper > 0.05 else { return 0 }
        let lower = min(0.2, upper)
        return min(max(duration, lower), upper)
    }

    private func setCrossDissolveOverlap(earlier: VideoTimelineItem, later: VideoTimelineItem, duration: TimeInterval) {
        let followers = channelFollowerStarts(after: later.id)
        let earlierEnd = earlier.timelineStart + earlier.trimmedDuration
        let targetStart = max(0, earlierEnd - duration)
        let delta = targetStart - later.timelineStart
        if let index = timeline.firstIndex(where: { $0.id == later.id }) {
            timeline[index].timelineStart = targetStart
        }
        for (id, start) in followers {
            if let followerIndex = timeline.firstIndex(where: { $0.id == id }) {
                timeline[followerIndex].timelineStart = max(0, start + delta)
            }
        }
    }

    private func clipsStillOverlap(earlierID: UUID, laterID: UUID) -> Bool {
        guard let earlier = timeline.first(where: { $0.id == earlierID }),
              let later = timeline.first(where: { $0.id == laterID }) else { return false }
        return earlier.timelineStart + earlier.trimmedDuration - later.timelineStart > 0.02
    }

    private func reconcileCrossDissolves() {
        let next = crossDissolves.compactMap { dissolve -> VideoCrossDissolve? in
            guard let earlier = timeline.first(where: { $0.id == dissolve.earlierID }),
                  let later = timeline.first(where: { $0.id == dissolve.laterID }),
                  earlier.channelID == later.channelID else { return nil }
            let peers = timeline
                .filter { $0.channelID == earlier.channelID }
                .sorted { $0.timelineStart < $1.timelineStart }
            guard let earlierIndex = peers.firstIndex(where: { $0.id == earlier.id }),
                  earlierIndex + 1 < peers.count,
                  peers[earlierIndex + 1].id == later.id else { return nil }
            let overlap = earlier.timelineStart + earlier.trimmedDuration - later.timelineStart
            guard overlap > 0.02 else { return nil }
            var updated = dissolve
            updated.duration = overlap
            return updated
        }
        if next != crossDissolves {
            crossDissolves = next
        }
    }

    func previewFade(_ id: UUID, fadeIn: Bool, duration: TimeInterval) {
        guard let index = timeline.firstIndex(where: { $0.id == id }) else { return }
        if fadeIn {
            timeline[index].fadeIn = duration
        } else {
            timeline[index].fadeOut = duration
        }
        clampFades(&timeline[index])
    }

    func previewOverlapStart(_ id: UUID, start: TimeInterval) {
        guard let index = timeline.firstIndex(where: { $0.id == id }) else { return }
        timeline[index].timelineStart = max(0, start)
    }

    /// Explicit fades, lengthened to cover an overlap with another clip on the same channel.
    func displayedFades(for item: VideoTimelineItem) -> (fadeIn: TimeInterval, fadeOut: TimeInterval) {
        let peers = timeline.filter { $0.channelID == item.channelID }
        var fades = Self.fadeDurations(
            start: item.timelineStart,
            duration: item.trimmedDuration,
            fadeIn: item.fadeIn,
            fadeOut: item.fadeOut,
            peers: peers.map { ($0.id, $0.timelineStart, $0.trimmedDuration) },
            id: item.id
        )
        if let incoming = crossDissolves.first(where: { $0.laterID == item.id }),
           clipsStillOverlap(earlierID: incoming.earlierID, laterID: incoming.laterID) {
            fades.fadeIn = max(fades.fadeIn, incoming.duration)
        }
        if let outgoing = crossDissolves.first(where: { $0.earlierID == item.id }),
           clipsStillOverlap(earlierID: outgoing.earlierID, laterID: outgoing.laterID) {
            fades.fadeOut = max(fades.fadeOut, outgoing.duration)
        }
        if fades.fadeIn + fades.fadeOut > item.trimmedDuration, fades.fadeIn + fades.fadeOut > 0 {
            let scale = item.trimmedDuration / (fades.fadeIn + fades.fadeOut)
            fades.fadeIn *= scale
            fades.fadeOut *= scale
        }
        return fades
    }

    private func clampFades(_ item: inout VideoTimelineItem) {
        let duration = item.trimmedDuration
        item.fadeIn = min(max(item.fadeIn, 0), duration)
        item.fadeOut = min(max(item.fadeOut, 0), max(0, duration - item.fadeIn))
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

    static func compositionLanes<Item>(
        _ items: [Item],
        start: (Item) -> TimeInterval,
        duration: (Item) -> TimeInterval
    ) -> [[Item]] {
        var lanes: [[Item]] = []
        for item in items.sorted(by: { start($0) < start($1) }) {
            let itemStart = start(item)
            let itemEnd = itemStart + duration(item)
            if let index = lanes.firstIndex(where: { lane in
                !lane.contains { other in
                    let otherStart = start(other)
                    let otherEnd = otherStart + duration(other)
                    return itemStart < otherEnd - 0.001 && itemEnd > otherStart + 0.001
                }
            }) {
                lanes[index].append(item)
            } else {
                lanes.append([item])
            }
        }
        return lanes
    }

    /// Finish a clip drag. A sideways drag stays on the channel; a vertical drag
    /// places the clip on another channel or inserts a new channel for it.
    func finishClipMove(_ edit: TimelineClipEdit, drop: ClipChannelDrop) {
        guard let index = timeline.firstIndex(where: { $0.id == edit.id }) else {
            commitClipEdit()
            return
        }
        var item = timeline[index]
        let sourceChannel = edit.original.channelID
        switch drop {
        case .existing(let channelID) where channelID == sourceChannel:
            commitClipEdit()
            return
        case .existing(let channelID):
            item.channelID = channelID
            item.timelineStart = max(0, item.timelineStart)
            timeline[index] = item
            statusMessage = "Moved “\(item.displayName)” onto another channel"
        case .insert(let rawIndex):
            let newChannel = UUID()
            var insertAt = min(max(rawIndex, 0), channelOrder.count)
            if let sourceIndex = channelOrder.firstIndex(of: sourceChannel),
               timeline.filter({ $0.channelID == sourceChannel && $0.id != item.id }).isEmpty,
               sourceIndex < insertAt {
                insertAt -= 1
            }
            channelOrder.insert(newChannel, at: min(max(insertAt, 0), channelOrder.count))
            ensureChannelLayout(for: newChannel)
            channelNames[newChannel] = item.displayName
            item.channelID = newChannel
            item.timelineStart = max(0, item.timelineStart)
            timeline[index] = item
            statusMessage = "Moved “\(item.displayName)” to a new channel"
        }
        pruneEmptyChannels()
        selectedTimelineID = item.id
        selectedChannelID = item.channelID
        playhead = min(playhead, timelineDuration)
        lastError = nil
        rebuildPlayerComposition()
    }

    /// Keep a moved clip from covering another clip already on that channel.
    private func freeStart(for item: VideoTimelineItem, on channelID: UUID, preferred: TimeInterval) -> TimeInterval {
        let duration = item.trimmedDuration
        var start = max(0, preferred)
        let others = timeline
            .filter { $0.channelID == channelID && $0.id != item.id }
            .sorted { $0.timelineStart < $1.timelineStart }
        var steps = 0
        while steps < 40 {
            steps += 1
            guard let hit = others.first(where: {
                start < $0.timelineStart + $0.trimmedDuration - 0.001
                    && start + duration > $0.timelineStart + 0.001
            }) else { break }
            start = hit.timelineStart + hit.trimmedDuration
        }
        return start
    }

    private func sourceDuration(for item: VideoTimelineItem) -> TimeInterval {
        if let clip = bin.first(where: { $0.id == item.binClipID }) {
            return max(clip.duration, item.outPoint)
        }
        return max(item.outPoint, item.inPoint)
    }

    func moveSelectedTimelineClip(by offset: Int) {
        guard let id = selectedTimelineID,
              let item = timeline.first(where: { $0.id == id }),
              let index = channelOrder.firstIndex(of: item.channelID) else { return }
        let target = index + offset
        guard channelOrder.indices.contains(target) else { return }
        channelOrder.swapAt(index, target)
        rebuildPlayerComposition()
    }

    func splitAtPlayhead() {
        guard let item = timelineClip(at: playhead) else {
            statusMessage = "Move the playhead onto a clip to split"
            return
        }
        splitClip(item.id, at: playhead, edgeMessage: "Playhead is too close to a clip edge")
    }

    /// Split one clip at a timeline time. Used by the Blade tool and by Split at the playhead.
    func splitClip(_ id: UUID, at time: TimeInterval, edgeMessage: String = "Click farther from a clip edge to split") {
        guard let item = timeline.first(where: { $0.id == id }),
              let index = timeline.firstIndex(where: { $0.id == id }) else { return }
        let start = item.timelineStart
        let local = time - start
        guard local > 0.05, local < item.trimmedDuration - 0.05 else {
            statusMessage = edgeMessage
            return
        }
        let splitSource = item.sourceTime(atTimelineOffset: local)
        var left = item
        left.outPoint = splitSource
        left.fadeOut = 0
        clampFades(&left)
        var right = VideoTimelineItem(
            binClipID: item.binClipID,
            displayName: item.displayName,
            sourceURL: item.sourceURL,
            inPoint: splitSource,
            outPoint: item.outPoint,
            timelineStart: item.timelineStart + local,
            channelID: item.channelID,
            bookmark: item.bookmark
        )
        right.fadeOut = item.fadeOut
        right.effects = item.effects
        right.includesAudio = item.includesAudio
        right.includesVideo = item.includesVideo
        right.generated = item.generated
        clampFades(&right)
        timeline.remove(at: index)
        timeline.insert(contentsOf: [left, right], at: index)
        selectedTimelineID = right.id
        statusMessage = "Split at \(Self.formatTime(time))"
        rebuildPlayerComposition()
    }

    func startTime(of id: UUID) -> TimeInterval? {
        timeline.first(where: { $0.id == id })?.timelineStart
    }

    func itemIsAudioOnly(_ item: VideoTimelineItem) -> Bool {
        if !item.includesVideo { return true }
        return bin.first(where: { $0.id == item.binClipID })?.isAudioOnly == true
    }

    /// Video clips with sound can detach. Audio-only clips, silent video, and clips
    /// whose audio was already detached cannot.
    func canDetachAudio(from id: UUID) -> Bool {
        guard let item = timeline.first(where: { $0.id == id }) else { return false }
        guard item.includesVideo, item.includesAudio else { return false }
        guard let clip = bin.first(where: { $0.id == item.binClipID }) else { return false }
        if clip.isAudioOnly { return false }
        return clip.hasAudio
    }

    /// Pull the audio out of a video clip. The picture stays put and silent.
    /// The sound lands on the timeline row directly below, aligned to the same start and trim.
    /// After detach the two clips move independently.
    func detachAudio(from id: UUID) {
        guard canDetachAudio(from: id),
              let index = timeline.firstIndex(where: { $0.id == id }) else {
            statusMessage = "This clip has no audio to detach"
            return
        }
        var video = timeline[index]
        guard let videoIndex = channelOrder.firstIndex(of: video.channelID) else { return }

        video.includesAudio = false
        timeline[index] = video

        let start = video.timelineStart
        let end = start + video.trimmedDuration
        // Timeline rows follow channelOrder from top to bottom, so the row
        // directly below this video clip is the next channel.
        let belowIndex = videoIndex + 1
        let targetChannel: UUID
        if channelOrder.indices.contains(belowIndex) {
            let belowID = channelOrder[belowIndex]
            let occupied = timeline.contains { other in
                other.channelID == belowID
                    && start < other.timelineStart + other.trimmedDuration - 0.001
                    && end > other.timelineStart + 0.001
            }
            if occupied {
                targetChannel = insertChannel(at: belowIndex, named: "\(video.displayName) Audio")
            } else {
                targetChannel = belowID
            }
        } else {
            targetChannel = insertChannel(at: belowIndex, named: "\(video.displayName) Audio")
        }

        var audio = VideoTimelineItem(
            binClipID: video.binClipID,
            displayName: "\(video.displayName) Audio",
            sourceURL: video.sourceURL,
            inPoint: video.inPoint,
            outPoint: video.outPoint,
            timelineStart: video.timelineStart,
            channelID: targetChannel,
            bookmark: video.bookmark,
            includesAudio: true,
            includesVideo: false
        )
        audio.fadeIn = video.fadeIn
        audio.fadeOut = video.fadeOut
        clampFades(&audio)
        timeline.append(audio)
        selectedTimelineID = audio.id
        selectedChannelID = targetChannel
        playhead = min(playhead, timelineDuration)
        lastError = nil
        statusMessage = "Detached audio from “\(video.displayName)”"
        rebuildPlayerComposition()
    }

    /// Insert an empty channel at `index` in timeline row order.
    @discardableResult
    private func insertChannel(at index: Int, named name: String) -> UUID {
        let channelID = UUID()
        let insertAt = min(max(index, 0), channelOrder.count)
        channelOrder.insert(channelID, at: insertAt)
        ensureChannelLayout(for: channelID)
        channelNames[channelID] = name
        return channelID
    }

    /// A new bin file starts at time 0 on a new channel. Adding the same file again
    /// appends after the last clip on the channel that still holds that file.
    @discardableResult
    private func placeClipOnTimeline(from clip: VideoBinClip, sourceURL: URL? = nil) -> VideoTimelineItem {
        let channelID: UUID
        if channelOrder.contains(clip.id) {
            channelID = clip.id
        } else if let existing = timeline.first(where: { $0.binClipID == clip.id })?.channelID,
                  channelOrder.contains(existing) {
            channelID = existing
        } else {
            channelID = clip.id
            channelOrder.append(channelID)
            ensureChannelLayout(for: channelID)
            if channelNames[channelID] == nil {
                channelNames[channelID] = clip.displayName
            }
        }
        selectedChannelID = channelID
        let start = timeline
            .filter { $0.channelID == channelID }
            .map { $0.timelineStart + $0.trimmedDuration }
            .max() ?? 0
        var item = VideoTimelineItem(
            binClipID: clip.id,
            displayName: clip.displayName,
            sourceURL: sourceURL ?? clip.url,
            inPoint: 0,
            outPoint: clip.duration,
            timelineStart: start,
            channelID: channelID,
            bookmark: sourceURL == nil ? clip.bookmark : nil
        )
        item.generated = clip.generated
        if clip.generated != nil {
            item.includesAudio = false
            channelLayouts[channelID] = .base(channelID: channelID)
        }
        if let pending = clip.pendingEffects {
            item.effects = pending
        }
        timeline.append(item)
        VideoClipEffectStore.shared.set(item.id, item.effects)
        return item
    }

    private func pruneEmptyChannels() {
        channelOrder.removeAll { channelID in
            !timeline.contains { $0.channelID == channelID }
        }
        let live = Set(channelOrder)
        channelLayouts = channelLayouts.filter { live.contains($0.key) }
        channelThumbnails = channelThumbnails.filter { live.contains($0.key) }
        channelNames = channelNames.filter { live.contains($0.key) }
        if let selectedChannelID, !live.contains(selectedChannelID) {
            self.selectedChannelID = channelOrder.last
        }
    }

    func channelDisplayName(for channelID: UUID) -> String {
        if let name = channelNames[channelID] { return name }
        if let clipName = timeline.first(where: { $0.channelID == channelID })?.displayName, !clipName.isEmpty {
            return clipName
        }
        let index = (channelOrder.firstIndex(of: channelID) ?? 0) + 1
        return "Channel \(index)"
    }

    func setChannelName(_ name: String, for channelID: UUID) {
        channelNames[channelID] = name
    }

    var selectedTimelineItem: VideoTimelineItem? {
        guard let selectedTimelineID else { return nil }
        return timeline.first { $0.id == selectedTimelineID }
    }

    func previewEffects(for channelID: UUID) -> VideoClipEffects {
        if let selected = selectedTimelineItem, selected.channelID == channelID {
            return selected.effects
        }
        if let item = timeline.first(where: {
            $0.channelID == channelID
                && playhead >= $0.timelineStart
                && playhead < $0.timelineStart + $0.trimmedDuration
        }) {
            return item.effects
        }
        return VideoClipEffects()
    }

    func updateSelectedEffects(_ mutate: (inout VideoClipEffects) -> Void) {
        guard let id = selectedTimelineID, let index = timeline.firstIndex(where: { $0.id == id }) else { return }
        let previousRate = timeline[index].playbackRate
        let previousMask = timeline[index].effects.usesMask
        let before = timeline[index].effects
        mutate(&timeline[index].effects)
        if timeline[index].effects.shapeUsePoints,
           timeline[index].effects.shapePoints == before.shapePoints,
           VideoMaskRender.shapeGeometryChanged(before, timeline[index].effects) {
            timeline[index].effects.shapePoints = VideoMaskRender.defaultShapePoints(effects: timeline[index].effects)
            timeline[index].effects.shapeUsePoints = timeline[index].effects.shapePoints.count >= 3
        }
        VideoClipEffectStore.shared.set(id, timeline[index].effects)
        audioEffectBox.update(timeline[index].effects)
        applyLiveAudioMix()
        if abs(timeline[index].playbackRate - previousRate) > 0.001 || timeline[index].effects.usesMask != previousMask {
            playhead = min(playhead, timelineDuration)
            rebuildPlayerComposition()
            refreshInspectorMetadata()
        } else if (timeline[index].effects.usesMask || previousMask), !isPlaying {
            refreshPausedMaskPreview()
        }
    }

    /// AVPlayer often ignores a seek to the current time, so a paused mask edit would keep the old frame.
    private func refreshPausedMaskPreview() {
        let current = playhead
        let step = 1.0 / 60.0
        let nudged = current + step <= timelineDuration ? current + step : max(current - step, 0)
        if abs(nudged - current) > 0.0001 {
            seek(to: nudged)
        }
        seek(to: current)
    }

    func applyVideoEffect(kind: String, id: String) {
        guard selectedTimelineID != nil else {
            statusMessage = "Select a clip to apply an effect"
            return
        }
        updateSelectedEffects { effects in
            if kind == "mask" {
                VideoEffectCatalog.applyMask(id, to: &effects)
            } else {
                VideoEffectCatalog.applyAudio(id, to: &effects)
            }
        }
        statusMessage = kind == "mask" ? "Applied mask" : "Applied audio effect"
        if kind == "mask", id == "Image" {
            chooseMaskImage()
        }
    }

    @discardableResult
    func applyEffectPayload(_ payload: String, toTimeline id: UUID) -> Bool {
        guard let parsed = VideoEffectDrag.parse(payload),
              let index = timeline.firstIndex(where: { $0.id == id }) else { return false }
        selectedTimelineID = id
        selectedChannelID = timeline[index].channelID
        if parsed.kind == "mask" {
            VideoEffectCatalog.applyMask(parsed.id, to: &timeline[index].effects)
        } else {
            VideoEffectCatalog.applyAudio(parsed.id, to: &timeline[index].effects)
        }
        VideoClipEffectStore.shared.set(id, timeline[index].effects)
        audioEffectBox.update(timeline[index].effects)
        applyLiveAudioMix()
        rebuildPlayerComposition()
        statusMessage = parsed.kind == "mask" ? "Applied mask" : "Applied audio effect"
        if parsed.kind == "mask", parsed.id == "Image" {
            chooseMaskImage()
        }
        return true
    }

    @discardableResult
    func applyEffectPayload(_ payload: String, toBin id: UUID) -> Bool {
        guard let parsed = VideoEffectDrag.parse(payload),
              let binIndex = bin.firstIndex(where: { $0.id == id }) else { return false }
        var effects = bin[binIndex].pendingEffects ?? VideoClipEffects()
        if parsed.kind == "mask" {
            VideoEffectCatalog.applyMask(parsed.id, to: &effects)
        } else {
            VideoEffectCatalog.applyAudio(parsed.id, to: &effects)
        }
        bin[binIndex].pendingEffects = effects
        let matches = timeline.indices.filter { timeline[$0].binClipID == id }
        if matches.isEmpty {
            statusMessage = "Effect will apply when this file is added"
        } else {
            for index in matches {
                timeline[index].effects = effects
                VideoClipEffectStore.shared.set(timeline[index].id, effects)
            }
            selectedTimelineID = timeline[matches[0]].id
            audioEffectBox.update(effects)
            applyLiveAudioMix()
            rebuildPlayerComposition()
            statusMessage = parsed.kind == "mask" ? "Applied mask" : "Applied audio effect"
        }
        return true
    }

    func applyEffectPayloadToPreview(_ payload: String) {
        if let id = selectedTimelineID {
            _ = applyEffectPayload(payload, toTimeline: id)
            return
        }
        if let item = timeline.first(where: {
            playhead >= $0.timelineStart && playhead < $0.timelineStart + $0.trimmedDuration
        }) {
            _ = applyEffectPayload(payload, toTimeline: item.id)
        }
    }

    func chooseMaskImage() {
        guard let picked = VideoMaskRender.chooseImage() else { return }
        updateSelectedEffects { effects in
            effects.maskImagePath = picked.path
            effects.maskImageBookmark = picked.bookmark
            if effects.maskKind != "Image" {
                VideoEffectCatalog.applyMask("Image", to: &effects)
            }
        }
    }

    func clearSelectedAudioEffect() {
        updateSelectedEffects { effects in
            effects.audioEffect = "None"
        }
    }

    func updateSelectedShapeMask(center: CGPoint, size: CGSize) {
        let design = VideoMaskRender.shapeDesignSize
        updateSelectedEffects { effects in
            effects.shapeX = min(max(Double(center.x), 0), 1) * Double(design.width)
            effects.shapeY = min(max(Double(center.y), 0), 1) * Double(design.height)
            effects.shapeRadius = max(Double(size.width) * Double(design.width) / 2, 10)
            effects.maskCenterX = min(max(Double(center.x), 0), 1)
            effects.maskCenterY = min(max(Double(center.y), 0), 1)
            effects.maskWidth = min(max(Double(size.width), 0.08), 1)
            effects.maskHeight = min(max(Double(size.height), 0.08), 1)
        }
    }

    func convertShapeMaskToPoints() {
        updateSelectedEffects { effects in
            effects.shapePoints = VideoMaskRender.defaultShapePoints(effects: effects)
            effects.shapeUsePoints = effects.shapePoints.count >= 3
        }
    }

    func moveShapeMaskPoint(_ index: Int, to point: CGPoint) {
        updateSelectedEffects { effects in
            guard effects.shapePoints.indices.contains(index) else { return }
            effects.shapePoints[index] = VideoMaskPoint(
                x: min(max(Double(point.x), 0), 1),
                y: min(max(Double(point.y), 0), 1)
            )
        }
    }

    func saveEffectsPreset() {
        guard let effects = selectedTimelineItem?.effects else { return }
        effects.savePreset()
        hasEffectsPreset = true
        statusMessage = "Saved effects preset"
    }

    func applyEffectsPreset() {
        guard let preset = VideoClipEffects.loadPreset() else { return }
        updateSelectedEffects { $0 = preset }
        rebuildPlayerComposition()
        statusMessage = "Applied effects preset"
    }

    func refreshInspectorMetadata() {
        metadataGeneration += 1
        let generation = metadataGeneration
        guard let item = selectedTimelineItem else {
            inspectorMetadata = VideoClipMetadata()
            inspectorWaveform = []
            return
        }
        let url = resolveAccessibleURL(for: item) ?? item.sourceURL
        Task {
            let meta = await VideoClipProbe.metadata(for: item, url: url)
            let peaks = await VideoClipProbe.waveform(url: url)
            guard generation == metadataGeneration else { return }
            inspectorMetadata = meta
            inspectorWaveform = peaks
        }
    }

    /// Updates volume on the playing item without tearing the preview down.
    private func applyLiveAudioMix() {
        guard let item = player?.currentItem else { return }
        Task {
            if let built = try? await buildComposition() {
                guard player?.currentItem === item else { return }
                item.audioMix = built.audioMix
            }
        }
    }

    func layout(for channelID: UUID) -> VideoChannelLayout {
        channelLayouts[channelID] ?? VideoChannelLayout.base(channelID: channelID)
    }

    func rowHeight(for channelID: UUID) -> CGFloat {
        layout(for: channelID).rowHeight
    }

    func updateLayout(_ layout: VideoChannelLayout) {
        var next = layout
        next.clamp()
        channelLayouts[layout.channelID] = next
    }

    func setRowHeight(_ height: CGFloat, for channelID: UUID) {
        var next = layout(for: channelID)
        next.rowHeight = height
        next.clamp()
        channelLayouts[channelID] = next
    }

    func selectChannel(_ channelID: UUID) {
        selectedChannelID = channelID
        if selectedTimelineID == nil || timeline.first(where: { $0.id == selectedTimelineID })?.channelID != channelID {
            selectedTimelineID = timeline.first(where: { $0.channelID == channelID })?.id
        }
    }

    func channelShowsVideo(_ channelID: UUID, at time: TimeInterval) -> Bool {
        guard channelPlayers[channelID] != nil else { return false }
        return timeline.contains { item in
            item.channelID == channelID
                && item.includesVideo
                && time >= item.timelineStart
                && time < item.timelineStart + item.trimmedDuration
        } || (abs(time - timelineDuration) < 0.02 && timeline.contains { $0.channelID == channelID && $0.includesVideo && abs(($0.timelineStart + $0.trimmedDuration) - timelineDuration) < 0.05 })
    }

    private func ensureChannelLayout(for channelID: UUID) {
        guard channelLayouts[channelID] == nil else { return }
        let index = channelOrder.firstIndex(of: channelID) ?? 0
        let generated = timeline.contains { $0.channelID == channelID && $0.generated != nil }
        if generated || index == 0 || channelOrder.count == 1 {
            channelLayouts[channelID] = .base(channelID: channelID)
        } else {
            channelLayouts[channelID] = .pictureInPicture(channelID: channelID, index: index)
        }
    }

    /// Prefer the selected clip when the playhead is inside it; otherwise the topmost channel.
    private func timelineClip(at time: TimeInterval) -> VideoTimelineItem? {
        if let selectedID = selectedTimelineID,
           let selected = timeline.first(where: { $0.id == selectedID }),
           time >= selected.timelineStart,
           time < selected.timelineStart + selected.trimmedDuration {
            return selected
        }
        for channelID in channelOrder.reversed() {
            let hits = timeline.filter { item in
                item.channelID == channelID
                    && time >= item.timelineStart
                    && time < item.timelineStart + item.trimmedDuration
            }
            if let hit = hits.max(by: { $0.timelineStart < $1.timelineStart }) {
                return hit
            }
        }
        if abs(time - timelineDuration) < 0.02 {
            return timeline.max(by: {
                ($0.timelineStart + $0.trimmedDuration) < ($1.timelineStart + $1.trimmedDuration)
            })
        }
        return nil
    }

    func seek(to time: TimeInterval) {
        let clamped = min(max(0, time), max(timelineDuration, 0))
        playhead = clamped
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        for channelPlayer in channelPlayers.values {
            channelPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        for channelPlayer in channelRowPlayers.values {
            channelPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        refreshChannelThumbnails(force: true)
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
            playChannelPlayers()
            isPlaying = true
            statusMessage = nil
            return
        }
        player.play()
        playChannelPlayers()
        isPlaying = true
        statusMessage = nil
    }

    func pause() {
        player?.pause()
        pauseChannelPlayers()
        isPlaying = false
    }

    private func playChannelPlayers() {
        for channelPlayer in channelPlayers.values {
            channelPlayer.play()
        }
        for channelPlayer in channelRowPlayers.values {
            channelPlayer.play()
        }
    }

    private func pauseChannelPlayers() {
        for channelPlayer in channelPlayers.values {
            channelPlayer.pause()
        }
        for channelPlayer in channelRowPlayers.values {
            channelPlayer.pause()
        }
    }

    func exportMovie() {
        guard !timeline.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = "DagoDesk-Edit.mp4"
        panel.canCreateDirectories = true
        panel.message = "Export the timeline as an MP4 movie"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isExporting = true
        statusMessage = "Exporting…"
        lastError = nil
        pause()
        TransferStatus.beginExport(title: "Exporting video…", detail: url.lastPathComponent, fraction: nil)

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
                export.audioMix = built.audioMix
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                let progress = TransferExportProgress.poll(export, title: "Exporting video…", detail: url.lastPathComponent)
                defer { progress.cancel() }
                try await Self.runExport(export)
                await MainActor.run {
                    self.isExporting = false
                    self.statusMessage = "Exported \(url.lastPathComponent)"
                    TransferStatus.succeed("Exported \(url.lastPathComponent)")
                    NotificationCenter.default.post(name: .dagoMailOfficeFilesChanged, object: nil)
                    self.lastError = nil
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.lastError = error.localizedDescription
                    self.statusMessage = error.localizedDescription
                    TransferStatus.fail("Couldn’t export video", detail: error.localizedDescription)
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
                                domain: "DagoDesk.VideoEditor",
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
            channelThumbnails = [:]
            return false
        }

        reconcileCrossDissolves()

        do {
            let built = try await buildComposition()
            guard generation == rebuildGeneration else { return false }

            let item = AVPlayerItem(asset: built.composition)
            if let videoComposition = built.videoComposition,
               videoComposition.renderSize.width >= 2,
               videoComposition.renderSize.height >= 2 {
                item.videoComposition = videoComposition
            }
            item.audioMix = built.audioMix
            let newPlayer = AVPlayer(playerItem: item)
            guard generation == rebuildGeneration else { return false }

            self.player = newPlayer
            let builtChannels = await self.buildChannelPlayers()
            self.channelPlayers = builtChannels.preview
            self.channelRowPlayers = builtChannels.rows
            guard generation == rebuildGeneration else { return false }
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
        for channelPlayer in channelPlayers.values {
            channelPlayer.pause()
            channelPlayer.replaceCurrentItem(with: nil)
        }
        for channelPlayer in channelRowPlayers.values {
            channelPlayer.pause()
            channelPlayer.replaceCurrentItem(with: nil)
        }
        channelPlayers = [:]
        channelRowPlayers = [:]
    }

    /// Preview and row each need their own player; one AVPlayer cannot drive two views.
    private func buildChannelPlayers() async -> (preview: [UUID: AVPlayer], rows: [UUID: AVPlayer]) {
        var preview: [UUID: AVPlayer] = [:]
        var rows: [UUID: AVPlayer] = [:]
        for channelID in channelOrder {
            if let player = await makeChannelPlayer(channelID: channelID) {
                preview[channelID] = player
            }
            if let player = await makeChannelPlayer(channelID: channelID) {
                rows[channelID] = player
            }
        }
        return (preview, rows)
    }

    private func makeChannelPlayer(channelID: UUID) async -> AVPlayer? {
        guard let composition = try? await buildChannelVideoComposition(channelID: channelID) else { return nil }
        let item = AVPlayerItem(asset: composition.asset)
        if let videoComposition = composition.videoComposition {
            item.videoComposition = videoComposition
        }
        let channelPlayer = AVPlayer(playerItem: item)
        channelPlayer.isMuted = true
        return channelPlayer
    }

    private struct ChannelVideoComposition {
        let asset: AVMutableComposition
        let videoComposition: AVMutableVideoComposition?
    }

    private func buildChannelVideoComposition(channelID: UUID) async throws -> ChannelVideoComposition? {
        let items = timeline
            .filter { $0.channelID == channelID }
            .sorted { $0.timelineStart < $1.timelineStart }
        let composition = AVMutableComposition()
        let lanes = Self.compositionLanes(items, start: { $0.timelineStart }, duration: { $0.trimmedDuration })
        var layers: [AVMutableVideoCompositionLayerInstruction] = []
        var renderSize = CGSize(width: 1280, height: 720)
        var inserted = false
        var pending: [(AVMutableVideoCompositionLayerInstruction, CMTime, CGAffineTransform, CGSize)] = []
        var maskLayers: [VideoInspectorLayer] = []

        for lane in lanes {
            guard let videoTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
            var laneInserted = false
            for item in lane {
                let fileURL = resolveAccessibleURL(for: item) ?? item.sourceURL
                let asset = AVURLAsset(url: fileURL)
                guard item.includesVideo else { continue }
                guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else { continue }
                let range = CMTimeRange(
                    start: CMTime(seconds: item.inPoint, preferredTimescale: 600),
                    end: CMTime(seconds: item.outPoint, preferredTimescale: 600)
                )
                guard range.duration.seconds > 0 else { continue }
                let at = CMTime(seconds: item.timelineStart, preferredTimescale: 600)
                try videoTrack.insertTimeRange(range, of: sourceVideo, at: at)
                Self.scaleInsertedRange(videoTrack, at: at, sourceDuration: range.duration, item: item)
                let preferred = try await sourceVideo.load(.preferredTransform)
                let natural = try await sourceVideo.load(.naturalSize)
                let upright = Self.uprightRenderSize(naturalSize: natural, preferredTransform: preferred)
                if !inserted {
                    renderSize = upright
                }
                pending.append((layer, at, preferred, natural))
                maskLayers.append(VideoInspectorLayer(
                    trackID: videoTrack.trackID,
                    clipID: item.id,
                    start: item.timelineStart,
                    duration: item.trimmedDuration,
                    fadeIn: item.fadeIn,
                    fadeOut: item.fadeOut,
                    effects: item.effects,
                    preferredTransform: preferred,
                    naturalSize: natural,
                    destination: .zero,
                    appliesClipTransform: false
                ))
                VideoClipEffectStore.shared.set(item.id, item.effects)
                inserted = true
                laneInserted = true
            }
            if laneInserted {
                applyOpacity(layer, items: lane, peers: items)
                layers.append(layer)
            }
        }
        guard inserted else { return nil }

        let safeRender = CGSize(
            width: max(renderSize.width.rounded(), 16),
            height: max(renderSize.height.rounded(), 16)
        )
        for (layer, at, preferred, natural) in pending {
            layer.setTransform(
                Self.uprightTransform(
                    naturalSize: natural,
                    preferredTransform: preferred,
                    renderSize: safeRender,
                    destination: CGRect(origin: .zero, size: safeRender)
                ),
                at: at
            )
        }
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
        instruction.layerInstructions = layers
        let vc = AVMutableVideoComposition()
        vc.instructions = [instruction]
        vc.renderSize = safeRender
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        if items.contains(where: { $0.effects.usesMask }) {
            let masked = AVMutableVideoComposition()
            masked.customVideoCompositorClass = VideoInspectorCompositor.self
            masked.renderSize = safeRender
            masked.frameDuration = CMTime(value: 1, timescale: 30)
            let placed = maskLayers.map { layer -> VideoInspectorLayer in
                var next = layer
                next.destination = CGRect(origin: .zero, size: safeRender)
                return next
            }
            masked.instructions = [
                VideoInspectorInstruction(
                    timeRange: CMTimeRange(start: .zero, duration: composition.duration),
                    layers: placed,
                    renderSize: safeRender,
                    previewGradeOnly: true
                )
            ]
            return ChannelVideoComposition(asset: composition, videoComposition: masked)
        }
        return ChannelVideoComposition(asset: composition, videoComposition: vc)
    }

    private func applyOpacity(
        _ layer: AVMutableVideoCompositionLayerInstruction,
        items: [VideoTimelineItem],
        peers: [VideoTimelineItem]
    ) {
        layer.setOpacity(0, at: .zero)
        for item in items {
            let fades = displayedFades(for: item)
            Self.applyOpacityFades(
                layer,
                start: item.timelineStart,
                duration: item.trimmedDuration,
                fadeIn: fades.fadeIn,
                fadeOut: fades.fadeOut,
                opacity: Float(min(max(item.effects.opacity / 100, 0), 1))
            )
        }
    }

    private static func applyOpacityFades(
        _ layer: AVMutableVideoCompositionLayerInstruction,
        start: TimeInterval,
        duration: TimeInterval,
        fadeIn: TimeInterval,
        fadeOut: TimeInterval,
        opacity: Float = 1
    ) {
        let end = start + duration
        let full = min(max(opacity, 0), 1)
        if fadeIn > 0.02 {
            layer.setOpacityRamp(
                fromStartOpacity: 0,
                toEndOpacity: full,
                timeRange: timeRange(start, start + fadeIn)
            )
        } else {
            layer.setOpacity(full, at: cmTime(start))
        }
        if fadeOut > 0.02 {
            layer.setOpacityRamp(
                fromStartOpacity: full,
                toEndOpacity: 0,
                timeRange: timeRange(end - fadeOut, end)
            )
        } else {
            layer.setOpacity(0, at: cmTime(end))
        }
    }

    private static func scaleInsertedRange(
        _ track: AVMutableCompositionTrack,
        at: CMTime,
        sourceDuration: CMTime,
        item: VideoTimelineItem
    ) {
        guard abs(item.playbackRate - 1) > 0.001, sourceDuration.seconds > 0 else { return }
        let inserted = CMTimeRange(start: at, duration: sourceDuration)
        let scaled = CMTime(seconds: item.trimmedDuration, preferredTimescale: 600)
        track.scaleTimeRange(inserted, toDuration: scaled)
    }

    private static func applyVolumeFades(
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
                timeRange: timeRange(start, start + fadeIn)
            )
        } else {
            params.setVolume(volume, at: cmTime(start))
        }
        if fadeOut > 0.02 {
            params.setVolumeRamp(
                fromStartVolume: volume,
                toEndVolume: 0,
                timeRange: timeRange(end - fadeOut, end)
            )
        } else {
            params.setVolume(0, at: cmTime(end))
        }
    }

    private static func cmTime(_ seconds: TimeInterval) -> CMTime {
        CMTime(seconds: max(0, seconds), preferredTimescale: 600)
    }

    private static func timeRange(_ start: TimeInterval, _ end: TimeInterval) -> CMTimeRange {
        CMTimeRange(start: cmTime(start), end: cmTime(max(end, start + 0.02)))
    }

    private func refreshChannelThumbnails(force: Bool) {
        let now = playhead
        if !force, abs(now - lastThumbnailRefresh) < 0.2 { return }
        lastThumbnailRefresh = now
        thumbnailGeneration += 1
        let generation = thumbnailGeneration
        let snapshot = timeline
        let order = channelOrder
        Task {
            var images: [UUID: NSImage] = [:]
            for channelID in order {
                guard let item = snapshot.first(where: {
                    $0.channelID == channelID
                        && $0.includesVideo
                        && now >= $0.timelineStart
                        && now < $0.timelineStart + $0.trimmedDuration
                }) ?? snapshot.last(where: { $0.channelID == channelID && $0.includesVideo && abs(now - timelineDuration) < 0.05 }) else {
                    continue
                }
                let fileURL = resolveAccessibleURL(for: item) ?? item.sourceURL
                let asset = AVURLAsset(url: fileURL)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 480, height: 270)
                let sourceTime = item.sourceTime(atTimelineOffset: now - item.timelineStart)
                let cm = CMTime(seconds: min(sourceTime, max(item.outPoint - 0.04, item.inPoint)), preferredTimescale: 600)
                if let cg = try? await generator.image(at: cm).image {
                    images[channelID] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                } else if let still = NSImage(contentsOf: fileURL) {
                    images[channelID] = still
                }
            }
            guard generation == thumbnailGeneration else { return }
            channelThumbnails = images
        }
    }

    private struct BuiltComposition {
        let composition: AVMutableComposition
        let videoComposition: AVMutableVideoComposition?
        let audioMix: AVMutableAudioMix?
    }

    private func buildComposition() async throws -> BuiltComposition {
        let composition = AVMutableComposition()
        let timelineEnd = CMTime(seconds: max(timelineDuration, 0), preferredTimescale: 600)
        guard timelineEnd.seconds > 0 else { throw ExportError.emptyTimeline }

        var renderSize = CGSize(width: 1280, height: 720)
        var hasVideo = false
        var insertedMedia = false
        var layerInstructions: [AVMutableVideoCompositionLayerInstruction] = []
        var pendingTransforms: [(AVMutableVideoCompositionLayerInstruction, UUID, CMTime, CGAffineTransform, CGSize)] = []
        var audioParams: [AVMutableAudioMixInputParameters] = []
        var maskLayers: [VideoInspectorLayer] = []

        // V1 is the bottom layer; later channels composite on top while they have a clip.
        // Overlapping clips on one channel use extra tracks so both can play through the overlap.
        for channelID in channelOrder {
            let items = timeline
                .filter { $0.channelID == channelID }
                .sorted { $0.timelineStart < $1.timelineStart }
            guard !items.isEmpty else { continue }
            let lanes = Self.compositionLanes(items, start: { $0.timelineStart }, duration: { $0.trimmedDuration })

            for lane in lanes {
                var videoTrack: AVMutableCompositionTrack?
                var audioTrack: AVMutableCompositionTrack?
                var layer: AVMutableVideoCompositionLayerInstruction?
                var laneVideo: [VideoTimelineItem] = []
                var laneAudio: [VideoTimelineItem] = []

                for item in lane {
                    let fileURL = resolveAccessibleURL(for: item) ?? item.sourceURL
                    let asset = AVURLAsset(url: fileURL)
                    let inTime = CMTime(seconds: item.inPoint, preferredTimescale: 600)
                    let outTime = CMTime(seconds: item.outPoint, preferredTimescale: 600)
                    let range = CMTimeRange(start: inTime, end: outTime)
                    guard range.duration.seconds > 0 else { continue }
                    let at = CMTime(seconds: item.timelineStart, preferredTimescale: 600)

                    if item.includesVideo, let sourceVideo = try await asset.loadTracks(withMediaType: .video).first {
                        if videoTrack == nil {
                            videoTrack = composition.addMutableTrack(
                                withMediaType: .video,
                                preferredTrackID: kCMPersistentTrackID_Invalid
                            )
                            if let videoTrack {
                                layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
                            }
                        }
                        guard let videoTrack, let layer else { continue }
                        try videoTrack.insertTimeRange(range, of: sourceVideo, at: at)
                        Self.scaleInsertedRange(videoTrack, at: at, sourceDuration: range.duration, item: item)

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
                        pendingTransforms.append((layer, channelID, at, preferred, natural))
                        maskLayers.append(VideoInspectorLayer(
                            trackID: videoTrack.trackID,
                            clipID: item.id,
                            start: item.timelineStart,
                            duration: item.trimmedDuration,
                            fadeIn: item.fadeIn,
                            fadeOut: item.fadeOut,
                            effects: item.effects,
                            preferredTransform: preferred,
                            naturalSize: natural,
                            destination: .zero,
                            appliesClipTransform: true
                        ))
                        VideoClipEffectStore.shared.set(item.id, item.effects)
                        hasVideo = true
                        insertedMedia = true
                        laneVideo.append(item)
                    }
                    if item.includesAudio, let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first {
                        if audioTrack == nil {
                            audioTrack = composition.addMutableTrack(
                                withMediaType: .audio,
                                preferredTrackID: kCMPersistentTrackID_Invalid
                            )
                        }
                        if let audioTrack {
                            try audioTrack.insertTimeRange(range, of: sourceAudio, at: at)
                            Self.scaleInsertedRange(audioTrack, at: at, sourceDuration: range.duration, item: item)
                            insertedMedia = true
                            laneAudio.append(item)
                        }
                    }
                }

                if let layer, !laneVideo.isEmpty {
                    applyOpacity(layer, items: laneVideo, peers: items)
                    layerInstructions.append(layer)
                }
                if let audioTrack, !laneAudio.isEmpty {
                    let params = AVMutableAudioMixInputParameters(track: audioTrack)
                    params.setVolume(0, at: .zero)
                    for item in laneAudio {
                        let fades = displayedFades(for: item)
                        Self.applyVolumeFades(
                            params,
                            start: item.timelineStart,
                            duration: item.trimmedDuration,
                            fadeIn: fades.fadeIn,
                            fadeOut: fades.fadeOut,
                            volume: item.effects.linearVolume
                        )
                    }
                    audioEffectBox.update(laneAudio.last?.effects ?? VideoClipEffects())
                    VideoAudioTap.attach(audioEffectBox, to: params)
                    audioParams.append(params)
                }
            }
        }

        if !insertedMedia {
            throw ExportError.emptyTimeline
        }

        var videoComposition: AVMutableVideoComposition?
        // 0×0 renderSize crashes the video compositor (EXC_BAD_ACCESS in a decoder Task).
        let safeWidth = max(renderSize.width.rounded(), 16)
        let safeHeight = max(renderSize.height.rounded(), 16)
        let safeRender = CGSize(width: safeWidth, height: safeHeight)

        if hasVideo, safeWidth >= 2, safeHeight >= 2, !layerInstructions.isEmpty {
            for (layer, channelID, at, preferred, natural) in pendingTransforms {
                let layout = layout(for: channelID)
                let destination = CGRect(
                    x: layout.x * safeRender.width,
                    y: layout.y * safeRender.height,
                    width: layout.width * safeRender.width,
                    height: layout.height * safeRender.height
                )
                let clip = timeline.first {
                    $0.channelID == channelID && abs($0.timelineStart - at.seconds) < 0.02
                }
                let effects = clip?.effects ?? VideoClipEffects()
                var fixup = Self.uprightTransform(
                    naturalSize: natural,
                    preferredTransform: preferred,
                    renderSize: safeRender,
                    destination: destination,
                    fill: effects.spatialConform == "Fill"
                )
                fixup = Self.inspectorTransform(fixup, effects: effects, destination: destination)
                layer.setTransform(fixup, at: at)
            }
            let instruction = AVMutableVideoCompositionInstruction()
            let composedDuration = composition.duration.seconds > 0 ? composition.duration : timelineEnd
            instruction.timeRange = CMTimeRange(start: .zero, duration: composedDuration)
            instruction.layerInstructions = layerInstructions
            let vc = AVMutableVideoComposition()
            vc.instructions = [instruction]
            vc.renderSize = safeRender
            vc.frameDuration = CMTime(value: 1, timescale: 30)
            videoComposition = vc
            if timeline.contains(where: { $0.effects.usesMask }) {
                let masked = AVMutableVideoComposition()
                masked.customVideoCompositorClass = VideoInspectorCompositor.self
                masked.renderSize = safeRender
                masked.frameDuration = CMTime(value: 1, timescale: 30)
                let placed = maskLayers.map { layer -> VideoInspectorLayer in
                    var next = layer
                    if let channelID = timeline.first(where: { $0.id == layer.clipID })?.channelID {
                        let layout = layout(for: channelID)
                        next.destination = CGRect(
                            x: layout.x * safeRender.width,
                            y: layout.y * safeRender.height,
                            width: layout.width * safeRender.width,
                            height: layout.height * safeRender.height
                        )
                    } else {
                        next.destination = CGRect(origin: .zero, size: safeRender)
                    }
                    return next
                }
                masked.instructions = [
                    VideoInspectorInstruction(
                        timeRange: instruction.timeRange,
                        layers: placed,
                        renderSize: safeRender,
                        previewGradeOnly: false
                    )
                ]
                videoComposition = masked
            }
        }

        let audioMix: AVMutableAudioMix?
        if audioParams.isEmpty {
            audioMix = nil
        } else {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioParams
            audioMix = mix
        }
        return BuiltComposition(composition: composition, videoComposition: videoComposition, audioMix: audioMix)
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

    /// Transform that places the oriented frame into `destination` on the render canvas.
    private static func uprightTransform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        renderSize: CGSize,
        destination: CGRect,
        fill: Bool = false
    ) -> CGAffineTransform {
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        var transform = preferredTransform
        // preferredTransform can leave the frame in negative coordinates — shift into view.
        transform = transform.concatenating(
            CGAffineTransform(translationX: -oriented.origin.x, y: -oriented.origin.y)
        )
        let upright = CGSize(width: abs(oriented.width), height: abs(oriented.height))
        let box = destination.width >= 2 && destination.height >= 2
            ? destination
            : CGRect(origin: .zero, size: renderSize)
        if upright.width > 0.1, upright.height > 0.1 {
            let scale = fill
                ? max(box.width / upright.width, box.height / upright.height)
                : min(box.width / upright.width, box.height / upright.height)
            let scaledW = upright.width * scale
            let scaledH = upright.height * scale
            let tx = box.minX + (box.width - scaledW) / 2
            let ty = box.minY + (box.height - scaledH) / 2
            transform = transform
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: tx, y: ty))
        }
        return transform
    }

    /// Applies inspector position, scale, and rotation around the clip anchor.
    private static func inspectorTransform(
        _ base: CGAffineTransform,
        effects: VideoClipEffects,
        destination: CGRect
    ) -> CGAffineTransform {
        guard effects.transformEnabled else { return base }
        let scaleX = CGFloat(effects.scaleAll / 100 * effects.scaleX / 100)
        let scaleY = CGFloat(effects.scaleAll / 100 * effects.scaleY / 100)
        if abs(effects.positionX) < 0.01, abs(effects.positionY) < 0.01,
           abs(effects.rotation) < 0.01, abs(scaleX - 1) < 0.001, abs(scaleY - 1) < 0.001 {
            return base
        }
        let anchor = CGPoint(
            x: destination.midX + CGFloat(effects.anchorX),
            y: destination.midY + CGFloat(effects.anchorY)
        )
        var extra = CGAffineTransform.identity
        extra = extra.translatedBy(x: anchor.x + CGFloat(effects.positionX), y: anchor.y + CGFloat(effects.positionY))
        extra = extra.rotated(by: CGFloat(effects.rotation * .pi / 180))
        extra = extra.scaledBy(x: scaleX, y: scaleY)
        extra = extra.translatedBy(x: -anchor.x, y: -anchor.y)
        return base.concatenating(extra)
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
                self.syncChannelPlayers(to: seconds)
                self.refreshChannelThumbnails(force: false)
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

    private func syncChannelPlayers(to seconds: TimeInterval) {
        guard isPlaying else { return }
        let players = Array(channelPlayers.values) + Array(channelRowPlayers.values)
        for channelPlayer in players {
            let current = channelPlayer.currentTime().seconds
            if current.isFinite, abs(current - seconds) > 0.12 {
                channelPlayer.seek(
                    to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero,
                    toleranceAfter: .zero
                )
            }
            if channelPlayer.rate == 0 {
                channelPlayer.play()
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
        !bin.isEmpty || !timeline.isEmpty || projectURL != nil
    }

    func newEmptyProject() {
        loadingProject = true
        pause()
        tearDownPlayer()
        bin = []
        timeline = []
        crossDissolves = []
        channelOrder = []
        channelLayouts = [:]
        channelNames = [:]
        channelThumbnails = [:]
        selectedBinID = nil
        selectedTimelineID = nil
        selectedChannelID = nil
        playhead = 0
        projectURL = nil
        projectName = "Untitled Project"
        statusMessage = "New video project."
        lastError = nil
        loadingProject = false
        savedSnapshot = projectSnapshot()
        isDirty = false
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
        panel.allowedContentTypes = [VideoProjectFile.projectType]
        panel.nameFieldStringValue = projectFileName()
        panel.canCreateDirectories = true
        panel.message = "Save this video project. Export still renders the movie."
        OfficeSaveFolder.shared.prepareSavePanel(panel, folder: folder)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeProject(to: url)
    }

    func saveIntoFolder(_ folder: URL) {
        DocumentTabSaveDrag.shared.end()
        let destination = folder.appendingPathComponent(projectFileName())
        if projectURL != nil, FileManager.default.fileExists(atPath: destination.path) == false || destination.standardizedFileURL == projectURL?.standardizedFileURL {
            writeProject(to: destination)
            return
        }
        if projectURL == nil {
            saveAs(folder: folder)
            return
        }
        writeProject(to: destination)
    }

    @discardableResult
    func openProject(at url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(VideoProjectFile.self, from: data) else {
            statusMessage = "\(url.lastPathComponent) could not be opened."
            lastError = statusMessage
            return false
        }
        apply(file)
        projectURL = url
        projectName = url.lastPathComponent
        savedSnapshot = projectSnapshot()
        isDirty = false
        statusMessage = "Opened \(url.lastPathComponent)"
        lastError = nil
        return true
    }

    func saveAsPDF() {
        writePreviewPDF(panelMessage: "Save this video frame as a PDF")
    }

    func printAsPDF() {
        writePreviewPDF(panelMessage: "Print this video frame as a PDF")
    }

    func printPreview() {
        Task {
            guard let image = await currentFrameImage() else {
                statusMessage = "The current frame could not be printed."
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
    }

    private func writePreviewPDF(panelMessage: String) {
        let suggested = ((projectName as NSString).deletingPathExtension) + ".pdf"
        Task {
            guard let image = await currentFrameImage(), let data = Self.pdfData(from: image) else {
                statusMessage = "The current frame could not be saved as a PDF."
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
    }

    private func currentFrameImage() async -> NSImage? {
        guard let item = player?.currentItem else { return await fallbackFrameImage() }
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.appliesPreferredTrackTransform = true
        generator.videoComposition = item.videoComposition
        let time = CMTime(seconds: playhead, preferredTimescale: 600)
        do {
            let cgImage = try generator.copyCGImage(at: time, actualTime: nil)
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        } catch {
            return await fallbackFrameImage()
        }
    }

    private func fallbackFrameImage() async -> NSImage? {
        guard let clip = timeline.first(where: { playhead >= $0.timelineStart && playhead <= $0.timelineStart + $0.trimmedDuration }) ?? timeline.first else {
            return nil
        }
        let url = resolveAccessibleURL(for: clip) ?? clip.sourceURL
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let sourceTime = clip.inPoint + max(0, playhead - clip.timelineStart)
        let time = CMTime(seconds: sourceTime, preferredTimescale: 600)
        guard let cgImage = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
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
        return stem + "." + VideoProjectFile.projectExtension
    }

    @discardableResult
    private func writeProject(to url: URL) -> Bool {
        guard let data = encodedProject() else {
            statusMessage = "The video project could not be saved."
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

    private func makeProjectFile() -> VideoProjectFile {
        VideoProjectFile(
            bin: bin.map {
                VideoProjectFile.BinClip(
                    id: $0.id,
                    path: $0.url.path,
                    displayName: $0.displayName,
                    duration: $0.duration,
                    isAudioOnly: $0.isAudioOnly,
                    hasAudio: $0.hasAudio,
                    isStillImage: $0.isStillImage,
                    bookmark: $0.bookmark,
                    generated: $0.generated,
                    pendingEffects: $0.pendingEffects
                )
            },
            timeline: timeline.map {
                VideoProjectFile.TimelineClip(
                    id: $0.id,
                    binClipID: $0.binClipID,
                    channelID: $0.channelID,
                    displayName: $0.displayName,
                    path: $0.sourceURL.path,
                    inPoint: $0.inPoint,
                    outPoint: $0.outPoint,
                    timelineStart: $0.timelineStart,
                    bookmark: $0.bookmark,
                    fadeIn: $0.fadeIn,
                    fadeOut: $0.fadeOut,
                    includesAudio: $0.includesAudio,
                    includesVideo: $0.includesVideo,
                    effects: $0.effects,
                    generated: $0.generated
                )
            },
            channelOrder: channelOrder,
            layouts: channelLayouts.values.sorted { $0.channelID.uuidString < $1.channelID.uuidString }.map {
                VideoProjectFile.Layout(
                    channelID: $0.channelID,
                    x: Double($0.x),
                    y: Double($0.y),
                    width: Double($0.width),
                    height: Double($0.height),
                    rowHeight: Double($0.rowHeight)
                )
            },
            channelNames: Dictionary(uniqueKeysWithValues: channelNames.map { ($0.key.uuidString, $0.value) }),
            playhead: playhead,
            transitions: crossDissolves.map {
                VideoProjectFile.Transition(
                    id: $0.id,
                    earlierID: $0.earlierID,
                    laterID: $0.laterID,
                    duration: $0.duration
                )
            }
        )
    }

    private func apply(_ file: VideoProjectFile) {
        loadingProject = true
        pause()
        tearDownPlayer()
        bin = file.bin.map { clip in
            let url = resolvedMediaURL(path: clip.path, bookmark: clip.bookmark)
            var restored = VideoBinClip(
                id: clip.id,
                url: url,
                displayName: clip.displayName,
                duration: clip.duration,
                isAudioOnly: clip.isAudioOnly,
                hasAudio: clip.hasAudio ?? true,
                isStillImage: clip.isStillImage ?? (url.pathExtension.lowercased() == "png"),
                bookmark: clip.bookmark,
                generated: clip.generated
            )
            restored.pendingEffects = clip.pendingEffects
            return restored
        }
        timeline = file.timeline.map { item in
            var clip = VideoTimelineItem(
                id: item.id,
                binClipID: item.binClipID,
                displayName: item.displayName,
                sourceURL: resolvedMediaURL(path: item.path, bookmark: item.bookmark),
                inPoint: item.inPoint,
                outPoint: item.outPoint,
                timelineStart: item.timelineStart,
                channelID: item.channelID,
                bookmark: item.bookmark
            )
            clip.fadeIn = item.fadeIn
            clip.fadeOut = item.fadeOut
            clip.includesAudio = item.includesAudio ?? true
            clip.includesVideo = item.includesVideo ?? true
            clip.effects = item.effects ?? VideoClipEffects()
            clip.generated = item.generated ?? file.bin.first(where: { $0.id == item.binClipID })?.generated
            if clip.generated != nil {
                clip.includesAudio = false
            }
            return clip
        }
        channelOrder = file.channelOrder
        channelLayouts = Dictionary(uniqueKeysWithValues: file.layouts.map {
            ($0.channelID, VideoChannelLayout(
                channelID: $0.channelID,
                x: CGFloat($0.x),
                y: CGFloat($0.y),
                width: CGFloat($0.width),
                height: CGFloat($0.height),
                rowHeight: CGFloat($0.rowHeight)
            ))
        })
        channelNames = Dictionary(uniqueKeysWithValues: file.channelNames.compactMap { key, value in
            UUID(uuidString: key).map { ($0, value) }
        })
        crossDissolves = (file.transitions ?? []).map {
            VideoCrossDissolve(id: $0.id, earlierID: $0.earlierID, laterID: $0.laterID, duration: $0.duration)
        }
        selectedBinID = bin.first?.id
        selectedTimelineID = timeline.first?.id
        selectedChannelID = channelOrder.first
        playhead = min(max(0, file.playhead), timelineDuration)
        loadingProject = false
        if bin.contains(where: { $0.generated != nil }) {
            Task { await restoreGeneratedMedia() }
        } else {
            rebuildPlayerComposition()
        }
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

// MARK: - Preview player

/// One channel’s video in the preview canvas. Drag to move; drag the corner to resize.
private struct PreviewChannelLayer: View {
    let channelID: UUID
    let player: AVPlayer
    let canvas: CGSize
    let layout: VideoChannelLayout
    let effects: VideoClipEffects
    let selected: Bool
    let accent: Color
    let onSelect: () -> Void
    let onChange: (VideoChannelLayout) -> Void
    var onMaskChange: (CGPoint, CGSize) -> Void = { _, _ in }
    var onMaskPoint: (Int, CGPoint) -> Void = { _, _ in }

    @State private var moveOrigin: VideoChannelLayout?
    @State private var resizeOrigin: VideoChannelLayout?
    @State private var maskMoveOrigin: CGPoint?
    @State private var maskResizeOrigin: CGSize?

    var body: some View {
        let width = max(layout.width * canvas.width, 48)
        let height = max(layout.height * canvas.height, 36)
        ZStack(alignment: .bottomTrailing) {
            VideoEditorPlayerView(player: player, fill: effects.spatialConform == "Fill")
                .allowsHitTesting(false)
                .modifier(VideoInspectorPreviewModifier(effects: effects, size: CGSize(width: width, height: height)))
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            onSelect()
                            let origin = moveOrigin ?? layout
                            if moveOrigin == nil { moveOrigin = layout }
                            var next = origin
                            next.x = origin.x + value.translation.width / max(canvas.width, 1)
                            next.y = origin.y + value.translation.height / max(canvas.height, 1)
                            onChange(next)
                        }
                        .onEnded { _ in moveOrigin = nil }
                )
                .onTapGesture { onSelect() }

            if selected {
                Circle()
                    .fill(accent)
                    .frame(width: 14, height: 14)
                    .padding(6)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let origin = resizeOrigin ?? layout
                                if resizeOrigin == nil { resizeOrigin = layout }
                                var next = origin
                                next.width = origin.width + value.translation.width / max(canvas.width, 1)
                                next.height = origin.height + value.translation.height / max(canvas.height, 1)
                                onChange(next)
                            }
                            .onEnded { _ in resizeOrigin = nil }
                    )
                    .help("Drag to resize this channel’s video")
            }
            if selected, effects.usesMask, effects.maskKind == "Shape" {
                if effects.shapeUsePoints {
                    shapePointHandles(width: width, height: height)
                } else {
                    shapeMaskHandle(width: width, height: height)
                }
            }
        }
        .frame(width: width, height: height)
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(selected ? accent : Color.white.opacity(0.35), lineWidth: selected ? 2 : 1)
                .allowsHitTesting(false)
        )
        .offset(x: layout.x * canvas.width, y: layout.y * canvas.height)
    }

    private func shapePointHandles(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            ForEach(Array(effects.shapePoints.enumerated()), id: \.offset) { _, point in
                Circle()
                    .fill(accent)
                    .frame(width: 14, height: 14)
                    .position(x: CGFloat(point.x) * width, y: CGFloat(point.y) * height)
                    .allowsHitTesting(false)
            }
            ShapeMaskPointDragView(points: effects.shapePoints, onMove: onMaskPoint)
                .frame(width: width, height: height)
        }
        .frame(width: width, height: height)
        .help("Drag a control point to edit the Shape Mask")
    }

    private func shapeMaskHandle(width: CGFloat, height: CGFloat) -> some View {
        let scale = CGFloat(max(effects.shapeScale / 100, 0.05))
        let maskW = max(CGFloat(effects.shapeRadius) * scale * CGFloat(effects.shapeScaleX / 100) * 2 / 1200 * width, 24)
        let maskH = max(CGFloat(effects.shapeRadius) * scale * CGFloat(effects.shapeScaleY / 100) * 2 / 750 * height, 24)
        let x = CGFloat((effects.shapeX + effects.shapePosX) / 1200) * width - maskW / 2
        let y = CGFloat((effects.shapeY + effects.shapePosY) / 750) * height - maskH / 2
        return ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: max(CGFloat(effects.shapeCurvature) / 100 * min(maskW, maskH) / 2, 2), style: .continuous)
                .strokeBorder(accent, lineWidth: 2)
                .rotationEffect(.degrees(effects.shapeRotation))
            .frame(width: maskW, height: maskH)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let origin = maskMoveOrigin ?? CGPoint(
                            x: (effects.shapeX + effects.shapePosX) / 1200,
                            y: (effects.shapeY + effects.shapePosY) / 750
                        )
                        if maskMoveOrigin == nil { maskMoveOrigin = origin }
                        onMaskChange(
                            CGPoint(
                                x: origin.x + value.translation.width / max(width, 1),
                                y: origin.y + value.translation.height / max(height, 1)
                            ),
                            CGSize(
                                width: maskW / max(width, 1),
                                height: maskH / max(height, 1)
                            )
                        )
                    }
                    .onEnded { _ in maskMoveOrigin = nil }
            )
            Circle()
                .fill(accent)
                .frame(width: 12, height: 12)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            let origin = maskResizeOrigin ?? CGSize(width: maskW / max(width, 1), height: maskH / max(height, 1))
                            if maskResizeOrigin == nil { maskResizeOrigin = origin }
                            onMaskChange(
                                CGPoint(
                                    x: (effects.shapeX + effects.shapePosX) / 1200,
                                    y: (effects.shapeY + effects.shapePosY) / 750
                                ),
                                CGSize(
                                    width: origin.width + value.translation.width / max(width, 1),
                                    height: origin.height + value.translation.height / max(height, 1)
                                )
                            )
                        }
                        .onEnded { _ in maskResizeOrigin = nil }
                )
        }
        .frame(width: maskW, height: maskH)
        .offset(x: x, y: y)
        .frame(width: width, height: height, alignment: .topLeading)
        .help("Drag to move the shape mask. Drag the corner to resize it.")
    }
}

/// One generated title or generator drawn over the preview canvas.
private struct GeneratedChannelLayer: View {
    let channelID: UUID
    let image: NSImage
    let canvas: CGSize
    let layout: VideoChannelLayout
    let effects: VideoClipEffects
    let selected: Bool
    let accent: Color
    let onSelect: () -> Void
    let onChange: (VideoChannelLayout) -> Void

    @State private var moveOrigin: VideoChannelLayout?
    @State private var resizeOrigin: VideoChannelLayout?

    var body: some View {
        let width = max(layout.width * canvas.width, 48)
        let height = max(layout.height * canvas.height, 36)
        ZStack(alignment: .bottomTrailing) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: effects.spatialConform == "Fill" ? .fill : .fit)
                .frame(width: width, height: height)
                .allowsHitTesting(false)
                .modifier(VideoInspectorPreviewModifier(effects: effects, size: CGSize(width: width, height: height)))
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            onSelect()
                            let origin = moveOrigin ?? layout
                            if moveOrigin == nil { moveOrigin = layout }
                            var next = origin
                            next.x = origin.x + value.translation.width / max(canvas.width, 1)
                            next.y = origin.y + value.translation.height / max(canvas.height, 1)
                            onChange(next)
                        }
                        .onEnded { _ in moveOrigin = nil }
                )
                .onTapGesture { onSelect() }

            if selected {
                Circle()
                    .fill(accent)
                    .frame(width: 14, height: 14)
                    .padding(6)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                let origin = resizeOrigin ?? layout
                                if resizeOrigin == nil { resizeOrigin = layout }
                                var next = origin
                                next.width = origin.width + value.translation.width / max(canvas.width, 1)
                                next.height = origin.height + value.translation.height / max(canvas.height, 1)
                                onChange(next)
                            }
                            .onEnded { _ in resizeOrigin = nil }
                    )
                    .help("Drag to resize this channel’s video")
            }
        }
        .frame(width: width, height: height)
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(selected ? accent : Color.white.opacity(0.35), lineWidth: selected ? 2 : 1)
        )
        .offset(x: layout.x * canvas.width, y: layout.y * canvas.height)
    }
}

/// Thin AVPlayerView wrapper so composition previews actually paint frames on macOS.
/// Live preview of inspector settings that should show before the next export.
private struct VideoInspectorPreviewModifier: ViewModifier {
    let effects: VideoClipEffects
    let size: CGSize

    func body(content: Content) -> some View {
        let scaleX = effects.transformEnabled ? effects.scaleAll / 100 * effects.scaleX / 100 : 1
        let scaleY = effects.transformEnabled ? effects.scaleAll / 100 * effects.scaleY / 100 : 1
        let opacity = min(max(effects.opacity / 100, 0), 1)
        let hue = effects.colorGlobal.hue + effects.colorGlobal.colorAmount * 0.4
            + effects.colorMidtones.hue * 0.25
        let saturation = max(0, 1 + (effects.colorGlobal.saturation + effects.colorShadows.saturation * 0.35
            + effects.colorMidtones.saturation * 0.5 + effects.colorHighlights.saturation * 0.35) / 100)
        let exposure = (effects.colorGlobal.exposure + effects.colorShadows.exposure * 0.4
            + effects.colorMidtones.exposure * 0.6 + effects.colorHighlights.exposure * 0.4) / 140
        let crop = effects.cropEnabled
        content
            .scaleEffect(x: scaleX, y: scaleY, anchor: UnitPoint(
                x: 0.5 + effects.anchorX / max(size.width, 1),
                y: 0.5 + effects.anchorY / max(size.height, 1)
            ))
            .rotationEffect(.degrees(effects.transformEnabled ? effects.rotation : 0))
            .offset(
                x: effects.transformEnabled ? effects.positionX : 0,
                y: effects.transformEnabled ? effects.positionY : 0
            )
            .hueRotation(.degrees(hue))
            .saturation(saturation)
            .brightness(exposure)
            .contrast(effects.colorConformEnabled ? 1.04 : 1)
            .opacity(opacity)
            .modifier(VideoCropPreviewModifier(effects: effects, enabled: crop))
            .modifier(VideoDistortPreviewModifier(effects: effects))
            .scaleEffect(effects.stabilizeEnabled ? 1 + min(max(effects.stabilizeSmoothing, 0), 4) * 0.02 : 1)
            .blendMode(swiftBlend(effects.blendMode))
    }

    private func swiftBlend(_ mode: String) -> BlendMode {
        switch mode {
        case "Multiply": return .multiply
        case "Screen": return .screen
        case "Overlay": return .overlay
        case "Darken": return .darken
        case "Lighten": return .lighten
        case "Add": return .plusLighter
        default: return .normal
        }
    }
}

private struct VideoCropPreviewModifier: ViewModifier {
    let effects: VideoClipEffects
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .padding(.leading, effects.cropLeft * 0.15)
                .padding(.trailing, effects.cropRight * 0.15)
                .padding(.top, effects.cropTop * 0.15)
                .padding(.bottom, effects.cropBottom * 0.15)
                .clipped()
        } else {
            content
        }
    }
}

private struct VideoDistortPreviewModifier: ViewModifier {
    let effects: VideoClipEffects

    func body(content: Content) -> some View {
        if effects.distortEnabled {
            content.transformEffect(
                CGAffineTransform(a: 1, b: CGFloat(effects.distortY) / 220, c: CGFloat(effects.distortX) / 220, d: 1, tx: 0, ty: 0)
            )
        } else {
            content
        }
    }
}

private final class PreviewPlayerNSView: AVPlayerView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// AppKit mouse handling for Shape Mask points. AVPlayerView otherwise keeps preview drags.
private struct ShapeMaskPointDragView: NSViewRepresentable {
    var points: [VideoMaskPoint]
    var onMove: (Int, CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.points = points
        view.onMove = onMove
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.points = points
        nsView.onMove = onMove
    }

    final class CatcherView: NSView {
        var points: [VideoMaskPoint] = []
        var onMove: ((Int, CGPoint) -> Void)?
        private var dragIndex: Int?
        private var monitor: Any?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                removeMonitor()
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
                    self?.handle(event) ?? event
                }
            }
        }

        deinit {
            removeMonitor()
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard event.window === window, bounds.width > 2, bounds.height > 2 else { return event }
            let local = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .leftMouseDown:
                guard bounds.contains(local), let index = nearestPoint(to: local) else {
                    dragIndex = nil
                    return event
                }
                dragIndex = index
                return nil
            case .leftMouseDragged:
                guard let dragIndex else { return event }
                onMove?(
                    dragIndex,
                    CGPoint(
                        x: min(max(local.x / bounds.width, 0), 1),
                        y: min(max(local.y / bounds.height, 0), 1)
                    )
                )
                return nil
            case .leftMouseUp:
                let wasDragging = dragIndex != nil
                dragIndex = nil
                return wasDragging ? nil : event
            default:
                return event
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let dragIndex else { return }
            let local = convert(event.locationInWindow, from: nil)
            onMove?(
                dragIndex,
                CGPoint(
                    x: local.x / max(bounds.width, 1),
                    y: local.y / max(bounds.height, 1)
                )
            )
        }

        override func mouseUp(with event: NSEvent) {
            dragIndex = nil
        }

        private func nearestPoint(to point: CGPoint) -> Int? {
            var best: Int?
            var bestDistance = CGFloat(22)
            for (index, item) in points.enumerated() {
                let dx = CGFloat(item.x) * bounds.width - point.x
                let dy = CGFloat(item.y) * bounds.height - point.y
                let distance = hypot(dx, dy)
                if distance < bestDistance {
                    bestDistance = distance
                    best = index
                }
            }
            return best
        }
    }
}

private struct VideoEditorPlayerView: NSViewRepresentable {
    let player: AVPlayer
    var fill: Bool = false

    func makeNSView(context: Context) -> AVPlayerView {
        let view = PreviewPlayerNSView()
        view.controlsStyle = .none
        view.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        nsView.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}

/// Horizontal trackpad swipes pan a timeline that extends past its window.
/// Vertical wheel or trackpad scroll, and a pinch, zoom the timeline.
private struct TimelineHorizontalScrollCatcher: NSViewRepresentable {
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

/// Turns a Photo PNG into a short movie so the Video timeline can play that still.
enum VideoStillMovie {
    static let duration: TimeInterval = 5

    static func movieURL(for png: URL) -> URL {
        png.deletingPathExtension().appendingPathExtension("mov")
    }

    static func ensureMovie(from png: URL) async throws -> URL {
        let movie = movieURL(for: png)
        if FileManager.default.fileExists(atPath: movie.path) { return movie }
        try await write(from: png, to: movie)
        return movie
    }

    private static func write(from png: URL, to movie: URL) async throws {
        guard let image = NSImage(contentsOf: png),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw NSError(domain: "DagoDesk.VideoStill", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "The PNG could not be read."
            ])
        }
        let width = max(2, cgImage.width - cgImage.width % 2)
        let height = max(2, cgImage.height - cgImage.height % 2)
        if FileManager.default.fileExists(atPath: movie.path) {
            try FileManager.default.removeItem(at: movie)
        }
        let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32ARGB),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        guard writer.canAdd(input) else {
            throw NSError(domain: "DagoDesk.VideoStill", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "The still movie could not be created."
            ])
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw writer.error ?? NSError(domain: "DagoDesk.VideoStill", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "The still movie could not start."
            ])
        }
        writer.startSession(atSourceTime: .zero)
        let fps: Int32 = 10
        let frames = max(1, Int(duration * Double(fps)))
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let buffer = pixelBuffer(from: cgImage, width: width, height: height) else {
                throw NSError(domain: "DagoDesk.VideoStill", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "The still frame could not be drawn."
                ])
            }
            let time = CMTime(value: CMTimeValue(frame), timescale: fps)
            if !adaptor.append(buffer, withPresentationTime: time) {
                throw writer.error ?? NSError(domain: "DagoDesk.VideoStill", code: 5, userInfo: [
                    NSLocalizedDescriptionKey: "The still frame could not be written."
                ])
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed {
            throw writer.error ?? NSError(domain: "DagoDesk.VideoStill", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "The still movie could not be finished."
            ])
        }
    }

    private static func pixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32ARGB,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ] as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}

/// AVAssetExportSession is not Sendable; the export callback runs on AVFoundation’s queue.
private final class ExportSessionBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}

/// Saved video project. Media stays in its original files.
struct VideoProjectFile: Codable {
    static let projectExtension = "ddvideo"
    static let projectType = UTType(exportedAs: "com.whigumstyx.MacPopMail.video-project", conformingTo: .data)

    var bin: [BinClip]
    var timeline: [TimelineClip]
    var channelOrder: [UUID]
    var layouts: [Layout]
    var channelNames: [String: String]
    var playhead: TimeInterval
    var transitions: [Transition]?

    struct BinClip: Codable {
        var id: UUID
        var path: String
        var displayName: String
        var duration: TimeInterval
        var isAudioOnly: Bool
        var hasAudio: Bool?
        var isStillImage: Bool?
        var bookmark: Data?
        var generated: VideoGeneratedSpec?
        var pendingEffects: VideoClipEffects?
    }

    struct TimelineClip: Codable {
        var id: UUID
        var binClipID: UUID
        var channelID: UUID
        var displayName: String
        var path: String
        var inPoint: TimeInterval
        var outPoint: TimeInterval
        var timelineStart: TimeInterval
        var bookmark: Data?
        var fadeIn: TimeInterval
        var fadeOut: TimeInterval
        var includesAudio: Bool?
        var includesVideo: Bool?
        var effects: VideoClipEffects?
        var generated: VideoGeneratedSpec?
    }

    struct Layout: Codable {
        var channelID: UUID
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var rowHeight: Double
    }

    struct Transition: Codable {
        var id: UUID
        var earlierID: UUID
        var laterID: UUID
        var duration: TimeInterval
    }
}

struct VideoProjectTab: Identifiable {
    let id: UUID
    let session: VideoEditorSession
}

/// Open video projects. Each tab keeps its own timeline.
@MainActor
final class VideoProjectStore: ObservableObject {
    private static var instance: VideoProjectStore?

    static var shared: VideoProjectStore {
        if let instance { return instance }
        let store = VideoProjectStore()
        instance = store
        return store
    }

    static var existing: VideoProjectStore? { instance }

    @Published private(set) var tabs: [VideoProjectTab]
    @Published var selectedID: UUID

    var active: VideoEditorSession {
        tabs.first(where: { $0.id == selectedID })?.session ?? tabs[0].session
    }

    private init() {
        let session = VideoEditorSession()
        let tab = VideoProjectTab(id: UUID(), session: session)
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
        let session = VideoEditorSession()
        session.newEmptyProject()
        let tab = VideoProjectTab(id: UUID(), session: session)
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
            let session = VideoEditorSession()
            session.newEmptyProject()
            let tab = VideoProjectTab(id: UUID(), session: session)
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
            VideoProjectFile.projectType,
            .movie, .mpeg4Movie, .quickTimeMovie, .audio, .mp3, .wav
        ]
        panel.message = "Choose a video project, or video and audio clips"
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
        let projects = urls.filter { $0.pathExtension.lowercased() == VideoProjectFile.projectExtension }
        let media = urls.filter { $0.pathExtension.lowercased() != VideoProjectFile.projectExtension }
        var opened = false
        for url in projects {
            opened = openProject(url) || opened
        }
        if !media.isEmpty {
            opened = active.importDroppedURLs(media) || opened
        }
        return opened
    }

    @discardableResult
    func openProject(_ url: URL) -> Bool {
        if let existing = tabs.first(where: { $0.session.projectURL?.standardizedFileURL == url.standardizedFileURL }) {
            selectedID = existing.id
            return true
        }
        if !active.hasProjectContent && active.projectURL == nil {
            return active.openProject(at: url)
        }
        let session = VideoEditorSession()
        guard session.openProject(at: url) else { return false }
        let tab = VideoProjectTab(id: UUID(), session: session)
        tabs.append(tab)
        selectedID = tab.id
        return true
    }
}

/// Blue folder tabs for open video projects.
struct VideoProjectTabBar: View {
    @ObservedObject var store: VideoProjectStore
    @ObservedObject private var active: VideoEditorSession

    init(store: VideoProjectStore) {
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
                    systemImage: "film",
                    dirty: tab.session.isDirty,
                    saved: tab.session.projectURL != nil && !tab.session.isDirty
                )
            },
            selectedID: store.selectedID,
            onSelect: { store.select($0) },
            onClose: { store.close($0) },
            onAdd: { store.addProject() },
            addTitle: "Add New Project",
            saveDrag: .video
        )
    }
}
