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

    @State private var openSwipeID: UUID?
    @AppStorage(MailFontKind.chromeKey) private var chromeFontRaw = MailTypeface.system.rawValue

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
                    SwipeableMessageRow(
                        message: message,
                        showUnreadDot: folder == .inbox,
                        showComposeActions: folder != .drafts,
                        isOpen: openSwipeID == message.id,
                        onOpenChange: { open in
                            openSwipeID = open ? message.id : (openSwipeID == message.id ? nil : openSwipeID)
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
                    .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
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
        .font(MailTypeface.stored(chromeFontRaw).font(size: 13))
        .navigationTitle(folder.rawValue)
        .onChange(of: selectedID) { _, _ in
            openSwipeID = nil
        }
        .onChange(of: folder) { _, _ in
            openSwipeID = nil
        }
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

/// Custom swipe reveal: panel is ≤1/3 of the row so ≥2/3 of the message stays visible.
/// Delete on top; smaller Reply / Reply All / Forward stacked underneath.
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

    @State private var offset: CGFloat = 0
    @State private var rowWidth: CGFloat = 320

    /// Keep at least 2/3 of the message visible.
    private var revealWidth: CGFloat {
        min(108, max(84, rowWidth / 3))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            swipeActionPanel
                .frame(width: revealWidth)
                .frame(maxHeight: .infinity)

            MessageRowContent(message: message, showUnreadDot: showUnreadDot)
                .padding(.vertical, 2)
                .padding(.trailing, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background)
                .offset(x: offset)
                .gesture(swipeGesture)
                .onTapGesture {
                    if isOpen {
                        close()
                    }
                }
        }
        .clipped()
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
        VStack(spacing: 6) {
            Button(action: onDelete) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.red))
            }
            .buttonStyle(.plain)
            .help("Delete")

            if showComposeActions {
                smallAction("arrowshape.turn.up.left", color: .blue, help: "Reply", action: onReply)
                smallAction("arrowshape.turn.up.left.2", color: Color(red: 0.62, green: 0.55, blue: 0.95), help: "Reply All", action: onReplyAll)
                smallAction("arrowshape.turn.up.right", color: .cyan, help: "Forward", action: onForward)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
    }

    private func smallAction(_ systemImage: String, color: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Capsule().fill(color))
        }
        .buttonStyle(.plain)
        .help(help)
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
    let message: MailMessage
    let showUnreadDot: Bool
    @AppStorage(MailFontKind.chromeKey) private var chromeFontRaw = MailTypeface.system.rawValue

    private var chrome: MailTypeface { .stored(chromeFontRaw) }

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
                        .font(chrome.font(size: 14, weight: message.isRead ? .regular : .semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(message.date.formatted(date: .numeric, time: .shortened))
                        .font(chrome.font(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(message.displaySubject)
                        .font(chrome.font(size: 13))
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
                    .font(chrome.font(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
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

private struct RowWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 320
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
