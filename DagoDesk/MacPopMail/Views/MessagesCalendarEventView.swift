import AppKit
import SwiftUI

/// A calendar event in a Messages conversation. Drag it out as an `.ics` file.
struct MessagesCalendarEventCard: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    let event: MessageCalendarEvent

    private var hint: String {
        "Drag \(event.title) to a folder or the Desktop as \(event.fileName), or onto Calendar to add it."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            MessagesCalendarDayIcon(date: event.start)
            details
        }
        .padding(8)
        .frame(minWidth: 150, maxWidth: 280, alignment: .leading)
        .background(cardBackground)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay { dragSource }
        .help(hint)
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Calendar event \(event.title), \(whenText)")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(event.title)
                .font(appearance.sidebarListFont(.rightRailMessages, weight: .semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(2)
            Text(whenText)
                .font(appearance.sidebarListFont(.rightRailMessages, delta: -1))
                .foregroundStyle(Color.secondary)
                .lineLimit(2)
            if !event.location.isEmpty {
                Text(event.location)
                    .font(appearance.sidebarListFont(.rightRailMessages, delta: -1))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
            if event.eventCount > 1 {
                Text("+\(event.eventCount - 1) more")
                    .font(appearance.sidebarListFont(.rightRailMessages, delta: -2))
                    .foregroundStyle(Color.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.08))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.red.opacity(0.45), lineWidth: 1)
            }
    }

    private var dragSource: some View {
        MessagesFileDragSource(
            url: URL(fileURLWithPath: "/"),
            name: event.fileName,
            toolTip: hint,
            onDoubleClick: open,
            calendarEvent: event
        )
    }

    @ViewBuilder
    private var menu: some View {
        Button("Add to Calendar") {
            MessagesCalendarDrop.importEvent(event.ics)
            NotificationCenter.default.post(name: .dagoMailOpenCalendar, object: nil)
        }
        Button("Open", action: open)
        Button("Copy") {
            guard let file = MessagesCalendarDrop.export(event) else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([file as NSURL])
        }
    }

    private func open() {
        guard let file = MessagesCalendarDrop.export(event) else {
            MessagesStore.shared.noteStatus("\(event.fileName) could not be opened.")
            return
        }
        NSWorkspace.shared.open(file)
    }

    private var whenText: String {
        let calendar = Calendar.current
        let day = event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
        let sameDay = calendar.isDate(event.start, inSameDayAs: event.end)
        if event.allDay {
            if sameDay { return "\(day) · All day" }
            return "\(day) – \(event.end.formatted(.dateTime.month(.abbreviated).day().year()))"
        }
        let startTime = event.start.formatted(date: .omitted, time: .shortened)
        let endTime = event.end.formatted(date: .omitted, time: .shortened)
        if event.end <= event.start { return "\(day) · \(startTime)" }
        if sameDay { return "\(day) · \(startTime) – \(endTime)" }
        return "\(day) \(startTime) – \(event.end.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// A small calendar page showing the event's month and day.
private struct MessagesCalendarDayIcon: View {
    let date: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 12)
                .background(Color.red)
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white)
        }
        .frame(width: 34, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - Exporting and dropping

@MainActor
enum MessagesCalendarDrop {
    static let markerType = NSPasteboard.PasteboardType("com.whigumstyx.dagodesk.messages-calendar-event")

    static func isCalendarDrag(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.types?.contains(markerType) == true
    }

    static func export(_ event: MessageCalendarEvent) -> URL? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDesk Messages Exports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        TransferStatus.beginExport(title: "Exporting calendar event…", detail: event.fileName, fraction: nil)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(event.fileName)
            try event.ics.write(to: file, options: .atomic)
            TransferStatus.succeed("Exported \(event.fileName)")
            return file
        } catch {
            TransferStatus.fail("Couldn’t export calendar event", detail: error.localizedDescription)
            return nil
        }
    }

    static func importDrop(_ pasteboard: NSPasteboard) -> Bool {
        guard let data = pasteboard.data(forType: markerType) else { return false }
        return importEvent(data)
    }

    /// Adds the events to the first visible calendar, skipping ones already there.
    @discardableResult
    static func importEvent(_ data: Data) -> Bool {
        let store = CalendarStore.shared
        TransferStatus.beginImport(title: "Importing calendar…", detail: "", fraction: nil)
        do {
            let drafts = try CalendarICSImporter.drafts(from: data)
            let fresh = drafts.filter { draft in
                !store.events.contains { $0.title == draft.title && abs($0.start.timeIntervalSince(draft.start)) < 1 }
            }
            if fresh.isEmpty, let first = drafts.first {
                store.selectDay(first.start)
                store.selectedEventID = store.events.first {
                    $0.title == first.title && abs($0.start.timeIntervalSince(first.start)) < 1
                }?.id
                store.dropImportStatus = "“\(first.title)” is already on the calendar"
                TransferStatus.succeed(store.dropImportStatus ?? "Already on the calendar")
                return true
            }
            let imported = store.importDrafts(fresh, calendarID: store.visibleCalendars.first?.id)
            store.dropImportStatus = imported.count == 1
                ? "Imported “\(imported[0].title)”"
                : "Imported \(imported.count) events"
            TransferStatus.succeed(store.dropImportStatus ?? "Imported calendar events")
            return true
        } catch {
            store.dropImportStatus = error.localizedDescription
            TransferStatus.fail("Couldn’t import calendar file", detail: error.localizedDescription)
            NSSound.beep()
            return false
        }
    }

    /// Saves the dropped event into the Documents Files folder.
    static func saveToDocuments(_ pasteboard: NSPasteboard) -> Bool {
        guard let data = pasteboard.data(forType: markerType) else { return false }
        let name = EmulatorROMDrop.fileURLs(from: pasteboard).first?.lastPathComponent ?? "Calendar Event.ics"
        DispatchQueue.main.async {
            guard let folder = OfficeFileLibrary.documentsFolder() ?? chooseFolder() else { return }
            let accessed = folder.startAccessingSecurityScopedResource()
            defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
            let file = availableURL(in: folder, name: name)
            do {
                try data.write(to: file, options: .withoutOverwriting)
                NotificationCenter.default.post(name: .dagoMailOfficeFilesChanged, object: nil)
            } catch {
                let alert = NSAlert()
                alert.messageText = "\(name) could not be saved in \(folder.lastPathComponent)."
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
        return true
    }

    private static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Save Here"
        panel.message = "Choose the Documents Files folder to save this calendar event in"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        OfficeFileLibrary.rememberDocumentsFolder(url)
        return url
    }

    private static func availableURL(in folder: URL, name: String) -> URL {
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(stem) \(number).\(ext)")
            number += 1
        }
        return candidate
    }
}

private struct MessagesCalendarDropTarget: ViewModifier {
    let isEnabled: Bool
    let inset: CGFloat
    let onDrop: (NSPasteboard) -> Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isEnabled {
                    MailMessagesDropCatcher(
                        accepts: MessagesCalendarDrop.isCalendarDrag,
                        types: [MessagesCalendarDrop.markerType],
                        onTargeted: { targeted = $0 },
                        onDrop: onDrop
                    )
                    .padding(.horizontal, inset)
                }
            }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .background(Color.accentColor.opacity(0.1))
                        .padding(.horizontal, inset)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Refuses Messages calendar events dropped where no calendar target is shown,
/// so hidden workspaces underneath cannot take them.
private struct MessagesCalendarDropShield: ViewModifier {
    let isEnabled: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if isEnabled {
                MailMessagesDropCatcher(
                    accepts: MessagesCalendarDrop.isCalendarDrag,
                    types: [MessagesCalendarDrop.markerType],
                    onTargeted: { _ in },
                    onDrop: { _ in false },
                    refuses: true
                )
            }
        }
    }
}

extension View {
    func messagesCalendarDropShield(isEnabled: Bool) -> some View {
        modifier(MessagesCalendarDropShield(isEnabled: isEnabled))
    }

    /// Takes a calendar event dragged out of Messages.
    func messagesCalendarDrop(
        isEnabled: Bool = true,
        inset: CGFloat = 0,
        onDrop: @escaping (NSPasteboard) -> Bool
    ) -> some View {
        modifier(MessagesCalendarDropTarget(isEnabled: isEnabled, inset: inset, onDrop: onDrop))
    }
}
