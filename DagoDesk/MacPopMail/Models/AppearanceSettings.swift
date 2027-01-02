import AppKit
import Combine
import SwiftUI

/// A side column whose bar name has its own font.
enum SidebarBarColumn: String, CaseIterable {
    case rightRail
    case savedWebsites
    case files
    case audioDownloads
    case videoDownloads
    case imageDownloads
}

struct SidebarBarFont: Codable, Equatable {
    var name: String
    var size: Double
}

/// Parent folder name and folder list fonts for one Files sidebar.
struct FilesPageFonts: Codable, Equatable {
    var parentName: String
    var parentSize: Double
    var listName: String
    var listSize: Double
}

/// Title (or parent folder name) and list fonts for one sidebar.
struct SidebarContentFonts: Codable, Equatable {
    var titleName: String
    var titleSize: Double
    var listName: String
    var listSize: Double
}

/// A sidebar whose Fonts panel remembers its own title and list choices.
enum SidebarFontColumn: String, CaseIterable {
    case mail
    case addressBookLists
    case addressBookContacts
    case calendar
    case calendarTasks
    case savedWebsites
    case rightRailWeather
    case rightRailGames
    case rightRailMessages
    case atariGames
    case nintendoGames
    case atari2600Games, atari5200Games, atari7800Games, atariLynxGames, colecoVisionGames
    case gameBoyGames, gameBoyAdvanceGames, intellivisionGames
    case nintendo64Games, nintendoDSGames, segaGenesisGames, playStationGames, superNintendoGames
    case pdfPages
    case videoProjectBin
    case audioProjectBin

    var usesFolderLabels: Bool {
        switch self {
        case .atariGames, .nintendoGames,
             .atari2600Games, .atari5200Games, .atari7800Games, .atariLynxGames, .colecoVisionGames,
             .gameBoyGames, .gameBoyAdvanceGames, .intellivisionGames,
             .nintendo64Games, .nintendoDSGames, .segaGenesisGames, .playStationGames, .superNintendoGames:
            return true
        default: return false
        }
    }

    var titleLabel: String { usesFolderLabels ? "Parent folder name" : "Title" }
    var listLabel: String { usesFolderLabels ? "Folder list" : "List" }

    var titleSizes: [Double] {
        switch self {
        case .mail: return AppearanceSettings.brandSizes
        case .savedWebsites, .rightRailWeather, .rightRailGames, .rightRailMessages:
            return AppearanceSettings.rightSidebarSizes
        default:
            return AppearanceSettings.uiSizes
        }
    }

    var listSizes: [Double] {
        switch self {
        case .savedWebsites, .rightRailWeather, .rightRailGames, .rightRailMessages:
            return AppearanceSettings.rightSidebarSizes
        default:
            return AppearanceSettings.uiSizes
        }
    }
}

/// Persisted font choices for mailbox UI, message headers, and reading body.
@MainActor
final class AppearanceSettings: ObservableObject {
    static let shared = AppearanceSettings()

    @Published var bodyFontName: String {
        didSet { UserDefaults.standard.set(bodyFontName, forKey: Keys.bodyFontName) }
    }

    @Published var bodyFontSize: Double {
        didSet { UserDefaults.standard.set(bodyFontSize, forKey: Keys.bodyFontSize) }
    }

    @Published var uiFontName: String {
        didSet { UserDefaults.standard.set(uiFontName, forKey: Keys.uiFontName) }
    }

    @Published var uiFontSize: Double {
        didSet { UserDefaults.standard.set(uiFontSize, forKey: Keys.uiFontSize) }
    }

    /// Subject / From / To / Date above the message body.
    @Published var headerFontName: String {
        didSet { UserDefaults.standard.set(headerFontName, forKey: Keys.headerFontName) }
    }

    @Published var headerFontSize: Double {
        didSet { UserDefaults.standard.set(headerFontSize, forKey: Keys.headerFontSize) }
    }

    /// Email / Address Book / Calendar / Browser / Calculator / Map workspace tabs in the top chrome.
    @Published var workspaceTabFontName: String {
        didSet { UserDefaults.standard.set(workspaceTabFontName, forKey: Keys.workspaceTabFontName) }
    }

    @Published var workspaceTabFontSize: Double {
        didSet { UserDefaults.standard.set(workspaceTabFontSize, forKey: Keys.workspaceTabFontSize) }
    }

    /// Earlier shared fill for every active top tab. `-1` keeps the theme color.
    @Published var workspaceTabActiveColorRGB: Int {
        didSet { UserDefaults.standard.set(workspaceTabActiveColorRGB, forKey: Keys.workspaceTabActiveColorRGB) }
    }

    /// Earlier shared fill for every inactive top tab. `-1` keeps the theme color.
    @Published var workspaceTabInactiveColorRGB: Int {
        didSet { UserDefaults.standard.set(workspaceTabInactiveColorRGB, forKey: Keys.workspaceTabInactiveColorRGB) }
    }

    /// Active fill for one top tab, keyed by that tab’s storage token.
    @Published private var workspaceTabActiveColors: [String: Int] {
        didSet { Self.saveTabColors(workspaceTabActiveColors, key: Keys.workspaceTabActiveColors) }
    }

    /// Inactive fill for one top tab, keyed by that tab’s storage token.
    @Published private var workspaceTabInactiveColors: [String: Int] {
        didSet { Self.saveTabColors(workspaceTabInactiveColors, key: Keys.workspaceTabInactiveColors) }
    }

    /// Calendar chrome selected-day title (“Friday, December 25, 2026”).
    @Published var calendarSelectedDateFontName: String {
        didSet { UserDefaults.standard.set(calendarSelectedDateFontName, forKey: Keys.calendarSelectedDateFontName) }
    }

    @Published var calendarSelectedDateFontSize: Double {
        didSet { UserDefaults.standard.set(calendarSelectedDateFontSize, forKey: Keys.calendarSelectedDateFontSize) }
    }

    @Published var timelineFontName: String {
        didSet { UserDefaults.standard.set(timelineFontName, forKey: Keys.timelineFontName) }
    }
    @Published var timelineFontSize: Double {
        didSet { UserDefaults.standard.set(timelineFontSize, forKey: Keys.timelineFontSize) }
    }

    /// Browser URL field.
    @Published var browserFontName: String {
        didSet { UserDefaults.standard.set(browserFontName, forKey: Keys.browserFontName) }
    }
    @Published var browserFontSize: Double {
        didSet { UserDefaults.standard.set(browserFontSize, forKey: Keys.browserFontSize) }
    }

    /// Browser page tabs, including Create New Tab.
    @Published var browserTabFontName: String {
        didSet { UserDefaults.standard.set(browserTabFontName, forKey: Keys.browserTabFontName) }
    }
    @Published var browserTabFontSize: Double {
        didSet { UserDefaults.standard.set(browserTabFontSize, forKey: Keys.browserTabFontSize) }
    }

    /// Browser favorites bar. Defaults to two sizes above the URL field and tabs.
    @Published var browserFavoriteFontName: String {
        didSet { UserDefaults.standard.set(browserFavoriteFontName, forKey: Keys.browserFavoriteFontName) }
    }
    @Published var browserFavoriteFontSize: Double {
        didSet { UserDefaults.standard.set(browserFavoriteFontSize, forKey: Keys.browserFavoriteFontSize) }
    }

    /// Weather / Games / Messages rail and the Browser Saved websites column.
    @Published var rightSidebarFontName: String {
        didSet { UserDefaults.standard.set(rightSidebarFontName, forKey: Keys.rightSidebarFontName) }
    }
    @Published var rightSidebarFontSize: Double {
        didSet { UserDefaults.standard.set(rightSidebarFontSize, forKey: Keys.rightSidebarFontSize) }
    }
    /// Parent folder name above the Files column tree, including its white label.
    @Published var filesParentFolderFontName: String {
        didSet { UserDefaults.standard.set(filesParentFolderFontName, forKey: Keys.filesParentFolderFontName) }
    }
    @Published var filesParentFolderFontSize: Double {
        didSet { UserDefaults.standard.set(filesParentFolderFontSize, forKey: Keys.filesParentFolderFontSize) }
    }
    /// Folder and file rows in the Files column tree.
    @Published var filesListFontName: String {
        didSet { UserDefaults.standard.set(filesListFontName, forKey: Keys.filesListFontName) }
    }
    @Published var filesListFontSize: Double {
        didSet { UserDefaults.standard.set(filesListFontSize, forKey: Keys.filesListFontSize) }
    }
    /// Font choices saved separately for DagoDocs, DagoDigits, Photo, Video, Audio, and PDF.
    @Published var filesPageFonts: [String: FilesPageFonts] {
        didSet {
            if let data = try? JSONEncoder().encode(filesPageFonts) {
                UserDefaults.standard.set(data, forKey: Keys.filesPageFonts)
            }
        }
    }
    /// Title and list fonts saved separately for each sidebar.
    @Published var sidebarContentFonts: [String: SidebarContentFonts] {
        didSet {
            if let data = try? JSONEncoder().encode(sidebarContentFonts) {
                UserDefaults.standard.set(data, forKey: Keys.sidebarContentFonts)
            }
        }
    }
    /// Font of each side column's own name and tabs, separate from the content inside the column.
    @Published var sidebarBarFonts: [String: SidebarBarFont] {
        didSet {
            if let data = try? JSONEncoder().encode(sidebarBarFonts) {
                UserDefaults.standard.set(data, forKey: Keys.sidebarBarFonts)
            }
        }
    }
    /// Family of the large DagoDesk wordmark in the mailbox sidebar.
    @Published var brandFontName: String {
        didSet { UserDefaults.standard.set(brandFontName, forKey: Keys.brandFontName) }
    }
    /// Point size of the large DagoDesk wordmark in the mailbox sidebar.
    @Published var brandFontSize: Double {
        didSet { UserDefaults.standard.set(brandFontSize, forKey: Keys.brandFontSize) }
    }

    /// Photo menu bar titles and the items in the menus that open from them.
    @Published var photoMenuFontName: String {
        didSet { UserDefaults.standard.set(photoMenuFontName, forKey: Keys.photoMenuFontName) }
    }
    @Published var photoMenuFontSize: Double {
        didSet { UserDefaults.standard.set(photoMenuFontSize, forKey: Keys.photoMenuFontSize) }
    }

    /// RGB packed as 0xRRGGBB for the selected-day title color.
    @Published var calendarSelectedDateColorRGB: UInt32 {
        didSet { UserDefaults.standard.set(Int(calendarSelectedDateColorRGB), forKey: Keys.calendarSelectedDateColorRGB) }
    }

    @Published var themeTemplate: AppThemeTemplate {
        didSet { UserDefaults.standard.set(themeTemplate.rawValue, forKey: Keys.themeTemplate) }
    }

    /// Soft peach/orange used before the color became user-configurable.
    static let defaultCalendarSelectedDateColorRGB: UInt32 = 0xFFB86B

    static let fontChoices: [String] = [
        "System",
        "System Rounded",
        "Helvetica Neue",
        "Helvetica",
        "Arial",
        "Times New Roman",
        "Georgia",
        "Palatino",
        "Avenir Next",
        "Futura",
        "Gill Sans",
        "Courier New",
        "Menlo",
        "SF Mono",
    ]

    static let bodySizes: [Double] = [12, 13, 14, 15, 16, 18, 20, 22, 24]
    nonisolated static let uiSizes: [Double] = [11, 12, 13, 14, 15, 16, 17, 18]
    static let headerSizes: [Double] = [11, 12, 13, 14, 15, 16, 17, 18, 20]
    /// Default 17 = previous fixed 15pt label + two sizes.
    static let workspaceTabSizes: [Double] = [13, 14, 15, 16, 17, 18, 19, 20, 22, 24]
    static let calendarSelectedDateSizes: [Double] = [14, 15, 16, 17, 18, 20, 22, 24, 26, 28]
    static let timelineSizes: [Double] = [9, 10, 11, 12, 13, 14, 16, 18, 20, 22]
    static let browserSizes: [Double] = [11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 22]
    nonisolated static let rightSidebarSizes: [Double] = [10, 11, 12, 13, 14, 15, 16, 18]
    /// Large flag-colored DagoDesk wordmark above the mailbox folders.
    nonisolated static let brandSizes: [Double] = [24, 28, 32, 36, 40, 44, 48, 52]
    /// Photo menu bar. Default 12 keeps the previous fixed system size.
    static let photoMenuSizes: [Double] = [10, 11, 12, 13, 14, 15, 16, 18, 20, 22]
    static let photoMenuDefaultSize: Double = 12

    private enum Keys {
        static let bodyFontName = "dagomail.bodyFontName"
        static let bodyFontSize = "dagomail.bodyFontSize"
        static let uiFontName = "dagomail.uiFontName"
        static let uiFontSize = "dagomail.uiFontSize"
        static let headerFontName = "dagomail.headerFontName"
        static let headerFontSize = "dagomail.headerFontSize"
        static let workspaceTabFontName = "dagomail.workspaceTabFontName"
        static let workspaceTabFontSize = "dagomail.workspaceTabFontSize"
        static let workspaceTabActiveColorRGB = "dagomail.workspaceTabActiveColorRGB"
        static let workspaceTabInactiveColorRGB = "dagomail.workspaceTabInactiveColorRGB"
        static let workspaceTabActiveColors = "dagomail.workspaceTabActiveColors"
        static let workspaceTabInactiveColors = "dagomail.workspaceTabInactiveColors"
        static let calendarSelectedDateFontName = "dagomail.calendarSelectedDateFontName"
        static let calendarSelectedDateFontSize = "dagomail.calendarSelectedDateFontSize"
        static let calendarSelectedDateColorRGB = "dagomail.calendarSelectedDateColorRGB"
        static let timelineFontName = "dagomail.timelineFontName"
        static let timelineFontSize = "dagomail.timelineFontSize"
        static let browserFontName = "dagomail.browserFontName"
        static let browserFontSize = "dagomail.browserFontSize"
        static let browserTabFontName = "dagomail.browserTabFontName"
        static let browserTabFontSize = "dagomail.browserTabFontSize"
        static let browserFavoriteFontName = "dagomail.browserFavoriteFontName"
        static let browserFavoriteFontSize = "dagomail.browserFavoriteFontSize"
        static let rightSidebarFontName = "dagomail.rightSidebarFontName"
        static let rightSidebarFontSize = "dagomail.rightSidebarFontSize"
        static let filesParentFolderFontName = "dagodesk.files.parentFolderFontName"
        static let filesParentFolderFontSize = "dagodesk.files.parentFolderFontSize"
        static let filesListFontName = "dagodesk.files.listFontName"
        static let filesListFontSize = "dagodesk.files.listFontSize"
        static let filesPageFonts = "dagodesk.files.pageFonts"
        static let sidebarContentFonts = "dagodesk.sidebarContentFonts"
        static let sidebarBarFonts = "dagomail.sidebarBarFonts"
        static let brandFontName = "dagomail.brandFontName"
        static let brandFontSize = "dagomail.brandFontSize"
        static let photoMenuFontName = "dagodesk.photo.menuFontName"
        static let photoMenuFontSize = "dagodesk.photo.menuFontSize"
        static let themeTemplate = "dagomail.themeTemplate"
    }

    private init() {
        let defaults = UserDefaults.standard
        bodyFontName = defaults.string(forKey: Keys.bodyFontName) ?? "System"
        let bodySize = defaults.double(forKey: Keys.bodyFontSize)
        bodyFontSize = bodySize > 0 ? bodySize : 15
        uiFontName = defaults.string(forKey: Keys.uiFontName) ?? "System"
        let uiSize = defaults.double(forKey: Keys.uiFontSize)
        uiFontSize = uiSize > 0 ? uiSize : 13
        headerFontName = defaults.string(forKey: Keys.headerFontName)
            ?? defaults.string(forKey: Keys.uiFontName)
            ?? "System"
        let headerSize = defaults.double(forKey: Keys.headerFontSize)
        headerFontSize = headerSize > 0 ? headerSize : (uiSize > 0 ? uiSize : 13)
        workspaceTabFontName = defaults.string(forKey: Keys.workspaceTabFontName)
            ?? defaults.string(forKey: Keys.uiFontName)
            ?? "System"
        let tabSize = defaults.double(forKey: Keys.workspaceTabFontSize)
        // First launch / unset: two steps larger than the old hardcoded 15pt tabs.
        workspaceTabFontSize = tabSize > 0 ? tabSize : 17
        if defaults.object(forKey: Keys.workspaceTabActiveColorRGB) != nil {
            workspaceTabActiveColorRGB = defaults.integer(forKey: Keys.workspaceTabActiveColorRGB)
        } else {
            workspaceTabActiveColorRGB = -1
        }
        if defaults.object(forKey: Keys.workspaceTabInactiveColorRGB) != nil {
            workspaceTabInactiveColorRGB = defaults.integer(forKey: Keys.workspaceTabInactiveColorRGB)
        } else {
            workspaceTabInactiveColorRGB = -1
        }
        workspaceTabActiveColors = Self.loadTabColors(defaults, key: Keys.workspaceTabActiveColors)
        workspaceTabInactiveColors = Self.loadTabColors(defaults, key: Keys.workspaceTabInactiveColors)
        calendarSelectedDateFontName = defaults.string(forKey: Keys.calendarSelectedDateFontName)
            ?? "System Rounded"
        let selectedDateSize = defaults.double(forKey: Keys.calendarSelectedDateFontSize)
        // Previous default was Month/header size + 2pt.
        let fallbackSelectedDateSize = (headerSize > 0 ? headerSize : (uiSize > 0 ? uiSize : 13)) + 2
        calendarSelectedDateFontSize = selectedDateSize > 0 ? selectedDateSize : fallbackSelectedDateSize
        timelineFontName = defaults.string(forKey: Keys.timelineFontName) ?? "System"
        let timelineSize = defaults.double(forKey: Keys.timelineFontSize)
        timelineFontSize = timelineSize > 0 ? timelineSize : 11
        browserFontName = defaults.string(forKey: Keys.browserFontName) ?? "System"
        let browserSize = defaults.double(forKey: Keys.browserFontSize)
        browserFontSize = browserSize > 0 ? browserSize : 13
        browserTabFontName = defaults.string(forKey: Keys.browserTabFontName)
            ?? defaults.string(forKey: Keys.browserFontName)
            ?? "System"
        let browserTabSize = defaults.double(forKey: Keys.browserTabFontSize)
        browserTabFontSize = browserTabSize > 0 ? browserTabSize : (browserSize > 0 ? browserSize : 13)
        browserFavoriteFontName = defaults.string(forKey: Keys.browserFavoriteFontName)
            ?? defaults.string(forKey: Keys.browserFontName)
            ?? "System"
        let browserFavoriteSize = defaults.double(forKey: Keys.browserFavoriteFontSize)
        // Two sizes above the URL field and tabs until the favorites size is chosen.
        let favoriteFallback = (browserSize > 0 ? browserSize : 13) + 2
        browserFavoriteFontSize = browserFavoriteSize > 0 ? browserFavoriteSize : favoriteFallback
        rightSidebarFontName = defaults.string(forKey: Keys.rightSidebarFontName) ?? "System"
        let rightSidebarSize = defaults.double(forKey: Keys.rightSidebarFontSize)
        rightSidebarFontSize = rightSidebarSize > 0 ? rightSidebarSize : 11
        let startingFilesFamily = defaults.string(forKey: Keys.rightSidebarFontName) ?? "System"
        let startingFilesListSize = rightSidebarSize > 0 ? rightSidebarSize : 11
        filesParentFolderFontName = defaults.string(forKey: Keys.filesParentFolderFontName) ?? startingFilesFamily
        let parentFolderSize = defaults.double(forKey: Keys.filesParentFolderFontSize)
        filesParentFolderFontSize = parentFolderSize > 0 ? parentFolderSize : max(10, startingFilesListSize - 1)
        filesListFontName = defaults.string(forKey: Keys.filesListFontName) ?? startingFilesFamily
        let listSize = defaults.double(forKey: Keys.filesListFontSize)
        filesListFontSize = listSize > 0 ? listSize : startingFilesListSize
        filesPageFonts = defaults.data(forKey: Keys.filesPageFonts)
            .flatMap { try? JSONDecoder().decode([String: FilesPageFonts].self, from: $0) } ?? [:]
        sidebarContentFonts = defaults.data(forKey: Keys.sidebarContentFonts)
            .flatMap { try? JSONDecoder().decode([String: SidebarContentFonts].self, from: $0) } ?? [:]
        var barFonts = defaults.data(forKey: Keys.sidebarBarFonts)
            .flatMap { try? JSONDecoder().decode([String: SidebarBarFont].self, from: $0) } ?? [:]
        let startingBarFont = SidebarBarFont(
            name: defaults.string(forKey: Keys.rightSidebarFontName) ?? "System",
            size: rightSidebarSize > 0 ? rightSidebarSize : 11
        )
        for column in SidebarBarColumn.allCases where barFonts[column.rawValue] == nil {
            barFonts[column.rawValue] = startingBarFont
        }
        sidebarBarFonts = barFonts
        if let data = try? JSONEncoder().encode(barFonts) {
            defaults.set(data, forKey: Keys.sidebarBarFonts)
        }
        brandFontName = defaults.string(forKey: Keys.brandFontName) ?? "System"
        let brandSize = defaults.double(forKey: Keys.brandFontSize)
        brandFontSize = brandSize > 0 ? brandSize : 36
        photoMenuFontName = defaults.string(forKey: Keys.photoMenuFontName) ?? "System"
        let photoMenuSize = defaults.double(forKey: Keys.photoMenuFontSize)
        photoMenuFontSize = photoMenuSize > 0 ? photoMenuSize : Self.photoMenuDefaultSize
        if defaults.object(forKey: Keys.calendarSelectedDateColorRGB) != nil {
            calendarSelectedDateColorRGB = UInt32(truncatingIfNeeded: defaults.integer(forKey: Keys.calendarSelectedDateColorRGB))
        } else {
            calendarSelectedDateColorRGB = Self.defaultCalendarSelectedDateColorRGB
        }
        // Italian is the app default; legacy "Default" migrates to MacMail.
        let storedTheme = defaults.string(forKey: Keys.themeTemplate)
        themeTemplate = AppThemeTemplate.fromStored(storedTheme)
        // Persist migration / first-launch default (didSet does not run during init).
        if storedTheme != themeTemplate.rawValue {
            defaults.set(themeTemplate.rawValue, forKey: Keys.themeTemplate)
        }
        adoptSharedWorkspaceTabColors(for: Self.storedChromeTabTokens(defaults))
    }

    var accentColor: Color { themeTemplate.accentColor }
    var secondaryAccent: Color { themeTemplate.secondaryAccent }
    var linkColor: Color { themeTemplate.linkColor }
    var windowBackground: Color { themeTemplate.windowBackground }
    var sidebarBackground: Color { themeTemplate.sidebarBackground }
    var showsLayoutOutlines: Bool { themeTemplate.showsLayoutOutlines }
    var preferredColorScheme: ColorScheme? { themeTemplate.preferredColorScheme }

    /// Same tint as Inbox / mailbox SF Symbols in the sidebar.
    var mailboxIconColor: Color {
        themeTemplate.tintsMailboxIcons ? secondaryAccent : accentColor
    }

    var bodyFont: Font {
        font(named: bodyFontName, size: bodyFontSize)
    }

    /// One point smaller than the reading/compose body font (e.g. suggestion email under name).
    var bodyFontSmaller: Font {
        font(named: bodyFontName, size: max(10, bodyFontSize - 1))
    }

    var uiFont: Font {
        font(named: uiFontName, size: uiFontSize)
    }

    var uiFontHeadline: Font {
        font(named: uiFontName, size: uiFontSize + 1, weight: .semibold)
    }

    /// Large DagoDesk wordmark. Heavy weight so the flag-colored letters stay bold.
    var brandFont: Font {
        brandFont(named: brandFontName, size: brandFontSize)
    }

    /// System 12 keeps the Photo menu bar and menus on their previous look.
    var photoMenuFontUsesDefault: Bool {
        (photoMenuFontName.isEmpty || photoMenuFontName == "System")
            && photoMenuFontSize == Self.photoMenuDefaultSize
    }

    var photoMenuFont: Font {
        font(named: photoMenuFontName, size: photoMenuFontSize)
    }

    var photoMenuNSFont: NSFont {
        let size = CGFloat(photoMenuFontSize)
        let name = photoMenuFontName
        let system = NSFont.systemFont(ofSize: size)
        if name.isEmpty || name == "System" { return system }
        if name == "System Rounded" {
            guard let rounded = system.fontDescriptor.withDesign(.rounded) else { return system }
            return NSFont(descriptor: rounded, size: size) ?? system
        }
        return NSFont(name: Self.postScriptName(for: name), size: size) ?? NSFont(name: name, size: size) ?? system
    }

    /// Heavy face for the wordmark. Custom families use a bold cut when macOS has one.
    func brandFont(named name: String, size: Double) -> Font {
        if name == "System" || name.isEmpty {
            return .system(size: size, weight: .heavy)
        }
        if name == "System Rounded" {
            return .system(size: size, weight: .heavy, design: .rounded)
        }
        if let face = NSFont(name: Self.boldPostScriptName(for: name), size: size)
            ?? NSFont(name: Self.postScriptName(for: name), size: size) {
            return Font(face)
        }
        return .custom(name, size: size).weight(.heavy)
    }

    /// Compose chrome title (Reply to… / Forward…) — two steps above mailbox UI size.
    var composeTitleFont: Font {
        font(named: uiFontName, size: uiFontSize + 2, weight: .semibold)
    }

    var uiFontCaption: Font {
        font(named: uiFontName, size: max(10, uiFontSize - 2))
    }

    /// Text in the right sidebars, including collapsed bar labels.
    func sidebarBarFontName(_ column: SidebarBarColumn) -> String {
        sidebarBarFonts[column.rawValue]?.name ?? rightSidebarFontName
    }

    func sidebarBarFontSize(_ column: SidebarBarColumn) -> Double {
        sidebarBarFonts[column.rawValue]?.size ?? rightSidebarFontSize
    }

    func sidebarBarFont(_ column: SidebarBarColumn, weight: Font.Weight = .regular) -> Font {
        font(named: sidebarBarFontName(column), size: sidebarBarFontSize(column), weight: weight)
    }

    func setSidebarBarFont(_ column: SidebarBarColumn, name: String? = nil, size: Double? = nil) {
        sidebarBarFonts[column.rawValue] = SidebarBarFont(
            name: name ?? sidebarBarFontName(column),
            size: size ?? sidebarBarFontSize(column)
        )
    }

    func rightSidebarFont(weight: Font.Weight = .regular) -> Font {
        font(named: rightSidebarFontName, size: rightSidebarFontSize, weight: weight)
    }

    var rightSidebarNSFont: NSFont {
        let size = CGFloat(rightSidebarFontSize)
        let name = rightSidebarFontName
        let system = NSFont.systemFont(ofSize: size)
        if name.isEmpty || name == "System" { return system }
        if name == "System Rounded" {
            guard let rounded = system.fontDescriptor.withDesign(.rounded) else { return system }
            return NSFont(descriptor: rounded, size: size) ?? system
        }
        return NSFont(name: Self.postScriptName(for: name), size: size) ?? NSFont(name: name, size: size) ?? system
    }

    func rightSidebarFont(delta: Double, weight: Font.Weight = .regular) -> Font {
        font(named: rightSidebarFontName, size: max(9, rightSidebarFontSize + delta), weight: weight)
    }

    /// Fonts for one Files sidebar. A page with no saved choice starts from the shared Files fonts.
    /// Atari and Nintendo keep the Fonts choices those game sidebars already remembered.
    func filesFonts(_ page: OfficeFilesPage) -> FilesPageFonts {
        if let column = page.gameFontColumn {
            let fonts = sidebarFonts(column)
            return FilesPageFonts(
                parentName: fonts.titleName,
                parentSize: fonts.titleSize,
                listName: fonts.listName,
                listSize: fonts.listSize
            )
        }
        return filesPageFonts[page.rawValue] ?? FilesPageFonts(
            parentName: filesParentFolderFontName,
            parentSize: filesParentFolderFontSize,
            listName: filesListFontName,
            listSize: filesListFontSize
        )
    }

    func setFilesFonts(
        _ page: OfficeFilesPage,
        parentName: String? = nil,
        parentSize: Double? = nil,
        listName: String? = nil,
        listSize: Double? = nil
    ) {
        if let column = page.gameFontColumn {
            setSidebarFonts(
                column,
                titleName: parentName,
                titleSize: parentSize,
                listName: listName,
                listSize: listSize
            )
            return
        }
        var fonts = filesFonts(page)
        if let parentName { fonts.parentName = parentName }
        if let parentSize { fonts.parentSize = parentSize }
        if let listName { fonts.listName = listName }
        if let listSize { fonts.listSize = listSize }
        filesPageFonts[page.rawValue] = fonts
    }

    /// White parent folder name above the Files tree.
    func filesParentFolderFont(_ page: OfficeFilesPage, weight: Font.Weight = .regular) -> Font {
        let fonts = filesFonts(page)
        return font(named: fonts.parentName, size: fonts.parentSize, weight: weight)
    }

    /// Point size of the larger folder icon beside the parent folder name.
    func filesParentFolderIconPointSize(_ page: OfficeFilesPage) -> CGFloat {
        CGFloat(max(22, filesFonts(page).parentSize + 12))
    }

    /// Folder and file names in the Files tree.
    func filesListFont(_ page: OfficeFilesPage, weight: Font.Weight = .regular) -> Font {
        let fonts = filesFonts(page)
        return font(named: fonts.listName, size: fonts.listSize, weight: weight)
    }

    func filesListFont(_ page: OfficeFilesPage, delta: Double, weight: Font.Weight = .regular) -> Font {
        let fonts = filesFonts(page)
        return font(named: fonts.listName, size: max(9, fonts.listSize + delta), weight: weight)
    }

    /// Fonts a sidebar starts from before it has its own saved choice.
    func startingSidebarFonts(_ column: SidebarFontColumn) -> SidebarContentFonts {
        switch column {
        case .mail:
            return SidebarContentFonts(
                titleName: brandFontName,
                titleSize: brandFontSize,
                listName: uiFontName,
                listSize: uiFontSize
            )
        case .addressBookLists, .addressBookContacts, .calendar, .calendarTasks,
             .atariGames, .nintendoGames,
             .atari2600Games, .atari5200Games, .atari7800Games, .atariLynxGames, .colecoVisionGames,
             .gameBoyGames, .gameBoyAdvanceGames, .intellivisionGames,
             .nintendo64Games, .nintendoDSGames, .segaGenesisGames, .playStationGames, .superNintendoGames,
             .pdfPages, .videoProjectBin, .audioProjectBin:
            return SidebarContentFonts(
                titleName: uiFontName,
                titleSize: uiFontSize,
                listName: uiFontName,
                listSize: uiFontSize
            )
        case .savedWebsites, .rightRailWeather, .rightRailGames, .rightRailMessages:
            return SidebarContentFonts(
                titleName: rightSidebarFontName,
                titleSize: rightSidebarFontSize,
                listName: rightSidebarFontName,
                listSize: rightSidebarFontSize
            )
        }
    }

    /// Fonts for one sidebar. A sidebar with no saved choice starts from its earlier font.
    func sidebarFonts(_ column: SidebarFontColumn) -> SidebarContentFonts {
        sidebarContentFonts[column.rawValue] ?? startingSidebarFonts(column)
    }

    func setSidebarFonts(
        _ column: SidebarFontColumn,
        titleName: String? = nil,
        titleSize: Double? = nil,
        listName: String? = nil,
        listSize: Double? = nil
    ) {
        var fonts = sidebarFonts(column)
        if let titleName { fonts.titleName = titleName }
        if let titleSize { fonts.titleSize = titleSize }
        if let listName { fonts.listName = listName }
        if let listSize { fonts.listSize = listSize }
        sidebarContentFonts[column.rawValue] = fonts
    }

    func sidebarTitleFont(_ column: SidebarFontColumn, weight: Font.Weight = .regular) -> Font {
        let fonts = sidebarFonts(column)
        if column == .mail {
            return brandFont(named: fonts.titleName, size: fonts.titleSize)
        }
        return font(named: fonts.titleName, size: fonts.titleSize, weight: weight)
    }

    func sidebarListFont(_ column: SidebarFontColumn, weight: Font.Weight = .regular) -> Font {
        let fonts = sidebarFonts(column)
        return font(named: fonts.listName, size: fonts.listSize, weight: weight)
    }

    func sidebarListFont(_ column: SidebarFontColumn, delta: Double, weight: Font.Weight = .regular) -> Font {
        let fonts = sidebarFonts(column)
        return font(named: fonts.listName, size: max(9, fonts.listSize + delta), weight: weight)
    }

    func sidebarTitleFont(_ column: SidebarFontColumn, delta: Double, weight: Font.Weight = .regular) -> Font {
        let fonts = sidebarFonts(column)
        return font(named: fonts.titleName, size: max(9, fonts.titleSize + delta), weight: weight)
    }

    /// AppKit font for a Messages reply that follows that sidebar’s list choice.
    func sidebarListNSFont(_ column: SidebarFontColumn) -> NSFont {
        let fonts = sidebarFonts(column)
        let size = CGFloat(fonts.listSize)
        let name = fonts.listName
        let system = NSFont.systemFont(ofSize: size)
        if name.isEmpty || name == "System" { return system }
        if name == "System Rounded" {
            guard let rounded = system.fontDescriptor.withDesign(.rounded) else { return system }
            return NSFont(descriptor: rounded, size: size) ?? system
        }
        return NSFont(name: Self.postScriptName(for: name), size: size) ?? NSFont(name: name, size: size) ?? system
    }

    func sidebarSizeChoices(_ sizes: [Double], current: Double) -> [Double] {
        sizes.contains(current) ? sizes : (sizes + [current]).sorted()
    }

    /// Top workspace tab labels (Email / Address Book / Calendar / Browser).
    var workspaceTabFont: Font {
        font(named: workspaceTabFontName, size: workspaceTabFontSize, weight: .semibold)
    }

    /// Icon size paired with the top tab label (slightly smaller than the text).
    /// Top-tab SF Symbols — larger than the label so an unread badge can’t swallow the icon.
    var workspaceTabIconPointSize: CGFloat {
        CGFloat(max(20, workspaceTabFontSize + 6))
    }

    var headerFont: Font {
        font(named: headerFontName, size: headerFontSize)
    }

    /// From line — the reading-pane header’s top size (setting + 2).
    var headerFontFrom: Font {
        font(named: headerFontName, size: headerFontSize + 2, weight: .semibold)
    }

    /// Subject — 2pt smaller than From.
    var headerFontSubject: Font {
        font(named: headerFontName, size: headerFontSize, weight: .semibold)
    }

    /// To / Reply-To / Cc / folder · time — 2pt smaller than From.
    var headerFontMeta: Font {
        font(named: headerFontName, size: headerFontSize)
    }

    /// Base calendar “Month / Event font” from the sidebar Fonts panel.
    var calendarMonthTitleFont: Font {
        font(named: headerFontName, size: headerFontSize, weight: .semibold)
    }

    /// Event titles and New Event description — same face/size as Month font.
    var calendarEventFont: Font {
        font(named: headerFontName, size: headerFontSize)
    }

    /// Selected-day chrome title (“Monday, December 7, 2026”).
    var calendarSelectedDateFont: Font {
        font(named: calendarSelectedDateFontName, size: calendarSelectedDateFontSize, weight: .semibold)
    }

    var timelineFont: Font {
        font(named: timelineFontName, size: timelineFontSize, weight: .semibold)
    }

    var timelineCaptionFont: Font {
        font(named: timelineFontName, size: max(8, timelineFontSize - 2))
    }

    var browserFont: Font {
        font(named: browserFontName, size: browserFontSize)
    }

    func browserFont(weight: Font.Weight) -> Font {
        font(named: browserFontName, size: browserFontSize, weight: weight)
    }

    var browserTabFont: Font {
        font(named: browserTabFontName, size: browserTabFontSize)
    }

    func browserTabFont(weight: Font.Weight) -> Font {
        font(named: browserTabFontName, size: browserTabFontSize, weight: weight)
    }

    /// Height of one line of the Browser page tab font.
    var browserTabLineHeight: CGFloat {
        let size = CGFloat(browserTabFontSize)
        let name = browserTabFontName
        var face = NSFont.systemFont(ofSize: size)
        if !name.isEmpty, name != "System", name != "System Rounded",
           let custom = NSFont(name: Self.postScriptName(for: name), size: size) ?? NSFont(name: name, size: size) {
            face = custom
        }
        return ceil(face.ascender - face.descender + face.leading)
    }

    var browserFavoriteFont: Font {
        font(named: browserFavoriteFontName, size: browserFavoriteFontSize, weight: .medium)
    }

    /// Prev/next chevrons beside the selected-day title — tracks the date font size.
    var calendarSelectedDateChevronPointSize: CGFloat {
        CGFloat(max(11, calendarSelectedDateFontSize * 0.72))
    }

    /// Color for the selected-day chrome title.
    var calendarSelectedDateColor: Color {
        Self.color(fromRGB: calendarSelectedDateColorRGB)
    }

    /// Sun–Sat headers and day numbers — one point above Month font.
    var calendarWeekdayFont: Font {
        font(named: headerFontName, size: headerFontSize + 1, weight: .semibold)
    }

    /// Left “W 49” column — five points below Month / Event font.
    var calendarWeekNumberFont: Font {
        font(named: headerFontName, size: max(8, headerFontSize - 5), weight: .medium)
    }

    func setCalendarSelectedDateColor(_ color: Color) {
        calendarSelectedDateColorRGB = Self.rgb(from: color) ?? calendarSelectedDateColorRGB
    }

    var bodyCSSFamily: String {
        if bodyFontName == "System" || bodyFontName.isEmpty {
            return #"-apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif"#
        }
        if bodyFontName == "SF Mono" || bodyFontName == "Menlo" || bodyFontName == "Courier New" {
            return #"Menlo, "Courier New", ui-monospace, monospace"#
        }
        let cssName = Self.cssFamilyName(for: bodyFontName)
        return #""\#(cssName)", -apple-system, "Helvetica Neue", sans-serif"#
    }

    func bumpBodySize(_ delta: Double) {
        let next = min(28, max(10, bodyFontSize + delta))
        bodyFontSize = next
    }

    func bumpUISize(_ delta: Double) {
        let next = min(22, max(10, uiFontSize + delta))
        uiFontSize = next
    }

    func bumpWorkspaceTabSize(_ delta: Double) {
        let next = min(28, max(12, workspaceTabFontSize + delta))
        workspaceTabFontSize = next
    }

    /// One label style for every font-control header, including Color.
    var fontControlHeaderFont: Font {
        .system(size: 12, weight: .semibold)
    }

    /// Build a SwiftUI font from a display-family name in `fontChoices`.
    func font(named name: String, size: Double, weight: Font.Weight = .regular) -> Font {
        if name == "System" || name.isEmpty {
            return .system(size: size, weight: weight)
        }
        if name == "System Rounded" {
            return .system(size: size, weight: weight, design: .rounded)
        }
        // Prefer a resolved macOS face so .custom() actually switches family.
        if let face = NSFont(name: Self.postScriptName(for: name), size: size)
            ?? NSFont(name: name, size: size) {
            return Font(face)
        }
        return .custom(name, size: size).weight(weight)
    }

    func workspaceTabColorRGB(for token: String, active: Bool) -> Int {
        let stored = active ? workspaceTabActiveColors[token] : workspaceTabInactiveColors[token]
        return stored ?? -1
    }

    func workspaceTabActiveFill(for token: String) -> Color? {
        let rgb = workspaceTabColorRGB(for: token, active: true)
        return rgb >= 0 ? Self.color(fromRGB: UInt32(rgb)) : nil
    }

    func workspaceTabInactiveFill(for token: String) -> Color? {
        let rgb = workspaceTabColorRGB(for: token, active: false)
        return rgb >= 0 ? Self.color(fromRGB: UInt32(rgb)) : nil
    }

    func hasCustomWorkspaceTabColors(for token: String) -> Bool {
        workspaceTabColorRGB(for: token, active: true) >= 0 || workspaceTabColorRGB(for: token, active: false) >= 0
    }

    func setWorkspaceTabColor(_ rgb: Int, for token: String, active: Bool) {
        if active {
            if rgb < 0 {
                workspaceTabActiveColors.removeValue(forKey: token)
            } else {
                workspaceTabActiveColors[token] = rgb
            }
        } else if rgb < 0 {
            workspaceTabInactiveColors.removeValue(forKey: token)
        } else {
            workspaceTabInactiveColors[token] = rgb
        }
    }

    func resetWorkspaceTabColors(for token: String) {
        workspaceTabActiveColors.removeValue(forKey: token)
        workspaceTabInactiveColors.removeValue(forKey: token)
    }

    /// Older builds stored one active color and one inactive color for every top tab.
    /// Copy those colors onto the tabs that are already there, then stop using the shared colors.
    func adoptSharedWorkspaceTabColors(for tokens: [String]) {
        guard workspaceTabActiveColorRGB >= 0 || workspaceTabInactiveColorRGB >= 0 else { return }
        if workspaceTabActiveColorRGB >= 0 {
            for token in tokens where workspaceTabActiveColors[token] == nil {
                workspaceTabActiveColors[token] = workspaceTabActiveColorRGB
            }
            workspaceTabActiveColorRGB = -1
        }
        if workspaceTabInactiveColorRGB >= 0 {
            for token in tokens where workspaceTabInactiveColors[token] == nil {
                workspaceTabInactiveColors[token] = workspaceTabInactiveColorRGB
            }
            workspaceTabInactiveColorRGB = -1
        }
        // didSet does not run during init, so the copied colors are written here.
        Self.saveTabColors(workspaceTabActiveColors, key: Keys.workspaceTabActiveColors)
        Self.saveTabColors(workspaceTabInactiveColors, key: Keys.workspaceTabInactiveColors)
        UserDefaults.standard.set(workspaceTabActiveColorRGB, forKey: Keys.workspaceTabActiveColorRGB)
        UserDefaults.standard.set(workspaceTabInactiveColorRGB, forKey: Keys.workspaceTabInactiveColorRGB)
    }

    private static func storedChromeTabTokens(_ defaults: UserDefaults) -> [String] {
        var tokens = (defaults.string(forKey: "dagomail.workspaceTabOrder") ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let builtins = [
            "Email", "Address Book", "Calendar", "Browser", "Video", "Audio", "Download",
            "Calculator", "Map", "Altirra", "Systems", "PDF", "Documents", "Stocks", "Photo"
        ]
        for name in builtins where !tokens.contains(name) {
            tokens.append(name)
        }
        if let data = defaults.data(forKey: "dagomail.websiteWorkspaces"),
           let sites = try? JSONDecoder().decode([WebsiteWorkspace].self, from: data) {
            for site in sites {
                let token = "site:" + site.id.uuidString
                if !tokens.contains(token) {
                    tokens.append(token)
                }
            }
        }
        return tokens
    }

    private static func loadTabColors(_ defaults: UserDefaults, key: String) -> [String: Int] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }
        return decoded
    }

    private static func saveTabColors(_ colors: [String: Int], key: String) {
        if let data = try? JSONEncoder().encode(colors) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static let workspaceTabStandardColors: [(name: String, rgb: UInt32)] = [
        ("Red", 0xE53935), ("Orange", 0xFB8C00), ("Yellow", 0xFDD835), ("Green", 0x43A047),
        ("Blue", 0x1E88E5), ("Purple", 0x8E24AA), ("Pink", 0xD81B60), ("Brown", 0x6D4C41),
        ("Gray", 0x757575), ("Black", 0x212121), ("White", 0xFFFFFF)
    ]

    static let workspaceTabPastelColors: [(name: String, rgb: UInt32)] = [
        ("Rose", 0xF7C6C7), ("Peach", 0xF8D2B0), ("Butter", 0xF8E7A0), ("Mint", 0xC7E8C8),
        ("Sky", 0xB9DCF5), ("Lavender", 0xD9C8F0), ("Blush", 0xF6C9DC), ("Sage", 0xC9D7C2),
        ("Lilac", 0xE4D4F2), ("Cream", 0xF6EFD9), ("Powder", 0xC9D8EA), ("Cloud", 0xE6E6EA)
    ]

    static func color(fromRGB rgb: UInt32) -> Color {
        Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    static func rgb(from color: Color) -> UInt32? {
        let ns = NSColor(color)
        guard let converted = ns.usingColorSpace(.sRGB) else { return nil }
        let r = UInt32(max(0, min(255, (converted.redComponent * 255).rounded())))
        let g = UInt32(max(0, min(255, (converted.greenComponent * 255).rounded())))
        let b = UInt32(max(0, min(255, (converted.blueComponent * 255).rounded())))
        return (r << 16) | (g << 8) | b
    }

    /// Display name → CSS family used inside HTML mail.
    private static func cssFamilyName(for displayName: String) -> String {
        switch displayName {
        case "SF Mono": return "ui-monospace, Menlo, monospace"
        case "Helvetica Neue": return "Helvetica Neue"
        case "Times New Roman": return "Times New Roman"
        case "Courier New": return "Courier New"
        case "Avenir Next": return "Avenir Next"
        case "Gill Sans": return "Gill Sans"
        default: return displayName
        }
    }

    /// Display name → AppKit PostScript name for SwiftUI Text.
    private static func postScriptName(for displayName: String) -> String {
        switch displayName {
        case "Helvetica Neue": return "HelveticaNeue"
        case "Helvetica": return "Helvetica"
        case "Arial": return "ArialMT"
        case "Times New Roman": return "TimesNewRomanPSMT"
        case "Georgia": return "Georgia"
        case "Palatino": return "Palatino-Roman"
        case "Avenir Next": return "AvenirNext-Regular"
        case "Futura": return "Futura-Medium"
        case "Gill Sans": return "GillSans"
        case "Courier New": return "CourierNewPSMT"
        case "Menlo": return "Menlo-Regular"
        case "SF Mono": return "Menlo-Regular"
        default: return displayName
        }
    }

    /// Bold cut used for the DagoDesk wordmark. Falls back to the regular face when missing.
    private static func boldPostScriptName(for displayName: String) -> String {
        switch displayName {
        case "Helvetica Neue": return "HelveticaNeue-Bold"
        case "Helvetica": return "Helvetica-Bold"
        case "Arial": return "Arial-BoldMT"
        case "Times New Roman": return "TimesNewRomanPS-BoldMT"
        case "Georgia": return "Georgia-Bold"
        case "Palatino": return "Palatino-Bold"
        case "Avenir Next": return "AvenirNext-Bold"
        case "Futura": return "Futura-Bold"
        case "Gill Sans": return "GillSans-Bold"
        case "Courier New": return "CourierNewPS-BoldMT"
        case "Menlo": return "Menlo-Bold"
        case "SF Mono": return "Menlo-Bold"
        default: return displayName
        }
    }
}
