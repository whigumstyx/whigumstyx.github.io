import AppKit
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

    @State private var openSwipeID: UUID?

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
                    SwipeableMessageRow(
                        message: message,
                        showUnreadDot: folder == .inbox,
                        showComposeActions: folder != .drafts,
                        isOpen: openSwipeID == message.id,
                        onOpenChange: { open in
                            openSwipeID = open ? message.id : (openSwipeID == message.id ? nil : openSwipeID)
                        },
                        onDelete: {
                            let ids = actionIDs(containing: message.id)
                            if folder == .trash {
                                onDeleteForever(ids)
                            } else {
                                onMoveToTrash(ids)
                            }
                            openSwipeID = nil
                        },
                        onReply: {
                            onReply(message)
                            openSwipeID = nil
                        },
                        onReplyAll: {
                            onReplyAll(message)
                            openSwipeID = nil
                        },
                        onForward: {
                            onForward(message)
                            openSwipeID = nil
                        }
                    )
                    .tag(message.id)
                    .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
                    .listRowBackground(rowBackground(for: message.id))
                    .listRowSeparatorTint(appearance.themeTemplate.hairline.opacity(0.65))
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
            openSwipeID = nil
        }
        .onChange(of: folder) { _, _ in
            openSwipeID = nil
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
            // Full-bleed fill — no inset padding (that made selected rows look like a
            // blue frame around a shifted dark content card).
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(appearance.themeTemplate.listRowSelection)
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

            Menu {
                FlagMenuContent(
                    current: message.flagColor,
                    onSet: { onSetFlag(message.id, $0) },
                    onToggle: { onToggleFlag(message.id) }
                )
            } label: {
                Label("Flag", systemImage: "flag")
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

/// Custom swipe reveal: Reply | Reply All | Forward | Delete in one row.
private struct SwipeableMessageRow: View {
    let message: MailMessage
    let showUnreadDot: Bool
    let showComposeActions: Bool
    let isOpen: Bool
    var onOpenChange: (Bool) -> Void
    var onDelete: () -> Void
    var onReply: () -> Void
    var onReplyAll: () -> Void
    var onForward: () -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var offset: CGFloat = 0
    @State private var rowWidth: CGFloat = 320

    private var revealWidth: CGFloat {
        // Reply | Reply All | Forward | Delete — keep ≤ ~half the row.
        let columns: CGFloat = showComposeActions ? 4 : 1
        return min(max(rowWidth * 0.55, 160), columns * 56 + 20)
    }

    var body: some View {
        // Layout width comes only from the message row. Actions sit in the trailing
        // background so they never push avatar/text sideways when a row is selected.
        MessageRowContent(message: message, showUnreadDot: showUnreadDot)
            .padding(.vertical, 2)
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // Opaque cover only while swiping, so List selection can paint evenly at rest.
                if offset != 0 || isOpen {
                    appearance.themeTemplate.listBackground
                }
            }
            .offset(x: offset)
            .background(alignment: .trailing) {
                swipeActionPanel
                    .frame(width: revealWidth)
                    .frame(maxHeight: .infinity)
                    .opacity(offset < 0 || isOpen ? 1 : 0)
                    .allowsHitTesting(isOpen)
            }
            .clipped()
            .contentShape(Rectangle())
            .gesture(swipeGesture)
            .onTapGesture {
                if isOpen { close() }
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: RowWidthKey.self, value: geo.size.width)
                }
            )
            .onPreferenceChange(RowWidthKey.self) { rowWidth = $0 }
            .onChange(of: isOpen) { _, open in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    offset = open ? -revealWidth : 0
                }
            }
            .onChange(of: revealWidth) { _, width in
                if isOpen {
                    offset = -width
                }
            }
    }

    private var swipeActionPanel: some View {
        Group {
            if showComposeActions {
                HStack(alignment: .center, spacing: 4) {
                    circularSwipeAction(
                        title: "Reply",
                        systemImage: "arrowshape.turn.up.left",
                        tint: .primary,
                        action: onReply
                    )
                    circularSwipeAction(
                        title: "Reply All",
                        systemImage: "arrowshape.turn.up.left.2",
                        tint: .primary,
                        action: onReplyAll
                    )
                    circularSwipeAction(
                        title: "Forward",
                        systemImage: "arrowshape.turn.up.right",
                        tint: .primary,
                        action: onForward
                    )
                    circularSwipeAction(
                        title: "Delete",
                        systemImage: "trash",
                        tint: .red,
                        action: onDelete
                    )
                }
            } else {
                circularSwipeAction(
                    title: "Delete",
                    systemImage: "trash",
                    tint: .red,
                    action: onDelete
                )
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(appearance.themeTemplate.listBackground.opacity(0.95))
    }

    private func circularSwipeAction(
        title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .overlay(
                        Circle()
                            .strokeBorder(tint.opacity(0.85), lineWidth: 1.25)
                    )
                Text(title)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let translation = value.translation.width
                if translation < 0 {
                    offset = max(-revealWidth, translation)
                } else if isOpen {
                    offset = min(0, -revealWidth + translation)
                }
            }
            .onEnded { value in
                let shouldOpen = value.translation.width < -(revealWidth * 0.35)
                    || value.predictedEndTranslation.width < -(revealWidth * 0.5)
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    if shouldOpen {
                        offset = -revealWidth
                        onOpenChange(true)
                    } else {
                        offset = 0
                        onOpenChange(false)
                    }
                }
            }
    }

    private func close() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            offset = 0
            onOpenChange(false)
        }
    }
}

private struct MessageRowContent: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    let message: MailMessage
    let showUnreadDot: Bool

    private var avatarEmail: String {
        showsSenderAsHeadline ? message.from : message.to
    }

    private var avatarContact: SavedContact? {
        savedAddresses.contact(forEmail: avatarEmail)
    }

    var body: some View {
        // Apple Mail–style: contact photo/monogram to the left of the message text.
        HStack(alignment: .center, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                ContactAvatarView(
                    contact: avatarContact,
                    emailFallback: avatarEmail,
                    size: 40
                )
                .environmentObject(savedAddresses)
                if showUnreadDot && !message.isRead {
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(Color(nsColor: .textBackgroundColor), lineWidth: 1.5))
                        .offset(x: 2, y: -2)
                }
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(showsSenderAsHeadline ? message.displayFrom : message.displaySubject)
                        .font(appearance.uiFont.weight(message.isRead ? .regular : .semibold))
                        .foregroundStyle(senderForeground)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(message.date.formatted(date: .abbreviated, time: .shortened))
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

private struct RowWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 320
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
