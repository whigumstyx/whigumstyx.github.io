import AppKit
import Combine
import Foundation

/// Local calendars + events (Thunderbird-style UI; persisted in UserDefaults).
@MainActor
final class CalendarStore: ObservableObject {
    static let shared = CalendarStore()

    @Published private(set) var calendars: [CalendarBook] = []
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var tasks: [CalendarTask] = []
    @Published var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    @Published var visibleMonth: Date = Calendar.current.startOfDay(for: Date())
    @Published var viewMode: CalendarViewMode = .month
    @Published var selectedEventID: UUID?
    @Published var eventFilter: CalendarEventFilter = .next7Days
    @Published var eventSearch = ""
    @Published var showCompletedTasks = false
    /// Last event put on the in-app clipboard via Copy Event (not persisted).
    @Published private(set) var clipboardEvent: CalendarEvent?
    /// Result of the latest calendar event dropped from Messages.
    @Published var dropImportStatus: String?

    private enum Keys {
        static let calendars = "dagomail.calendars"
        static let events = "dagomail.calendarEvents"
        static let tasks = "dagomail.calendarTasks"
    }

    private init() {
        load()
        if calendars.isEmpty {
            calendars = [
                CalendarBook(name: "Home", colorRGB: MessageFlagColor.blue.packedRGB),
                CalendarBook(name: "Work", colorRGB: MessageFlagColor.orange.packedRGB),
            ]
            save()
        } else {
            migrateCalendarColorsIfNeeded()
        }
    }

    /// Remap soft pastel calendar swatches to the email flag palette.
    private func migrateCalendarColorsIfNeeded() {
        let flagColors = CalendarBook.pastelPalette
        guard !flagColors.isEmpty else { return }
        var changed = false
        for index in calendars.indices {
            let rgb = calendars[index].colorRGB
            if flagColors.contains(rgb) { continue }
            if let legacyIndex = CalendarBook.legacyPastelPalette.firstIndex(of: rgb) {
                calendars[index].colorRGB = flagColors[legacyIndex % flagColors.count]
                changed = true
                continue
            }
            switch calendars[index].name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "home":
                calendars[index].colorRGB = MessageFlagColor.blue.packedRGB
            case "work":
                calendars[index].colorRGB = MessageFlagColor.orange.packedRGB
            case "personal":
                calendars[index].colorRGB = MessageFlagColor.purple.packedRGB
            case "holidays":
                calendars[index].colorRGB = MessageFlagColor.green.packedRGB
            default:
                calendars[index].colorRGB = flagColors[index % flagColors.count]
            }
            changed = true
        }
        if changed { save() }
    }

    var selectedEvent: CalendarEvent? {
        events.first { $0.id == selectedEventID }
    }

    var visibleCalendars: [CalendarBook] {
        calendars.filter(\.isVisible)
    }

    func events(on day: Date) -> [CalendarEvent] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let visibleIDs = Set(visibleCalendars.map(\.id))
        return events
            .filter { visibleIDs.contains($0.calendarID) }
            .compactMap { $0.occurrence(on: dayStart, calendar: cal) }
            .sorted { $0.start < $1.start }
    }

    func events(in interval: DateInterval) -> [CalendarEvent] {
        let visibleIDs = Set(visibleCalendars.map(\.id))
        return events
            .filter { visibleIDs.contains($0.calendarID) }
            .flatMap { $0.occurrences(from: interval.start, to: interval.end) }
            .sorted { $0.start < $1.start }
    }

    /// Upcoming / filtered events for the Thunderbird-style list above the grid.
    func filteredAgendaEvents(reference: Date = Date()) -> [CalendarEvent] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: reference)
        let visibleIDs = Set(visibleCalendars.map(\.id))
        let query = eventSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let end: Date
        switch eventFilter {
        case .next7Days:
            end = cal.date(byAdding: .day, value: 7, to: start) ?? start
        case .next14Days:
            end = cal.date(byAdding: .day, value: 14, to: start) ?? start
        case .thisMonth:
            end = cal.date(byAdding: .month, value: 1, to: start) ?? start
        case .allUpcoming:
            end = cal.date(byAdding: .year, value: 2, to: start) ?? start
        }

        return events
            .filter { visibleIDs.contains($0.calendarID) }
            .flatMap { $0.occurrences(from: start, to: end, calendar: cal) }
            .filter { event in
                guard !query.isEmpty else { return true }
                return event.title.lowercased().contains(query)
                    || event.location.lowercased().contains(query)
                    || event.category.lowercased().contains(query)
            }
            .sorted { $0.start < $1.start }
    }

    var visibleTasks: [CalendarTask] {
        let list = showCompletedTasks ? tasks : tasks.filter { !$0.isCompleted }
        return list.sorted { lhs, rhs in
            if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted && rhs.isCompleted }
            return lhs.createdAt > rhs.createdAt
        }
    }

    func addTask(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tasks.insert(CalendarTask(title: trimmed), at: 0)
        save()
    }

    func toggleTask(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[index].isCompleted.toggle()
        save()
    }

    func deleteTask(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        save()
    }

    func updateTaskTitle(_ id: UUID, title: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tasks[index].title = trimmed
        save()
    }

    func color(for event: CalendarEvent) -> CalendarBook? {
        calendars.first { $0.id == event.calendarID }
    }

    func goToToday() {
        let today = Calendar.current.startOfDay(for: Date())
        selectedDate = today
        visibleMonth = Self.monthStart(for: today)
    }

    /// Select a day and keep the mini-month aligned to that date's month.
    func selectDay(_ date: Date) {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        if !cal.isDate(selectedDate, inSameDayAs: day) {
            selectedDate = day
        }
        let month = Self.monthStart(for: day)
        if !cal.isDate(visibleMonth, equalTo: month, toGranularity: .month) {
            visibleMonth = month
        }
    }

    func shiftVisibleMonth(by months: Int) {
        let cal = Calendar.current
        let start = Self.monthStart(for: visibleMonth)
        guard let next = cal.date(byAdding: .month, value: months, to: start) else { return }
        visibleMonth = next
        // Keep the selected day on the same day-of-month when possible.
        let day = cal.component(.day, from: selectedDate)
        let range = cal.range(of: .day, in: .month, for: next) ?? 1..<29
        let clamped = min(max(day, 1), range.count)
        var comps = cal.dateComponents([.year, .month], from: next)
        comps.day = clamped
        if let aligned = cal.date(from: comps) {
            selectedDate = cal.startOfDay(for: aligned)
        }
    }

    func shiftSelected(by value: Int, component: Calendar.Component) {
        if let next = Calendar.current.date(byAdding: component, value: value, to: selectedDate) {
            selectDay(next)
        }
    }

    /// First instant of the calendar month containing `date`.
    static func monthStart(for date: Date) -> Date {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: date))
            ?? cal.startOfDay(for: date)
    }

    @discardableResult
    func addEvent(
        title: String,
        start: Date,
        end: Date,
        allDay: Bool = false,
        calendarID: UUID? = nil,
        notes: String = "",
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
    ) -> CalendarEvent {
        let bookID = calendarID ?? calendars.first?.id ?? UUID()
        if calendars.first(where: { $0.id == bookID }) == nil, calendars.isEmpty {
            calendars = [CalendarBook(id: bookID, name: "Home", colorRGB: MessageFlagColor.blue.packedRGB)]
        }
        let event = CalendarEvent(
            title: title.isEmpty ? "New Event" : title,
            notes: notes,
            start: start,
            end: end,
            allDay: allDay,
            calendarID: bookID,
            location: location,
            category: category,
            repeatRule: repeatRule,
            reminder: reminder,
            isPrivate: isPrivate,
            attendees: attendees,
            attachments: attachments,
            notifyAttendees: notifyAttendees,
            separateInvitation: separateInvitation,
            disallowCounter: disallowCounter
        )
        events.append(event)
        selectedEventID = event.id
        save()
        return event
    }

    func updateEvent(_ event: CalendarEvent) {
        guard let index = events.firstIndex(where: { $0.id == event.id }) else { return }
        events[index] = event
        save()
    }

    /// Import one or more drafts (from `.ics` / mail invites) into the active calendar book.
    @discardableResult
    func importDrafts(
        _ drafts: [CalendarICSImporter.Draft],
        calendarID: UUID? = nil
    ) -> [CalendarEvent] {
        guard !drafts.isEmpty else { return [] }
        var imported: [CalendarEvent] = []
        for draft in drafts {
            let event = addEvent(
                title: draft.title,
                start: draft.start,
                end: draft.end,
                allDay: draft.allDay,
                calendarID: calendarID,
                notes: draft.notes,
                location: draft.location,
                repeatRule: draft.repeatRule,
                reminder: draft.reminder,
                isPrivate: draft.isPrivate,
                attendees: draft.attendees
            )
            imported.append(event)
        }
        if let first = imported.first {
            selectedDate = Calendar.current.startOfDay(for: first.start)
            visibleMonth = selectedDate
            selectedEventID = first.id
        }
        return imported
    }

    @discardableResult
    func importICSData(_ data: Data, calendarID: UUID? = nil) throws -> [CalendarEvent] {
        let drafts = try CalendarICSImporter.drafts(from: data)
        return importDrafts(drafts, calendarID: calendarID)
    }

    @discardableResult
    func importICSFile(at url: URL, calendarID: UUID? = nil) throws -> [CalendarEvent] {
        let data = try Data(contentsOf: url)
        return try importICSData(data, calendarID: calendarID)
    }

    @discardableResult
    func importCalendarAttachment(_ attachment: MailAttachment, calendarID: UUID? = nil) throws -> [CalendarEvent] {
        let drafts = try CalendarICSImporter.drafts(from: attachment)
        return importDrafts(drafts, calendarID: calendarID)
    }

    func deleteEvent(_ id: UUID) {
        events.removeAll { $0.id == id }
        if selectedEventID == id { selectedEventID = nil }
        save()
    }

    /// Copy an event for Paste Event / the system pasteboard (title, times, details as text).
    func copyEvent(_ event: CalendarEvent) {
        clipboardEvent = event
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = event.allDay ? .none : .short
        var lines = [
            event.title,
            event.allDay
                ? "All day · \(formatter.string(from: event.start))"
                : "\(formatter.string(from: event.start)) – \(formatter.string(from: event.end))",
        ]
        if !event.location.isEmpty {
            lines.append("Location: \(event.location)")
        }
        if !event.notes.isEmpty {
            lines.append(event.notes)
        }
        let text = lines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Paste the copied event onto `day`, preserving duration and clock time.
    @discardableResult
    func pasteEvent(on day: Date) -> CalendarEvent? {
        guard let template = clipboardEvent else { return nil }
        let cal = Calendar.current
        let dayOffset = cal.startOfDay(for: day).timeIntervalSince(cal.startOfDay(for: template.start))
        let pasted = addEvent(
            title: template.title,
            start: template.start.addingTimeInterval(dayOffset),
            end: template.end.addingTimeInterval(dayOffset),
            allDay: template.allDay,
            calendarID: template.calendarID,
            notes: template.notes,
            location: template.location,
            category: template.category,
            repeatRule: template.repeatRule,
            reminder: template.reminder,
            isPrivate: template.isPrivate,
            attendees: template.attendees,
            attachments: template.attachments,
            notifyAttendees: template.notifyAttendees,
            separateInvitation: template.separateInvitation,
            disallowCounter: template.disallowCounter
        )
        selectDay(pasted.start)
        return pasted
    }

    func toggleCalendarVisibility(_ id: UUID) {
        guard let index = calendars.firstIndex(where: { $0.id == id }) else { return }
        calendars[index].isVisible.toggle()
        save()
    }

    @discardableResult
    func addCalendar(name: String, colorRGB: UInt32) -> CalendarBook {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let book = CalendarBook(
            name: trimmed.isEmpty ? "Untitled Calendar" : trimmed,
            colorRGB: colorRGB
        )
        calendars.append(book)
        save()
        return book
    }

    func renameCalendar(_ id: UUID, name: String) {
        guard let index = calendars.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        calendars[index].name = trimmed
        save()
    }

    func updateCalendarColor(_ id: UUID, colorRGB: UInt32) {
        guard let index = calendars.firstIndex(where: { $0.id == id }) else { return }
        calendars[index].colorRGB = colorRGB
        save()
    }

    /// Removes a calendar. Events move to the first remaining calendar. Refuses if it is the last one.
    @discardableResult
    func deleteCalendar(_ id: UUID) -> Bool {
        guard calendars.count > 1,
              let index = calendars.firstIndex(where: { $0.id == id }),
              let fallback = calendars.first(where: { $0.id != id })?.id else { return false }
        for eventIndex in events.indices where events[eventIndex].calendarID == id {
            events[eventIndex].calendarID = fallback
        }
        calendars.remove(at: index)
        save()
        return true
    }

    private func load() {
        let defaults = UserDefaults.standard
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = defaults.data(forKey: Keys.calendars),
           let decoded = try? decoder.decode([CalendarBook].self, from: data) {
            calendars = decoded
        }
        if let data = defaults.data(forKey: Keys.events),
           let decoded = try? decoder.decode([CalendarEvent].self, from: data) {
            events = decoded
        }
        if let data = defaults.data(forKey: Keys.tasks),
           let decoded = try? decoder.decode([CalendarTask].self, from: data) {
            tasks = decoded
        }
    }

    private func save() {
        let defaults = UserDefaults.standard
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(calendars) {
            defaults.set(data, forKey: Keys.calendars)
        }
        if let data = try? encoder.encode(events) {
            defaults.set(data, forKey: Keys.events)
        }
        if let data = try? encoder.encode(tasks) {
            defaults.set(data, forKey: Keys.tasks)
        }
    }
}

enum CalendarEventFilter: String, CaseIterable, Identifiable {
    case next7Days = "Events in the Next 7 Days"
    case next14Days = "Events in the Next 14 Days"
    case thisMonth = "Events This Month"
    case allUpcoming = "All Upcoming Events"

    var id: String { rawValue }
}
