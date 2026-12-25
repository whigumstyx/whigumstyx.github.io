import SwiftUI

/// Named appearance templates. Declaration order is alphabetical for pickers.
enum AppThemeTemplate: String, CaseIterable, Identifiable, Codable {
    case italian = "Italian"
    case macMail = "MacMail"
    case tron = "TRON"

    var id: String { rawValue }

    /// Flag green.
    static let italianGreen = Color(red: 0.00, green: 0.57, blue: 0.27)
    /// Flag red.
    static let italianRed = Color(red: 0.81, green: 0.17, blue: 0.22)

    /// Weather-canvas TRON cyan `#00E5FF`.
    static let tronCyan = Color(red: 0, green: 0.898, blue: 1)
    /// Soft cyan `#66FFFF`.
    static let tronCyanSoft = Color(red: 0.4, green: 1, blue: 1)
    /// Accent orange `#FF9A00`.
    static let tronOrange = Color(red: 1, green: 0.604, blue: 0)
    /// Near-black page background `#020408`.
    static let tronBackground = Color(red: 0.008, green: 0.016, blue: 0.031)
    /// Panel `#02080E`.
    static let tronPanel = Color(red: 0.008, green: 0.031, blue: 0.055)
    /// Slightly lifted list panel (still weather-page dark).
    static let tronList = Color(red: 0.012, green: 0.04, blue: 0.07)
    /// Ink text `#E6FBFF`.
    static let tronInk = Color(red: 0.902, green: 0.984, blue: 1)
    /// Soft muted label `#7FA3B3`.
    static let tronMuted = Color(red: 0.498, green: 0.639, blue: 0.702)
    /// Cyan hairline at weather-page opacity.
    static let tronLine = Color(red: 0, green: 0.898, blue: 1).opacity(0.45)

    /// Resolve a stored preference, migrating legacy `"Default"` → MacMail.
    /// Missing / unknown values fall back to Italian (the app default).
    static func fromStored(_ raw: String?) -> AppThemeTemplate {
        switch raw {
        case "Italian":
            return .italian
        case "MacMail", "Default":
            return .macMail
        case "TRON":
            return .tron
        default:
            return .italian
        }
    }

    var accentColor: Color {
        switch self {
        case .macMail:
            return Color.accentColor
        case .italian:
            return Self.italianRed
        case .tron:
            return Self.tronCyan
        }
    }

    var secondaryAccent: Color {
        switch self {
        case .macMail:
            return Color.secondary
        case .italian:
            return Self.italianGreen
        case .tron:
            return Self.tronCyanSoft
        }
    }

    var windowBackground: Color {
        switch self {
        case .macMail:
            return Color(nsColor: .windowBackgroundColor)
        case .italian:
            return .black
        case .tron:
            return Self.tronBackground
        }
    }

    var sidebarBackground: Color {
        switch self {
        case .macMail:
            return Color(nsColor: .controlBackgroundColor)
        case .italian:
            return Color(white: 0.07)
        case .tron:
            return Self.tronPanel
        }
    }

    /// Toolbars / top chrome behind icons.
    var chromeBackground: Color {
        switch self {
        case .macMail:
            return Color(nsColor: .windowBackgroundColor)
        case .italian:
            return .black
        case .tron:
            return Self.tronBackground
        }
    }

    /// Message list panel fill.
    var listBackground: Color {
        switch self {
        case .macMail:
            return Color(nsColor: .controlBackgroundColor)
        case .italian:
            return Color(white: 0.08)
        case .tron:
            return Self.tronList
        }
    }

    /// Reading pane fill.
    var readerBackground: Color {
        switch self {
        case .macMail:
            return Color(nsColor: .textBackgroundColor)
        case .italian:
            return Color(white: 0.06)
        case .tron:
            return Self.tronPanel
        }
    }

    /// Column / toolbar separators.
    var hairline: Color {
        switch self {
        case .macMail:
            return Color(nsColor: .separatorColor)
        case .italian:
            return Color.white.opacity(0.22)
        case .tron:
            return Self.tronLine
        }
    }

    /// Selected inbox / message-list row wash.
    var listRowSelection: Color {
        switch self {
        case .macMail:
            // Selected inbox / message-list row — #3d6db2.
            return Color(red: 0x3D / 255.0, green: 0x6D / 255.0, blue: 0xB2 / 255.0)
        case .italian:
            return Self.italianGreen.opacity(0.28)
        case .tron:
            return Self.tronCyan.opacity(0.28)
        }
    }

    /// When true, layout columns get themed vertical accent strokes.
    var showsLayoutOutlines: Bool {
        self == .italian || self == .tron
    }

    /// Mailbox / folder SF Symbols use the themed secondary accent.
    var tintsMailboxIcons: Bool {
        self == .italian || self == .tron
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .macMail: return nil
        case .italian, .tron: return .dark
        }
    }

    /// Mailboxes column outline.
    var mailboxOutline: Color {
        switch self {
        case .macMail, .italian: return Self.italianGreen
        case .tron: return Self.tronCyan
        }
    }

    /// Message list / reader outline.
    var contentOutline: Color {
        switch self {
        case .macMail, .italian: return .white.opacity(0.85)
        case .tron: return Self.tronCyanSoft.opacity(0.85)
        }
    }

    /// Links column outline.
    var linksOutline: Color {
        switch self {
        case .macMail, .italian: return Self.italianRed
        case .tron: return Self.tronOrange
        }
    }

    /// Inbox-style sender (From) color; `nil` keeps system primary.
    var inboxSenderColor: Color? {
        switch self {
        case .italian: return Self.italianGreen
        case .tron: return Self.tronCyan
        case .macMail: return nil
        }
    }

    /// Preview line under subject; `nil` keeps system secondary.
    var inboxPreviewColor: Color? {
        switch self {
        case .italian: return Self.italianRed
        case .tron: return .white
        case .macMail: return nil
        }
    }

    /// Hyperlink / mailto-style text (compose suggestions, rich-text links).
    var linkColor: Color {
        switch self {
        case .macMail:
            return Color(nsColor: .linkColor)
        case .italian:
            return Self.italianGreen
        case .tron:
            return Self.tronCyan
        }
    }

    var settingsBlurb: String {
        switch self {
        case .macMail:
            return "MacMail keeps the standard macOS look and system accent color."
        case .italian:
            return "Italian (app default) keeps a black background and outlines the layout columns in green, white, and red."
        case .tron:
            return "TRON mirrors the weather page: near-black panels, cyan hairlines, mono labels, cyan / orange accents."
        }
    }
}

extension View {
    /// Vertical accent edge for themed columns (no full-box stroke — that drew a bar across panes).
    @ViewBuilder
    func dagoLayoutOutline(_ color: Color, enabled: Bool, lineWidth: CGFloat = 4) -> some View {
        if enabled {
            self.overlay(alignment: .trailing) {
                Rectangle()
                    .fill(color)
                    .frame(width: lineWidth)
                    .allowsHitTesting(false)
            }
        } else {
            self
        }
    }
}
