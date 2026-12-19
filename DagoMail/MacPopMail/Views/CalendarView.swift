import AppKit
import SwiftUI

/// Thunderbird-style calendar: New Event + calendars + mini month (bottom),
/// filter/event list + Day/Week/Multiweek/Month grid, Tasks rail.
struct CalendarView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var calendarStore: CalendarStore

    @State private var showEditor = false
    @State private var editingEventID: UUID?
    @State private var editorDay = Date()
    @State private var newTaskTitle = ""
    @State private var tasksExpanded = true

    @AppStorage(ColumnLayoutStorage.calendarSidebarWidthKey) private var sidebarWidthStorage = ColumnLayoutStorage.calendarSidebarDefault
    @AppStorage(ColumnLayoutStorage.calendarTasksWidthKey) private var tasksWidthStorage = ColumnLayoutStorage.calendarTasksDefault

    private var sidebarColumnWidth: CGFloat {
        get { CGFloat(sidebarWidthStorage) }
        nonmutating set { sidebarWidthStorage = Double(newValue) }
    }

    private var tasksColumnWidth: CGFloat {
        get { CGFloat(tasksWidthStorage) }
        nonmutating set { tasksWidthStorage = Double(newValue) }
    }

    private var accentBlue: Color {
        appearance.themeTemplate == .tron
            ? AppThemeTemplate.tronCyan
            : Color(red: 0.29, green: 0.62, blue: 1.0)
    }

    private var monthTitleOrange: Color {
        appearance.themeTemplate == .tron
            ? Color(red: 1.0, green: 0.55, blue: 0.2)
            : Color(red: 1.0, green: 0.72, blue: 0.42)
    }

    var body: some View {
        HStack(spacing: 0) {
            calendarSidebar
                .frame(width: sidebarColumnWidth)
                .frame(maxHeight: .infinity)
                .background(appearance.sidebarBackground)
                .dagoLayoutOutline(
                    appearance.themeTemplate.mailboxOutline,
                    enabled: appearance.showsLayoutOutlines
                )

            ColumnResizeHandle(
                width: Binding(
                    get: { sidebarColumnWidth },
                    set: { sidebarColumnWidth = $0 }
                ),
                minWidth: ColumnLayoutStorage.calendarSidebarMin,
                maxWidth: ColumnLayoutStorage.calendarSidebarMax,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize calendars"
            )

            VStack(spacing: 0) {
                eventFilterBar
                paneDivider.frame(height: 1)
                upcomingEventsTable
                paneDivider.frame(height: 1)
                calendarChromeHeader
                paneDivider.frame(height: 1)
                mainCalendarPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(appearance.themeTemplate.listBackground)

            ColumnResizeHandle(
                width: Binding(
                    get: { tasksColumnWidth },
                    set: { tasksColumnWidth = $0 }
                ),
                minWidth: ColumnLayoutStorage.calendarTasksMin,
                maxWidth: ColumnLayoutStorage.calendarTasksMax,
                growsWithPositiveTranslation: false,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize tasks"
            )

            tasksPane
                .frame(width: tasksColumnWidth)
                .frame(maxHeight: .infinity)
                .background(appearance.sidebarBackground)
        }
        .overlay {
            if showEditor {
                ZStack {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showEditor = false
                        }

                    EventEditorView(
                        eventID: editingEventID,
                        defaultDay: editorDay,
                        onClose: { showEditor = false }
                    )
                    .environmentObject(appearance)
                    .environmentObject(calendarStore)
                }
            }
        }
    }

    private var paneDivider: some View {
        Rectangle()
            .fill(appearance.themeTemplate.hairline)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
    }

    // MARK: - Sidebar (mini calendar stays at bottom)

    private var calendarSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                beginNewEvent()
            } label: {
                Label("New Event", systemImage: "plus")
                    .font(appearance.uiFont.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(accentBlue)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Text("Calendars")
                .font(appearance.uiFontCaption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.bottom, 6)

            ForEach(calendarStore.calendars) { book in
                Button {
                    calendarStore.toggleCalendarVisibility(book.id)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: book.isVisible ? "checkmark.square.fill" : "square")
                            .foregroundStyle(book.isVisible ? book.color : .secondary)
                        Circle()
                            .fill(book.color)
                            .frame(width: 8, height: 8)
                        Text(book.name)
                            .font(appearance.uiFont)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Button {
                NotificationCenter.default.post(
                    name: .dagoMailOpenSettingsTab,
                    object: nil,
                    userInfo: ["tab": "calendars"]
                )
            } label: {
                Label("Create New Calendar…", systemImage: "folder.badge.plus")
                    .font(appearance.uiFontCaption.weight(.medium))
                    .foregroundStyle(accentBlue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Settings → Calendars to name calendars and pick pastel colors")

            Spacer(minLength: 12)

            FontControlsPanel(
                appearance: appearance,
                storageKey: "dagomail.calendar.fontControlsExpanded",
                mailboxTitle: "Sidebar font",
                headerTitle: "Month font",
                readingTitle: "Event font",
                defaultExpanded: false
            )

            // Keep mini calendar at the bottom of the sidebar (current placement).
            miniMonth
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
    }

    private var miniMonth: some View {
        let cal = Calendar.current
        let month = CalendarStore.monthStart(for: calendarStore.visibleMonth)
        let days = monthGridDays(for: month, padToSixWeeks: false)
        let weekdaySymbols = cal.veryShortWeekdaySymbols
        let monthKey = cal.dateComponents([.year, .month], from: month)
        let monthID = "\(monthKey.year ?? 0)-\(monthKey.month ?? 0)"

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Button { calendarStore.shiftVisibleMonth(by: -1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Previous month")
                Button {
                    calendarStore.shiftVisibleMonth(by: -12)
                } label: {
                    Image(systemName: "chevron.left.2")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Previous year")

                Spacer(minLength: 0)
                Text(monthTitle(month))
                    .font(.system(size: 11, weight: .semibold))
                    .id(monthID)
                Spacer(minLength: 0)

                Button {
                    calendarStore.shiftVisibleMonth(by: 12)
                } label: {
                    Image(systemName: "chevron.right.2")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Next year")
                Button { calendarStore.shiftVisibleMonth(by: 1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Next month")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    if let day {
                        let isSelected = cal.isDate(day, inSameDayAs: calendarStore.selectedDate)
                        let isToday = cal.isDateInToday(day)
                        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
                        Text("\(cal.component(.day, from: day))")
                            .font(.system(size: 10, weight: isToday || isSelected ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 22)
                            .background {
                                if isSelected {
                                    Circle().fill(accentBlue.opacity(0.35))
                                } else if isToday {
                                    Circle().strokeBorder(accentBlue, lineWidth: 1.5)
                                }
                            }
                            .foregroundStyle(
                                isSelected
                                    ? accentBlue
                                    : (inMonth ? Color.primary : Color.secondary.opacity(0.45))
                            )
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { beginNewEvent(on: day) }
                            .onTapGesture(count: 1) { calendarStore.selectDay(day) }
                            .id("mini-\(monthID)-\(index)-\(cal.component(.day, from: day))")
                    } else {
                        Color.clear.frame(minHeight: 22)
                    }
                }
            }
            .id("mini-grid-\(monthID)")
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(appearance.themeTemplate.chromeBackground.opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(appearance.themeTemplate.hairline.opacity(0.7), lineWidth: 1)
        )
    }

    // MARK: - Filter + upcoming list

    private var eventFilterBar: some View {
        HStack(spacing: 10) {
            Picker("Filter", selection: $calendarStore.eventFilter) {
                ForEach(CalendarEventFilter.allCases) { filter in
                    Text(filter.rawValue).tag(filter)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 260)

            Text("contain")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            TextField("Search events", text: $calendarStore.eventSearch)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var upcomingEventsTable: some View {
        let rows = calendarStore.filteredAgendaEvents()
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                tableHeader("Title")
                tableHeader("Start", fixedWidth: 140)
                tableHeader("End", fixedWidth: 140)
                tableHeader("Category", fixedWidth: 120)
            }
            .background(appearance.themeTemplate.chromeBackground.opacity(0.65))

            if rows.isEmpty {
                Text("No matching events")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows.prefix(8), id: \.occurrenceKey) { event in
                            Button {
                                calendarStore.selectedEventID = event.id
                                calendarStore.selectDay(event.start)
                                beginEdit(event)
                            } label: {
                                HStack(spacing: 0) {
                                    tableCell(event.title, bold: true)
                                    tableCell(agendaDate(event.start), fixedWidth: 140)
                                    tableCell(agendaDate(event.end), fixedWidth: 140)
                                    tableCell(event.category == "None" ? "" : event.category, fixedWidth: 120)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().overlay(appearance.themeTemplate.hairline.opacity(0.5))
                        }
                    }
                }
                .frame(maxHeight: 120)
            }
        }
        .background(appearance.themeTemplate.listBackground)
    }

    @ViewBuilder
    private func tableHeader(_ title: String, fixedWidth: CGFloat? = nil) -> some View {
        let label = Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        if let fixedWidth {
            label.frame(width: fixedWidth, alignment: .leading)
        } else {
            label.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func tableCell(_ text: String, fixedWidth: CGFloat? = nil, bold: Bool = false) -> some View {
        let label = Text(text.isEmpty ? "—" : text)
            .font(.system(size: 11, weight: bold ? .semibold : .regular))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        if let fixedWidth {
            label.frame(width: fixedWidth, alignment: .leading)
        } else {
            label.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Calendar chrome

    private var calendarChromeHeader: some View {
        HStack(spacing: 10) {
            Button { step(-1) } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)

            Button { step(1) } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)

            Text(periodTitle)
                .font(appearance.calendarSelectedDateFont)
                .foregroundStyle(monthTitleOrange)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .help(periodTitle)

            Text(calendarWeekRangeLabel)
                .font(appearance.uiFontCaption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            HStack(spacing: 0) {
                ForEach(CalendarViewMode.allCases) { mode in
                    let selected = calendarStore.viewMode == mode
                    Button {
                        calendarStore.viewMode = mode
                    } label: {
                        Text(mode.rawValue)
                            .font(appearance.uiFontCaption.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(selected ? accentBlue.opacity(0.22) : Color.clear)
                            .overlay {
                                Rectangle()
                                    .strokeBorder(appearance.themeTemplate.hairline, lineWidth: 1)
                            }
                            .foregroundStyle(selected ? accentBlue : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button("Today") { calendarStore.goToToday() }
                .buttonStyle(.bordered)
                .controlSize(.small)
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
            monthGrid(weeks: 6)
        case .multiweek:
            monthGrid(weeks: 2, startingFromSelected: true)
        case .week:
            weekStrip
        case .day:
            dayAgenda
        }
    }

    private func monthGrid(weeks: Int, startingFromSelected: Bool = false) -> some View {
        let cal = Calendar.current
        // Read selection at the grid level so day cells invalidate when it changes.
        let selectedDay = calendarStore.selectedDate
        let anchor = startingFromSelected
            ? selectedDay
            : CalendarStore.monthStart(for: calendarStore.visibleMonth)
        let days: [Date?]
        if startingFromSelected {
            days = multiweekDays(containing: selectedDay, weekCount: weeks)
        } else {
            days = monthGridDays(for: anchor, padToSixWeeks: true)
        }
        let weekdaySymbols = cal.shortWeekdaySymbols
        let rows = days.chunked(into: 7)
        // Keep identity stable across day selection so cells stay clickable.
        let gridID = "\(cal.component(.year, from: anchor))-\(cal.component(.month, from: anchor))-\(weeks)"

        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(" ")
                    .frame(width: 36)
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(appearance.calendarWeekdayFont)
                        .foregroundStyle(accentBlue)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .background(appearance.themeTemplate.chromeBackground.opacity(0.45))

            ForEach(Array(rows.prefix(weeks).enumerated()), id: \.offset) { rowIndex, week in
                HStack(spacing: 0) {
                    weekNumberLabel(for: week.compactMap { $0 }.first)
                    ForEach(Array(week.enumerated()), id: \.offset) { colIndex, day in
                        monthDayCell(day)
                            .id(day.map { "day-\(cal.startOfDay(for: $0).timeIntervalSince1970)" } ?? "empty-\(rowIndex)-\(colIndex)")
                    }
                }
            }
            Spacer(minLength: 0)
        }
        // Stable across day selection (don't remount the grid when only selectedDate changes).
        .id("month-grid-\(gridID)")
        .accessibilityIdentifier("calendar-selected-\(cal.startOfDay(for: selectedDay).timeIntervalSince1970)")
    }

    private func weekNumberLabel(for day: Date?) -> some View {
        let number: String
        if let day {
            number = "W \(Calendar.current.component(.weekOfYear, from: day))"
        } else {
            number = ""
        }
        return Text(number)
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 36)
            .frame(maxHeight: .infinity)
            .background(appearance.themeTemplate.chromeBackground.opacity(0.28))
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(appearance.themeTemplate.hairline.opacity(0.6))
                    .frame(width: 0.5)
            }
    }

    @ViewBuilder
    private func monthDayCell(_ day: Date?) -> some View {
        let cal = Calendar.current
        if let day {
            let inMonth = cal.isDate(day, equalTo: calendarStore.visibleMonth, toGranularity: .month)
                || calendarStore.viewMode != .month
            let isSelected = cal.isDate(day, inSameDayAs: calendarStore.selectedDate)
            let isToday = cal.isDateInToday(day)
            let dayEvents = calendarStore.events(on: day)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Spacer(minLength: 0)
                    Text("\(cal.component(.day, from: day))")
                        .font(appearance.calendarWeekdayFont.weight(isToday || isSelected ? .bold : .semibold))
                        .foregroundStyle(
                            isSelected || isToday
                                ? accentBlue
                                : (inMonth ? Color.primary : Color.secondary.opacity(0.4))
                        )
                }
                ForEach(dayEvents.prefix(3), id: \.occurrenceKey) { event in
                    Button {
                        calendarStore.selectedEventID = event.id
                        calendarStore.selectDay(day)
                        beginEdit(event)
                    } label: {
                        Text(event.title)
                            .font(appearance.bodyFont.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill((calendarStore.color(for: event)?.color ?? accentBlue).opacity(0.8))
                            )
                            .foregroundStyle(.white)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if dayEvents.count > 3 {
                    Text("+\(dayEvents.count - 3) more")
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .background(
                isSelected
                    ? accentBlue.opacity(0.22)
                    : Color.primary.opacity(0.001)
            )
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isSelected
                            ? accentBlue
                            : appearance.themeTemplate.hairline.opacity(0.75),
                        lineWidth: isSelected ? 1 : 0.5
                    )
            }
            // Today marker lives on the day number only — the blue cell outline tracks selection.
            .overlay(alignment: .topLeading) {
                if isToday && !isSelected {
                    Circle()
                        .strokeBorder(accentBlue.opacity(0.85), lineWidth: 1.25)
                        .frame(width: 8, height: 8)
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { beginNewEvent(on: day) }
            .onTapGesture(count: 1) { calendarStore.selectDay(day) }
            .contextMenu {
                Button("New Event") {
                    beginNewEvent(on: day)
                }
            }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityLabel("\(cal.component(.day, from: day))")
        } else {
            Color.clear
                .frame(minHeight: 78)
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
        let isToday = cal.isDateInToday(day)

        return VStack(alignment: .leading, spacing: 0) {
            Text(dayHeader(day))
                .font(appearance.calendarWeekdayFont)
                .foregroundStyle(isSelected || isToday ? accentBlue : .primary)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    isSelected
                        ? accentBlue.opacity(0.22)
                        : appearance.themeTemplate.chromeBackground.opacity(0.35)
                )
                .overlay {
                    Rectangle()
                        .strokeBorder(isSelected ? accentBlue : Color.clear, lineWidth: isSelected ? 1 : 0)
                }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if events.isEmpty {
                        Text("No events")
                            .font(appearance.uiFontCaption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                    ForEach(events, id: \.occurrenceKey) { event in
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
        .onTapGesture(count: 2) { beginNewEvent(on: day) }
        .onTapGesture(count: 1) { calendarStore.selectDay(day) }
        .contextMenu {
            Button("New Event") {
                beginNewEvent(on: day)
            }
        }
    }

    private func eventRow(_ event: CalendarEvent) -> some View {
        let color = calendarStore.color(for: event)?.color ?? accentBlue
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
                        .font(appearance.bodyFont.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(eventTimeLabel(event))
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                    if !event.location.isEmpty {
                        Text(event.location)
                            .font(appearance.uiFontCaption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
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

    // MARK: - Tasks pane

    private var tasksPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    tasksExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: tasksExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Tasks")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(appearance.themeTemplate.chromeBackground.opacity(0.45))

            if tasksExpanded {
                Toggle("Show completed Tasks", isOn: $calendarStore.showCompletedTasks)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)

                Text("Title")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(calendarStore.visibleTasks) { task in
                            HStack(alignment: .top, spacing: 6) {
                                Button {
                                    calendarStore.toggleTask(task.id)
                                } label: {
                                    Image(systemName: task.isCompleted ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(task.isCompleted ? accentBlue : .secondary)
                                }
                                .buttonStyle(.plain)
                                Text(task.title)
                                    .font(.system(size: 11))
                                    .strikethrough(task.isCompleted)
                                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 2)
                            .contextMenu {
                                Button("Delete", role: .destructive) {
                                    calendarStore.deleteTask(task.id)
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    TextField("New task", text: $newTaskTitle)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .onSubmit { addTask() }
                    Button("Add") { addTask() }
                        .controlSize(.small)
                        .disabled(newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
            }

            Spacer(minLength: 0)
        }
    }

    private func addTask() {
        calendarStore.addTask(title: newTaskTitle)
        newTaskTitle = ""
    }

    // MARK: - Actions / helpers

    private func beginNewEvent(on day: Date? = nil) {
        editingEventID = nil
        if let day {
            calendarStore.selectDay(day)
            editorDay = day
        } else {
            editorDay = calendarStore.selectedDate
        }
        showEditor = true
    }

    private func beginEdit(_ event: CalendarEvent) {
        editingEventID = event.id
        editorDay = event.start
        showEditor = true
    }

    private func step(_ direction: Int) {
        switch calendarStore.viewMode {
        case .month:
            // shiftVisibleMonth also moves selectedDate within the new month.
            calendarStore.shiftVisibleMonth(by: direction)
        case .multiweek, .week:
            calendarStore.shiftSelected(by: 7 * direction, component: .day)
        case .day:
            calendarStore.shiftSelected(by: direction, component: .day)
        }
    }

    private var periodTitle: String {
        switch calendarStore.viewMode {
        case .month, .day:
            // e.g. Monday, December 7, 2026 — follows the selected day (circle #2).
            return fullDateTitle(calendarStore.selectedDate)
        case .multiweek, .week:
            let days = weekDays(containing: calendarStore.selectedDate)
            guard let first = days.first else { return fullDateTitle(calendarStore.selectedDate) }
            if calendarStore.viewMode == .multiweek {
                let span = multiweekDays(containing: calendarStore.selectedDate, weekCount: 2).compactMap { $0 }
                if let start = span.first, let end = span.last {
                    let fmt = DateFormatter()
                    fmt.dateFormat = "MMM d"
                    return "\(fmt.string(from: start)) – \(fmt.string(from: end))"
                }
            }
            let fmt = DateFormatter()
            fmt.dateFormat = "MMM d"
            if let last = days.last {
                return "\(fmt.string(from: first)) – \(fmt.string(from: last))"
            }
            return fmt.string(from: first)
        }
    }

    private var calendarWeekRangeLabel: String {
        let cal = Calendar.current
        switch calendarStore.viewMode {
        case .month:
            let days = monthGridDays(for: calendarStore.visibleMonth, padToSixWeeks: true).compactMap { $0 }
            guard let first = days.first, let last = days.last else { return "" }
            let a = cal.component(.weekOfYear, from: first)
            let b = cal.component(.weekOfYear, from: last)
            return a == b ? "CWs: \(a)" : "CWs: \(a)-\(b)"
        case .multiweek:
            let days = multiweekDays(containing: calendarStore.selectedDate, weekCount: 2).compactMap { $0 }
            guard let first = days.first, let last = days.last else { return "" }
            let a = cal.component(.weekOfYear, from: first)
            let b = cal.component(.weekOfYear, from: last)
            return a == b ? "CWs: \(a)" : "CWs: \(a)-\(b)"
        case .week:
            let day = calendarStore.selectedDate
            return "CW: \(cal.component(.weekOfYear, from: day))"
        case .day:
            return "CW: \(cal.component(.weekOfYear, from: calendarStore.selectedDate))"
        }
    }

    private func monthTitle(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "MMMM yyyy"
        return fmt.string(from: date)
    }

    /// Weekday + full month day year, e.g. "Monday, December 7, 2026".
    private func fullDateTitle(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEEE, MMMM d, yyyy"
        return fmt.string(from: date)
    }

    private func dayHeader(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "EEE M/d"
        return fmt.string(from: date)
    }

    private func agendaDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.dateFormat = "M/d/yyyy h:mm a"
        return fmt.string(from: date)
    }

    private func eventTimeLabel(_ event: CalendarEvent) -> String {
        if event.allDay { return "All day" }
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        return "\(fmt.string(from: event.start)) – \(fmt.string(from: event.end))"
    }

    private func monthGridDays(for month: Date, padToSixWeeks: Bool) -> [Date?] {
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
        if padToSixWeeks {
            while days.count < 42 {
                if let last = days.compactMap({ $0 }).last,
                   let next = cal.date(byAdding: .day, value: 1, to: last) {
                    days.append(next)
                } else {
                    days.append(nil)
                }
            }
        }
        return days
    }

    private func multiweekDays(containing date: Date, weekCount: Int) -> [Date?] {
        let week = weekDays(containing: date)
        guard let start = week.first else { return [] }
        var days: [Date?] = []
        for offset in 0..<(weekCount * 7) {
            days.append(Calendar.current.date(byAdding: .day, value: offset, to: start))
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

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [] }
        var result: [[Element]] = []
        var index = startIndex
        while index < endIndex {
            let next = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            result.append(Array(self[index..<next]))
            index = next
        }
        return result
    }
}
