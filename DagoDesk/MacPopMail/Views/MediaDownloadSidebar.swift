import AppKit
import SwiftUI

/// Left column of downloaded audio or video files, with its own open state, width, name, and font.
struct MediaDownloadSidebar: View {
    let kind: MediaDownloadKind
    var isVisible: Bool
    var onOpen: (URL) -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.workspacePaneWidth) private var paneWidth
    @ObservedObject private var store = MediaDownloadStore.shared
    @AppStorage private var expanded: Bool
    @AppStorage private var storedWidth: Double
    @AppStorage private var selectedPath: String
    @AppStorage private var storedTitle: String
    @State private var showRename = false
    @State private var renameText = ""

    init(kind: MediaDownloadKind, isVisible: Bool, onOpen: @escaping (URL) -> Void) {
        self.kind = kind
        self.isVisible = isVisible
        self.onOpen = onOpen
        _expanded = AppStorage(wrappedValue: kind.sidebarStartsOpen, kind.sidebarOpenKey)
        _storedWidth = AppStorage(wrappedValue: 220, kind.sidebarWidthKey)
        _selectedPath = AppStorage(wrappedValue: "", kind.sidebarSelectedKey)
        _storedTitle = AppStorage(wrappedValue: "", kind.sidebarTitleKey)
    }

    private var barColumn: SidebarBarColumn {
        kind == .audio ? .audioDownloads : .videoDownloads
    }

    private var defaultTitle: String {
        kind == .audio ? "Audio Downloads" : "Video Downloads"
    }

    private var displayTitle: String {
        let trimmed = storedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultTitle : trimmed
    }

    private var hasCustomName: Bool {
        !storedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var columnWidth: Binding<CGFloat> {
        Binding(
            get: { CGFloat(storedWidth) },
            set: { storedWidth = Double($0) }
        )
    }

    private var collapsedWidth: CGFloat {
        max(48, appearance.sidebarBarFontSize(barColumn) + 34)
    }

    private var displayedWidth: CGFloat {
        ColumnFit.cappedWidth(
            preferred: CGFloat(storedWidth),
            minimum: 160,
            containerWidth: paneWidth,
            reserved: 520
        )
    }

    var body: some View {
        LeftSidebarSlide(
            isExpanded: expanded,
            collapsedWidth: collapsedWidth,
            expandedWidth: displayedWidth + 5
        ) {
            openColumn
        } collapsed: {
            collapsedStrip
        }
        .sheet(isPresented: $showRename) {
            RightSidebarRenameSheet(
                title: "Rename Bar",
                text: $renameText,
                onCancel: { showRename = false },
                onSave: saveRename
            )
        }
        .onAppear { refreshIfVisible() }
        .onChange(of: isVisible) { _, visible in
            if visible { store.refreshListings() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoDeskMediaDownloadsChanged)) { _ in
            if isVisible { store.refreshListings() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isVisible { store.refreshListings() }
        }
    }

    private var openColumn: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                folderLabel
                Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
                fileList
            }
            .frame(width: displayedWidth)
            .frame(maxHeight: .infinity)
            ColumnResizeHandle(
                width: columnWidth,
                minWidth: 160,
                maxWidth: 420,
                growsWithPositiveTranslation: true,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize \(displayTitle)",
                castsShadow: false
            )
        }
        .background(appearance.themeTemplate.chromeBackground)
        .contextMenu { barMenu }
    }

    private var header: some View {
        HStack(spacing: 8) {
            EmbeddedSidebarName(
                text: displayTitle,
                font: appearance.sidebarBarFont(barColumn, weight: .semibold)
            )
            Spacer(minLength: 0)
            Button {
                withAnimation(RightSidebarMotion.animation) { expanded = false }
            } label: {
                ColumnChevron(pointsLeft: true)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .help("Close \(displayTitle)")
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .contextMenu { barMenu }
    }

    private var folderLabel: some View {
        let folder = store.folder(for: kind)
        return Text(folder.lastPathComponent)
            .font(appearance.uiFontCaption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .help(folder.path)
    }

    private var fileList: some View {
        let files = store.files(for: kind)
        return Group {
            if files.isEmpty {
                Text("No downloaded \(kind.title.lowercased()) files yet.")
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(files, id: \.path) { url in
                            fileRow(url)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func fileRow(_ url: URL) -> some View {
        let selected = selectedPath == url.path
        return Button {
            selectedPath = url.path
            onOpen(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: kind == .audio ? "waveform" : "film")
                    .foregroundStyle(appearance.mailboxIconColor)
                Text(url.lastPathComponent)
                    .font(appearance.uiFont)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(selected ? appearance.mailboxIconColor.opacity(0.22) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(url.path)
    }

    private var collapsedStrip: some View {
        Button {
            withAnimation(RightSidebarMotion.animation) { expanded = true }
        } label: {
            VStack(spacing: 12) {
                ColumnChevron(pointsLeft: false)
                    .frame(width: 32, height: 32)
                    .padding(.top, 10)
                EmbeddedSidebarName(
                    text: displayTitle,
                    font: appearance.sidebarBarFont(barColumn, weight: .semibold),
                    vertical: true
                )
                .frame(height: 160, alignment: .top)
                Spacer(minLength: 0)
            }
            .frame(width: collapsedWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(displayTitle)")
        .background(appearance.themeTemplate.chromeBackground)
        .contextMenu { barMenu }
    }

    @ViewBuilder
    private var barMenu: some View {
        Button("Rename…") {
            renameText = displayTitle
            showRename = true
        }
        if hasCustomName {
            Button("Reset Name") {
                storedTitle = ""
            }
        }
        RightSidebarFontMenu(appearance: appearance, column: barColumn)
    }

    private func saveRename() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        storedTitle = trimmed == defaultTitle ? "" : trimmed
        showRename = false
    }

    private func refreshIfVisible() {
        if isVisible { store.refreshListings() }
    }
}

/// Places the download sidebar on the left of the Audio or Video editor.
struct MediaDownloadSidebarLayout<Content: View>: View {
    let kind: MediaDownloadKind
    var isVisible: Bool
    let content: Content

    init(kind: MediaDownloadKind, isVisible: Bool, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.isVisible = isVisible
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 0) {
            MediaDownloadSidebar(kind: kind, isVisible: isVisible, onOpen: open)
            content.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ url: URL) {
        switch kind {
        case .audio:
            AudioEditorSession.shared.importDroppedURLs([url])
        case .video:
            VideoEditorSession.shared.importDroppedURLs([url])
        }
    }
}

/// Open and close motion for a left sidebar column.
private struct LeftSidebarSlide<Expanded: View, Collapsed: View>: View {
    var isExpanded: Bool
    var collapsedWidth: CGFloat
    var expandedWidth: CGFloat
    @ViewBuilder var expanded: () -> Expanded
    @ViewBuilder var collapsed: () -> Collapsed

    var body: some View {
        let width = isExpanded ? expandedWidth : collapsedWidth
        ZStack(alignment: .leading) {
            expanded()
                .frame(width: expandedWidth, alignment: .leading)
                .opacity(isExpanded ? 1 : 0)
                .allowsHitTesting(isExpanded)
                .accessibilityHidden(!isExpanded)
            collapsed()
                .frame(width: collapsedWidth)
                .opacity(isExpanded ? 0 : 1)
                .allowsHitTesting(!isExpanded)
                .accessibilityHidden(isExpanded)
        }
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .leading)
        .clipped()
        .animation(RightSidebarMotion.animation, value: isExpanded)
    }
}
