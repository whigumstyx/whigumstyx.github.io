import SwiftUI

struct MessageListView: View {
    let folder: MailFolder
    let messages: [MailMessage]
    @Binding var selectedID: UUID?

    var body: some View {
        List(selection: $selectedID) {
            if messages.isEmpty {
                ContentUnavailableView(
                    "No Messages",
                    systemImage: folder.systemImage,
                    description: Text(emptyCopy)
                )
            } else {
                ForEach(messages) { message in
                    MessageRow(message: message)
                        .tag(message.id)
                }
            }
        }
        .navigationTitle(folder.rawValue)
    }

    private var emptyCopy: String {
        switch folder {
        case .inbox: return "Check mail to download from your POP3 server."
        case .sent: return "Sent messages will appear here."
        case .drafts: return "Saved drafts will appear here."
        case .trash: return "Trash is empty."
        }
    }
}

private struct MessageRow: View {
    let message: MailMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(primaryParty)
                    .font(.headline)
                    .fontWeight(message.isRead ? .regular : .semibold)
                    .lineLimit(1)
                Spacer()
                Text(message.date, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(message.displaySubject)
                .font(.subheadline)
                .foregroundStyle(message.isRead ? .secondary : .primary)
                .lineLimit(1)
            Text(message.preview)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }

    private var primaryParty: String {
        switch message.folder {
        case .sent, .drafts:
            return message.to.isEmpty ? "(No recipient)" : message.to
        case .inbox, .trash:
            return message.from.isEmpty ? "(Unknown sender)" : message.from
        }
    }
}
