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
                        SwipeableMessageRow(
                            message: message,
                            showUnreadDot: folder == .inbox,
                            showComposeActions: folder != .drafts,
                            isOpen: openSwipeID == message.id,
                            onOpenChange: { open in
                                openSwipeID = open ? message.id : (openSwipeID == message.id ? nil : openSwipeID)
                            },
                            onSelect: {
                                selectedID = message.id
                            },
                            onDelete: {
                                if folder == .trash {
                                    onDeleteForever(message.id)
                                } else {
                                    onMoveToTrash(message.id)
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
                        .listRowInsets(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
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
        .onChange(of: selectedID) { _, _ in
            openSwipeID = nil
        }
        .onChange(of: folder) { _, _ in
            openSwipeID = nil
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

/// Custom swipe reveal: compact side-by-side actions; keep ≥ half the row visible.
private struct SwipeableMessageRow: View {
    let message: MailMessage
    let showUnreadDot: Bool
    let showComposeActions: Bool
    let isOpen: Bool
    var onOpenChange: (Bool) -> Void
    var onSelect: () -> Void
    var onDelete: () -> Void
    var onReply: () -> Void
    var onReplyAll: () -> Void
    var onForward: () -> Void

    @State private var offset: CGFloat = 0
    @State private var rowWidth: CGFloat = 320
    @State private var isDragging = false

    private let actionButtonSize: CGFloat = 34
    private let actionSpacing: CGFloat = 4
    private let actionPadding: CGFloat = 8

    /// Cap reveal at half the row so message content stays readable.
    private var revealWidth: CGFloat {
        let buttonCount: CGFloat = showComposeActions ? 4 : 1
        let needed = actionPadding * 2
            + buttonCount * actionButtonSize
            + max(0, buttonCount - 1) * actionSpacing
        let contentWidth = max(1, rowWidth)
        return min(contentWidth * 0.5, max(actionButtonSize + actionPadding * 2, needed))
    }

    private var panelVisible: Bool {
        isOpen || isDragging || offset < -0.5
    }

    var body: some View {
        MessageRowContent(message: message, showUnreadDot: showUnreadDot)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .offset(x: offset)
            .background(alignment: .trailing) {
                swipeActionPanel
                    .frame(width: revealWidth)
                    .opacity(panelVisible ? 1 : 0)
                    .allowsHitTesting(panelVisible)
            }
            .clipped()
            .contentShape(Rectangle())
            // simultaneousGesture keeps List / tap selection working across the full row.
            .simultaneousGesture(swipeGesture)
            .onTapGesture {
                if isOpen {
                    close()
                } else {
                    onSelect()
                }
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
    }

    private var swipeActionPanel: some View {
        HStack(spacing: actionSpacing) {
            if showComposeActions {
                compactAction("arrowshape.turn.up.left", color: .blue, help: "Reply", action: onReply)
                compactAction("arrowshape.turn.up.left.2", color: Color(red: 0.62, green: 0.55, blue: 0.95), help: "Reply All", action: onReplyAll)
                compactAction("arrowshape.turn.up.right", color: .cyan, help: "Forward", action: onForward)
            }
            compactAction("trash.fill", color: .red, help: "Delete", action: onDelete)
        }
        .padding(.horizontal, actionPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func compactAction(_ systemImage: String, color: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: actionButtonSize, height: actionButtonSize)
                .background(Circle().fill(color))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                isDragging = true
                let translation = value.translation.width
                if translation < 0 {
                    offset = max(-revealWidth, translation)
                } else if isOpen {
                    offset = min(0, -revealWidth + translation)
                }
            }
            .onEnded { value in
                isDragging = false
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

    private var isItalian: Bool { appearance.themeTemplate == .italian }

    private var showsSenderAsHeadline: Bool {
        switch message.folder {
        case .inbox, .spam, .trash, .custom: return true
        case .sent, .drafts: return false
        }
    }

    /// Italian inbox-style rows: sender in flag green.
    private var senderForeground: Color {
        if isItalian && showsSenderAsHeadline {
            return AppThemeTemplate.italianGreen
        }
        return .primary
    }

    /// Italian inbox-style rows: preview under subject in flag red.
    private var previewForeground: Color {
        if isItalian && showsSenderAsHeadline {
            return AppThemeTemplate.italianRed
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
