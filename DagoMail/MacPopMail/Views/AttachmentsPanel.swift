import AppKit
import SwiftUI

/// Horizontal attachment strip for the bottom of the message reader.
struct AttachmentsPanel: View {
    let attachments: [MailAttachment]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Attachments", systemImage: "paperclip")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .center, spacing: 10) {
                    ForEach(attachments) { attachment in
                        attachmentChip(attachment)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func attachmentChip(_ attachment: MailAttachment) -> some View {
        HStack(spacing: 8) {
            Image(systemName: iconName(for: attachment.mimeType))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.filename)
                    .font(.caption)
                    .lineLimit(1)
                    .help(attachment.filename)
                Text(attachment.displaySize)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 160, alignment: .leading)

            Button("Open") { open(attachment) }
                .buttonStyle(.bordered)
                .controlSize(.small)

            Button("Save…") { save(attachment) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func iconName(for mime: String) -> String {
        let lower = mime.lowercased()
        if lower.hasPrefix("image/") { return "photo" }
        if lower.hasPrefix("audio/") { return "waveform" }
        if lower.hasPrefix("video/") { return "film" }
        if lower.contains("pdf") { return "doc.richtext" }
        if lower.contains("zip") || lower.contains("compressed") { return "doc.zipper" }
        return "doc"
    }

    private func open(_ attachment: MailAttachment) {
        guard let url = writeTemporaryFile(attachment) else { return }
        NSWorkspace.shared.open(url)
    }

    private func save(_ attachment: MailAttachment) {
        guard let data = attachment.data else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.filename
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func writeTemporaryFile(_ attachment: MailAttachment) -> URL? {
        guard let data = attachment.data else { return nil }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoMailAttachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = attachment.filename.replacingOccurrences(of: "/", with: "_")
        let url = dir.appendingPathComponent("\(attachment.id.uuidString)-\(safeName)")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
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

            Divider()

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
        .frame(minWidth: 520, minHeight: 180)
    }
}
