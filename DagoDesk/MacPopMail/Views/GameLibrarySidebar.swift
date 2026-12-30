import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Local games folder for one emulator. The chosen folder is remembered with a security-scoped bookmark.
@MainActor
final class GameLibraryStore: ObservableObject {
    enum System: Equatable {
        case atari
        case nintendo
    }

    struct Game: Identifiable, Hashable {
        var id: String { url.path }
        let url: URL
        let name: String
        let detail: String
    }

    let system: System
    @Published private(set) var folderURL: URL?
    @Published private(set) var games: [Game] = []
    @Published private(set) var status: String?

    private var accessedURL: URL?
    private let bookmarkKey: String

    init(system: System) {
        self.system = system
        switch system {
        case .atari:
            bookmarkKey = "dagomail.atari.gamesFolderBookmark"
        case .nintendo:
            bookmarkKey = "dagomail.nintendo.gamesFolderBookmark"
        }
        restoreFolder()
    }

    var folderName: String {
        folderURL?.lastPathComponent ?? "No folder chosen"
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose"
        panel.message = system == .atari
            ? "Choose the folder that holds your Atari games"
            : "Choose the folder that holds your Nintendo games"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        remember(url)
        openFolder(url, announce: true)
    }

    func refresh(announce: Bool = false) {
        guard let folderURL else {
            games = []
            status = "Choose a folder to list the games inside it."
            return
        }
        let system = self.system
        let root = folderURL
        status = "Reading \(root.lastPathComponent)…"
        if announce {
            TransferStatus.beginImport(
                title: system == .atari ? "Importing Atari games…" : "Importing Nintendo games…",
                detail: root.lastPathComponent,
                fraction: nil
            )
        }
        Task.detached(priority: .userInitiated) {
            let found = Self.scan(root: root, system: system)
            await MainActor.run {
                guard self.folderURL == root else { return }
                self.games = found
                if found.isEmpty {
                    self.status = "No games found in \(root.lastPathComponent)."
                    if announce { TransferStatus.fail("No games found", detail: root.lastPathComponent) }
                } else {
                    self.status = "\(found.count) game\(found.count == 1 ? "" : "s")"
                    if announce {
                        TransferStatus.succeed(
                            "Imported \(TransferStatusController.count(found.count, "game"))",
                            detail: root.lastPathComponent
                        )
                    }
                }
            }
        }
    }

    private func restoreFolder() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
            status = "Choose a folder to list the games inside it."
            return
        }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else {
            status = "Choose the games folder again."
            return
        }
        openFolder(url, announce: false)
        if stale {
            remember(url)
        }
    }

    private func openFolder(_ url: URL, announce: Bool) {
        stopAccessing()
        let accessed = url.startAccessingSecurityScopedResource()
        if accessed {
            accessedURL = url
        }
        folderURL = url
        refresh(announce: announce)
    }

    private func remember(_ url: URL) {
        guard let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    private func stopAccessing() {
        accessedURL?.stopAccessingSecurityScopedResource()
        accessedURL = nil
    }

    nonisolated static func scan(root: URL, system: System) -> [Game] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .isHiddenKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var games: [Game] = []
        for case let url as URL in enumerator {
            if games.count >= 2000 { break }
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }
            guard values?.isRegularFile == true else { continue }
            guard isGame(url, size: values?.fileSize ?? 0, system: system) else { continue }
            let relative = url.path.replacingOccurrences(of: root.path + "/", with: "")
            let folder = (relative as NSString).deletingLastPathComponent
            games.append(
                Game(
                    url: url,
                    name: url.deletingPathExtension().lastPathComponent,
                    detail: folder.isEmpty || folder == "." ? url.pathExtension.uppercased() : folder
                )
            )
        }
        return games.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    nonisolated static func isGame(_ url: URL, size: Int, system: System) -> Bool {
        switch system {
        case .nintendo:
            if url.pathExtension.lowercased() == "nes" { return true }
            return header(of: url, count: 4) == Data([0x4E, 0x45, 0x53, 0x1A])
        case .atari:
            let ext = url.pathExtension.lowercased()
            let known: Set<String> = [
                "xex", "com", "exe", "obx", "atr", "atx", "xfd", "pro", "dcm",
                "cas", "wav", "car", "cart", "a52", "hyb", "rom", "bin", "zip"
            ]
            if known.contains(ext) { return true }
            let prefix = header(of: url, count: 16) ?? Data()
            if prefix.starts(with: [0x41, 0x38, 0x54, 0x01]) { return false }
            if prefix.starts(with: [0x96, 0x02]) { return true }
            if prefix.starts(with: Array("AT8X".utf8)) { return true }
            if prefix.starts(with: Array("CART".utf8)) { return true }
            if prefix.starts(with: Array("FUJI".utf8)) { return true }
            if prefix.starts(with: [0xFF, 0xFF]) { return true }
            if prefix.starts(with: [0x50, 0x4B]) { return true }
            if prefix.count >= 4, prefix.starts(with: Array("RIFF".utf8)) { return true }
            if prefix.count >= 4, prefix[2] == 0x50, prefix[3] == 0x32 || prefix[3] == 0x33 { return true }
            let cartridgeSizes: Set<Int> = [
                2_048, 4_096, 8_192, 16_384, 32_768, 40_960, 65_536,
                131_072, 262_144, 524_288, 1_048_576
            ]
            return cartridgeSizes.contains(size)
        }
    }

    nonisolated private static func header(of url: URL, count: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: count)
    }
}

/// Full screen for the Atari and Nintendo emulators. The window enters full screen, and the emulator fills it.
enum EmulatorFullScreen {
    static func window() -> NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible)
    }

    static func isWindowFullScreen() -> Bool {
        window()?.styleMask.contains(.fullScreen) == true
    }

    static func enterWindow() -> Bool {
        guard let window = window(), !window.styleMask.contains(.fullScreen) else { return false }
        window.toggleFullScreen(nil)
        return true
    }

    static func leaveWindow() {
        guard let window = window(), window.styleMask.contains(.fullScreen) else { return }
        window.toggleFullScreen(nil)
    }
}

/// Blue bar button. The label is a lighter blue than the thick border, and the pointer adds a light fill.
struct EmulatorBarButtonStyle: ButtonStyle {
    var verticalPadding: CGFloat = 5

    func makeBody(configuration: Configuration) -> some View {
        EmulatorBarButtonBody(configuration: configuration, verticalPadding: verticalPadding)
    }
}

private struct EmulatorBarButtonBody: View {
    let configuration: ButtonStyle.Configuration
    var verticalPadding: CGFloat = 5
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    private let blue = Color(red: 52 / 255, green: 120 / 255, blue: 246 / 255)
    private let labelBlue = Color(red: 118 / 255, green: 174 / 255, blue: 255 / 255)

    var body: some View {
        configuration.label
            .font(.body.weight(.medium))
            .foregroundStyle(labelBlue)
            .padding(.horizontal, 10)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(blue.opacity(hovering || configuration.isPressed ? 0.22 : 0))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(blue, lineWidth: 2.5)
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering = $0 }
    }
}

/// Sidebar that lists games from a chosen folder as a Files-style tree. Double-click or drag a game to open it.
struct GameLibrarySidebar: View {
    @ObservedObject var library: OfficeFileLibrary
    var onOpen: (URL) -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.windowContentWidth) private var windowContentWidth

    private var displayedWidth: CGFloat {
        ColumnFit.cappedWidth(
            preferred: 260,
            minimum: 180,
            containerWidth: windowContentWidth,
            reserved: 280
        )
    }

    private var fontColumn: SidebarFontColumn {
        library.kind == .atari ? .atariGames : .nintendoGames
    }

    private var system: GameLibraryStore.System {
        library.kind == .atari ? .atari : .nintendo
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            searchBar
            folderName
            Divider()
                .lineShadow()
                .padding(.top, 6)
            OfficeFolderTreeView(library: library, onOpen: onOpen)
            SidebarColumnFontControls(appearance: appearance, column: fontColumn)
        }
        .frame(width: displayedWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
        }
        .lineShadow(.right)
        .onAppear {
            library.restoreFolder()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            EmbeddedSidebarName(text: "Games", font: appearance.sidebarTitleFont(fontColumn, weight: .semibold))
            Spacer(minLength: 0)
            Button {
                refresh(announce: true)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .disabled(library.folderURL == nil)
            .help("Refresh the game list")
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            TextField("Search games", text: $library.query)
                .textFieldStyle(.roundedBorder)
                .font(appearance.rightSidebarFont())
                .searchClearButton($library.query)
                .help("Search the games in this folder")
            Button("Folder…") {
                chooseFolder()
            }
            .buttonStyle(EmulatorBarButtonStyle())
        }
        .padding(8)
    }

    private var folderName: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: appearance.filesParentFolderIconPointSize(library.page), weight: .regular))
                .foregroundStyle(appearance.themeTemplate == .macMail ? Color(red: 0.36, green: 0.68, blue: 0.98) : appearance.mailboxIconColor)
                .frame(
                    width: appearance.filesParentFolderIconPointSize(library.page) + 2,
                    height: appearance.filesParentFolderIconPointSize(library.page) + 2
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

    private func chooseFolder() {
        let before = library.folderURL
        library.chooseFolder()
        if library.folderURL != before {
            announceImport()
        }
    }

    private func refresh(announce: Bool) {
        library.refresh()
        if announce { announceImport() }
    }

    /// Keeps the import status bar the games folder refresh already used.
    private func announceImport() {
        guard let root = library.folderURL else { return }
        let system = self.system
        TransferStatus.beginImport(
            title: system == .atari ? "Importing Atari games…" : "Importing Nintendo games…",
            detail: root.lastPathComponent,
            fraction: nil
        )
        Task.detached(priority: .userInitiated) {
            let found = GameLibraryStore.scan(root: root, system: system)
            await MainActor.run {
                guard library.folderURL == root else { return }
                if found.isEmpty {
                    TransferStatus.fail("No games found", detail: root.lastPathComponent)
                } else {
                    TransferStatus.succeed(
                        "Imported \(TransferStatusController.count(found.count, "game"))",
                        detail: root.lastPathComponent
                    )
                }
            }
        }
    }
}
