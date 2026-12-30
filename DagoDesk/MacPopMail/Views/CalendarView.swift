import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Thunderbird-style calendar: New Event + calendars + mini month (bottom),
/// filter/event list + Day/Week/Multiweek/Month grid, Tasks rail.
struct CalendarView: View {
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var calendarStore: CalendarStore
    @ObservedObject private var buttonBars = ButtonBarLayout.shared

    @State private var showEditor = false
    @State private var editingEventID: UUID?
    @State private var editorDay = Date()
    @State private var newTaskTitle = ""
    @State private var tasksExpanded = true
    @State private var importStatus: String?

    @AppStorage(ColumnLayoutStorage.calendarSidebarWidthKey) private var sidebarWidthStorage = ColumnLayoutStorage.calendarSidebarDefault
    @AppStorage(ColumnLayoutStorage.calendarTasksWidthKey) private var tasksWidthStorage = ColumnLayoutStorage.calendarTasksDefault

    private var sidebarColumnWidth: CGFloat {
        get {
            ColumnLayoutStorage.sanitizedWidth(
                sidebarWidthStorage,
                min: ColumnLayoutStorage.calendarSidebarMin,
                max: ColumnLayoutStorage.calendarSidebarMax,
                default: ColumnLayoutStorage.calendarSidebarDefault
            )
        }
        nonmutating set { sidebarWidthStorage = Double(newValue) }
    }

    private var tasksColumnWidth: CGFloat {
        get {
            ColumnLayoutStorage.sanitizedWidth(
                tasksWidthStorage,
                min: ColumnLayoutStorage.calendarTasksMin,
                max: ColumnLayoutStorage.calendarTasksMax,
                default: ColumnLayoutStorage.calendarTasksDefault
            )
        }
        nonmutating set { tasksWidthStorage = Double(newValue) }
    }

    @Environment(\.workspacePaneWidth) private var paneWidth

    private var fittedCalendarColumns: (sidebar: CGFloat, tasks: CGFloat) {
        let widths = ColumnFit.fittedWidths(
            available: paneWidth,
            preferred: [sidebarColumnWidth, tasksColumnWidth],
            minimum: [ColumnLayoutStorage.calendarSidebarMin, ColumnLayoutStorage.calendarTasksMin],
            reserved: ColumnFit.handle * 2 + 240
        )
        return (widths[0], widths[1])
    }

    private var accentBlue: Color {
        appearance.themeTemplate == .tron
            ? AppThemeTemplate.tronCyan
            : Color(red: 0.29, green: 0.62, blue: 1.0)
    }

    var body: some View {
        WorkspacePaneReader {
            calendarColumns
        }
        .messagesCalendarDrop(isEnabled: isWorkspaceVisible && !showEditor, onDrop: MessagesCalendarDrop.importDrop)
        .onReceive(calendarStore.$dropImportStatus.compactMap { $0 }) { status in
            importStatus = status
        }
    }

    private var calendarColumns: some View {
        HStack(spacing: 0) {
            calendarSidebar
                .frame(width: fittedCalendarColumns.sidebar)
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
                    .fixedSize(horizontal: false, vertical: true)
                hairlineRule
                upcomingEventsTable
                hairlineRule
                calendarChromeHeader
                    .fixedSize(horizontal: false, vertical: true)
                hairlineRule
                mainCalendarPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                .frame(width: fittedCalendarColumns.tasks)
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
        .onDrop(of: [.fileURL, .calendarEvent, .data], isTargeted: nil) { providers in
            importDroppedCalendarProviders(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailImportCalendar)) { _ in
            // ContentView owns the open panel; clear stale sidebar status when import starts.
            importStatus = nil
            calendarStore.dropImportStatus = nil
        }
        .onAppear {
            // Rewrite collapsed / corrupt persisted widths so the next launch stays healthy.
            let sidebar = sidebarColumnWidth
            if abs(sidebarWidthStorage - Double(sidebar)) > 0.5 {
                sidebarWidthStorage = Double(sidebar)
            }
            let tasks = tasksColumnWidth
            if abs(tasksWidthStorage - Double(tasks)) > 0.5 {
                tasksWidthStorage = Double(tasks)
            }
        }
    }

    private func importDroppedCalendarProviders(_ providers: [NSItemProvider]) -> Bool {
        // A hidden Calendar workspace must not take drops meant for the workspace on screen.
        guard isWorkspaceVisible else { return false }
        var handled = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let urlValue = item as? URL {
                        url = urlValue
                    } else if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        url = nil
                    }
                    guard let url else { return }
                    let name = url.lastPathComponent.lowercased()
                    guard name.hasSuffix(".ics")
                            || name.hasSuffix(".ical")
                            || name.hasSuffix(".ifb")
                            || name.hasSuffix(".vcs")
                            || CalendarICSImporter.isCalendarPayload(
                                filename: url.lastPathComponent,
                                mimeType: ""
                            )
                    else { return }
                    DispatchQueue.main.async {
                        CalendarImportStatus.importFile(url, store: calendarStore) { status in
                            importStatus = status
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.calendarEvent.identifier)
                        || provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
                handled = true
                let typeID = provider.hasItemConformingToTypeIdentifier(UTType.calendarEvent.identifier)
                    ? UTType.calendarEvent.identifier
                    : UTType.data.identifier
                provider.loadDataRepresentation(forTypeIdentifier: typeID) { data, _ in
                    guard let data else { return }
                    DispatchQueue.main.async {
                        CalendarImportStatus.importData(data, store: calendarStore) { status in
                            importStatus = status
                        }
                    }
                }
            }
        }
        return handled
    }

    /// Vertical rule between calendar columns.
    private var paneDivider: some View {
        Rectangle()
            .fill(appearance.themeTemplate.hairline)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .lineShadow(.right)
    }

    /// Horizontal rule between stacked calendar panes (fixed 1pt — never grows).
    private var hairlineRule: some View {
        Rectangle()
            .fill(appearance.themeTemplate.hairline)
            .frame(maxWidth: .infinity)
            .frame(height: 1)
            .fixedSize(horizontal: false, vertical: true)
            .lineShadow()
    }

    // MARK: - Sidebar (mini calendar stays at bottom)

    private var calendarSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                beginNewEvent()
            } label: {
                Label("New Event", systemImage: "plus")
                    .font(appearance.sidebarTitleFont(.calendar, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 6)

            Button {
                NotificationCenter.default.post(name: .dagoMailImportCalendar, object: nil)
            } label: {
                Label("Import Calendar…", systemImage: "calendar.badge.plus")
                    .font(appearance.sidebarListFont(.calendar))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .help("Import .ics / .ical / .vcs invites sent by others")

            if let importStatus {
                Text(importStatus)
                    .font(appearance.sidebarListFont(.calendar, delta: -2))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            Text("Calendars")
                .font(appearance.sidebarTitleFont(.calendar, weight: .semibold))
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
                            .font(appearance.sidebarListFont(.calendar))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .sidebarRowHover()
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
                    .font(appearance.sidebarListFont(.calendar, delta: -2, weight: .medium))
                    .foregroundStyle(accentBlue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Settings → Calendars to name calendars and pick pastel colors")

            Spacer(minLength: 12)

            SidebarColumnFontControls(appearance: appearance, column: .calendar)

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
                .searchClearButton($calendarStore.eventSearch)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var upcomingEventsTable: some View {
        let rows = calendarStore.filteredAgendaEvents()
        let visible = Array(rows.prefix(8))
        // Hug content so the agenda strip cannot steal vertical space from the month grid.
        let rowHeight: CGFloat = 28
        let emptyHeight: CGFloat = 36
        let listHeight: CGFloat = rows.isEmpty
            ? emptyHeight
            : min(CGFloat(visible.count) * rowHeight, 120)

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
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible, id: \.occurrenceKey) { event in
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
                                .frame(height: rowHeight)
                                .contentShape(Rectangle())
                                .sidebarRowHover(cornerRadius: 0)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { eventContextMenu(event) }
                            Divider().overlay(appearance.themeTemplate.hairline.opacity(0.5))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 28 + listHeight, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(-1)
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
            .font(appearance.calendarEventFont.weight(bold ? .semibold : .regular))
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
            ButtonBarItems(bar: "calendar.nav", entries: Self.calendarNavEntries, spacing: 10) { id in
                calendarNavButton(id)
            }

            // Always tracks the selected day (Month / Week / Day / Multiweek).
            Text(fullDateTitle(calendarStore.selectedDate))
                .font(appearance.calendarSelectedDateFont)
                .foregroundStyle(appearance.calendarSelectedDateColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .help(fullDateTitle(calendarStore.selectedDate))
                .id(Calendar.current.startOfDay(for: calendarStore.selectedDate).timeIntervalSince1970)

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

            if buttonBars.visibleIDs(bar: "calendar.nav", entries: Self.calendarNavEntries).contains("today") {
                Button("Today") { calendarStore.goToToday() }
                    .buttonStyle(EmulatorBarButtonStyle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .customizableButtonBar("calendar.nav", title: "Calendar Buttons", entries: Self.calendarNavEntries)
    }

    private static let calendarNavEntries = [
        ButtonBarEntry(id: "previous", title: "Previous"),
        ButtonBarEntry(id: "next", title: "Next"),
        ButtonBarEntry(id: "today", title: "Today")
    ]

    @ViewBuilder
    private func calendarNavButton(_ id: String) -> some View {
        switch id {
        case "previous":
            Button { step(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: appearance.calendarSelectedDateChevronPointSize, weight: .semibold))
                    .frame(height: CGFloat(appearance.calendarSelectedDateFontSize))
                    .contentShape(Rectangle())
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Previous")
        case "next":
            Button { step(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: appearance.calendarSelectedDateChevronPointSize, weight: .semibold))
                    .frame(height: CGFloat(appearance.calendarSelectedDateFontSize))
                    .contentShape(Rectangle())
            }
            .buttonStyle(EmulatorBarButtonStyle())
            .help("Next")
        default:
            EmptyView()
        }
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
        let weekdaySymbols = cal.weekdaySymbols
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
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .background(appearance.themeTemplate.chromeBackground.opacity(0.45))

            ForEach(Array(rows.prefix(weeks).enumerated()), id: \.offset) { rowIndex, week in
                HStack(alignment: .top, spacing: 0) {
                    weekNumberLabel(for: week.compactMap { $0 }.first)
                    ForEach(Array(week.enumerated()), id: \.offset) { colIndex, day in
                        monthDayCell(day)
                            .id(day.map { "day-\(cal.startOfDay(for: $0).timeIntervalSince1970)" } ?? "empty-\(rowIndex)-\(colIndex)")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 78, maxHeight: .infinity, alignment: .top)
                .layoutPriority(0)
            }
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
            .font(appearance.calendarWeekNumberFont)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 36, alignment: .top)
            .padding(.top, 8)
            .frame(maxHeight: .infinity, alignment: .top)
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
                        HStack(spacing: 4) {
                            Text(event.title)
                                .font(appearance.calendarEventFont.weight(.medium))
                                .lineLimit(1)
                            Text(eventChipStartTime(event))
                                .font(appearance.calendarEventFont.weight(.medium))
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                // 20% transparent so the grid shows through.
                                .fill((calendarStore.color(for: event)?.color ?? accentBlue).opacity(0.8))
                        )
                        .foregroundStyle(.white)
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { eventContextMenu(event) }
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
                    ? accentBlue.opacity(0.11)
                    : Color.primary.opacity(0.001)
            )
            .overlay {
                Rectangle()
                    .strokeBorder(
                        isToday
                            ? accentBlue
                            : appearance.themeTemplate.hairline.opacity(0.75),
                        lineWidth: isToday ? 1 : 0.5
                    )
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { beginNewEvent(on: day) }
            .onTapGesture(count: 1) { calendarStore.selectDay(day) }
            .contextMenu {
                dayContextMenu(day)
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
                        ? accentBlue.opacity(0.11)
                        : appearance.themeTemplate.chromeBackground.opacity(0.35)
                )
                .overlay {
                    Rectangle()
                        .strokeBorder(isToday ? accentBlue : Color.clear, lineWidth: isToday ? 1 : 0)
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
            dayContextMenu(day)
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
                        .font(appearance.calendarEventFont.weight(.semibold))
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
        .contextMenu { eventContextMenu(event) }
    }

    @ViewBuilder
    private func eventContextMenu(_ event: CalendarEvent) -> some View {
        Button("Edit") { beginEdit(event) }
        Button("Copy Event") {
            calendarStore.copyEvent(event)
        }
        Divider()
        Button("Delete", role: .destructive) {
            calendarStore.deleteEvent(event.id)
        }
    }

    @ViewBuilder
    private func dayContextMenu(_ day: Date) -> some View {
        Button("New Event") {
            beginNewEvent(on: day)
        }
        if calendarStore.clipboardEvent != nil {
            Button("Paste Event") {
                _ = calendarStore.pasteEvent(on: day)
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
                        .font(appearance.sidebarTitleFont(.calendarTasks, weight: .semibold))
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
                                    .font(appearance.sidebarListFont(.calendarTasks))
                                    .strikethrough(task.isCompleted)
                                    .foregroundStyle(task.isCompleted ? .secondary : .primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 2)
                            .sidebarRowHover()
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
                        .font(appearance.sidebarListFont(.calendarTasks))
                        .onSubmit { addTask() }
                    Button("Add") { addTask() }
                        .controlSize(.small)
                        .disabled(newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(8)
            }

            Spacer(minLength: 0)

            SidebarColumnFontControls(appearance: appearance, column: .calendarTasks)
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
        fmt.dateFormat = "EEEE M/d"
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

    /// Start time shown after the title on month/multiweek event chips.
    private func eventChipStartTime(_ event: CalendarEvent) -> String {
        if event.allDay { return "All day" }
        let fmt = DateFormatter()
        fmt.timeStyle = .short
        return fmt.string(from: event.start)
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

/// Shared calendar-import status for drops and invites.
@MainActor
enum CalendarImportStatus {
    static func importFile(_ url: URL, store: CalendarStore, setStatus: (String) -> Void) {
        TransferStatus.beginImport(title: "Importing calendar…", detail: url.lastPathComponent, fraction: nil)
        do {
            let imported = try store.importICSFile(at: url)
            let status = imported.count == 1
                ? "Imported “\(imported[0].title)”"
                : "Imported \(imported.count) events"
            setStatus(status)
            TransferStatus.succeed(status, detail: url.lastPathComponent)
        } catch {
            setStatus(error.localizedDescription)
            TransferStatus.fail("Couldn’t import calendar file", detail: error.localizedDescription)
            NSSound.beep()
        }
    }

    static func importData(_ data: Data, store: CalendarStore, setStatus: (String) -> Void) {
        TransferStatus.beginImport(title: "Importing calendar…", detail: "", fraction: nil)
        do {
            let imported = try store.importICSData(data)
            let status = imported.count == 1
                ? "Imported “\(imported[0].title)”"
                : "Imported \(imported.count) events"
            setStatus(status)
            TransferStatus.succeed(status)
        } catch {
            setStatus(error.localizedDescription)
            TransferStatus.fail("Couldn’t import calendar file", detail: error.localizedDescription)
            NSSound.beep()
        }
    }
}
