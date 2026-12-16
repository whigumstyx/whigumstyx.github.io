import SwiftUI

/// Named appearance templates. Default keeps the stock macOS look.
enum AppThemeTemplate: String, CaseIterable, Identifiable, Codable {
    case `default` = "Default"
    case italian = "Italian"

    var id: String { rawValue }

    /// Flag green.
    static let italianGreen = Color(red: 0.00, green: 0.57, blue: 0.27)
    /// Flag red.
    static let italianRed = Color(red: 0.81, green: 0.17, blue: 0.22)

    var accentColor: Color {
        switch self {
        case .default:
            return Color.accentColor
        case .italian:
            return Self.italianRed
        }
    }

    var secondaryAccent: Color {
        switch self {
        case .default:
            return Color.secondary
        case .italian:
            return Self.italianGreen
        }
    }

    var windowBackground: Color {
        switch self {
        case .default:
            return Color(nsColor: .windowBackgroundColor)
        case .italian:
            return .black
        }
    }

    var sidebarBackground: Color {
        switch self {
        case .default:
            return Color(nsColor: .controlBackgroundColor)
        case .italian:
            return Color(white: 0.07)
        }
    }

    var listRowSelection: Color {
        switch self {
        case .default:
            return Color.accentColor.opacity(0.18)
        case .italian:
            return Self.italianGreen.opacity(0.28)
        }
    }

    /// When true, layout columns get Italian-flag colored strokes on black chrome.
    var showsLayoutOutlines: Bool {
        self == .italian
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .default: return nil
        case .italian: return .dark
        }
    }

    /// Mailboxes column outline (flag green).
    var mailboxOutline: Color { Self.italianGreen }
    /// Message list / reader outline (flag white).
    var contentOutline: Color { .white.opacity(0.85) }
    /// Links column outline (flag red).
    var linksOutline: Color { Self.italianRed }
}

extension View {
    /// Vertical accent edge for Italian theme columns (no full-box stroke — that drew a bar across panes).
    @ViewBuilder
    func dagoLayoutOutline(_ color: Color, enabled: Bool, lineWidth: CGFloat = 1.5) -> some View {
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
