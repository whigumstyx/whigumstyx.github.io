import AppKit
import SwiftUI

/// Lists message attachments and opens them with the system default app.
struct AttachmentsPanel: View {
    let attachments: [MailAttachment]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Attachments", systemImage: "paperclip")
                .font(.headline)

            ForEach(attachments) { attachment in
                HStack(spacing: 10) {
                    Image(systemName: iconName(for: attachment.mimeType))
                        .foregroundStyle(.secondary)
                        .frame(width: 20)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(attachment.filename)
                            .lineLimit(1)
                        Text(attachment.displaySize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Button("Open") {
                        open(attachment)
                    }
                    .buttonStyle(.bordered)

                    Button("Save…") {
                        save(attachment)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                ScrollView {
                    AttachmentsPanel(attachments: attachments)
                        .padding()
                }
            }
        }
        .frame(minWidth: 420, minHeight: 280)
    }
}
