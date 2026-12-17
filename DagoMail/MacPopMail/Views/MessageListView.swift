import SwiftUI

struct MessageListView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var store: MailStore

    let folder: MailFolder
    let messages: [MailMessage]
    var searchText: String = ""
    @Binding var selectedIDs: Set<UUID>
    var onMove: ([UUID], MailFolder) -> Void
    var onMoveToTrash: ([UUID]) -> Void
    var onMarkSpam: ([UUID]) -> Void
    var onDeleteForever: ([UUID]) -> Void
    var onToggleRead: (UUID, Bool) -> Void
    var onSetFlag: (UUID, MessageFlagColor?) -> Void
    var onToggleFlag: (UUID) -> Void
    var onReply: (MailMessage) -> Void
    var onReplyAll: (MailMessage) -> Void
    var onForward: (MailMessage) -> Void

    private var visibleMessages: [MailMessage] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return messages }
        let needle = query.lowercased()
        return messages.filter { message in
            message.from.lowercased().contains(needle)
                || message.to.lowercased().contains(needle)
                || message.cc.lowercased().contains(needle)
                || message.displaySubject.lowercased().contains(needle)
                || message.preview.lowercased().contains(needle)
        }
    }

    var body: some View {
        List(selection: $selectedIDs) {
            if visibleMessages.isEmpty {
                ContentUnavailableView(
                    messages.isEmpty ? "No Messages" : "No Results",
                    systemImage: folder.systemImage,
                    description: Text(messages.isEmpty ? emptyCopy : "Try a different search.")
                )
            } else {
                ForEach(visibleMessages) { message in
                    MessageRowContent(message: message, showUnreadDot: folder == .inbox)
                        .padding(.vertical, 2)
                        .tag(message.id)
                        .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
                        .listRowBackground(rowBackground(for: message.id))
                        // Swipe left (trailing) reveals Reply / Reply All / Forward / Delete.
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                let ids = actionIDs(containing: message.id)
                                if folder == .trash {
                                    onDeleteForever(ids)
                                } else {
                                    onMoveToTrash(ids)
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)

                            if folder != .drafts {
                                Button {
                                    onForward(message)
                                } label: {
                                    Label("Forward", systemImage: "arrowshape.turn.up.right")
                                }
                                .tint(.cyan)

                                Button {
                                    onReplyAll(message)
                                } label: {
                                    Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                                }
                                .tint(Color(red: 0.62, green: 0.55, blue: 0.95))

                                Button {
                                    onReply(message)
                                } label: {
                                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                                }
                                .tint(.blue)
                            }
                        }
                        .draggable(dragPayload(for: message)) {
                            dragPreview(for: message)
                        }
                        .contextMenu {
                            messageContextMenu(for: message)
                        }
                }
            }
        }
        // Title comes from ContentView’s NavigationStack (avoids a second title area).
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onChange(of: selectedIDs) { _, newValue in
            store.selectedMessageIDs = newValue
            store.reconcileFocusedSelection()
        }
        .onDeleteCommand {
            let ids = Array(selectedIDs)
            guard !ids.isEmpty else { return }
            if folder == .trash {
                onDeleteForever(ids)
            } else {
                onMoveToTrash(ids)
            }
        }
    }

    private func dragPayload(for message: MailMessage) -> MailDragPayload {
        if selectedIDs.contains(message.id), selectedIDs.count > 1 {
            return MailDragPayload(messageIDs: Array(selectedIDs))
        }
        return MailDragPayload(messageID: message.id)
    }

    @ViewBuilder
    private func dragPreview(for message: MailMessage) -> some View {
        let count = selectedIDs.contains(message.id) ? max(1, selectedIDs.count) : 1
        if count > 1 {
            Label("\(count) messages", systemImage: "envelope.fill")
                .padding(8)
        } else {
            Label(message.displaySubject, systemImage: "envelope")
                .padding(8)
        }
    }

    /// IDs to act on: whole multi-selection when `id` is selected, otherwise just `id`.
    private func actionIDs(containing id: UUID) -> [UUID] {
        if selectedIDs.contains(id), selectedIDs.count > 1 {
            return Array(selectedIDs)
        }
        return [id]
    }

    @ViewBuilder
    private func rowBackground(for id: UUID) -> some View {
        if selectedIDs.contains(id) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(appearance.themeTemplate.listRowSelection)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private func messageContextMenu(for message: MailMessage) -> some View {
        let ids = actionIDs(containing: message.id)
        let multi = ids.count > 1

        if folder != .drafts, !multi {
            Button("Reply") { onReply(message) }
            Button("Reply All") { onReplyAll(message) }
            Button("Forward") { onForward(message) }
            Divider()
        }

        if !multi {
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
        }

        Menu(multi ? "Move \(ids.count) to" : "Move to") {
            ForEach(store.allFolders) { destination in
                Button {
                    onMove(ids, destination)
                } label: {
                    Label(store.displayName(for: destination), systemImage: destination.systemImage)
                }
                .disabled(!multi && destination == message.folder)
            }
        }

        Divider()

        if folder == .spam {
            Button(multi ? "Not Spam — Move \(ids.count) to Inbox" : "Not Spam — Move to Inbox") {
                onMove(ids, .inbox)
            }
            Button(multi ? "Move \(ids.count) to Trash" : "Move to Trash", role: .destructive) {
                onMoveToTrash(ids)
            }
        } else if folder == .trash {
            Button(multi ? "Delete \(ids.count) Forever" : "Delete Forever", role: .destructive) {
                onDeleteForever(ids)
            }
            Button(multi ? "Move \(ids.count) to Inbox" : "Move to Inbox") {
                onMove(ids, .inbox)
            }
        } else {
            if !multi {
                Button("Mark as Spam") {
                    onMarkSpam(ids)
                }
            } else {
                Button("Mark \(ids.count) as Spam") {
                    onMarkSpam(ids)
                }
            }
            Button(multi ? "Delete \(ids.count) Messages" : "Delete", role: .destructive) {
                onMoveToTrash(ids)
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
        case .custom: return "Drop messages here or move them from another folder."
        }
    }
}

private struct MessageRowContent: View {
    @EnvironmentObject private var appearance: AppearanceSettings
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

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(showsSenderAsHeadline ? message.displayFrom : message.displaySubject)
                        .font(appearance.uiFont.weight(message.isRead ? .regular : .semibold))
                        .foregroundStyle(senderForeground)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(message.date.formatted(date: .abbreviated, time: .shortened))
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                }

                if showsSenderAsHeadline {
                    Text(message.displaySubject)
                        .font(appearance.uiFont)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else {
                    Text(message.displayFrom)
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(message.preview)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(previewForeground)
                    .lineLimit(2)
            }
        }
        .contentShape(Rectangle())
    }

    private var showsSenderAsHeadline: Bool {
        switch message.folder {
        case .inbox, .spam, .trash, .custom: return true
        case .sent, .drafts: return false
        }
    }

    /// Themed inbox-style rows: Italian green / TRON cyan sender.
    private var senderForeground: Color {
        if showsSenderAsHeadline, let color = appearance.themeTemplate.inboxSenderColor {
            return color
        }
        return .primary
    }

    /// Themed inbox-style rows: Italian red / TRON white preview.
    private var previewForeground: Color {
        if showsSenderAsHeadline, let color = appearance.themeTemplate.inboxPreviewColor {
            return color
        }
        return .secondary
    }
}
