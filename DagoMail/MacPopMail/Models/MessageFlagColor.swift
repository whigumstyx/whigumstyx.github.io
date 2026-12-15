import AppKit
import SwiftUI

/// Apple Mail–style message flags.
enum MessageFlagColor: String, CaseIterable, Codable, Identifiable, Hashable {
    case orange
    case red
    case purple
    case blue
    case yellow
    case green
    case gray

    var id: String { rawValue }

    var title: String {
        switch self {
        case .orange: return "Orange"
        case .red: return "Red"
        case .purple: return "Purple"
        case .blue: return "Blue"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .gray: return "Gray"
        }
    }

    var color: Color {
        switch self {
        case .orange: return .orange
        case .red: return .red
        case .purple: return .purple
        case .blue: return .blue
        case .yellow: return .yellow
        case .green: return .green
        case .gray: return .gray
        }
    }

    var nsColor: NSColor {
        NSColor(color)
    }
}
