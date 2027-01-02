import AppKit
import SwiftUI

/// Horizontal attachment strip for the bottom of the message reader / compose window.
struct AttachmentsPanel: View {
    let attachments: [MailAttachment]
    /// When set (compose), chips include a Remove control.
    var onRemove: ((MailAttachment) -> Void)? = nil

    @EnvironmentObject private var calendarStore: CalendarStore
    @State private var importStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                attachments.count == 1 ? "Attachments" : "Attachments (\(attachments.count))",
                systemImage: "paperclip"
            )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if let importStatus {
                Text(importStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .center, spacing: 12) {
                    ForEach(attachments) { attachment in
                        attachmentChip(attachment)
                    }
                }
                .padding(.vertical, 4)
                .frame(minHeight: 64, alignment: .center)
            }
            .frame(minHeight: 72)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 118)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.92))
        .overlay(alignment: .top) {
            Divider()
        }
        .innerLineShadow()
    }

    private func attachmentChip(_ attachment: MailAttachment) -> some View {
        let calendarInvite = CalendarICSImporter.isCalendarAttachment(attachment)
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: iconName(for: attachment))
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(attachment.filename)
                        .font(.callout)
                        .lineLimit(1)
                        .help(attachment.filename)
                    Text(calendarInvite ? "Calendar invite · \(attachment.displaySize)" : attachment.displaySize)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 200, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { open(attachment) }

            if calendarInvite, onRemove == nil {
                Button("Add to Calendar") { importToCalendar(attachment) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .help("Import this invite into DagoDesk Calendar")
            }

            Button("Open") { open(attachment) }
                .buttonStyle(.bordered)
                .controlSize(.regular)

            if onRemove == nil {
                Button("Save…") { save(attachment) }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            } else {
                Button("Remove", role: .destructive) {
                    onRemove?(attachment)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    calendarInvite ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
        .draggable(attachment) {
            Label(attachment.filename, systemImage: iconName(for: attachment))
                .padding(8)
        }
        .help(onRemove == nil ? "Double-click to open. Drag into a compose window to attach" : "Double-click to open")
        .contextMenu {
            if calendarInvite, onRemove == nil {
                Button("Add to Calendar") { importToCalendar(attachment) }
            }
            Button("Open") { open(attachment) }
            if onRemove == nil {
                Button("Save…") { save(attachment) }
            }
        }
    }

    private func iconName(for attachment: MailAttachment) -> String {
        if CalendarICSImporter.isCalendarAttachment(attachment) {
            return "calendar.badge.plus"
        }
        let lower = attachment.mimeType.lowercased()
        if lower.hasPrefix("image/") { return "photo" }
        if lower.hasPrefix("audio/") { return "waveform" }
        if lower.hasPrefix("video/") { return "film" }
        if lower.contains("pdf") { return "doc.richtext" }
        if OfficeFileKind.editor(forAttachment: attachment) == .spreadsheet { return "tablecells" }
        if OfficeFileKind.editor(forAttachment: attachment) == .word { return "doc.text" }
        if lower.contains("zip") || lower.contains("compressed") { return "doc.zipper" }
        return "doc"
    }

    private func importToCalendar(_ attachment: MailAttachment) {
        TransferStatus.beginImport(title: "Importing calendar…", detail: attachment.filename, fraction: nil)
        do {
            let imported = try calendarStore.importCalendarAttachment(attachment)
            let label = imported.count == 1
                ? "Added “\(imported[0].title)” to Calendar"
                : "Added \(imported.count) events to Calendar"
            importStatus = label
            TransferStatus.succeed(label, detail: attachment.filename)
            NotificationCenter.default.post(name: .dagoMailOpenCalendar, object: nil)
        } catch {
            importStatus = error.localizedDescription
            TransferStatus.fail("Couldn’t import calendar file", detail: error.localizedDescription)
            NSSound.beep()
        }
    }

    private func open(_ attachment: MailAttachment) {
        if PDFOpening.open(attachment: attachment) { return }
        if OfficeOpening.open(attachment: attachment) { return }
        guard let url = writeTemporaryFile(attachment) else { return }
        NSWorkspace.shared.open(url)
    }

    private func save(_ attachment: MailAttachment) {
        guard let data = attachment.data else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.filename
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        TransferStatus.beginExport(title: "Exporting attachment…", detail: attachment.filename, fraction: nil)
        do {
            try data.write(to: url, options: .atomic)
            TransferStatus.succeed("Exported \(url.lastPathComponent)")
        } catch {
            TransferStatus.fail("Couldn’t export attachment", detail: error.localizedDescription)
        }
    }

    private func writeTemporaryFile(_ attachment: MailAttachment) -> URL? {
        attachment.temporaryFileURL()
    }
}

struct AttachmentsSheet: View {
    let attachments: [MailAttachment]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Attachments")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()

            Divider().lineShadow()

            if attachments.isEmpty {
                ContentUnavailableView(
                    "No Attachments",
                    systemImage: "paperclip",
                    description: Text("This message has no downloadable attachments.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AttachmentsPanel(attachments: attachments)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(minWidth: 560, minHeight: 260)
    }
}
