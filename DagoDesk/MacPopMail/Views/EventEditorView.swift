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

            // Title uses the Month header face and weight, two points larger.
            TextField("New Event", text: $titleText)
                .font(appearance.font(
                    named: appearance.headerFontName,
                    size: appearance.headerFontSize + 2,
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
        .onExitCommand(perform: closeEditor)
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

            labeledRow("Location:") {
                TextField("", text: $location)
                    .textFieldStyle(.roundedBorder)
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

    private func labeledRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(appearance.calendarEventFont)
                .foregroundStyle(.primary)
                .frame(width: labelWidth, alignment: .trailing)
            content()
        }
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
            .frame(maxWidth: .infinity, minHeight: 360, maxHeight: .infinity, alignment: .topLeading)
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
            TextEditor(text: $notes)
                .font(appearance.calendarEventFont)
                .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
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
            formatIconButton("list.bullet") { prependLine("- ") }
            formatIconButton("list.number") { prependLine("1. ") }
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

    private func formatIconButton(_ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 26))
                .frame(width: 44, height: 44)
        }
        .help(systemImage)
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
