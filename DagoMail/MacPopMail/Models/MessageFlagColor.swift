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

    /// Packed 0xRRGGBB — same swatches used for calendars and Mail-style flags.
    var packedRGB: UInt32 {
        switch self {
        case .orange: return 0xFF9500
        case .red: return 0xFF3B30
        case .purple: return 0xAF52DE
        case .blue: return 0x007AFF
        case .yellow: return 0xFFCC00
        case .green: return 0x34C759
        case .gray: return 0x8E8E93
        }
    }

    var color: Color {
        let rgb = packedRGB
        return Color(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    var nsColor: NSColor {
        let rgb = packedRGB
        return NSColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}
