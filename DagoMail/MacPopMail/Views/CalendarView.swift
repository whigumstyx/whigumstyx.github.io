import AppKit
import SwiftUI

/// Thunderbird-style calendar: left calendars + mini month, main month/week/day grid, event details.
struct CalendarView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var calendarStore: CalendarStore

    @State private var showEditor = false
    @State private var draftTitle = ""
    @State private var draftStart = Date()
    @State private var draftEnd = Date().addingTimeInterval(3600)
    @State private var draftAllDay = false
    @State private var draftCalendarID: UUID?
    @State private var draftNotes = ""
    @State private var draftLocation = ""
    @State private var editingEventID: UUID?

    var body: some View {
        HStack(spacing: 0) {
            calendarSidebar
                .frame(width: 220)
                .frame(maxHeight: .infinity)
                .background(appearance.sidebarBackground)
                .dagoLayoutOutline(
                    appearance.themeTemplate.mailboxOutline,
                    enabled: appearance.showsLayoutOutlines
                )

            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)

            VStack(spacing: 0) {
                calendarToolbar
                Divider().overlay(appearance.themeTemplate.hairline)
                mainCalendarPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(appearance.themeTemplate.listBackground)
        }
        .sheet(isPresented: $showEditor) {
            eventEditorSheet
        }
    }

    // MARK: - Sidebar

    private var calendarSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Calendars")
                .font(appearance.uiFontHeadline)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)

            ForEach(calendarStore.calendars) { book in
                Button {
                    calendarStore.toggleCalendarVisibility(book.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: book.isVisible ? "checkmark.square.fill" : "square")
                            .foregroundStyle(book.color)
                        Circle()
                            .fill(book.color)
                            .frame(width: 8, height: 8)
                        Text(book.name)
                            .font(appearance.uiFont)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 12)

            miniMonth
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
        }
    }

    private var miniMonth: some View {
        let cal = Calendar.current
        let month = calendarStore.visibleMonth
        let days = monthGridDays(for: month)
        let weekdaySymbols = cal.veryShortWeekdaySymbols

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button { calendarStore.shiftVisibleMonth(by: -1) } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.plain)
                Spacer()
                Text(monthTitle(month))
                    .font(.caption.weight(.semibold))
                Spacer()
                Button { calendarStore.shiftVisibleMonth(by: 1) } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day {
                        let isSelected = cal.isDate(day, inSameDayAs: calendarStore.selectedDate)
                        let isToday = cal.isDateInToday(day)
                        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
                        Button {
                            calendarStore.selectedDate = cal.startOfDay(for: day)
                            calendarStore.visibleMonth = calendarStore.selectedDate
                        } label: {
                            Text("\(cal.component(.day, from: day))")
                                .font(.system(size: 10, weight: isToday ? .bold : .regular))
                                .frame(maxWidth: .infinity, minHeight: 18)
                                .background(
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(isSelected ? appearance.themeTemplate.listRowSelection : Color.clear)
                                )
                                .foregroundStyle(inMonth ? Color.primary : Color.secondary.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(minHeight: 18)
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(appearance.themeTemplate.chromeBackground.opacity(0.55))
        )
    }

    // MARK: - Toolbar

    private var calendarToolbar: some View {
        HStack(spacing: 10) {
            Button("Today") { calendarStore.goToToday() }
                .buttonStyle(.bordered)

            Button { step(-1) } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)

            Button { step(1) } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)

            Text(periodTitle)
                .font(appearance.uiFontHeadline)
                .frame(minWidth: 160, alignment: .leading)

            Picker("View", selection: $calendarStore.viewMode) {
                ForEach(CalendarViewMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 240)

            Spacer(minLength: 0)

            Button {
                beginNewEvent()
            } label: {
                Label("New Event", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(appearance.accentColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    // MARK: - Main pane

    @ViewBuilder
    private var mainCalendarPane: some View {
        switch calendarStore.viewMode {
        case .month:
            monthGrid
        case .week:
            weekStrip
        case .day:
            dayAgenda
        }
    }

    private var monthGrid: some View {
        let days = monthGridDays(for: calendarStore.visibleMonth)
        let cal = Calendar.current
        let weekdaySymbols = cal.shortWeekdaySymbols

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .background(appearance.themeTemplate.chromeBackground.opacity(0.4))

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7),
                spacing: 0
            ) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    monthDayCell(day)
                }
            }
        }
    }

    @ViewBuilder
    private func monthDayCell(_ day: Date?) -> some View {
        let cal = Calendar.current
        if let day {
            let inMonth = cal.isDate(day, equalTo: calendarStore.visibleMonth, toGranularity: .month)
            let isSelected = cal.isDate(day, inSameDayAs: calendarStore.selectedDate)
            let isToday = cal.isDateInToday(day)
            let dayEvents = calendarStore.events(on: day)

            Button {
                calendarStore.selectedDate = cal.startOfDay(for: day)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("\(cal.component(.day, from: day))")
                            .font(.system(size: 12, weight: isToday ? .bold : .semibold))
                            .foregroundStyle(isToday ? appearance.accentColor : (inMonth ? .primary : .secondary.opacity(0.4)))
                        Spacer(minLength: 0)
                    }
                    ForEach(dayEvents.prefix(3)) { event in
                        Text(event.title)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill((calendarStore.color(for: event)?.color ?? appearance.accentColor).opacity(0.75))
                            )
                            .foregroundStyle(.white)
                    }
                    if dayEvents.count > 3 {
                        Text("+\(dayEvents.count - 3) more")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(6)
                .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                .background(isSelected ? appearance.themeTemplate.listRowSelection.opacity(0.55) : Color.clear)
                .overlay {
                    Rectangle()
                        .strokeBorder(appearance.themeTemplate.hairline.opacity(0.7), lineWidth: 0.5)
                }
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("New Event") {
                    calendarStore.selectedDate = cal.startOfDay(for: day)
                    beginNewEvent()
                }
            }
        } else {
            Color.clear
                .frame(minHeight: 88)
                .overlay {
                    Rectangle()
                        .strokeBorder(appearance.themeTemplate.hairline.opacity(0.4), lineWidth: 0.5)
                }
        }
    }

    private var weekStrip: some View {
        let days = weekDays(containing: calendarStore.selectedDate)
        return HStack(alignment: .top, spacing: 0) {
            ForEach(days, id: \.self) { day in
                dayColumn(day)
            }
        }
    }

    private var dayAgenda: some View {
        dayColumn(calendarStore.selectedDate)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func dayColumn(_ day: Date) -> some View {
        let cal = Calendar.current
        let events = calendarStore.events(on: day)
        let isSelected = cal.isDate(day, inSameDayAs: calendarStore.selectedDate)

        return VStack(alignment: .leading, spacing: 0) {
            Text(dayHeader(day))
                .font(.caption.weight(.semibold))
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isSelected ? appearance.themeTemplate.listRowSelection.opacity(0.5) : appearance.themeTemplate.chromeBackground.opacity(0.35))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if events.isEmpty {
                        Text("No events")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                    ForEach(events) { event in
                        eventRow(event)
                    }
                }
                .padding(8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline.opacity(0.7))
                .frame(width: 0.5)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            calendarStore.selectedDate = cal.startOfDay(for: day)
        }
        .contextMenu {
            Button("New Event") {
                calendarStore.selectedDate = cal.startOfDay(for: day)
                beginNewEvent()
            }
        }
    }

    private func eventRow(_ event: CalendarEvent) -> some View {
        let color = calendarStore.color(for: event)?.color ?? appearance.accentColor
        return Button {
            calendarStore.selectedEventID = event.id
            beginEdit(event)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(width: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(eventTimeLabel(event))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if !event.location.isEmpty {
                        Text(event.location)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(color.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Edit") { beginEdit(event) }
            Button("Delete", role: .destructive) {
                calendarStore.deleteEvent(event.id)
            }
        }
    }

    // MARK: - Editor

    private var eventEditorSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editingEventID == nil ? "New Event" : "Edit Event")
                .font(.title2.weight(.semibold))

            TextField("Title", text: $draftTitle)
                .textFieldStyle(.roundedBorder)

            Toggle("All day", isOn: $draftAllDay)

            DatePicker("Start", selection: $draftStart, displayedComponents: draftAllDay ? [.date] : [.date, .hourAndMinute])
            DatePicker("End", selection: $draftEnd, displayedComponents: draftAllDay ? [.date] : [.date, .hourAndMinute])

            Picker("Calendar", selection: Binding(
                get: { draftCalendarID ?? calendarStore.calendars.first?.id },
                set: { draftCalendarID = $0 }
            )) {
                ForEach(calendarStore.calendars) { book in
                    Text(book.name).tag(Optional(book.id))
                }
            }

            TextField("Location", text: $draftLocation)
                .textFieldStyle(.roundedBorder)

            TextEditor(text: $draftNotes)
                .font(.body)
                .frame(minHeight: 90)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                }

            HStack {
                if editingEventID != nil {
                    Button("Delete", role: .destructive) {
                        if let id = editingEventID {
                            calendarStore.deleteEvent(id)
                        }
                        showEditor = false
                    }
                }
                Spacer()
                Button("Cancel") { showEditor = false }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { saveDraft() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    // MARK: - Actions / helpers

    private func beginNewEvent() {
        editingEventID = nil
        draftTitle = ""
        draftNotes = ""
        draftLocation = ""
        draftAllDay = false
        let start = Calendar.current.date(
            bySettingHour: 9,
            minute: 0,
            second: 0,
            of: calendarStore.selectedDate
        ) ?? calendarStore.selectedDate
        draftStart = start
        draftEnd = start.addingTimeInterval(3600)
        draftCalendarID = calendarStore.calendars.first?.id
        showEditor = true
    }

    private func beginEdit(_ event: CalendarEvent) {
        editingEventID = event.id
        draftTitle = event.title
        draftNotes = event.notes
        draftLocation = event.location
        draftAllDay = event.allDay
        draftStart = event.start
        draftEnd = event.end
        draftCalendarID = event.calendarID
        showEditor = true
    }

    private func saveDraft() {
        let end = max(draftEnd, draftStart.addingTimeInterval(draftAllDay ? 0 : 900))
        let bookID = draftCalendarID ?? calendarStore.calendars.first?.id
        guard let bookID else { return }
        if let id = editingEventID,
           var existing = calendarStore.events.first(where: { $0.id == id }) {
            existing.title = draftTitle.isEmpty ? "New Event" : draftTitle
            existing.notes = draftNotes
            existing.location = draftLocation
            existing.allDay = draftAllDay
            existing.start = draftStart
            existing.end = end
            existing.calendarID = bookID
            calendarStore.updateEvent(existing)
        } else {
            calendarStore.addEvent(
                title: draftTitle,
                start: draftStart,
                end: end,
                allDay: draftAllDay,
                calendarID: bookID,
                notes: draftNotes,
                location: draftLocation
            )
        }
        showEditor = false
    }

    private func step(_ direction: Int) {
        switch calendarStore.viewMode {
        case .month:
            calendarStore.shiftVisibleMonth(by: direction)
            if let aligned = Calendar.current.date(byAdding: .month, value: direction, to: calendarStore.selectedDate) {
                calendarStore.selectedDate = Calendar.current.startOfDay(for: aligned)
            }
        case .week:
            calendarStore.shiftSelected(by: 7 * direction, component: .day)
        case .day:
            calendarStore.shiftSelected(by: direction, component: .day)
        }
    }

    private var periodTitle: String {
        switch calendarStore.viewMode {
        case .month:
            return monthTitle(calendarStore.visibleMonth)
        case .week:
            let days = weekDays(containing: calendarStore.selectedDate)
            guard let first = days.first, let last = days.last else { return "" }
            let fmt = DateFormatter()
            fmt.dateFormat = "MMM d"
            return "\(fmt.string(from: first)) – \(fmt.string(from: last))"
        case .day:
            let fmt = DateFormatter()
            fmt.dateStyle = .full
            return fmt.string(from: calendarStore.selectedDate)
        }
    }

    private func monthTitle(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MMMM yyyy"
        return fmt.string(from: date)
    }

    private func dayHeader(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEE M/d"
        return fmt.string(from: date)
    }

    private func eventTimeLabel(_ event: CalendarEvent) -> String {
        if event.allDay { return "All day" }
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        return "\(fmt.string(from: event.start)) – \(fmt.string(from: event.end))"
    }

    private func monthGridDays(for month: Date) -> [Date?] {
        let cal = Calendar.current
        guard let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: month)),
              let range = cal.range(of: .day, in: .month, for: monthStart) else {
            return []
        }
        let firstWeekday = cal.component(.weekday, from: monthStart)
        let leading = (firstWeekday - cal.firstWeekday + 7) % 7
        var days: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            if let date = cal.date(byAdding: .day, value: day - 1, to: monthStart) {
                days.append(date)
            }
        }
        while days.count % 7 != 0 {
            days.append(nil)
        }
        // Prefer 6 weeks like Thunderbird month view.
        while days.count < 42 {
            days.append(nil)
        }
        return days
    }

    private func weekDays(containing date: Date) -> [Date] {
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: date)
        let weekday = cal.component(.weekday, from: startOfDay)
        let offset = (weekday - cal.firstWeekday + 7) % 7
        guard let weekStart = cal.date(byAdding: .day, value: -offset, to: startOfDay) else {
            return [startOfDay]
        }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
    }
}
