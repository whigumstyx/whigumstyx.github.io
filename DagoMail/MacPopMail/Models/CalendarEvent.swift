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
    var category: String
    var repeatRule: String
    var reminder: String
    var isPrivate: Bool
    var attendees: [String]
    var attachmentNames: [String]
    var notifyAttendees: Bool
    var separateInvitation: Bool
    var disallowCounter: Bool

    init(
        id: UUID = UUID(),
        title: String,
        notes: String = "",
        start: Date,
        end: Date,
        allDay: Bool = false,
        calendarID: UUID,
        location: String = "",
        category: String = "None",
        repeatRule: String = "Does not repeat",
        reminder: String = "No reminder",
        isPrivate: Bool = false,
        attendees: [String] = [],
        attachmentNames: [String] = [],
        notifyAttendees: Bool = false,
        separateInvitation: Bool = false,
        disallowCounter: Bool = false
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.start = start
        self.end = end
        self.allDay = allDay
        self.calendarID = calendarID
        self.location = location
        self.category = category
        self.repeatRule = repeatRule
        self.reminder = reminder
        self.isPrivate = isPrivate
        self.attendees = attendees
        self.attachmentNames = attachmentNames
        self.notifyAttendees = notifyAttendees
        self.separateInvitation = separateInvitation
        self.disallowCounter = disallowCounter
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        start = try container.decode(Date.self, forKey: .start)
        end = try container.decode(Date.self, forKey: .end)
        allDay = try container.decodeIfPresent(Bool.self, forKey: .allDay) ?? false
        calendarID = try container.decode(UUID.self, forKey: .calendarID)
        location = try container.decodeIfPresent(String.self, forKey: .location) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? "None"
        repeatRule = try container.decodeIfPresent(String.self, forKey: .repeatRule) ?? "Does not repeat"
        reminder = try container.decodeIfPresent(String.self, forKey: .reminder) ?? "No reminder"
        isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        attendees = try container.decodeIfPresent([String].self, forKey: .attendees) ?? []
        attachmentNames = try container.decodeIfPresent([String].self, forKey: .attachmentNames) ?? []
        notifyAttendees = try container.decodeIfPresent(Bool.self, forKey: .notifyAttendees) ?? false
        separateInvitation = try container.decodeIfPresent(Bool.self, forKey: .separateInvitation) ?? false
        disallowCounter = try container.decodeIfPresent(Bool.self, forKey: .disallowCounter) ?? false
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

enum EventEditorTab: String, CaseIterable, Identifiable {
    case description = "Description"
    case attachments = "Attachments"
    case attendees = "Attendees"

    var id: String { rawValue }

    var label: String { "\(rawValue):" }
}

enum CalendarEventPresets {
    static let categories = [
        "None",
        "Anniversary",
        "Birthday",
        "Business",
        "Calls",
        "Clients",
        "Favorites",
        "Follow up",
        "Holidays",
        "Ideas",
        "Miscellaneous",
        "Personal",
        "Projects",
        "Status",
        "Travel",
        "Vacation",
    ]

    static let repeatRules = [
        "Does not repeat",
        "Daily",
        "Weekly",
        "Every weekday",
        "Biweekly",
        "Monthly",
        "Yearly",
    ]

    static let reminders = [
        "No reminder",
        "0 minutes before",
        "5 minutes before",
        "15 minutes before",
        "30 minutes before",
        "1 hour before",
        "2 hours before",
        "1 day before",
        "2 days before",
        "1 week before",
    ]
}
