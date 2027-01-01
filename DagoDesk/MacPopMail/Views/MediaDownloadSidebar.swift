import AppKit
import SwiftUI

/// Left column of downloaded audio, video, or image files, laid out like the Files column.
struct MediaDownloadSidebar: View {
    let kind: MediaDownloadKind
    var isVisible: Bool
    var onOpen: (URL) -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.workspacePaneWidth) private var paneWidth
    @ObservedObject private var store = MediaDownloadStore.shared
    @StateObject private var library: OfficeFileLibrary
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
        let page = kind.downloadPage
        _library = StateObject(wrappedValue: OfficeFileLibrary(kind: page.kind, page: page))
        _expanded = AppStorage(wrappedValue: kind.sidebarStartsOpen, kind.sidebarOpenKey)
        _storedWidth = AppStorage(wrappedValue: 280, kind.sidebarWidthKey)
        _selectedPath = AppStorage(wrappedValue: "", kind.sidebarSelectedKey)
        _storedTitle = AppStorage(wrappedValue: "", kind.sidebarTitleKey)
    }

    private var barColumn: SidebarBarColumn {
        kind.downloadBarColumn
    }

    private var defaultTitle: String {
        kind.downloadSidebarTitle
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
            minimum: 180,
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
        .onAppear { showDownloadFolder() }
        .onChange(of: isVisible) { _, visible in
            if visible { showDownloadFolder() }
        }
        .onChange(of: store.folder(for: kind)) { _, _ in
            showDownloadFolder()
        }
        .onChange(of: library.selection) { _, selection in
            if let selection { selectedPath = selection }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoDeskMediaDownloadsChanged)) { _ in
            if isVisible { showDownloadFolder() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isVisible { library.refresh() }
        }
    }

    private var openColumn: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                searchBar
                folderName
                Divider().lineShadow().padding(.top, 6)
                OfficeFolderTreeView(library: library, onOpen: openFile)
                FilesColumnFontControls(appearance: appearance, page: library.page)
            }
            .frame(width: displayedWidth)
            .frame(maxHeight: .infinity)
            ColumnResizeHandle(
                width: columnWidth,
                minWidth: 180,
                maxWidth: 560,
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

    private var searchBar: some View {
        HStack(spacing: 6) {
            TextField("Search files", text: $library.query)
                .textFieldStyle(.roundedBorder)
                .font(appearance.rightSidebarFont())
                .searchClearButton($library.query)
            Button("Folder…") { library.chooseFolder() }
                .buttonStyle(EmulatorBarButtonStyle())
        }
        .padding(8)
    }

    private var folderName: some View {
        HStack(spacing: 6) {
            MailFolderGlyph(
                isOpen: true,
                showsDisclosure: false,
                height: appearance.filesParentFolderIconPointSize(library.page)
            )
            Text(library.folderName)
                .font(appearance.filesParentFolderFont(library.page))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .help(library.folderURL?.path ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(library.folderName)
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

    private func showDownloadFolder() {
        library.restoreDownloadFolder()
        restoreSelection()
    }

    private func restoreSelection() {
        guard !selectedPath.isEmpty else { return }
        let url = URL(fileURLWithPath: selectedPath)
        guard kind.downloadPage.kind.lists(url) else { return }
        library.select(
            OfficeLibraryFile(
                url: url,
                name: url.lastPathComponent,
                detail: "",
                icon: library.kind.icon(for: url)
            )
        )
    }

    private func openFile(_ url: URL) {
        selectedPath = url.path
        onOpen(url)
    }
}

/// Places the download sidebar on the left of the Audio, Video, or Photo editor.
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
                .overlappingLeftSidebar(stackOrder: 1)
            content
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .zIndex(0)
        }
    }

    private func open(_ url: URL) {
        switch kind {
        case .audio:
            AudioEditorSession.shared.importDroppedURLs([url])
        case .video:
            VideoEditorSession.shared.importDroppedURLs([url])
        case .image:
            let session = PhotoSession.shared
            if let open = session.documents.first(where: { $0.projectURL?.standardizedFileURL == url.standardizedFileURL }) {
                session.select(open)
            } else {
                session.open(url)
            }
        }
    }
}

private extension MediaDownloadKind {
    var downloadPage: OfficeFilesPage {
        switch self {
        case .audio: return .audioDownloads
        case .video: return .videoDownloads
        case .image: return .imageDownloads
        }
    }

    var downloadBarColumn: SidebarBarColumn {
        switch self {
        case .audio: return .audioDownloads
        case .video: return .videoDownloads
        case .image: return .imageDownloads
        }
    }

    var downloadSidebarTitle: String {
        switch self {
        case .audio: return "Audio Downloads"
        case .video: return "Video Downloads"
        case .image: return "Image Downloads"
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
