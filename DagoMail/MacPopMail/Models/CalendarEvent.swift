import Foundation
import SwiftUI

struct CalendarEvent: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var notes: String
    var start: Date
    var end: Date
    var allDay: Bool
    var calendarID: UUID
    var location: String

    init(
        id: UUID = UUID(),
        title: String,
        notes: String = "",
        start: Date,
        end: Date,
        allDay: Bool = false,
        calendarID: UUID,
        location: String = ""
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.start = start
        self.end = end
        self.allDay = allDay
        self.calendarID = calendarID
        self.location = location
    }

    var dayKey: Date {
        Calendar.current.startOfDay(for: start)
    }
}

struct CalendarBook: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    /// Stored as hex RGB 0xRRGGBB.
    var colorRGB: UInt32
    var isVisible: Bool

    init(
        id: UUID = UUID(),
        name: String,
        colorRGB: UInt32,
        isVisible: Bool = true
    ) {
        self.id = id
        self.name = name
        self.colorRGB = colorRGB
        self.isVisible = isVisible
    }

    var color: Color {
        let r = Double((colorRGB >> 16) & 0xFF) / 255
        let g = Double((colorRGB >> 8) & 0xFF) / 255
        let b = Double(colorRGB & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}

enum CalendarViewMode: String, CaseIterable, Identifiable {
    case month = "Month"
    case week = "Week"
    case day = "Day"

    var id: String { rawValue }
}
