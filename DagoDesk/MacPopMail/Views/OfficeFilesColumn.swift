import AppKit
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The workspace a Files column belongs to, and the files it lists.
enum OfficeFilesKind: String {
    case documents, photo, video, audio, pdf, atari, nintendo
    case atari2600, atari5200, atari7800, atariLynx, colecoVision
    case gameBoy, gameBoyAdvance, intellivision
    case nintendo64, nintendoDS, segaGenesis, playStation, superNintendo
    case windows31
    case windows98
    case windowsXP
    case ubuntu

    var noun: String {
        switch self {
        case .documents: return "documents and spreadsheets"
        case .photo: return "pictures"
        case .video: return "video and audio files"
        case .audio: return "audio files"
        case .pdf: return "PDFs"
        case .atari: return "Atari games"
        case .nintendo: return "Nintendo games"
        case .windows31: return "Windows 3.1 disk images"
        case .windows98: return "Windows 98 disk images"
        case .windowsXP: return "Windows XP disk images"
        case .ubuntu: return "Ubuntu install images"
        default:
            return "\(gameSystem?.title ?? "console") games"
        }
    }

    var page: OfficeFilesPage {
        OfficeFilesPage(kind: self)
    }
}

/// One Files sidebar and the settings it remembers.
enum OfficeFilesPage: String, CaseIterable {
    case dagodocs, dagodigits, photo, video, audio, pdf
    case audioDownloads, videoDownloads, imageDownloads
    case atariGames, nintendoGames
    case atari2600Games, atari5200Games, atari7800Games, atariLynxGames, colecoVisionGames
    case gameBoyGames, gameBoyAdvanceGames, intellivisionGames
    case nintendo64Games, nintendoDSGames, segaGenesisGames, playStationGames, superNintendoGames
    case windows31Files
    case windows98
    case windowsXP
    case ubuntu

    init(kind: OfficeFilesKind, editor: OfficeEditor = .word) {
        switch kind {
        case .documents: self = editor == .spreadsheet ? .dagodigits : .dagodocs
        case .photo: self = .photo
        case .video: self = .video
        case .audio: self = .audio
        case .pdf: self = .pdf
        case .atari: self = .atariGames
        case .nintendo: self = .nintendoGames
        case .atari2600: self = .atari2600Games
        case .atari5200: self = .atari5200Games
        case .atari7800: self = .atari7800Games
        case .atariLynx: self = .atariLynxGames
        case .colecoVision: self = .colecoVisionGames
        case .gameBoy: self = .gameBoyGames
        case .gameBoyAdvance: self = .gameBoyAdvanceGames
        case .intellivision: self = .intellivisionGames
        case .nintendo64: self = .nintendo64Games
        case .nintendoDS: self = .nintendoDSGames
        case .segaGenesis: self = .segaGenesisGames
        case .playStation: self = .playStationGames
        case .superNintendo: self = .superNintendoGames
        case .windows31: self = .windows31Files
        case .windows98: self = .windows98
        case .windowsXP: self = .windowsXP
        case .ubuntu: self = .ubuntu
        }
    }

    var kind: OfficeFilesKind {
        switch self {
        case .dagodocs, .dagodigits: return .documents
        case .photo, .imageDownloads: return .photo
        case .video, .videoDownloads: return .video
        case .audio, .audioDownloads: return .audio
        case .pdf: return .pdf
        case .atariGames: return .atari
        case .nintendoGames: return .nintendo
        case .atari2600Games: return .atari2600
        case .atari5200Games: return .atari5200
        case .atari7800Games: return .atari7800
        case .atariLynxGames: return .atariLynx
        case .colecoVisionGames: return .colecoVision
        case .gameBoyGames: return .gameBoy
        case .gameBoyAdvanceGames: return .gameBoyAdvance
        case .intellivisionGames: return .intellivision
        case .nintendo64Games: return .nintendo64
        case .nintendoDSGames: return .nintendoDS
        case .segaGenesisGames: return .segaGenesis
        case .playStationGames: return .playStation
        case .superNintendoGames: return .superNintendo
        case .windows31Files: return .windows31
        case .windows98: return .windows98
        case .windowsXP: return .windowsXP
        case .ubuntu: return .ubuntu
        }
    }

    /// Game sidebars keep the Fonts choices stored for that emulator.
    var gameFontColumn: SidebarFontColumn? {
        switch self {
        case .atariGames: return .atariGames
        case .nintendoGames: return .nintendoGames
        case .atari2600Games: return .atari2600Games
        case .atari5200Games: return .atari5200Games
        case .atari7800Games: return .atari7800Games
        case .atariLynxGames: return .atariLynxGames
        case .colecoVisionGames: return .colecoVisionGames
        case .gameBoyGames: return .gameBoyGames
        case .gameBoyAdvanceGames: return .gameBoyAdvanceGames
        case .intellivisionGames: return .intellivisionGames
        case .nintendo64Games: return .nintendo64Games
        case .nintendoDSGames: return .nintendoDSGames
        case .segaGenesisGames: return .segaGenesisGames
        case .playStationGames: return .playStationGames
        case .superNintendoGames: return .superNintendoGames
        default: return nil
        }
    }

    /// Download sidebars show the remembered audio, video, or image download folder.
    var downloadKind: MediaDownloadKind? {
        switch self {
        case .audioDownloads: return .audio
        case .videoDownloads: return .video
        case .imageDownloads: return .image
        default: return nil
        }
    }

    /// Earlier shared Documents keys. The first visit copies them so the current folder and open state stay.
    var legacyFolderBookmarkKey: String? {
        switch self {
        case .dagodocs, .dagodigits: return "dagomail.office.searchFolderBookmark"
        case .photo, .video, .audio, .pdf: return "dagomail.office.searchFolderBookmark"
        case .audioDownloads, .videoDownloads, .imageDownloads, .windows31Files, .windows98, .windowsXP, .ubuntu: return nil
        default:
            return kind.isGameLibrary ? nil : "dagomail.office.searchFolderBookmark"
        }
    }

    var legacyColumnExpandedKey: String? {
        switch self {
        case .dagodocs, .dagodigits: return "dagomail.office.filesColumnExpanded"
        default: return nil
        }
    }

    /// Atari and Nintendo keep the folders they already remembered.
    var folderBookmarkKey: String {
        switch self {
        case .atariGames: return "dagomail.atari.gamesFolderBookmark"
        case .nintendoGames: return "dagomail.nintendo.gamesFolderBookmark"
        default: return "dagodesk.files.\(rawValue).folderBookmark"
        }
    }
    var columnExpandedKey: String { "dagodesk.files.\(rawValue).columnExpanded" }
    var columnWidthKey: String { "dagodesk.files.\(rawValue).columnWidth" }
    var searchKey: String { "dagodesk.files.\(rawValue).search" }
    var expandedFoldersKey: String { "dagodesk.files.\(rawValue).expandedFolders" }

    /// Copies the shared Documents folder and column state the first time this page is shown.
    func seedLegacySettings(defaults: UserDefaults = .standard) {
        if defaults.data(forKey: folderBookmarkKey) == nil,
           let legacy = legacyFolderBookmarkKey,
           let data = defaults.data(forKey: legacy) {
            defaults.set(data, forKey: folderBookmarkKey)
        }
        if defaults.object(forKey: columnExpandedKey) == nil,
           let legacy = legacyColumnExpandedKey,
           defaults.object(forKey: legacy) != nil {
            defaults.set(defaults.bool(forKey: legacy), forKey: columnExpandedKey)
        }
    }
}

extension OfficeFilesKind {
    func lists(_ url: URL) -> Bool {
        if self == .documents { return OfficeTreeFormats.lists(url) }
        if isGameLibrary {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { return false }
            return GameLibraryStore.isGame(
                url,
                size: values?.fileSize ?? 0,
                system: gameSystem ?? .nintendo
            )
        }
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        switch self {
        case .documents: return false
        case .photo: return Self.photoExtensions.contains(ext)
        case .video: return Self.mediaExtensions.contains(ext) || ext == VideoProjectFile.projectExtension
        case .audio: return Self.mediaExtensions.contains(ext) || ext == AudioProjectFile.projectExtension
        case .pdf: return ext == "pdf"
        case .windows31: return Self.windows31Extensions.contains(ext)
        case .windows98: return Windows98DiskStore.mediaExtensions.contains(ext)
        case .windowsXP: return WindowsXPEmulatorStore.mediaExtensions.contains(ext)
        case .ubuntu: return ext == "iso" || ext == "img"
        default: return false
        }
    }

    func icon(for url: URL) -> String {
        switch self {
        case .documents:
            return MessagesCalendarEvents.isCalendarFile(url) ? "calendar" : OfficeFileKind.editor(for: url).systemImage
        case .photo: return "photo"
        case .video, .audio:
            let type = UTType(filenameExtension: url.pathExtension.lowercased())
            return type?.conforms(to: .audio) == true ? "waveform" : "film"
        case .pdf: return "doc.richtext"
        case .ubuntu: return "opticaldiscdrive"
        case .atari, .nintendo: return "gamecontroller"
        case .windows31:
            let ext = url.pathExtension.lowercased()
            return ["iso", "cdr", "toast", "cue", "bin"].contains(ext) ? "opticaldisc" : "externaldrive"
        case .windows98: return "opticaldisc"
        case .windowsXP: return "opticaldisc"
        default: return isGameLibrary ? "gamecontroller" : "doc"
        }
    }

    private static let windows31Extensions: Set<String> = [
        "img", "ima", "vfd", "flp", "dsk", "iso", "cdr", "toast", "cue", "bin"
    ]

    private static let photoExtensions: Set<String> = {
        let identifiers = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        var found = extensions(of: identifiers, conformingTo: [.image])
        found.insert(PhotoImageIO.projectExtension)
        return found
    }()

    /// Formats AVFoundation can read, which is what both media editors import.
    private static let mediaExtensions: Set<String> = {
        let identifiers = AVURLAsset.audiovisualTypes().map(\.rawValue)
        var found = extensions(of: identifiers, conformingTo: [.movie, .audio])
        found.subtract(["m3u", "m3u8", "pls"])
        return found
    }()

    private static func extensions(of identifiers: [String], conformingTo parents: [UTType]) -> Set<String> {
        var found: Set<String> = []
        for identifier in identifiers {
            guard let type = UTType(identifier), parents.contains(where: { type.conforms(to: $0) }) else { continue }
            for ext in type.tags[.filenameExtension] ?? [] { found.insert(ext.lowercased()) }
        }
        return found
    }
}

/// The right-side Files column shared by Documents, Photo, Video, Audio, and PDF.
struct OfficeFilesColumn<Drop: ViewModifier>: View {
    @ObservedObject var library: OfficeFileLibrary
    var reserved: CGFloat = 280
    var drop: Drop
    var onOpen: (URL) -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.workspacePaneWidth) private var paneWidth
    @ObservedObject private var saveDrag = DocumentTabSaveDrag.shared
    @AppStorage private var expanded: Bool
    @AppStorage private var storedWidth: Double

    init(
        library: OfficeFileLibrary,
        width: CGFloat = 340,
        reserved: CGFloat = 280,
        drop: Drop,
        onOpen: @escaping (URL) -> Void
    ) {
        self.library = library
        self.reserved = reserved
        self.drop = drop
        self.onOpen = onOpen
        library.page.seedLegacySettings()
        _expanded = AppStorage(wrappedValue: true, library.page.columnExpandedKey)
        _storedWidth = AppStorage(wrappedValue: Double(width), library.page.columnWidthKey)
    }

    private var columnWidth: Binding<CGFloat> {
        Binding(
            get: { CGFloat(storedWidth) },
            set: { storedWidth = Double($0) }
        )
    }

    private var collapsedWidth: CGFloat { max(48, appearance.sidebarBarFontSize(.files) + 34) }

    private var displayedWidth: CGFloat {
        ColumnFit.cappedWidth(preferred: CGFloat(storedWidth), minimum: 180, containerWidth: paneWidth, reserved: reserved)
    }

    var body: some View {
        RightSidebarSlide(isExpanded: expanded, collapsedWidth: collapsedWidth, expandedWidth: displayedWidth + 5) {
            openColumn
        } collapsed: {
            collapsedStrip
        }
        .overlappingRightSidebar(stackOrder: 1)
        .id(library.page)
    }

    private var openColumn: some View {
        HStack(spacing: 0) {
            ColumnResizeHandle(
                width: columnWidth,
                minWidth: 180,
                maxWidth: 560,
                growsWithPositiveTranslation: false,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize file search",
                castsShadow: false
            )
            VStack(alignment: .leading, spacing: 0) {
                header
                searchBar
                folderName
                Divider().lineShadow().padding(.top, 6)
                OfficeFolderTreeView(library: library, onOpen: onOpen)
                FilesColumnFontControls(appearance: appearance, page: library.page)
            }
            .frame(width: displayedWidth)
            .frame(maxHeight: .infinity)
        }
        .background(appearance.themeTemplate.chromeBackground)
        .modifier(drop)
    }

    private var header: some View {
        HStack(spacing: 8) {
            EmbeddedSidebarName(text: "Files", font: appearance.sidebarBarFont(.files, weight: .semibold))
            Spacer(minLength: 0)
            Button {
                withAnimation(RightSidebarMotion.animation) { expanded = false }
            } label: {
                ColumnChevron(pointsLeft: false).frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .help("Close file search")
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .contextMenu { RightSidebarFontMenu(appearance: appearance, column: .files) }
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
            if library.page == .dagodocs || library.page == .dagodigits {
                Button {
                    guard library.canGoBack else { return }
                    library.goBackToPreviousFolder()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: max(11, appearance.filesParentFolderIconPointSize(library.page) - 6), weight: .semibold))
                        .foregroundStyle(Color.white.opacity(library.canGoBack ? 1 : 0.38))
                        .frame(width: 18, height: appearance.filesParentFolderIconPointSize(library.page) + 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(library.canGoBack)
                .help(library.canGoBack ? "Back to the previous folder" : "No previous folder")
                .accessibilityLabel("Back")
                Button {
                    guard library.canGoForward else { return }
                    library.goForwardToNextFolder()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: max(11, appearance.filesParentFolderIconPointSize(library.page) - 6), weight: .semibold))
                        .foregroundStyle(Color.white.opacity(library.canGoForward ? 1 : 0.38))
                        .frame(width: 18, height: appearance.filesParentFolderIconPointSize(library.page) + 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .allowsHitTesting(library.canGoForward)
                .help(library.canGoForward ? "Forward to the folder left by Back" : "No forward folder")
                .accessibilityLabel("Forward")
            }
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
        .background {
            if let folderURL = library.folderURL, saveDrag.isHovering(folderURL) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(appearance.themeTemplate.listRowSelection)
                    .padding(.horizontal, 6)
            }
        }
        .background(FilesFolderSaveTarget(folderURL: library.folderURL).frame(maxWidth: .infinity, maxHeight: .infinity))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(library.folderName)
    }

    private var collapsedStrip: some View {
        Button {
            withAnimation(RightSidebarMotion.animation) { expanded = true }
        } label: {
            VStack(spacing: 12) {
                ColumnChevron(pointsLeft: true).frame(width: 32, height: 32).padding(.top, 10)
                EmbeddedSidebarName(text: "Files", font: appearance.sidebarBarFont(.files, weight: .semibold), vertical: true)
                    .frame(height: 140, alignment: .top)
                Spacer(minLength: 0)
            }
            .frame(width: collapsedWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open file search")
        .background(appearance.themeTemplate.chromeBackground)
        .contextMenu { RightSidebarFontMenu(appearance: appearance, column: .files) }
    }
}

/// Takes files dropped on a Files column.
struct OfficeFilesDrop: ViewModifier {
    var isEnabled: Bool
    var takesCalendarEvents = false
    var onDrop: ([NSItemProvider]) -> Bool

    func body(content: Content) -> some View {
        content
            .onDrop(of: isEnabled ? [.fileURL] : [], isTargeted: nil, perform: onDrop)
            .messagesCalendarDrop(isEnabled: isEnabled && takesCalendarEvents, onDrop: MessagesCalendarDrop.saveToDocuments)
    }
}

enum OfficeFilesDrag {
    /// Loads the file URLs among dropped items. Returns false when none of them is a file.
    static func loadFiles(_ providers: [NSItemProvider], then handle: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !files.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in files {
                let url: URL? = await withCheckedContinuation { done in
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
                }
                if let url { urls.append(url) }
            }
            if !urls.isEmpty { handle(urls) }
        }
        return true
    }
}

extension View {
    /// A clip's fade drop target, which also imports files dropped onto the clip.
    func fadeOrFileDrop(fade: @escaping @MainActor (String) -> Void, files: @escaping @MainActor ([URL]) -> Void) -> some View {
        fadeOrFileDrop(isTargeted: nil, fade: fade, files: files)
    }

    /// Same clip drop target, with a highlight binding while a drag is over the clip.
    func fadeOrFileDrop(
        isTargeted: Binding<Bool>?,
        fade: @escaping @MainActor (String) -> Void,
        files: @escaping @MainActor ([URL]) -> Void
    ) -> some View {
        onDrop(of: [.fileURL, .plainText, .utf8PlainText, .text], isTargeted: isTargeted) { providers in
            if OfficeFilesDrag.loadFiles(providers, then: files) { return true }
            guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { payload, _ in
                guard let payload = payload as? String else { return }
                Task { @MainActor in fade(payload) }
            }
            return true
        }
    }
}

/// Places the Files column to the right of the Photo, Video, Audio, or PDF workspace.
struct WorkspaceFilesLayout<Content: View>: View {
    let kind: OfficeFilesKind
    var isVisible: Bool
    var onOpenFile: ((URL) -> Void)?
    let content: Content

    @StateObject private var library: OfficeFileLibrary

    init(
        kind: OfficeFilesKind,
        isVisible: Bool,
        onOpenFile: ((URL) -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.kind = kind
        self.isVisible = isVisible
        self.onOpenFile = onOpenFile
        self.content = content()
        _library = StateObject(wrappedValue: OfficeFileLibrary(kind: kind, page: OfficeFilesPage(kind: kind)))
    }

    var body: some View {
        WorkspacePaneReader {
            HStack(spacing: 0) {
                content.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                OfficeFilesColumn(
                    library: library,
                    width: 280,
                    reserved: 680,
                    drop: OfficeFilesDrop(isEnabled: isVisible, onDrop: openDropped),
                    onOpen: open
                )
            }
        }
        .overlay {
            if kind == .pdf || kind == .video || kind == .audio {
                DocumentTabSaveDragOverlay()
                    .allowsHitTesting(false)
            }
        }
        .onAppear { library.restoreFolder() }
        .onChange(of: isVisible) { _, visible in
            if visible { library.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailOfficeFilesChanged)) { _ in
            if isVisible { library.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isVisible { library.refresh() }
        }
    }

    private func open(_ url: URL) {
        if let onOpenFile {
            onOpenFile(url)
            return
        }
        switch kind {
        case .photo:
            PhotoProjectStore.shared.openOrImport(url)
        case .video: VideoProjectStore.shared.openOrImport(url)
        case .audio: AudioProjectStore.shared.openOrImport(url)
        case .pdf: PDFTabStore.shared.open(url: url)
        case .documents: OfficeOpening.open(url)
        case .windows98: Windows98EmulatorSession.shared.selectMedia(at: url)
        case .windowsXP:
            NotificationCenter.default.post(name: .windowsXPInstallImageChosen, object: url)
        case .ubuntu:
            NotificationCenter.default.post(name: .ubuntuInstallImageChosen, object: url)
        default: break
        }
    }

    private func openDropped(_ providers: [NSItemProvider]) -> Bool {
        guard isVisible else { return false }
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        for provider in files {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, kind.lists(url) else { return }
                DispatchQueue.main.async { open(url) }
            }
        }
        return !files.isEmpty
    }
}
