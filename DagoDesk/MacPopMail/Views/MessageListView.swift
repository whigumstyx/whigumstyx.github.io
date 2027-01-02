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
    var onOpenMessage: (MailMessage) -> Void = { _ in }

    @State private var openSwipeID: UUID?
    /// The one row currently being swiped. Its finger-follow offset lives in the row.
    @State private var liveSwipeID: UUID?
    /// Cached so we don’t re-run conversation grouping on every body access.
    @State private var visibleConversations: [MailConversation] = []
    @State private var threadMembersByLatestID: [UUID: [UUID]] = [:]
    /// Unread messages in the list, so each row's menu doesn't scan every message.
    @State private var unreadIDs: Set<UUID> = []
    /// Conversation keys whose sub-messages are shown in the list.
    @State private var expandedConversationIDs: Set<String> = []

    /// Cheap revision token — do not Equatable-compare full messages (HTML bodies).
    private var messagesFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(folder.id)
        hasher.combine(searchText)
        hasher.combine(messages.count)
        for message in messages {
            hasher.combine(message.id)
            hasher.combine(message.isRead)
            hasher.combine(message.flagColor)
            hasher.combine(message.date.timeIntervalSinceReferenceDate)
            hasher.combine(message.subject)
        }
        return hasher.finalize()
    }

    /// One row per element, so the List only builds the rows on screen.
    private var listRows: [MessageListRow] {
        var rows: [MessageListRow] = []
        rows.reserveCapacity(visibleConversations.count)
        for conversation in visibleConversations {
            let isExpanded = expandedConversationIDs.contains(conversation.id)
            rows.append(MessageListRow(
                message: conversation.latest,
                conversation: conversation,
                isThreadChild: false,
                isThreadExpanded: isExpanded
            ))
            if isExpanded, conversation.count > 1 {
                // Older → newer under the latest header (newest already shown above).
                for child in conversation.messages.dropLast().reversed() {
                    rows.append(MessageListRow(
                        message: child,
                        conversation: conversation,
                        isThreadChild: true,
                        isThreadExpanded: true
                    ))
                }
            }
        }
        return rows
    }

    var body: some View {
        List(selection: $selectedIDs) {
            if visibleConversations.isEmpty {
                ContentUnavailableView(
                    messages.isEmpty ? "No Messages" : "No Results",
                    systemImage: folder.systemImage,
                    description: Text(messages.isEmpty ? emptyCopy : "Try a different search.")
                )
            } else {
                ForEach(Array(listRows.enumerated()), id: \.element.id) { index, row in
                    conversationRow(
                        message: row.message,
                        conversation: row.conversation,
                        isThreadChild: row.isThreadChild,
                        isThreadExpanded: row.isThreadExpanded
                    )
                    // Same soft shadow as the line under the mailbox name and the
                    // divider under the open message header. Kept inside the row
                    // so the list does not clip the shadow.
                    .overlay(alignment: .bottom) {
                        if index < listRows.count - 1 {
                            VStack(spacing: 0) {
                                Rectangle()
                                    .fill(appearance.themeTemplate.hairline.opacity(0.65))
                                    .frame(height: 1)
                                LineShadow()
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        // Title comes from ContentView’s NavigationStack (avoids a second title area).
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .onAppear { rebuildConversations() }
        .onChange(of: folder) { _, _ in
            closeAllSwipes()
            expandedConversationIDs = []
            rebuildConversations()
        }
        .onChange(of: messagesFingerprint) { _, _ in
            rebuildConversations()
        }
        .onChange(of: selectedIDs) { _, newValue in
            store.reconcileFocusedSelection()
            // Only dismiss an open swipe when selection leaves that row — clearing on
            // every selection write made a just-opened swipe snap shut / refuse to reopen.
            if let open = openSwipeID, !newValue.contains(open) {
                openSwipeID = nil
                if liveSwipeID == open {
                    liveSwipeID = nil
                }
            }
        }
        .onDeleteCommand {
            let ids = Array(selectedIDs)
            guard !ids.isEmpty else { return }
            if folder.storageFolder == .trash {
                onDeleteForever(ids)
            } else {
                onMoveToTrash(ids)
            }
        }
    }

    @ViewBuilder
    private func conversationRow(
        message: MailMessage,
        conversation: MailConversation,
        isThreadChild: Bool,
        isThreadExpanded: Bool
    ) -> some View {
        SwipeableMessageRow(
            message: message,
            threadCount: isThreadChild ? 1 : conversation.count,
            threadHasUnread: isThreadChild ? !message.isRead : conversation.hasUnread,
            isThreadExpanded: isThreadExpanded,
            isThreadChild: isThreadChild,
            showUnreadDot: folder.storageFolder == .inbox,
            showComposeActions: folder.storageFolder != .drafts,
            isSelected: selectedIDs.contains(message.id),
            isOpen: openSwipeID == message.id,
            isLive: liveSwipeID == message.id,
            dragPayload: dragPayload(for: message),
            onToggleThread: isThreadChild || conversation.count <= 1
                ? nil
                : {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if expandedConversationIDs.contains(conversation.id) {
                            expandedConversationIDs.remove(conversation.id)
                        } else {
                            expandedConversationIDs.insert(conversation.id)
                        }
                    }
                },
            onLiveSwipe: {
                beginLiveSwipe(for: message.id)
            },
            onOpenChange: { open in
                settleSwipe(for: message.id, open: open)
            },
            onSelectRow: {
                // Rewriting the same selection still republishes the mail store.
                guard selectedIDs != [message.id] else { return }
                selectedIDs = [message.id]
            },
            onOpenMessage: {
                if selectedIDs != [message.id] {
                    selectedIDs = [message.id]
                }
                onOpenMessage(message)
            },
            onDelete: {
                let ids = isThreadChild ? [message.id] : actionIDs(containing: message.id)
                if folder.storageFolder == .trash {
                    onDeleteForever(ids)
                } else {
                    onMoveToTrash(ids)
                }
                closeAllSwipes()
            },
            onReply: {
                onReply(message)
                closeAllSwipes()
            },
            onReplyAll: {
                onReplyAll(message)
                closeAllSwipes()
            },
            onForward: {
                onForward(message)
                closeAllSwipes()
            }
        )
        .tag(message.id)
        .listRowInsets(EdgeInsets(
            top: 1,
            leading: isThreadChild ? 18 : 2,
            bottom: 8,
            trailing: 2
        ))
        .listRowBackground(
            ZStack {
                Color.clear
                SuppressListSelectionHighlight()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        )
        .listRowSeparator(.hidden)
        .contextMenu {
            DeferredMessageMenu { messageContextMenu(for: message) }
        }
    }

    private func closeAllSwipes() {
        openSwipeID = nil
        liveSwipeID = nil
    }

    private func beginLiveSwipe(for id: UUID) {
        if let open = openSwipeID, open != id {
            openSwipeID = nil
        }
        if liveSwipeID != id {
            liveSwipeID = id
        }
    }

    private func settleSwipe(for id: UUID, open: Bool) {
        if liveSwipeID == id {
            liveSwipeID = nil
        }
        if open {
            openSwipeID = id
        } else if openSwipeID == id {
            openSwipeID = nil
        }
    }

    private func dragPayload(for message: MailMessage) -> MailDragPayload {
        if selectedIDs.contains(message.id), selectedIDs.count > 1 {
            return MailDragPayload(messageIDs: expandThreadIDs(Array(selectedIDs)), copyIDs: Array(selectedIDs))
        }
        return MailDragPayload(messageIDs: threadIDs(for: message.id), copyIDs: [message.id])
    }

    private func rebuildConversations() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let source: [MailMessage]
        if query.isEmpty {
            source = messages
        } else {
            let needle = query.lowercased()
            source = messages.filter { message in
                message.from.lowercased().contains(needle)
                    || message.to.lowercased().contains(needle)
                    || message.cc.lowercased().contains(needle)
                    || message.displaySubject.lowercased().contains(needle)
                    || message.preview.lowercased().contains(needle)
            }
        }
        let grouped = MailConversation.group(source)
        visibleConversations = grouped
        var map: [UUID: [UUID]] = [:]
        map.reserveCapacity(grouped.count)
        let validKeys = Set(grouped.map(\.id))
        expandedConversationIDs = expandedConversationIDs.intersection(validKeys)
        for conversation in grouped {
            for messageID in conversation.messageIDs {
                map[messageID] = conversation.messageIDs
            }
        }
        threadMembersByLatestID = map
        unreadIDs = Set(source.lazy.filter { !$0.isRead }.map(\.id))
    }

    /// All messages in the conversation represented by this list row.
    private func threadIDs(for latestID: UUID) -> [UUID] {
        threadMembersByLatestID[latestID] ?? [latestID]
    }

    private func expandThreadIDs(_ ids: [UUID]) -> [UUID] {
        Array(Set(ids.flatMap { threadIDs(for: $0) }))
    }

    /// IDs to act on: whole multi-selection (expanded to threads) when `id` is selected, otherwise the full thread.
    private func actionIDs(containing id: UUID) -> [UUID] {
        if selectedIDs.contains(id), selectedIDs.count > 1 {
            return expandThreadIDs(Array(selectedIDs))
        }
        return threadIDs(for: id)
    }

    @ViewBuilder
    private func messageContextMenu(for message: MailMessage) -> some View {
        let ids = actionIDs(containing: message.id)
        let multi = ids.count > 1

        if folder.storageFolder != .drafts, !multi {
            Button("Reply") { onReply(message) }
            Button("Reply All") { onReplyAll(message) }
            Button("Forward") { onForward(message) }
            Divider()
        }

        if !multi {
            let hasUnread = threadMembersByLatestID[message.id]?.contains { unreadIDs.contains($0) } ?? !message.isRead
            Button {
                for id in actionIDs(containing: message.id) {
                    onToggleRead(id, hasUnread)
                }
            } label: {
                Label(
                    hasUnread ? "Mark as Read" : "Mark as Unread",
                    systemImage: hasUnread ? "envelope.open" : "envelope.badge"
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
                .disabled(!multi && destination.storageFolder == message.folder && destination.scopedAccountID == message.accountID)
            }
        }

        if folder.storageFolder == .inbox {
            blockSenderMenu(for: message)
        }

        Divider()

        if folder.storageFolder == .spam {
            Button(multi ? "Not Spam — Move \(ids.count) to Inbox" : "Not Spam — Move to Inbox") {
                onMove(ids, inboxDestination)
            }
            Button(multi ? "Move \(ids.count) to Trash" : "Move to Trash", role: .destructive) {
                onMoveToTrash(ids)
            }
        } else if folder.storageFolder == .trash {
            Button(multi ? "Delete \(ids.count) Forever" : "Delete Forever", role: .destructive) {
                onDeleteForever(ids)
            }
            Button(multi ? "Move \(ids.count) to Inbox" : "Move to Inbox") {
                onMove(ids, inboxDestination)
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

    @ViewBuilder
    private func blockSenderMenu(for message: MailMessage) -> some View {
        let email = senderEmail(of: message)
        if SavedAddressStore.looksLikeEmail(email) {
            let domain = senderDomain(of: email)
            let blacklist = MailBlacklistStore.shared
            let emailBlocked = blacklist.entries.contains { $0.kind == .email && $0.value == email }
            let domainBlocked = domain.map { host in
                blacklist.entries.contains { entry in
                    entry.kind == .domain && (host == entry.value || host.hasSuffix("." + entry.value))
                }
            } ?? false
            Menu("Block Sender") {
                Button("Block \(email)") {
                    blockSender(message, kind: .email)
                }
                .disabled(emailBlocked)
                if let domain {
                    Button("Block \(domain)") {
                        blockSender(message, kind: .domain)
                    }
                    .disabled(domainBlocked)
                }
            }
        }
    }

    private func senderEmail(of message: MailMessage) -> String {
        SavedAddressStore.normalize(MailAddressParsing.extract(message.from))
    }

    private func senderDomain(of email: String) -> String? {
        guard let at = email.firstIndex(of: "@") else { return nil }
        let domain = String(email[email.index(after: at)...])
        return MailBlacklistStore.looksLikeDomain(domain) ? domain : nil
    }

    /// Adds the sender to Blocked senders, then moves matching Inbox mail to Trash.
    private func blockSender(_ message: MailMessage, kind: BlacklistEntryKind) {
        let email = senderEmail(of: message)
        let raw = kind == .email ? email : (senderDomain(of: email) ?? "")
        guard MailBlacklistStore.shared.add(kind: kind, raw: raw) != nil else { return }
        let ids = store.messages.compactMap { item -> UUID? in
            guard item.folder == .inbox, MailBlacklistStore.shared.isBlocked(from: item.from) else { return nil }
            return item.id
        }
        if !ids.isEmpty {
            onMoveToTrash(ids)
        }
    }

    private var inboxDestination: MailFolder {
        if let accountID = folder.scopedAccountID {
            return .accountMailbox(accountID, .inbox)
        }
        return .inbox
    }

    private var emptyCopy: String {
        switch folder {
        case .inbox: return "Check mail to download messages."
        case .sent: return "Sent messages will appear here."
        case .drafts: return "Saved drafts will appear here."
        case .spam: return "No spam messages."
        case .trash: return "Trash is empty."
        case .custom, .favorite: return "Drop messages here or move them from another folder."
        case .account: return "Check mail to download this account’s messages."
        case .accountBox(_, let box):
            switch MailFolder.systemFolder(named: box) {
            case .sent: return "Sent messages will appear here."
            case .drafts: return "Saved drafts will appear here."
            case .spam: return "No spam messages."
            case .trash: return "Trash is empty."
            default: return "Check mail to download this account’s messages."
            }
        }
    }
}

/// Builds a row's context menu when it opens instead of with every list update.
private struct DeferredMessageMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

private struct MessageListRow: Identifiable {
    let message: MailMessage
    let conversation: MailConversation
    let isThreadChild: Bool
    let isThreadExpanded: Bool

    var id: UUID { message.id }
}

/// Finds the hosting `NSTableView` and turns off its native selection highlight so only
/// our rounded `listRowSelection` chrome is visible behind selected list rows.
struct SuppressListSelectionHighlight: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.isHidden = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let tableView = Self.enclosingTableView(from: nsView) else { return }
            if tableView.selectionHighlightStyle != .none {
                tableView.selectionHighlightStyle = .none
            }
        }
    }

    private static func enclosingTableView(from view: NSView) -> NSTableView? {
        var current: NSView? = view
        while let node = current {
            if let table = node as? NSTableView { return table }
            if let table = node.enclosingScrollView?.documentView as? NSTableView {
                return table
            }
            current = node.superview
        }
        return nil
    }
}

/// Settle open/close with a clearly visible ease in and out.
/// File-level: generic `SwipeableMessageRow` cannot hold static stored properties.
private let swipeRowSettleDuration: TimeInterval = 0.5
private let swipeRowSettleAnimation = Animation.easeInOut(duration: swipeRowSettleDuration)
/// Short smoothing while the fingers are still moving, so the row stays responsive.
private let swipeRowFollowAnimation = Animation.interactiveSpring(response: 0.12, dampingFraction: 0.9, blendDuration: 0.05)

/// Presented position of one sliding row. The list still decides which row is open.
private final class SwipeSlideModel: ObservableObject {
    @Published var presented: CGFloat?
    var target: CGFloat = 0
    var isDragging = false
    var scheduled = false

    func move(to offset: CGFloat, isDragging: Bool) {
        target = offset
        self.isDragging = isDragging
        guard presented != nil else {
            presented = offset
            return
        }
        guard !scheduled else { return }
        scheduled = true
        // macOS List rows drop animations applied during the list's own update,
        // so animate a row-local value on the next run-loop turn.
        nextSwipeTurn { [weak self] in
            guard let self else { return }
            self.scheduled = false
            guard self.presented != self.target else { return }
            let animation = self.isDragging ? swipeRowFollowAnimation : swipeRowSettleAnimation
            withAnimation(animation) {
                self.presented = self.target
            }
        }
    }
}

/// Slides the message lane with a per-row animation, so one row's live
/// drag never cancels another row's ease-in-out close.
private struct SwipeSlideModifier: ViewModifier {
    let offset: CGFloat
    let isDragging: Bool
    @StateObject private var model = SwipeSlideModel()

    func body(content: Content) -> some View {
        content
            .geometryGroup()
            .offset(x: model.presented ?? offset)
            .onAppear {
                if model.presented == nil { model.presented = offset }
            }
            .onChange(of: offset) { _, _ in
                model.move(to: offset, isDragging: isDragging)
            }
            .onChange(of: isDragging) { _, dragging in
                model.isDragging = dragging
            }
    }
}

/// Custom swipe reveal: Reply | Reply All | Forward | Delete.
///
/// Closed rows are a normal full-width message only. Actions stay mounted (opacity) so
/// the swipe monitor isn’t remounted mid-gesture; they only accept hits while revealing.
private struct SwipeableMessageRow: View {
    let message: MailMessage
    var threadCount: Int = 1
    var threadHasUnread: Bool = false
    var isThreadExpanded: Bool = false
    var isThreadChild: Bool = false
    let showUnreadDot: Bool
    let showComposeActions: Bool
    let isSelected: Bool
    let isOpen: Bool
    /// True while this row is the exclusive live swipe (finger-follow).
    let isLive: Bool
    let dragPayload: MailDragPayload
    var onToggleThread: (() -> Void)? = nil
    var onLiveSwipe: () -> Void
    var onOpenChange: (Bool) -> Void
    var onSelectRow: () -> Void
    var onOpenMessage: () -> Void
    var onDelete: () -> Void
    var onReply: () -> Void
    var onReplyAll: () -> Void
    var onForward: () -> Void

    @EnvironmentObject private var appearance: AppearanceSettings
    /// After a swipe settles, keep `.draggable` off briefly so DnD can’t steal the next left-swipe.
    @State private var dragCooldownUntil: Date = .distantPast
    @State private var hovering = false
    /// Keeps the action panel and row backing drawn while the row eases shut.
    @State private var revealHeld = false
    @State private var revealHoldToken = 0
    /// Finger-follow offset, kept here so dragging does not rebuild the whole list.
    @State private var liveOffset: CGFloat = 0

    private var revealWidth: CGFloat {
        if showComposeActions {
            // 4×52pt buttons + 3×6pt gaps + 16pt padding
            return 4 * 52 + 3 * 6 + 16
        }
        return 52 + 16
    }

    private var isDragging: Bool { isLive }

    /// Actions exist in the tree only while this row is revealing/open.
    private var showsActions: Bool {
        isOpen || isDragging || clampedOffset < -1
    }

    private var revealsActions: Bool { showsActions || revealHeld }

    /// When open, the slid message must not eat clicks meant for Reply/Delete.
    private var messageBlocksActions: Bool {
        isOpen || clampedOffset < -(revealWidth * 0.4)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Keep the panel mounted so opening/closing doesn’t remount the swipe monitor.
            swipeActionPanel
                .frame(width: revealWidth)
                .frame(maxHeight: .infinity)
                .opacity(revealsActions ? 1 : 0)
                .allowsHitTesting(showsActions && messageBlocksActions)

            messageLane
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { rowChrome }
                .modifier(SwipeSlideModifier(offset: clampedOffset, isDragging: isDragging))
                .allowsHitTesting(!messageBlocksActions)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        // GeometryReader forces the AppKit swipe monitor to the full row box —
        // without an explicit size it collapses to a thin strip at the top.
        .background {
            GeometryReader { proxy in
                PassThroughSwipeMonitor(
                    revealWidth: revealWidth,
                    // Outer row pad (6) + lane pad (10) + avatar + a little gap before text.
                    dragHandleWidth: 6 + 10 + (isThreadChild ? 32 : 40) + 6,
                    isOpen: isOpen,
                    onChanged: { translation in
                        // Only write once; holding this blocks `.draggable` during the swipe.
                        if dragCooldownUntil != .distantFuture {
                            dragCooldownUntil = .distantFuture
                        }
                        liveOffset = min(0, max(-revealWidth, translation))
                        onLiveSwipe()
                    },
                    onEnded: { translation, predicted in
                        finishSwipe(translation: translation, predicted: predicted)
                        armDragCooldown()
                    },
                    onSwipeBegan: {
                        onSelectRow()
                    },
                    onDismiss: {
                        close()
                    },
                    onCancelled: {
                        close()
                    },
                    onDragOut: { [closed = !isOpen && !isDragging, cooldown = dragCooldownUntil] view, event in
                        // Judge by the state when the press began. A leftward drag carried out
                        // of the list has already started a swipe by the time this runs.
                        guard closed, Date() >= cooldown else { return false }
                        let count = dragPayload.copyIDs.count
                        let title = count > 1 ? "\(count) messages" : message.displaySubject
                        return MailMessagesDrag.begin(from: view, event: event, payload: dragPayload, title: title)
                    },
                    onDoubleClick: {
                        onSelectRow()
                        onOpenMessage()
                    }
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .allowsHitTesting(false)
            }
        }
        .onChange(of: showsActions, initial: true) { _, revealing in
            updateRevealHold(revealing)
        }
        .onChange(of: isOpen) { _, open in
            if !open {
                armDragCooldown()
            }
        }
        .onChange(of: isSelected) { _, selected in
            if !selected && isOpen {
                close()
            }
        }
    }

    private var clampedOffset: CGFloat {
        if isLive {
            return min(0, max(-revealWidth, liveOffset))
        }
        return isOpen ? -revealWidth : 0
    }

    private var canDragMessage: Bool {
        !isOpen && !isDragging && clampedOffset > -1 && Date() >= dragCooldownUntil
    }

    private func updateRevealHold(_ revealing: Bool) {
        guard revealing || revealHeld else { return }
        revealHoldToken += 1
        if revealing {
            revealHeld = true
            return
        }
        let token = revealHoldToken
        DispatchQueue.main.asyncAfter(deadline: .now() + swipeRowSettleDuration + 0.1) {
            if self.revealHoldToken == token {
                self.revealHeld = false
            }
        }
    }

    private func armDragCooldown() {
        let cooldown = swipeRowSettleDuration + 0.15
        dragCooldownUntil = Date().addingTimeInterval(cooldown)
        let deadline = dragCooldownUntil
        DispatchQueue.main.asyncAfter(deadline: .now() + cooldown + 0.01) {
            // Nudge SwiftUI to re-evaluate `canDragMessage` after the cooldown.
            if self.dragCooldownUntil <= deadline {
                self.dragCooldownUntil = .distantPast
            }
        }
    }

    private var messageLane: some View {
        MessageRowContent(
            message: message,
            threadCount: threadCount,
            threadHasUnread: threadHasUnread,
            isThreadExpanded: isThreadExpanded,
            isThreadChild: isThreadChild,
            showUnreadDot: showUnreadDot,
            dragEnabled: canDragMessage,
            onToggleThread: onToggleThread,
            onSelectRow: onSelectRow
        )
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Subject / preview must not start macOS text selection while swiping.
        .textSelection(.disabled)
    }

    /// Mac Mail’s selected-row blue is solid; ease the top so the list shows through a little.
    /// Italian and TRON selections are already translucent, so they keep their current top strength.
    private var selectedRowTopOpacity: Double {
        appearance.themeTemplate == .macMail ? 0.78 : 1
    }

    private var rowChrome: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(revealsActions ? appearance.themeTemplate.listBackground : Color.clear)
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                appearance.themeTemplate.listRowSelection.opacity(selectedRowTopOpacity),
                                appearance.themeTemplate.listRowSelection.opacity(0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else if hovering {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                appearance.mailboxIconColor.opacity(0.16),
                                appearance.mailboxIconColor.opacity(0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        }
    }

    private func finishSwipe(translation: CGFloat, predicted: CGFloat) {
        let current = min(0, max(-revealWidth, translation))
        let projected = min(0, max(-revealWidth, predicted))
        let threshold = revealWidth * 0.32
        let shouldOpen: Bool
        if isOpen {
            // An already-open row closes after the same travel that opens a closed one.
            let closeAt = -revealWidth + threshold
            shouldOpen = !(projected > closeAt || current > closeAt)
        } else {
            shouldOpen = projected < -threshold || current < -threshold
        }
        // Parent owns the offset, so only one row can stay revealed.
        onOpenChange(shouldOpen)
    }

    private var swipeActionPanel: some View {
        HStack(alignment: .center, spacing: showComposeActions ? 6 : 0) {
            if showComposeActions {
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
            }
            circularSwipeAction(
                title: "Delete",
                systemImage: "trash",
                tint: .red,
                action: onDelete
            )
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(appearance.themeTemplate.listBackground)
    }

    private func circularSwipeAction(
        title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            VStack(spacing: 3) {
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
                    .minimumScaleFactor(0.75)
            }
            .frame(width: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
    }

    private func close() {
        onOpenChange(false)
        armDragCooldown()
    }
}

private struct MessageRowContent: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    let message: MailMessage
    var threadCount: Int = 1
    var threadHasUnread: Bool = false
    var isThreadExpanded: Bool = false
    var isThreadChild: Bool = false
    let showUnreadDot: Bool
    let dragEnabled: Bool
    var onToggleThread: (() -> Void)? = nil
    var onSelectRow: () -> Void = {}

    private var avatarEmail: String {
        showsSenderAsHeadline ? message.from : message.to
    }

    private var avatarContact: SavedContact? {
        savedAddresses.contact(forEmail: avatarEmail)
    }

    private var showsUnread: Bool {
        showUnreadDot && (threadHasUnread || !message.isRead)
    }

    private var usesUnreadWeight: Bool {
        threadHasUnread || !message.isRead
    }

    /// Matches SidebarView folder icon tint (accent / themed secondary).
    private var mailboxIconBlue: Color {
        appearance.themeTemplate.tintsMailboxIcons
            ? appearance.secondaryAccent
            : appearance.accentColor
    }

    var body: some View {
        // Apple Mail–style: contact photo/monogram to the left of the message text.
        HStack(alignment: .center, spacing: 10) {
            ZStack(alignment: .topLeading) {
                ContactAvatarView(
                    contact: avatarContact,
                    emailFallback: avatarEmail,
                    size: isThreadChild ? 32 : 40,
                    onTap: onSelectRow
                )
                .environmentObject(savedAddresses)
                if showsUnread {
                    // Same tint as sidebar mailbox / folder SF Symbols; 2× prior 9pt size.
                    Circle()
                        .fill(mailboxIconBlue)
                        .frame(width: isThreadChild ? 14 : 18, height: isThreadChild ? 14 : 18)
                        .offset(x: -2, y: -2)
                        .allowsHitTesting(false)
                        .accessibilityLabel("Unread")
                }
            }
            .frame(width: isThreadChild ? 32 : 40, height: isThreadChild ? 32 : 40)
            .contentShape(Rectangle())
            .help(dragEnabled ? "Drag to move this message, or drop it in Messages to copy it" : "")

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(showsSenderAsHeadline ? message.displayFrom : message.displaySubject)
                        .font(appearance.uiFont.weight(usesUnreadWeight ? .semibold : .regular))
                        .foregroundStyle(senderForeground)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // Sender-headline rows (Inbox and the other sender lists) show the
                    // message's own flag between the name and the date. Collapsed
                    // conversation rows use the latest message; expanded children use theirs.
                    if showsSenderAsHeadline, let flag = message.flagColor {
                        FlagGlyph(
                            color: flag,
                            pointSize: max(10, appearance.uiFontSize - (isThreadChild ? 3 : 2))
                        )
                        .fixedSize()
                        .layoutPriority(2)
                    }
                    Text(message.date.formatted(date: .abbreviated, time: .shortened))
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(.secondary)
                        .layoutPriority(1)
                }
                .allowsHitTesting(false)

                Group {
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
                }
                .allowsHitTesting(false)

                HStack(alignment: .bottom, spacing: 8) {
                    Text(message.preview)
                        .font(appearance.uiFontCaption)
                        .foregroundStyle(previewForeground)
                        .lineLimit(isThreadChild ? 1 : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .allowsHitTesting(false)

                    if threadCount > 1, onToggleThread != nil {
                        threadDisclosureButton
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.disabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.disabled)
    }

    private var threadDisclosureButton: some View {
        Button {
            onToggleThread?()
        } label: {
            HStack(spacing: 4) {
                Text("\(threadCount)")
                    .font(appearance.uiFontCaption.weight(.semibold))
                    .monospacedDigit()
                Image(systemName: isThreadExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 14, height: 14)
                    .background(
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 1)
                    )
            }
            .foregroundStyle(Color.blue)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(isThreadExpanded ? "Collapse conversation" : "Expand conversation")
        .accessibilityLabel("\(threadCount) messages in this conversation")
        .accessibilityHint(isThreadExpanded ? "Collapse" : "Expand to show all messages")
        .accessibilityAddTraits(.isButton)
    }

    private var showsSenderAsHeadline: Bool {
        switch message.folder {
        case .inbox, .spam, .trash, .custom, .favorite, .account, .accountBox:
            return message.folder != .sent && message.folder != .drafts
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
