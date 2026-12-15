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
    var onSetFlag: (UUID, MessageFlagColor?) -> Void
    var onToggleFlag: (UUID) -> Void
    var onReply: (MailMessage) -> Void
    var onReplyAll: (MailMessage) -> Void
    var onForward: (MailMessage) -> Void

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
                    MessageRow(
                        message: message,
                        showUnreadDot: folder == .inbox
                    )
                    .tag(message.id)
                    .draggable(MailDragPayload(messageID: message.id)) {
                        Label(message.displaySubject, systemImage: "envelope")
                            .padding(8)
                    }
                    .contextMenu {
                        messageContextMenu(for: message)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: folder != .drafts) {
                        // Outermost / primary swipe control
                        if folder == .trash {
                            Button(role: .destructive) {
                                onDeleteForever(message.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        } else {
                            Button(role: .destructive) {
                                onMoveToTrash(message.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }

                        if folder != .drafts {
                            Button {
                                onForward(message)
                            } label: {
                                Label("Forward", systemImage: "arrowshape.turn.up.right")
                            }
                            .tint(.teal)

                            Button {
                                onReplyAll(message)
                            } label: {
                                Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                            }
                            .tint(.indigo)

                            Button {
                                onReply(message)
                            } label: {
                                Label("Reply", systemImage: "arrowshape.turn.up.left")
                            }
                            .tint(.blue)
                        }
                    }
                }
            }
        }
        .navigationTitle(folder.rawValue)
    }

    @ViewBuilder
    private func messageContextMenu(for message: MailMessage) -> some View {
        if folder != .drafts {
            Button("Reply") { onReply(message) }
            Button("Reply All") { onReplyAll(message) }
            Button("Forward") { onForward(message) }
            Divider()
        }

        Button {
            onToggleRead(message.id, !message.isRead)
        } label: {
            Label(
                message.isRead ? "Mark as Unread" : "Mark as Read",
                systemImage: message.isRead ? "envelope.badge" : "envelope.open"
            )
        }

        Menu("Flag") {
            FlagMenuContent(
                current: message.flagColor,
                onSet: { onSetFlag(message.id, $0) },
                onToggle: { onToggleFlag(message.id) }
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
    let showUnreadDot: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: 14, height: 18)
                if showUnreadDot && !message.isRead {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 8, height: 8)
                        .padding(.top, 5)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(primaryParty)
                        .font(.headline)
                        .fontWeight(message.isRead ? .regular : .semibold)
                        .lineLimit(1)
                    Spacer()
                    Text(message.date.formatted(date: .numeric, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(message.displaySubject)
                        .font(.subheadline)
                        .foregroundStyle(message.isRead ? .secondary : .primary)
                        .lineLimit(1)
                    if let flag = message.flagColor {
                        Image(systemName: "flag.fill")
                            .foregroundStyle(flag.color)
                            .font(.caption)
                    }
                    Spacer(minLength: 0)
                }

                Text(message.preview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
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
