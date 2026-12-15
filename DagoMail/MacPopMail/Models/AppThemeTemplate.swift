import SwiftUI

/// Named appearance templates. Default keeps the stock macOS look.
enum AppThemeTemplate: String, CaseIterable, Identifiable, Codable {
    case `default` = "Default"
    case italian = "Italian"

    var id: String { rawValue }

    var accentColor: Color {
        switch self {
        case .default:
            return Color.accentColor
        case .italian:
            // Italian flag red as interactive accent.
            return Color(red: 0.81, green: 0.17, blue: 0.22)
        }
    }

    var secondaryAccent: Color {
        switch self {
        case .default:
            return Color.secondary
        case .italian:
            // Italian flag green.
            return Color(red: 0.00, green: 0.57, blue: 0.27)
        }
    }

    var windowBackground: Color {
        switch self {
        case .default:
            return Color(nsColor: .windowBackgroundColor)
        case .italian:
            return Color(red: 0.98, green: 0.97, blue: 0.95)
        }
    }

    var sidebarBackground: Color {
        switch self {
        case .default:
            return Color(nsColor: .controlBackgroundColor)
        case .italian:
            return Color(red: 0.93, green: 0.96, blue: 0.94)
        }
    }

    var listRowSelection: Color {
        switch self {
        case .default:
            return Color.accentColor.opacity(0.18)
        case .italian:
            return Color(red: 0.00, green: 0.57, blue: 0.27).opacity(0.18)
        }
    }

    var stripeGradient: LinearGradient {
        switch self {
        case .default:
            return LinearGradient(
                colors: [Color.clear, Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .italian:
            return LinearGradient(
                colors: [
                    Color(red: 0.00, green: 0.57, blue: 0.27),
                    Color.white,
                    Color(red: 0.81, green: 0.17, blue: 0.22)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
    }

    var showsItalianStripe: Bool {
        self == .italian
    }
}
