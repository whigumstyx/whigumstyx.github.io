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

    private let labelWidth: CGFloat = 88

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(eventID == nil ? "New Event:" : "Edit Event:")
                    .font(appearance.calendarEventFont.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 6)

            // Title uses Month font (header), one step larger / semibold.
            TextField("New Event", text: $titleText)
                .font(appearance.calendarMonthTitleFont)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            toolbar
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            // Form stays compact; description editor fills remaining height.
            VStack(alignment: .leading, spacing: 10) {
                formFields
                detailTabs
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                footerChecks
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 680, height: 820)
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if isFileDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .padding(4)
                    .background(Color.accentColor.opacity(0.08).padding(4))
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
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
        .onAppear(perform: loadDraft)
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

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button(action: saveAndClose) {
                Label("Save and Close", systemImage: "square.and.arrow.down")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(nsColor: .systemBlue))
            .controlSize(.regular)
            .keyboardShortcut("s", modifiers: .command)

            Button {
                detailTab = .attendees
            } label: {
                Label("Invite Attendees", systemImage: "person.badge.plus")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button {
                isPrivate.toggle()
            } label: {
                Label("Privacy", systemImage: isPrivate ? "lock.fill" : "lock")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .foregroundStyle(isPrivate ? appearance.accentColor : .primary)

            Button {
                pickAttachments()
            } label: {
                Label("Attach", systemImage: "paperclip")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button(action: deleteAndClose) {
                Label("Delete", systemImage: "trash")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .tint(.red)
            .foregroundStyle(.red)

            Button(action: closeEditor) {
                Label("Cancel", systemImage: "xmark")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .keyboardShortcut(.cancelAction)

            Spacer(minLength: 0)
        }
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
                    Button {
                        detailTab = tab
                    } label: {
                        Text(tab.label)
                            .font(appearance.calendarEventFont.weight(detailTab == tab ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(detailTab == tab ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                            )
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, minHeight: 360, alignment: .topLeading)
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
                .frame(maxWidth: .infinity, maxHeight: .infinity, minHeight: 280)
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
        HStack(spacing: 2) {
            formatMenu(systemImage: "doc.richtext") {
                Button("Paragraph") {}
                Button("Heading") {}
            }
            textFormatButton("B", weight: .bold) { wrapSelection(prefix: "**", suffix: "**") }
            textFormatButton("I", weight: .regular, italic: true) { wrapSelection(prefix: "*", suffix: "*") }
            textFormatButton("U", weight: .regular, underline: true) { wrapSelection(prefix: "_", suffix: "_") }
            Divider().frame(height: 16).padding(.horizontal, 4)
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
                .font(.system(size: 12, weight: weight))
                .italic(italic)
                .underline(underline)
                .frame(width: 22, height: 22)
        }
    }

    private func formatIconButton(_ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 22, height: 22)
        }
        .help(systemImage)
    }

    private func formatMenu(systemImage: String, @ViewBuilder content: () -> some View) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: systemImage)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .frame(height: 22)
            .padding(.horizontal, 4)
        }
        .menuStyle(.borderlessButton)
        .frame(width: 36)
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
                .frame(maxWidth: .infinity, maxHeight: .infinity, minHeight: 200)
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
