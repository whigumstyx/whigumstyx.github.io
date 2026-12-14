import SwiftUI

struct MessageListView: View {
    let folder: MailFolder
    let messages: [MailMessage]
    @Binding var selectedID: UUID?
    var onMove: (UUID, MailFolder) -> Void
    var onMoveToTrash: (UUID) -> Void
    var onMarkSpam: (UUID) -> Void
    var onDeleteForever: (UUID) -> Void
    var onToggleRead: (UUID, Bool) -> Void
    var onToggleFlag: (UUID, Bool) -> Void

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
                        .draggable(MailDragPayload(messageID: message.id)) {
                            Label(message.displaySubject, systemImage: "envelope")
                                .padding(8)
                        }
                        .contextMenu {
                            messageContextMenu(for: message)
                        }
                }
                .onDelete(perform: deleteAtOffsets)
            }
        }
        .navigationTitle(folder.rawValue)
    }

    @ViewBuilder
    private func messageContextMenu(for message: MailMessage) -> some View {
        Button {
            onToggleRead(message.id, !message.isRead)
        } label: {
            Label(
                message.isRead ? "Mark as Unread" : "Mark as Read",
                systemImage: message.isRead ? "envelope.badge" : "envelope.open"
            )
        }

        Button {
            onToggleFlag(message.id, !message.isFlagged)
        } label: {
            Label(
                message.isFlagged ? "Remove Flag" : "Flag",
                systemImage: message.isFlagged ? "flag.slash" : "flag"
            )
        }

        Divider()

        Menu("Move to") {
            ForEach(MailFolder.allCases) { destination in
                Button {
                    onMove(message.id, destination)
                } label: {
                    Label(destination.rawValue, systemImage: destination.systemImage)
                }
                .disabled(destination == message.folder)
            }
        }

        Divider()

        if folder == .spam {
            Button("Not Spam — Move to Inbox") {
                onMove(message.id, .inbox)
            }
            Button("Move to Trash", role: .destructive) {
                onMoveToTrash(message.id)
            }
        } else if folder == .trash {
            Button("Delete Forever", role: .destructive) {
                onDeleteForever(message.id)
            }
            Button("Move to Inbox") {
                onMove(message.id, .inbox)
            }
        } else {
            Button("Mark as Spam") {
                onMarkSpam(message.id)
            }
            Button("Move to Trash", role: .destructive) {
                onMoveToTrash(message.id)
            }
        }
    }

    private func deleteAtOffsets(_ offsets: IndexSet) {
        for index in offsets {
            let message = messages[index]
            if folder == .trash {
                onDeleteForever(message.id)
            } else {
                onMoveToTrash(message.id)
            }
        }
    }

    private var emptyCopy: String {
        switch folder {
        case .inbox: return "Check mail to download messages."
        case .sent: return "Sent messages will appear here."
        case .drafts: return "Saved drafts will appear here."
        case .spam: return "No spam messages."
        case .trash: return "Trash is empty."
        }
    }
}

private struct MessageRow: View {
    let message: MailMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                if message.isFlagged {
                    Image(systemName: "flag.fill")
                        .foregroundStyle(.orange)
                        .font(.caption)
                }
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
        case .inbox, .spam, .trash:
            return message.from.isEmpty ? "(Unknown sender)" : message.from
        }
    }
}
