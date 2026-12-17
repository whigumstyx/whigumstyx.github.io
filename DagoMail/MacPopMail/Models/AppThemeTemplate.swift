import SwiftUI

/// Named appearance templates. Default keeps the stock macOS look.
enum AppThemeTemplate: String, CaseIterable, Identifiable, Codable {
    case `default` = "Default"
    case italian = "Italian"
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
    /// Ink text `#E6FBFF`.
    static let tronInk = Color(red: 0.902, green: 0.984, blue: 1)

    var accentColor: Color {
        switch self {
        case .default:
            return Color.accentColor
        case .italian:
            return Self.italianRed
        case .tron:
            return Self.tronCyan
        }
    }

    var secondaryAccent: Color {
        switch self {
        case .default:
            return Color.secondary
        case .italian:
            return Self.italianGreen
        case .tron:
            return Self.tronCyanSoft
        }
    }

    var windowBackground: Color {
        switch self {
        case .default:
            return Color(nsColor: .windowBackgroundColor)
        case .italian:
            return .black
        case .tron:
            return Self.tronBackground
        }
    }

    var sidebarBackground: Color {
        switch self {
        case .default:
            return Color(nsColor: .controlBackgroundColor)
        case .italian:
            return Color(white: 0.07)
        case .tron:
            return Self.tronPanel
        }
    }

    /// Selected inbox / message-list row wash.
    var listRowSelection: Color {
        switch self {
        case .default:
            // Explicit light blue (not system accent purple/gray).
            return Color(red: 0.78, green: 0.90, blue: 1.0)
        case .italian:
            return Self.italianGreen.opacity(0.28)
        case .tron:
            return Self.tronCyan.opacity(0.22)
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
        case .default: return nil
        case .italian, .tron: return .dark
        }
    }

    /// Mailboxes column outline.
    var mailboxOutline: Color {
        switch self {
        case .default, .italian: return Self.italianGreen
        case .tron: return Self.tronCyan
        }
    }

    /// Message list / reader outline.
    var contentOutline: Color {
        switch self {
        case .default, .italian: return .white.opacity(0.85)
        case .tron: return Self.tronCyanSoft.opacity(0.85)
        }
    }

    /// Links column outline.
    var linksOutline: Color {
        switch self {
        case .default, .italian: return Self.italianRed
        case .tron: return Self.tronOrange
        }
    }

    /// Inbox-style sender (From) color; `nil` keeps system primary.
    var inboxSenderColor: Color? {
        switch self {
        case .italian: return Self.italianGreen
        case .tron: return Self.tronCyan
        case .default: return nil
        }
    }

    /// Preview line under subject; `nil` keeps system secondary.
    var inboxPreviewColor: Color? {
        switch self {
        case .italian: return Self.italianRed
        case .tron: return Self.tronOrange
        case .default: return nil
        }
    }

    var settingsBlurb: String {
        switch self {
        case .default:
            return "Default keeps the standard macOS look and system accent color."
        case .italian:
            return "Italian keeps a black background and outlines the layout columns in green, white, and red."
        case .tron:
            return "TRON uses the weather-page neon look: near-black chrome, cyan accents, soft cyan / orange column edges."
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
