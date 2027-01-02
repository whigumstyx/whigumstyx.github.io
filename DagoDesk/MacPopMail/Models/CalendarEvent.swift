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
    /// File attachments (Finder drops / mail chips); persisted with payload when available.
    var attachments: [MailAttachment]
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
        attachments: [MailAttachment] = [],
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
        self.attachments = attachments
        self.notifyAttendees = notifyAttendees
        self.separateInvitation = separateInvitation
        self.disallowCounter = disallowCounter
    }

    enum CodingKeys: String, CodingKey {
        case id, title, notes, start, end, allDay, calendarID, location
        case category, repeatRule, reminder, isPrivate, attendees
        case attachments, attachmentNames
        case notifyAttendees, separateInvitation, disallowCounter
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
        if let decoded = try container.decodeIfPresent([MailAttachment].self, forKey: .attachments) {
            attachments = decoded
        } else {
            let legacyNames = try container.decodeIfPresent([String].self, forKey: .attachmentNames) ?? []
            attachments = legacyNames.map {
                MailAttachment(filename: $0, mimeType: "application/octet-stream", contentBase64: "")
            }
        }
        notifyAttendees = try container.decodeIfPresent(Bool.self, forKey: .notifyAttendees) ?? false
        separateInvitation = try container.decodeIfPresent(Bool.self, forKey: .separateInvitation) ?? false
        disallowCounter = try container.decodeIfPresent(Bool.self, forKey: .disallowCounter) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(notes, forKey: .notes)
        try container.encode(start, forKey: .start)
        try container.encode(end, forKey: .end)
        try container.encode(allDay, forKey: .allDay)
        try container.encode(calendarID, forKey: .calendarID)
        try container.encode(location, forKey: .location)
        try container.encode(category, forKey: .category)
        try container.encode(repeatRule, forKey: .repeatRule)
        try container.encode(reminder, forKey: .reminder)
        try container.encode(isPrivate, forKey: .isPrivate)
        try container.encode(attendees, forKey: .attendees)
        try container.encode(attachments, forKey: .attachments)
        try container.encode(notifyAttendees, forKey: .notifyAttendees)
        try container.encode(separateInvitation, forKey: .separateInvitation)
        try container.encode(disallowCounter, forKey: .disallowCounter)
    }

    var dayKey: Date {
        Calendar.current.startOfDay(for: start)
    }

    /// Stable identity for a specific occurrence (master id + start) — needed when repeats expand.
    var occurrenceKey: String {
        "\(id.uuidString)-\(Int(start.timeIntervalSince1970))"
    }

    var repeats: Bool {
        let rule = repeatRule.trimmingCharacters(in: .whitespacesAndNewlines)
        return !rule.isEmpty && rule != "Does not repeat"
    }

    /// Whether this series has an instance on `day` (local calendar).
    func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        let dayStart = calendar.startOfDay(for: day)
        let seriesStart = calendar.startOfDay(for: start)
        guard dayStart >= seriesStart else { return false }

        if !repeats {
            let seriesEnd = calendar.startOfDay(for: end)
            // Inclusive span so multi-day non-repeating events paint every day they cover.
            return dayStart <= seriesEnd
        }

        switch repeatRule {
        case "Daily":
            return true
        case "Weekly":
            return calendar.component(.weekday, from: dayStart)
                == calendar.component(.weekday, from: seriesStart)
        case "Every weekday":
            let weekday = calendar.component(.weekday, from: dayStart)
            // Gregorian: Sunday = 1 … Saturday = 7
            return weekday >= 2 && weekday <= 6
        case "Biweekly":
            let days = calendar.dateComponents([.day], from: seriesStart, to: dayStart).day ?? -1
            return days >= 0 && days % 14 == 0
        case "Monthly":
            return calendar.component(.day, from: dayStart)
                == calendar.component(.day, from: seriesStart)
        case "Yearly":
            return calendar.component(.month, from: dayStart)
                == calendar.component(.month, from: seriesStart)
                && calendar.component(.day, from: dayStart)
                == calendar.component(.day, from: seriesStart)
        default:
            return calendar.isDate(start, inSameDayAs: dayStart)
        }
    }

    /// Instance of this series timed onto `day`, or `nil` if it does not occur that day.
    func occurrence(on day: Date, calendar: Calendar = .current) -> CalendarEvent? {
        guard occurs(on: day, calendar: calendar) else { return nil }
        if !repeats {
            // Keep original start/end for non-repeating (including multi-day) events.
            return self
        }

        let duration = max(end.timeIntervalSince(start), 0)
        var parts = calendar.dateComponents([.year, .month, .day], from: day)
        let clock = calendar.dateComponents([.hour, .minute, .second], from: start)
        parts.hour = clock.hour
        parts.minute = clock.minute
        parts.second = clock.second
        guard let newStart = calendar.date(from: parts) else { return nil }

        var copy = self
        copy.start = newStart
        copy.end = newStart.addingTimeInterval(duration)
        return copy
    }

    /// Expand this series into occurrences that intersect `[rangeStart, rangeEnd)`.
    func occurrences(from rangeStart: Date, to rangeEnd: Date, calendar: Calendar = .current) -> [CalendarEvent] {
        let windowStart = calendar.startOfDay(for: rangeStart)
        let windowEnd = rangeEnd
        guard windowStart < windowEnd else { return [] }

        if !repeats {
            if start < windowEnd && end > windowStart { return [self] }
            return []
        }

        var results: [CalendarEvent] = []
        var cursor = max(windowStart, calendar.startOfDay(for: start))
        // Hard cap so a runaway rule can’t freeze the UI.
        var steps = 0
        while cursor < windowEnd, steps < 800 {
            if let occ = occurrence(on: cursor, calendar: calendar),
               occ.start < windowEnd,
               occ.end > windowStart {
                results.append(occ)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
            steps += 1
        }
        return results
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

    /// Same colors as email message flags (Orange → Gray).
    static let pastelPalette: [UInt32] = MessageFlagColor.allCases.map(\.packedRGB)

    /// Pre–flag-palette soft swatches (migrated on load).
    static let legacyPastelPalette: [UInt32] = [
        0xA8D5E5, // soft blue
        0xB8E0D2, // mint
        0xF7C5CC, // blush
        0xF9E4A8, // butter
        0xD4C1EC, // lilac
        0xF5C6AA, // peach
        0xC5E1A5, // sage
        0xFFCCBC, // coral
        0xB3E5FC, // sky
        0xE1BEE7, // lavender
        0xDCEDC8, // pale lime
        0xFFE0B2, // apricot
    ]
}

enum CalendarViewMode: String, CaseIterable, Identifiable {
    case day = "Day"
    case week = "Week"
    case multiweek = "Multiweek"
    case month = "Month"

    var id: String { rawValue }
}

struct CalendarTask: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var isCompleted: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.createdAt = createdAt
    }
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
