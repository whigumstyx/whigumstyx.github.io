import Combine
import Foundation

/// Local calendars + events (Thunderbird-style UI; persisted in UserDefaults).
@MainActor
final class CalendarStore: ObservableObject {
    static let shared = CalendarStore()

    @Published private(set) var calendars: [CalendarBook] = []
    @Published private(set) var events: [CalendarEvent] = []
    @Published var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    @Published var visibleMonth: Date = Calendar.current.startOfDay(for: Date())
    @Published var viewMode: CalendarViewMode = .month
    @Published var selectedEventID: UUID?

    private enum Keys {
        static let calendars = "dagomail.calendars"
        static let events = "dagomail.calendarEvents"
    }

    private init() {
        load()
        if calendars.isEmpty {
            calendars = [
                CalendarBook(name: "Home", colorRGB: 0x3D6DB2),
                CalendarBook(name: "Work", colorRGB: 0x00917A),
            ]
            save()
        }
    }

    var selectedEvent: CalendarEvent? {
        events.first { $0.id == selectedEventID }
    }

    var visibleCalendars: [CalendarBook] {
        calendars.filter(\.isVisible)
    }

    func events(on day: Date) -> [CalendarEvent] {
        let start = Calendar.current.startOfDay(for: day)
        let visibleIDs = Set(visibleCalendars.map(\.id))
        return events
            .filter { visibleIDs.contains($0.calendarID) && Calendar.current.isDate($0.start, inSameDayAs: start) }
            .sorted { $0.start < $1.start }
    }

    func events(in interval: DateInterval) -> [CalendarEvent] {
        let visibleIDs = Set(visibleCalendars.map(\.id))
        return events
            .filter { visibleIDs.contains($0.calendarID) && $0.start < interval.end && $0.end > interval.start }
            .sorted { $0.start < $1.start }
    }

    func color(for event: CalendarEvent) -> CalendarBook? {
        calendars.first { $0.id == event.calendarID }
    }

    func goToToday() {
        let today = Calendar.current.startOfDay(for: Date())
        selectedDate = today
        visibleMonth = today
    }

    /// Select a day and keep the mini-month aligned to that date.
    func selectDay(_ date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        selectedDate = day
        visibleMonth = day
    }

    func shiftVisibleMonth(by months: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: months, to: visibleMonth) {
            visibleMonth = Calendar.current.startOfDay(for: next)
        }
    }

    func shiftSelected(by value: Int, component: Calendar.Component) {
        if let next = Calendar.current.date(byAdding: component, value: value, to: selectedDate) {
            selectDay(next)
        }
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
        attachmentNames: [String] = [],
        notifyAttendees: Bool = false,
        separateInvitation: Bool = false,
        disallowCounter: Bool = false
    ) -> CalendarEvent {
        let bookID = calendarID ?? calendars.first?.id ?? UUID()
        if calendars.first(where: { $0.id == bookID }) == nil, calendars.isEmpty {
            calendars = [CalendarBook(id: bookID, name: "Home", colorRGB: 0x3D6DB2)]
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
            attachmentNames: attachmentNames,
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

    func deleteEvent(_ id: UUID) {
        events.removeAll { $0.id == id }
        if selectedEventID == id { selectedEventID = nil }
        save()
    }

    func toggleCalendarVisibility(_ id: UUID) {
        guard let index = calendars.firstIndex(where: { $0.id == id }) else { return }
        calendars[index].isVisible.toggle()
        save()
    }

    func addCalendar(name: String, colorRGB: UInt32) {
        calendars.append(CalendarBook(name: name, colorRGB: colorRGB))
        save()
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
    }
}
