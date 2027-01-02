import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Thunderbird-style New Event / Edit Event dialog.
struct EventEditorView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var calendarStore: CalendarStore
    @Environment(\.dismiss) private var dismiss

    let eventID: UUID?
    let defaultDay: Date
    /// When presented as an overlay (not a sheet), call this to close.
    var onClose: (() -> Void)? = nil

    @State private var titleText = "New Event"
    @State private var location = ""
    @State private var notes = ""
    @State private var category = "None"
    @State private var repeatRule = "Does not repeat"
    @State private var reminder = "No reminder"
    @State private var allDay = false
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(3600)
    @State private var calendarID: UUID?
    @State private var isPrivate = false
    @State private var linkDuration = true
    @State private var attendeesText = ""
    @State private var pendingAttachments: [MailAttachment] = []
    @State private var notifyAttendees = false
    @State private var separateInvitation = false
    @State private var disallowCounter = false
    @State private var detailTab: EventEditorTab = .description
    @State private var duration: TimeInterval = 3600
    @State private var isFileDropTargeted = false
    /// Accumulated drag from the chrome title bar.
    @State private var panelOffset: CGSize = .zero
    @GestureState private var dragTranslation: CGSize = .zero
    @StateObject private var descriptionBridge = EventDescriptionEditorBridge()
    @StateObject private var locationLookup = EventLocationLookup()
    @State private var mapExpanded = false

    private let labelWidth: CGFloat = 88

    /// Outer inset so labels / fields never sit on the dialog edge.
    private let chromeInset: CGFloat = 28

    /// Window fill alpha: 5% transparent (calendar shows through only slightly).
    private let windowOpacity: Double = 0.95

    private var liveOffset: CGSize {
        CGSize(
            width: panelOffset.width + dragTranslation.width,
            height: panelOffset.height + dragTranslation.height
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer(minLength: 0)
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .help("Drag to move")
            }
            .padding(.horizontal, chromeInset)
            .padding(.top, 22)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(panelDragGesture)
            .onHover { hovering in
                if hovering {
                    NSCursor.openHand.push()
                } else {
                    NSCursor.pop()
                }
            }

            // Title uses the Month header face and weight, six points larger.
            TextField("New Event", text: $titleText)
                .font(appearance.font(
                    named: appearance.headerFontName,
                    size: appearance.headerFontSize + 6,
                    weight: .semibold
                ))
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, chromeInset)
                .padding(.bottom, 12)

            toolbar
                .padding(.horizontal, chromeInset)
                .padding(.bottom, 14)

            // Form stays compact; description editor fills remaining height.
            VStack(alignment: .leading, spacing: 10) {
                formFields
                detailTabs
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                footerChecks
            }
            .padding(.horizontal, chromeInset)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 720, height: 840)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay {
            if isFileDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .padding(8)
                    .background(Color.accentColor.opacity(0.08).padding(8))
                    .allowsHitTesting(false)
            }
        }
        // Flatten so the whole dialog is 5% transparent (calendar shows through slightly).
        .compositingGroup()
        .opacity(windowOpacity)
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        .offset(liveOffset)
        .dropDestination(for: URL.self) { urls, _ in
            importAttachmentURLs(urls)
        } isTargeted: { targeted in
            isFileDropTargeted = targeted
        }
        .dropDestination(for: MailAttachment.self) { attachments, _ in
            var imported = false
            for attachment in attachments {
                if appendAttachment(attachment) {
                    imported = true
                }
            }
            if imported { detailTab = .attachments }
            return imported
        } isTargeted: { targeted in
            isFileDropTargeted = targeted
        }
        .onAppear {
            panelOffset = .zero
            loadDraft()
        }
        .onExitCommand {
            if mapExpanded {
                mapExpanded = false
            } else {
                closeEditor()
            }
        }
        .onChange(of: location) { _, newValue in
            locationLookup.locationDidChange(newValue)
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                mapExpanded = false
            }
        }
        .overlay {
            if mapExpanded, locationLookup.hasMap {
                expandedLocationMap
            }
        }
        .onChange(of: start) { _, newStart in
            guard linkDuration else { return }
            end = newStart.addingTimeInterval(max(duration, allDay ? 0 : 900))
        }
        .onChange(of: end) { _, newEnd in
            duration = max(newEnd.timeIntervalSince(start), allDay ? 0 : 900)
        }
        .onChange(of: allDay) { _, isAllDay in
            if isAllDay {
                start = Calendar.current.startOfDay(for: start)
                end = Calendar.current.startOfDay(for: end)
                if end < start { end = start }
            }
        }
    }

    private var panelDragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($dragTranslation) { value, state, _ in
                state = value.translation
            }
            .onChanged { _ in
                NSCursor.closedHand.set()
            }
            .onEnded { value in
                panelOffset.width += value.translation.width
                panelOffset.height += value.translation.height
                NSCursor.openHand.set()
            }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 8) {
            toolbarActionButton(
                title: "Save and Close",
                systemImage: "square.and.arrow.down",
                selected: false,
                role: .primary
            ) {
                saveAndClose()
            }
            .keyboardShortcut("s", modifiers: .command)

            toolbarActionButton(
                title: "Invite Attendees",
                systemImage: "person.badge.plus",
                selected: detailTab == .attendees,
                role: .selectable
            ) {
                detailTab = .attendees
            }

            toolbarActionButton(
                title: "Privacy",
                systemImage: isPrivate ? "lock.fill" : "lock",
                selected: isPrivate,
                role: .selectable
            ) {
                isPrivate.toggle()
            }

            toolbarActionButton(
                title: "Attach",
                systemImage: "paperclip",
                selected: detailTab == .attachments,
                role: .selectable
            ) {
                detailTab = .attachments
                pickAttachments()
            }

            toolbarActionButton(
                title: "Delete",
                systemImage: "trash",
                selected: false,
                role: .destructive
            ) {
                deleteAndClose()
            }

            toolbarActionButton(
                title: "Cancel",
                systemImage: "xmark",
                selected: false,
                role: .cancel
            ) {
                closeEditor()
            }
            .keyboardShortcut(.cancelAction)

            Spacer(minLength: 0)
        }
    }

    private enum ToolbarButtonRole {
        case primary
        case selectable
        case destructive
        case cancel
    }

    /// Blue fill follows the current selection (Invite / Privacy / Attach), not only Save.
    private func toolbarActionButton(
        title: String,
        systemImage: String,
        selected: Bool,
        role: ToolbarButtonRole,
        action: @escaping () -> Void
    ) -> some View {
        let filled: Bool = {
            switch role {
            case .primary: return true
            case .selectable: return selected
            case .destructive, .cancel: return false
            }
        }()

        return Button(action: action) {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(toolbarFill(role: role, filled: filled))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(toolbarStroke(role: role, filled: filled), lineWidth: 1)
                }
                .foregroundStyle(toolbarForeground(role: role, filled: filled))
        }
        .buttonStyle(.plain)
        .controlSize(.regular)
        .help(title)
    }

    private func toolbarFill(role: ToolbarButtonRole, filled: Bool) -> Color {
        if filled {
            return role == .destructive ? Color.red.opacity(0.85) : Color(nsColor: .systemBlue)
        }
        return Color(nsColor: .controlBackgroundColor).opacity(0.55)
    }

    private func toolbarStroke(role: ToolbarButtonRole, filled: Bool) -> Color {
        if filled { return Color.clear }
        if role == .destructive { return Color.red.opacity(0.55) }
        return Color(nsColor: .separatorColor).opacity(0.7)
    }

    private func toolbarForeground(role: ToolbarButtonRole, filled: Bool) -> Color {
        if filled { return .white }
        if role == .destructive { return .red }
        return .primary
    }

    // MARK: - Form

    private var formFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeledRow("Calendar:") {
                Picker("", selection: Binding(
                    get: { calendarID ?? calendarStore.calendars.first?.id },
                    set: { calendarID = $0 }
                )) {
                    ForEach(calendarStore.calendars) { book in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(book.color)
                                .frame(width: 10, height: 10)
                            Text(book.name)
                        }
                        .tag(Optional(book.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            labeledRow("Location:", alignment: .top) {
                locationField
            }

            labeledRow("Category:") {
                Picker("", selection: $category) {
                    ForEach(CalendarEventPresets.categories, id: \.self) { item in
                        Text(item).tag(item)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            labeledRow("") {
                Toggle(isOn: $allDay) {
                    Text("All day")
                }
                .toggleStyle(.checkbox)
            }

            labeledRow("Start:") {
                HStack(spacing: 8) {
                    DatePicker("", selection: $start, displayedComponents: [.date])
                        .labelsHidden()
                        .frame(width: 128)
                    if !allDay {
                        DatePicker("", selection: $start, displayedComponents: [.hourAndMinute])
                            .labelsHidden()
                            .frame(width: 100)
                    }
                    Spacer(minLength: 0)
                }
            }

            labeledRow("End:") {
                HStack(spacing: 8) {
                    DatePicker("", selection: $end, displayedComponents: [.date])
                        .labelsHidden()
                        .frame(width: 128)
                    if !allDay {
                        DatePicker("", selection: $end, displayedComponents: [.hourAndMinute])
                            .labelsHidden()
                            .frame(width: 100)
                    }
                    Button {
                        linkDuration.toggle()
                    } label: {
                        Image(systemName: linkDuration ? "link" : "link.badge.plus")
                            .foregroundStyle(linkDuration ? appearance.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(linkDuration ? "Duration linked" : "Duration unlinked")
                    Spacer(minLength: 0)
                }
            }

            labeledRow("Repeat:") {
                Picker("", selection: $repeatRule) {
                    ForEach(CalendarEventPresets.repeatRules, id: \.self) { item in
                        Text(item).tag(item)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            labeledRow("Reminder:") {
                Picker("", selection: $reminder) {
                    ForEach(CalendarEventPresets.reminders, id: \.self) { item in
                        Text(item).tag(item)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func labeledRow<Content: View>(
        _ label: String,
        alignment: VerticalAlignment = .center,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: alignment, spacing: 10) {
            Text(label)
                .font(appearance.calendarEventFont)
                .foregroundStyle(.primary)
                .frame(width: labelWidth, alignment: .trailing)
                .padding(.top, alignment == .top ? 5 : 0)
            content()
        }
    }

    private var locationField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("", text: $location)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("calendar-event-location")

            if locationLookup.showsSuggestion(for: location) {
                Button(action: acceptLocationSuggestion) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "mappin.and.ellipse")
                            .foregroundStyle(appearance.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Best suggestion")
                                .font(appearance.calendarEventFont)
                                .foregroundStyle(.secondary)
                            Text(locationLookup.suggestionLabel)
                                .font(appearance.calendarEventFont.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                        Text("Use")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appearance.accentColor)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .help("Use this address")
                .accessibilityIdentifier("calendar-event-location-suggestion")
                .accessibilityLabel("Best suggestion \(locationLookup.suggestionLabel)")
            }

            if locationLookup.hasMap {
                EventLocationMapPane(
                    lookup: locationLookup,
                    accent: appearance.accentColor,
                    expanded: false,
                    onExpand: { mapExpanded = true },
                    onCloseExpanded: { mapExpanded = false }
                )
                .frame(maxWidth: .infinity)
                .frame(height: 148)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var expandedLocationMap: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { mapExpanded = false }

            VStack(spacing: 10) {
                HStack {
                    Text(location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Location" : location)
                        .font(appearance.calendarEventFont.weight(.semibold))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button("Close") { mapExpanded = false }
                        .keyboardShortcut(.cancelAction)
                        .help("Close map")
                        .accessibilityIdentifier("calendar-event-map-close")
                }
                EventLocationMapPane(
                    lookup: locationLookup,
                    accent: appearance.accentColor,
                    expanded: true,
                    onExpand: {},
                    onCloseExpanded: { mapExpanded = false }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private func acceptLocationSuggestion() {
        guard let filled = locationLookup.acceptSuggestion() else { return }
        location = filled
    }

    // MARK: - Tabs

    private var detailTabs: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(EventEditorTab.allCases) { tab in
                    let selected = detailTab == tab
                    Button {
                        detailTab = tab
                    } label: {
                        Text(tab.label)
                            .font(appearance.calendarEventFont.weight(selected ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(selected ? Color(nsColor: .systemBlue) : Color.clear)
                            )
                            .foregroundStyle(selected ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help(tab.label)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(nsColor: .separatorColor).opacity(0.25))
            )
            .padding(.top, 6)
            .padding(.bottom, 8)

            Group {
                switch detailTab {
                case .description:
                    descriptionPane
                case .attachments:
                    attachmentsPane
                case .attendees:
                    attendeesPane
                }
            }
            .frame(maxWidth: .infinity, minHeight: locationLookup.hasMap ? 220 : 360, maxHeight: .infinity, alignment: .topLeading)
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var descriptionPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            formattingToolbar
            EventDescriptionEditor(
                text: $notes,
                font: descriptionNSFont,
                bridge: descriptionBridge
            )
                .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var formattingToolbar: some View {
        HStack(spacing: 4) {
            formatMenu(systemImage: "doc.richtext") {
                Button("Paragraph") {}
                Button("Heading") {}
            }
            textFormatButton("B", weight: .bold) { wrapSelection(prefix: "**", suffix: "**") }
            textFormatButton("I", weight: .regular, italic: true) { wrapSelection(prefix: "*", suffix: "*") }
            textFormatButton("U", weight: .regular, underline: true) { wrapSelection(prefix: "_", suffix: "_") }
            Divider().frame(height: 32).padding(.horizontal, 8)
            formatIconButton("list.bullet", help: "Bulleted list") { descriptionBridge.toggleList(ordered: false) }
            formatIconButton("list.number", help: "Numbered list") { descriptionBridge.toggleList(ordered: true) }
            formatIconButton("decrease.indent") {}
            formatIconButton("increase.indent") { prependLine("    ") }
            formatMenu(systemImage: "text.alignleft") {
                Button("Align Left") {}
                Button("Align Center") {}
                Button("Align Right") {}
            }
            formatIconButton("link") { wrapSelection(prefix: "[", suffix: "](url)") }
            formatMenu(systemImage: "face.smiling") {
                Button("🙂") { notes.append(" 🙂") }
                Button("👍") { notes.append(" 👍") }
                Button("🎉") { notes.append(" 🎉") }
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
    }

    private func textFormatButton(
        _ title: String,
        weight: Font.Weight,
        italic: Bool = false,
        underline: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 24, weight: weight))
                .italic(italic)
                .underline(underline)
                .frame(width: 44, height: 44)
        }
    }

    private func formatIconButton(_ systemImage: String, help: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 26))
                .frame(width: 44, height: 44)
        }
        .help(help ?? systemImage)
    }

    private var descriptionNSFont: NSFont {
        let size = CGFloat(appearance.headerFontSize)
        let name = appearance.headerFontName
        if name.isEmpty || name == "System" {
            return .systemFont(ofSize: size)
        }
        if name == "System Rounded" {
            let base = NSFont.systemFont(ofSize: size)
            if let descriptor = base.fontDescriptor.withDesign(.rounded) {
                return NSFont(descriptor: descriptor, size: size) ?? base
            }
            return base
        }
        return NSFont(name: name, size: size) ?? .systemFont(ofSize: size)
    }

    private func formatMenu(systemImage: String, @ViewBuilder content: () -> some View) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 26))
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .semibold))
            }
            .frame(height: 44)
            .padding(.horizontal, 8)
        }
        .menuStyle(.borderlessButton)
        .frame(width: 72)
    }

    private var attachmentsPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Add…", action: pickAttachments)
                    .buttonStyle(.bordered)
                if !pendingAttachments.isEmpty {
                    Button("Remove All", role: .destructive) {
                        pendingAttachments.removeAll()
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                Text("Drop files here")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if pendingAttachments.isEmpty {
                Text("No attachments — drag files or mail attachments into this window")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 100, alignment: .center)
            } else {
                List {
                    ForEach(pendingAttachments) { attachment in
                        HStack(spacing: 8) {
                            Image(systemName: "doc")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(attachment.filename)
                                    .lineLimit(1)
                                Text(attachment.displaySize)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if attachment.data != nil {
                                Button {
                                    openAttachment(attachment)
                                } label: {
                                    Image(systemName: "arrow.up.forward.square")
                                }
                                .buttonStyle(.plain)
                                .help("Open")
                            }
                            Button {
                                pendingAttachments.removeAll { $0.id == attachment.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove")
                        }
                    }
                }
                .frame(minHeight: 120)
            }
        }
    }

    private var attendeesPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Attendees (one email per line)")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $attendeesText)
                .font(appearance.calendarEventFont)
                .frame(maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                }
        }
    }

    private var footerChecks: some View {
        HStack(spacing: 18) {
            Toggle("Notify attendees", isOn: $notifyAttendees)
            Toggle("Separate invitation per attendee", isOn: $separateInvitation)
            Toggle("Disallow counter", isOn: $disallowCounter)
            Spacer(minLength: 0)
        }
        .toggleStyle(.checkbox)
        .font(.system(size: 12))
        .padding(.top, 8)
    }

    // MARK: - Actions

    private func loadDraft() {
        if let eventID,
           let event = calendarStore.events.first(where: { $0.id == eventID }) {
            titleText = event.title
            location = event.location
            notes = event.notes
            category = event.category
            repeatRule = event.repeatRule
            reminder = event.reminder
            allDay = event.allDay
            start = event.start
            end = event.end
            calendarID = event.calendarID
            isPrivate = event.isPrivate
            attendeesText = event.attendees.joined(separator: "\n")
            pendingAttachments = event.attachments
            notifyAttendees = event.notifyAttendees
            separateInvitation = event.separateInvitation
            disallowCounter = event.disallowCounter
            duration = max(event.end.timeIntervalSince(event.start), 900)
            locationLookup.resolveSavedLocation(event.location)
        } else {
            let dayStart = Calendar.current.date(
                bySettingHour: 9,
                minute: 15,
                second: 0,
                of: defaultDay
            ) ?? defaultDay
            start = dayStart
            end = dayStart.addingTimeInterval(3600)
            duration = 3600
            calendarID = calendarStore.calendars.first?.id
            titleText = "New Event"
            locationLookup.resolveSavedLocation("")
        }
    }

    private func saveAndClose() {
        let bookID = calendarID ?? calendarStore.calendars.first?.id
        guard let bookID else { return }
        let resolvedEnd = max(end, start.addingTimeInterval(allDay ? 0 : 900))
        let attendees = attendeesText
            .split(whereSeparator: { $0.isNewline || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let eventID,
           var existing = calendarStore.events.first(where: { $0.id == eventID }) {
            existing.title = titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "New Event"
                : titleText
            existing.notes = notes
            existing.location = location
            existing.category = category
            existing.repeatRule = repeatRule
            existing.reminder = reminder
            existing.allDay = allDay
            existing.start = start
            existing.end = resolvedEnd
            existing.calendarID = bookID
            existing.isPrivate = isPrivate
            existing.attendees = attendees
            existing.attachments = pendingAttachments
            existing.notifyAttendees = notifyAttendees
            existing.separateInvitation = separateInvitation
            existing.disallowCounter = disallowCounter
            calendarStore.updateEvent(existing)
        } else {
            calendarStore.addEvent(
                title: titleText,
                start: start,
                end: resolvedEnd,
                allDay: allDay,
                calendarID: bookID,
                notes: notes,
                location: location,
                category: category,
                repeatRule: repeatRule,
                reminder: reminder,
                isPrivate: isPrivate,
                attendees: attendees,
                attachments: pendingAttachments,
                notifyAttendees: notifyAttendees,
                separateInvitation: separateInvitation,
                disallowCounter: disallowCounter
            )
        }
        closeEditor()
    }

    private func deleteAndClose() {
        if let eventID {
            calendarStore.deleteEvent(eventID)
        }
        closeEditor()
    }

    private func closeEditor() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func pickAttachments() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.item]
        panel.begin { response in
            guard response == .OK else { return }
            _ = importAttachmentURLs(panel.urls)
        }
    }

    @discardableResult
    private func importAttachmentURLs(_ urls: [URL]) -> Bool {
        var imported = false
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            guard url.isFileURL,
                  let data = try? Data(contentsOf: url),
                  !data.isEmpty else { continue }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                ?? "application/octet-stream"
            let attachment = MailAttachment(
                filename: url.lastPathComponent,
                mimeType: mime,
                byteCount: data.count,
                contentBase64: data.base64EncodedString()
            )
            if appendAttachment(attachment) {
                imported = true
            }
        }
        if imported { detailTab = .attachments }
        return imported
    }

    @discardableResult
    private func appendAttachment(_ attachment: MailAttachment) -> Bool {
        let copy = MailAttachment(
            filename: attachment.filename,
            mimeType: attachment.mimeType,
            byteCount: attachment.byteCount,
            isInline: attachment.isInline,
            contentBase64: attachment.contentBase64
        )
        guard !copy.contentBase64.isEmpty || !copy.filename.isEmpty else { return false }
        if pendingAttachments.contains(where: {
            $0.filename == copy.filename && $0.byteCount == copy.byteCount && $0.contentBase64 == copy.contentBase64
        }) {
            return false
        }
        pendingAttachments.append(copy)
        return true
    }

    private func openAttachment(_ attachment: MailAttachment) {
        if PDFOpening.open(attachment: attachment) { return }
        if OfficeOpening.open(attachment: attachment) { return }
        guard let url = attachment.temporaryFileURL() else { return }
        NSWorkspace.shared.open(url)
    }

    private func wrapSelection(prefix: String, suffix: String) {
        if notes.isEmpty {
            notes = "\(prefix)text\(suffix)"
        } else {
            notes += "\(prefix)\(suffix)"
        }
    }

    private func prependLine(_ prefix: String) {
        if notes.isEmpty {
            notes = prefix
        } else if notes.hasSuffix("\n") {
            notes += prefix
        } else {
            notes += "\n\(prefix)"
        }
    }
}

/// Shared bridge so Description list buttons can reach the notes text view and caret.
@MainActor
final class EventDescriptionEditorBridge: ObservableObject {
    weak var textView: NSTextView?
    var lastSelection = NSRange(location: 0, length: 0)

    func toggleList(ordered: Bool) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let length = (textView.string as NSString).length
        let location = min(lastSelection.location, length)
        let rangeLength = min(lastSelection.length, length - location)
        textView.setSelectedRange(NSRange(location: location, length: rangeLength))
        EventDescriptionLists.toggleList(in: textView, ordered: ordered)
        lastSelection = textView.selectedRange()
    }
}

/// Plain-text list markers for the calendar event Description editor.
enum EventDescriptionLists {
    enum Kind {
        case none
        case bullet
        case number
    }

    struct ParsedLine {
        var indent: String
        var kind: Kind
        var bulletMark: String
        var number: Int
        var numberSeparator: String
        var body: String

        var isEmptyItem: Bool {
            kind != .none && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var markerPrefix: String {
            switch kind {
            case .none:
                return indent
            case .bullet:
                return indent + bulletMark + " "
            case .number:
                return indent + "\(number)\(numberSeparator) "
            }
        }
    }

    static func parse(_ line: String) -> ParsedLine {
        let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        let rest = String(line.dropFirst(indent.count))
        if rest.isEmpty {
            return ParsedLine(indent: indent, kind: .none, bulletMark: "•", number: 0, numberSeparator: ".", body: "")
        }

        let bulletMarks = ["•", "‣", "–", "-", "*"]
        for mark in bulletMarks where rest == mark || rest.hasPrefix(mark + " ") || rest.hasPrefix(mark + "\t") {
            let body: String
            if rest == mark {
                body = ""
            } else {
                body = String(rest.dropFirst(mark.count).drop(while: { $0 == " " || $0 == "\t" }))
            }
            return ParsedLine(indent: indent, kind: .bullet, bulletMark: mark == "-" || mark == "*" || mark == "–" ? mark : "•", number: 0, numberSeparator: ".", body: body)
        }

        var digits = ""
        var index = rest.startIndex
        while index < rest.endIndex, rest[index].isNumber {
            digits.append(rest[index])
            index = rest.index(after: index)
        }
        if !digits.isEmpty, index < rest.endIndex {
            let separator = rest[index]
            if separator == "." || separator == ")" {
                let afterSeparator = rest.index(after: index)
                if afterSeparator == rest.endIndex {
                    return ParsedLine(
                        indent: indent,
                        kind: .number,
                        bulletMark: "•",
                        number: Int(digits) ?? 1,
                        numberSeparator: String(separator),
                        body: ""
                    )
                }
                let spacer = rest[afterSeparator]
                if spacer == " " || spacer == "\t" {
                    let bodyStart = rest[afterSeparator...].drop(while: { $0 == " " || $0 == "\t" })
                    return ParsedLine(
                        indent: indent,
                        kind: .number,
                        bulletMark: "•",
                        number: Int(digits) ?? 1,
                        numberSeparator: String(separator),
                        body: String(bodyStart)
                    )
                }
            }
        }

        return ParsedLine(indent: indent, kind: .none, bulletMark: "•", number: 0, numberSeparator: ".", body: rest)
    }

    static func toggleList(in textView: NSTextView, ordered: Bool) {
        let ns = textView.string as NSString
        let selection = clamped(textView.selectedRange(), length: ns.length)
        if ns.length == 0 {
            let marker = ordered ? "1. " : "• "
            replace(in: textView, range: NSRange(location: 0, length: 0), with: marker)
            textView.setSelectedRange(NSRange(location: (marker as NSString).length, length: 0))
            return
        }

        let lineRange = ns.lineRange(for: selection)
        var chunk = ns.substring(with: lineRange)
        let keepNewline = chunk.hasSuffix("\n")
        if keepNewline {
            chunk.removeLast()
        }
        var lines = chunk.components(separatedBy: "\n")
        let parsed = lines.map(parse)
        let contentLines = parsed.filter { !$0.body.trimmingCharacters(in: .whitespaces).isEmpty || $0.kind != .none || lines.count == 1 }
        let alreadyThisList = !contentLines.isEmpty && contentLines.allSatisfy { ordered ? $0.kind == .number : $0.kind == .bullet }

        if alreadyThisList {
            lines = parsed.map { parsedLine in
                guard parsedLine.kind != .none else { return parsedLine.indent + parsedLine.body }
                return parsedLine.indent + parsedLine.body
            }
        } else if ordered {
            var next = startingNumber(before: lineRange.location, in: ns)
            lines = parsed.map { parsedLine in
                let body = parsedLine.kind == .none ? parsedLine.body : parsedLine.body
                let item = parsedLine.indent + "\(next). " + body
                next += 1
                return item
            }
        } else {
            lines = parsed.map { parsedLine in
                parsedLine.indent + "• " + parsedLine.body
            }
        }

        var replacement = lines.joined(separator: "\n")
        if keepNewline {
            replacement += "\n"
        }
        replace(in: textView, range: lineRange, with: replacement)
        renumberDocument(in: textView)

        let updated = textView.string as NSString
        let caret = min(lineRange.location + (replacement as NSString).length - (keepNewline ? 1 : 0), updated.length)
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    @discardableResult
    static func handleReturn(in textView: NSTextView) -> Bool {
        let selection = textView.selectedRange()
        guard selection.length == 0, !textView.hasMarkedText() else { return false }
        let ns = textView.string as NSString
        guard selection.location <= ns.length else { return false }
        let lineRange = ns.lineRange(for: selection)
        var line = ns.substring(with: lineRange)
        let hadNewline = line.hasSuffix("\n")
        if hadNewline {
            line.removeLast()
        }
        let parsed = parse(line)
        guard parsed.kind != .none else { return false }
        guard selection.location >= lineRange.location else { return false }

        if parsed.isEmptyItem {
            let contentRange = NSRange(location: lineRange.location, length: (line as NSString).length)
            replace(in: textView, range: contentRange, with: parsed.indent)
            renumberDocument(in: textView)
            let caret = min(lineRange.location + (parsed.indent as NSString).length, (textView.string as NSString).length)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            return true
        }

        let nextMarker: String
        if parsed.kind == .bullet {
            nextMarker = parsed.indent + parsed.bulletMark + " "
        } else {
            nextMarker = parsed.indent + "\(parsed.number + 1)\(parsed.numberSeparator) "
        }
        let insertion = "\n" + nextMarker
        replace(in: textView, range: selection, with: insertion)
        let insertedCaret = selection.location + (insertion as NSString).length
        renumberDocument(in: textView)
        let lineAfter = lineIndex(of: selection.location, in: ns) + 1
        let caret = caretAtBodyStart(ofLine: lineAfter, in: textView.string) ?? min(insertedCaret, (textView.string as NSString).length)
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        textView.scrollRangeToVisible(textView.selectedRange())
        return true
    }

    static func renumberDocument(in textView: NSTextView) {
        let original = textView.string
        let updated = renumber(original)
        guard updated != original else { return }
        let full = NSRange(location: 0, length: (original as NSString).length)
        replace(in: textView, range: full, with: updated)
    }

    static func renumber(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var expected = 1
        var runIndent: String?
        for index in lines.indices {
            let parsed = parse(lines[index])
            if parsed.kind == .number {
                if runIndent != parsed.indent {
                    expected = 1
                    runIndent = parsed.indent
                }
                lines[index] = parsed.indent + "\(expected)\(parsed.numberSeparator) " + parsed.body
                expected += 1
            } else {
                runIndent = nil
                expected = 1
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func startingNumber(before location: Int, in ns: NSString) -> Int {
        guard location > 0 else { return 1 }
        let previous = ns.lineRange(for: NSRange(location: location - 1, length: 0))
        var line = ns.substring(with: previous)
        if line.hasSuffix("\n") {
            line.removeLast()
        }
        let parsed = parse(line)
        if parsed.kind == .number {
            return parsed.number + 1
        }
        return 1
    }

    private static func lineIndex(of location: Int, in ns: NSString) -> Int {
        let limit = min(max(location, 0), ns.length)
        var index = 0
        var cursor = 0
        while cursor < limit {
            let range = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let next = NSMaxRange(range)
            if next <= cursor { break }
            if limit < next { return index }
            cursor = next
            index += 1
        }
        return index
    }

    private static func caretAtBodyStart(ofLine lineIndex: Int, in text: String) -> Int? {
        let ns = text as NSString
        var cursor = 0
        var index = 0
        while cursor <= ns.length {
            let range = ns.lineRange(for: NSRange(location: min(cursor, ns.length), length: 0))
            if index == lineIndex {
                var line = ns.substring(with: range)
                if line.hasSuffix("\n") { line.removeLast() }
                let parsed = parse(line)
                return range.location + (parsed.markerPrefix as NSString).length
            }
            let next = NSMaxRange(range)
            if next <= cursor { break }
            cursor = next
            index += 1
            if cursor == ns.length, range.length == 0 { break }
        }
        return nil
    }

    private static func clamped(_ range: NSRange, length: Int) -> NSRange {
        let location = min(max(range.location, 0), length)
        let rangeLength = min(max(range.length, 0), length - location)
        return NSRange(location: location, length: rangeLength)
    }

    private static func replace(in textView: NSTextView, range: NSRange, with string: String) {
        if textView.shouldChangeText(in: range, replacementString: string) {
            textView.replaceCharacters(in: range, with: string)
            textView.didChangeText()
        }
    }
}

/// Description notes editor that keeps the caret available for list commands.
struct EventDescriptionEditor: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    @ObservedObject var bridge: EventDescriptionEditorBridge

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = EventDescriptionScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let view = NSTextView(frame: .zero, textContainer: container)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isEditable = true
        view.isSelectable = true
        view.drawsBackground = false
        view.textColor = .textColor
        view.insertionPointColor = .textColor
        view.font = font
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.string = text
        view.delegate = context.coordinator
        scroll.documentView = view
        context.coordinator.bridge = bridge
        bridge.textView = view
        bridge.lastSelection = view.selectedRange()
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let view = scroll.documentView as? NSTextView else { return }
        view.delegate = nil
        coordinator.bridge?.textView = nil
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        context.coordinator.parent = self
        context.coordinator.bridge = bridge
        bridge.textView = view
        if view.font != font {
            view.font = font
        }
        if view.string != text {
            let selected = view.selectedRange()
            view.string = text
            view.font = font
            view.textColor = .textColor
            let length = (text as NSString).length
            let location = min(selected.location, length)
            view.setSelectedRange(NSRange(location: location, length: 0))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: EventDescriptionEditor
        weak var bridge: EventDescriptionEditorBridge?

        init(_ parent: EventDescriptionEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
            bridge?.lastSelection = view.selectedRange()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            bridge?.lastSelection = view.selectedRange()
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                return EventDescriptionLists.handleReturn(in: textView)
            }
            return false
        }
    }
}

/// Keeps the notes view tall enough that a click in the empty area places the caret.
private final class EventDescriptionScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let view = documentView as? NSTextView else { return }
        let size = contentSize
        if view.minSize != NSSize(width: 0, height: size.height) || view.frame.width != size.width {
            view.minSize = NSSize(width: 0, height: size.height)
            view.setFrameSize(NSSize(width: size.width, height: max(view.frame.height, size.height)))
        }
    }
}
