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

    nonisolated private static func scan(root: URL, system: System) -> [Game] {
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

    nonisolated private static func isGame(_ url: URL, size: Int, system: System) -> Bool {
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

/// Full folder path under Choose Folder. Each folder name opens that folder in Finder.
private struct GameFolderPath: View {
    let url: URL?
    @EnvironmentObject private var appearance: AppearanceSettings

    var column: SidebarFontColumn

    var body: some View {
        if let url {
            let parts = Self.parts(for: url)
            GameFolderPathLayout(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 {
                        Text("/")
                            .font(appearance.sidebarTitleFont(column))
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        Self.open(part.url)
                    } label: {
                        Text(part.name)
                            .font(appearance.sidebarTitleFont(column))
                            .foregroundStyle(Color.accentColor)
                            .underline()
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open \(part.url.path) in Finder")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("No folder chosen")
                .font(appearance.sidebarTitleFont(column))
                .foregroundStyle(.secondary)
        }
    }

    private static func open(_ url: URL) {
        let folder = URL(fileURLWithPath: url.path, isDirectory: true)
        if !NSWorkspace.shared.open(folder) {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    private static func parts(for url: URL) -> [(name: String, url: URL)] {
        var parts: [(name: String, url: URL)] = []
        var current = url.standardizedFileURL
        while current.path != "/" {
            let name = current.lastPathComponent
            if !name.isEmpty {
                parts.append((name, current))
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        parts.append(("/", URL(fileURLWithPath: "/", isDirectory: true)))
        return Array(parts.reversed())
    }
}

/// Wraps the folder path onto the next line when the sidebar is narrow.
private struct GameFolderPathLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? 180
        let width = proposed.isFinite ? proposed : 180
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Sidebar that lists games from a chosen folder. Double-click or drag a game to open it.
struct GameLibrarySidebar: View {
    @ObservedObject var library: GameLibraryStore
    var onOpen: (URL) -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.windowContentWidth) private var windowContentWidth
    @State private var search = ""

    private var visibleGames: [GameLibraryStore.Game] {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return library.games }
        return library.games.filter { game in
            game.name.localizedCaseInsensitiveContains(trimmed)
                || game.detail.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var displayedWidth: CGFloat {
        ColumnFit.cappedWidth(
            preferred: 220,
            minimum: 140,
            containerWidth: windowContentWidth,
            reserved: 280
        )
    }

    private var fontColumn: SidebarFontColumn {
        library.system == .atari ? .atariGames : .nintendoGames
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Games")
                    .font(appearance.sidebarTitleFont(fontColumn, weight: .semibold))
                Spacer(minLength: 0)
                Button {
                    library.refresh(announce: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(EmulatorBarButtonStyle())
                .disabled(library.folderURL == nil)
                .help("Refresh the game list")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            Button("Choose Folder…") {
                library.chooseFolder()
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .padding(.horizontal, 12)

            GameFolderPath(url: library.folderURL, column: fontColumn)
                .padding(.horizontal, 12)
                .padding(.top, 6)

            TextField("Search games", text: $search)
                .textFieldStyle(.roundedBorder)
                .font(appearance.sidebarListFont(fontColumn))
                .searchClearButton($search)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .disabled(library.games.isEmpty)
                .help("Search the games in this folder")

            if let status = listStatus {
                Text(status)
                    .font(appearance.sidebarListFont(fontColumn, delta: -2))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
            }

            Divider()
                .lineShadow()
                .padding(.top, 8)

            if visibleGames.isEmpty {
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleGames) { game in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(game.name)
                                    .font(appearance.sidebarListFont(fontColumn))
                                    .lineLimit(1)
                                    .help(game.name)
                                Text(game.detail)
                                    .font(appearance.sidebarListFont(fontColumn, delta: -2))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .sidebarRowHover()
                            .onTapGesture(count: 2) {
                                onOpen(game.url)
                            }
                            .onDrag {
                                EmulatorROMDrop.itemProvider(for: game.url)
                            }
                            .help("Drag \(game.name) onto the emulator, or double-click to open it")
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                }
            }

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
    }

    private var listStatus: String? {
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !library.games.isEmpty else { return library.status }
        let count = visibleGames.count
        if count == 0 { return "No matching games." }
        return "\(count) game\(count == 1 ? "" : "s")"
    }
}
