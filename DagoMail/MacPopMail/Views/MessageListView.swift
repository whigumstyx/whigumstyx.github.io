import SwiftUI

struct MessageListView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var store: MailStore

    let folder: MailFolder
    let messages: [MailMessage]
    var searchText: String = ""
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
        VStack(spacing: 0) {
            if folder == .inbox {
                inboxBrandMarks
            }

            List(selection: $selectedID) {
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
                            // Native swipe keeps click-drag free for folder moves.
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    if folder == .trash {
                                        onDeleteForever(message.id)
                                    } else {
                                        onMoveToTrash(message.id)
                                    }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }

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
                            .draggable(MailDragPayload(messageID: message.id)) {
                                Label(message.displaySubject, systemImage: "envelope")
                                    .padding(8)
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
        }
    }

    @ViewBuilder
    private func rowBackground(for id: UUID) -> some View {
        if selectedID == id {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(appearance.themeTemplate.listRowSelection)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
        } else {
            Color.clear
        }
    }

    /// Lab rat mascot + ring mark above the inbox message list.
    private var inboxBrandMarks: some View {
        HStack(alignment: .center, spacing: 12) {
            Image("DagoMailMascot")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 104, height: 120)
                .accessibilityLabel("DagoMail mascot")

            Image("DagoMailRing")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 96, height: 96)
                .accessibilityLabel("DagoMail mark")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .center)
        // Light panel so the dark ring mark stays readable in dark mode.
        .background(Color(red: 0.93, green: 0.93, blue: 0.94))
        .overlay(alignment: .bottom) { Divider() }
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
            ForEach(store.allFolders) { destination in
                Button {
                    onMove(message.id, destination)
                } label: {
                    Label(store.displayName(for: destination), systemImage: destination.systemImage)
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

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(headline)
                        .font(appearance.uiFontHeadline)
                        .fontWeight(message.isRead ? .regular : .semibold)
                        .foregroundStyle(senderForeground)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if message.hasViewableAttachments {
                        Image(systemName: "paperclip")
                            .font(appearance.uiFontCaption)
                            .foregroundStyle(.secondary)
                    }
                    Text(message.date.formatted(date: .numeric, time: .shortened))
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .layoutPriority(1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(subtitle)
                        .font(appearance.uiFont)
                        .foregroundStyle(message.isRead ? .secondary : .primary)
                        .lineLimit(1)
                    if let flag = message.flagColor {
                        FlagGlyph(color: flag, pointSize: max(10, appearance.uiFontSize - 2))
                    }
                    Spacer(minLength: 0)
                }

                Text(message.preview)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(previewForeground)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Primary line: From in Inbox; To in Sent/Drafts; From elsewhere.
    private var headline: String {
        switch message.folder {
        case .inbox, .spam, .trash, .custom:
            return message.displayFrom
        case .sent, .drafts:
            let to = message.displayTo
            return to.isEmpty ? "(No recipient)" : to
        }
    }

    /// Secondary line under the headline (subject).
    private var subtitle: String {
        message.displaySubject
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

    /// Themed inbox-style rows: Italian red / TRON orange preview.
    private var previewForeground: Color {
        if showsSenderAsHeadline, let color = appearance.themeTemplate.inboxPreviewColor {
            return color
        }
        return .secondary
    }
}
