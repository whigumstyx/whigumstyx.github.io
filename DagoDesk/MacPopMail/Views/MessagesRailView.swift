import AppKit
import SwiftUI

/// Messages tab in the trailing pop-out: conversation list, thread, and reply.
struct MessagesRailView: View {
    var isRailOpen = true
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @ObservedObject private var store = MessagesStore.shared
    @ObservedObject private var attachmentFolder = MessagesAttachmentFolder.shared
    @AppStorage("dagomail.layout.messagesEditorHeight") private var editorHeightStorage = 0.0
    @State private var pageHeight: CGFloat = 0
    @State private var editorDragStart: CGFloat?
    @State private var createContactChat: MessageChat?
    @State private var addToContactChat: MessageChat?
    @State private var viewingContact: SavedContact?
    @State private var newContactName = ""
    @State private var newContactEmail = ""
    @State private var contactPickerQuery = ""
    @State private var threadQuery = ""

    private var editorMinHeight: CGFloat { store.attachments.isEmpty ? 132 : 176 }

    private var editorMaxHeight: CGFloat {
        let half = pageHeight > 0 ? pageHeight / 2 : 280
        return max(editorMinHeight, half)
    }

    private var editorHeight: CGFloat {
        let stored = CGFloat(editorHeightStorage)
        let preferred = stored.isFinite && stored > 0 ? stored : 196
        return min(editorMaxHeight, max(editorMinHeight, preferred))
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                if let chat = store.selectedChat {
                    threadHeader(chat)
                    Divider().lineShadow()
                    conversationBody
                } else {
                    conversationList
                }
                if let status = store.status, !status.isEmpty {
                    statusBar(status)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .onAppear { pageHeight = geo.size.height }
            .onChange(of: geo.size.height) { _, height in
                pageHeight = height
                if editorHeightStorage > Double(editorMaxHeight) {
                    editorHeightStorage = Double(editorMaxHeight)
                }
            }
            .onChange(of: store.selectedChatID) { _, _ in
                threadQuery = ""
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            attachmentFolder.restore()
            store.refresh()
        }
        .task(id: isRailOpen) {
            guard isRailOpen else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { break }
                if NSApp.isActive { store.poll() }
            }
        }
        .onChange(of: isRailOpen) { _, open in
            if open { store.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if isRailOpen { store.poll() }
        }
        .sheet(item: $createContactChat) { chat in
            createContactSheet(chat)
        }
        .sheet(item: $addToContactChat) { chat in
            addToContactSheet(chat)
        }
        .sheet(item: $viewingContact) { contact in
            ContactCardView(
                email: contact.email,
                initialDisplayName: contact.displayName,
                contactID: contact.id
            )
            .environmentObject(savedAddresses)
        }
    }

    private var conversationBody: some View {
        VStack(spacing: 0) {
            attachmentFolderRow
            Divider().lineShadow()
            threadList
            editorResizeHandle
            MessagesEditorView(store: store, height: editorHeight, acceptsDrops: false)
        }
        .messagesImageDrop(store: store, isEnabled: isRailOpen)
    }

    private var conversationList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Messages")
                    .font(appearance.sidebarTitleFont(.rightRailMessages, weight: .semibold))
                Spacer(minLength: 0)
                Button("Refresh") { store.refresh() }
                    .buttonStyle(.plain)
                    .font(appearance.sidebarListFont(.rightRailMessages))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            attachmentFolderRow
            Divider().lineShadow()

            if store.chats.isEmpty {
                Spacer(minLength: 0)
                Text(store.status == nil ? "Loading Messages…" : "Messages")
                    .font(appearance.sidebarListFont(.rightRailMessages))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(12)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(store.chats) { chat in
                            HStack(alignment: .top, spacing: 8) {
                                conversationAvatar(chat)
                                Button {
                                    store.selectChat(chat.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(alignment: .firstTextBaseline) {
                                            Text(conversationTitle(chat))
                                                .font(appearance.sidebarListFont(.rightRailMessages, weight: .semibold))
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text(chat.date == .distantPast ? "" : chat.date.formatted(date: .omitted, time: .shortened))
                                                .font(appearance.sidebarListFont(.rightRailMessages, delta: -1))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(chat.preview.isEmpty ? " " : chat.preview)
                                            .font(appearance.sidebarListFont(.rightRailMessages, delta: -1))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .sidebarRowHover()
                            .contextMenu {
                                conversationContactMenu(chat)
                            }
                            .messagesChatMailDrop(store: store, chatID: chat.id, isEnabled: isRailOpen)
                            Divider().opacity(0.5)
                        }
                    }
                }
            }
        }
    }

    /// Drag the border above the editor. The editor can grow to half the Messages page.
    private var editorResizeHandle: some View {
        ZStack {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
                .frame(maxWidth: .infinity)
                .lineShadow()
            Color.clear
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        NSCursor.resizeUpDown.push()
                    } else {
                        NSCursor.pop()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if editorDragStart == nil {
                                editorDragStart = editorHeight
                            }
                            let start = editorDragStart ?? editorHeight
                            let next = min(editorMaxHeight, max(editorMinHeight, start - value.translation.height))
                            editorHeightStorage = Double(next)
                        }
                        .onEnded { _ in
                            editorDragStart = nil
                        }
                )
                .help("Drag to resize the Messages editor")
        }
        .frame(height: 8)
        .frame(maxWidth: .infinity)
        .zIndex(1)
    }

    private func threadHeader(_ chat: MessageChat) -> some View {
        HStack(spacing: 6) {
            Button {
                store.selectChat(nil)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: 36, height: 36)
                    .background(appearance.mailboxIconColor, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Back to conversations")
            .accessibilityLabel("Back to conversations")

            let contact = contact(for: chat)
            ContactAvatarView(
                contact: contact,
                emailFallback: contact?.email ?? "",
                size: 36,
                showsContactMenu: false,
                allowsPhotoDrop: false
            )
            .environmentObject(savedAddresses)
            .allowsHitTesting(false)
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .contextMenu {
                        threadContactMenu(chat)
                    }
                    .help("Right-click for contact information")
            }

            Text(conversationTitle(chat))
                .font(appearance.sidebarTitleFont(.rightRailMessages, weight: .semibold))
                .lineLimit(1)
                .contentShape(Rectangle())
                .contextMenu {
                    threadContactMenu(chat)
                }
                .help("Right-click for contact information")
                .layoutPriority(1)
            threadSearchField
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }

    private var threadSearchField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: max(10, appearance.sidebarFonts(.rightRailMessages).listSize - 2), weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Search", text: $threadQuery)
                .textFieldStyle(.plain)
                .font(appearance.sidebarListFont(.rightRailMessages))
            SearchClearButton(text: $threadQuery)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.08))
        )
        .frame(maxWidth: .infinity)
        .help("Search this conversation")
    }

    private var attachmentFolderRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: max(12, appearance.sidebarFonts(.rightRailMessages).listSize - 1)))
                .foregroundStyle(appearance.mailboxIconColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Attachments folder")
                    .font(appearance.sidebarListFont(.rightRailMessages, delta: -2))
                    .foregroundStyle(.secondary)
                Text(attachmentFolder.folderName)
                    .font(appearance.sidebarListFont(.rightRailMessages))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(attachmentFolder.folderPath.isEmpty ? "Choose where conversation attachments are saved" : attachmentFolder.folderPath)
            }
            Spacer(minLength: 0)
            Button("Folder…") {
                attachmentFolder.chooseFolder()
            }
            .buttonStyle(.plain)
            .font(appearance.sidebarListFont(.rightRailMessages))
            .help("Choose the folder where conversation attachments are saved")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var visibleBubbles: [MessageBubble] {
        let needle = threadQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return store.bubbles }
        return store.bubbles.filter { bubble in
            bubble.text.localizedCaseInsensitiveContains(needle)
                || bubble.files.contains { $0.name.localizedCaseInsensitiveContains(needle) }
                || bubble.events.contains { $0.title.localizedCaseInsensitiveContains(needle) }
        }
    }

    private var threadList: some View {
        let bubbles = visibleBubbles
        return ScrollView {
            // Every bubble is laid out up front. The thread holds at most 150, and a lazy stack
            // could stay blank after it was scrolled to the bottom.
            VStack(alignment: .leading, spacing: 14) {
                if bubbles.isEmpty {
                    emptyThreadNote
                }
                ForEach(bubbles) { bubble in
                    bubbleRow(bubble)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                MessagesThreadScroller(
                    chatID: store.selectedChatID,
                    latestID: store.bubbles.last?.id,
                    isSearching: !threadQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    isRailOpen: isRailOpen
                )
            }
        }
        .defaultScrollAnchor(.bottom)
        .id(store.selectedChatID)
    }

    @ViewBuilder
    private var emptyThreadNote: some View {
        let searching = !threadQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if searching || store.isLoadingThread {
            Text(searching ? "No matching messages." : "Loading conversation…")
                .font(appearance.sidebarListFont(.rightRailMessages))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 16)
        }
    }

    private static let bubbleAvatarSize: CGFloat = 28

    /// The message, with its avatar and time on their own line underneath.
    private func bubbleRow(_ bubble: MessageBubble) -> some View {
        let avatarContact: SavedContact? = bubble.isFromMe ? nil : contact(for: bubble)
        return VStack(alignment: bubble.isFromMe ? .trailing : .leading, spacing: 10) {
            if !bubble.text.isEmpty || !bubble.images.isEmpty || !bubble.files.isEmpty || !bubble.events.isEmpty {
                bubbleLine(bubble, hasAvatar: avatarContact != nil)
            }
            bubbleFooter(bubble, contact: avatarContact)
        }
        .frame(maxWidth: .infinity, alignment: bubble.isFromMe ? .trailing : .leading)
    }

    private func bubbleLine(_ bubble: MessageBubble, hasAvatar: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            if bubble.isFromMe {
                Spacer(minLength: 24)
            } else if hasAvatar {
                Color.clear.frame(width: Self.bubbleAvatarSize, height: 0)
            }
            bubbleContent(bubble)
            if !bubble.isFromMe { Spacer(minLength: 24) }
        }
    }

    private func bubbleFooter(_ bubble: MessageBubble, contact: SavedContact?) -> some View {
        HStack(alignment: .center, spacing: 6) {
            if let contact {
                ContactAvatarView(
                    contact: contact,
                    emailFallback: contact.email,
                    size: Self.bubbleAvatarSize,
                    showsContactMenu: true,
                    allowsPhotoDrop: false
                )
                .environmentObject(savedAddresses)
            }
            Text(bubble.date.formatted(date: .omitted, time: .shortened))
                .font(appearance.sidebarListFont(.rightRailMessages, delta: -2))
                .foregroundStyle(.secondary)
        }
    }

    private func bubbleContent(_ bubble: MessageBubble) -> some View {
        VStack(alignment: bubble.isFromMe ? .trailing : .leading, spacing: 2) {
            if !bubble.text.isEmpty {
                Text(bubble.text)
                    .font(appearance.sidebarListFont(.rightRailMessages))
                    .foregroundStyle(bubble.isFromMe ? Color.white : Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(bubble.isFromMe ? Color.accentColor : Color.primary.opacity(0.08))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contextMenu {
                        Button("Edit and Resend") {
                            store.editAndResend(bubble)
                        }
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(bubble.text, forType: .string)
                        }
                    }
            }
            if !bubble.images.isEmpty {
                MessageImageBoard(bubbleID: bubble.id, images: bubble.images)
            }
            ForEach(bubble.events) { event in
                MessagesCalendarEventCard(event: event)
            }
            ForEach(bubble.files) { file in
                MessagesFileChip(file: file, isFromMe: bubble.isFromMe)
            }
        }
    }
}

/// Shows the newest message when a conversation opens and keeps it in view while the layout settles.
private struct MessagesThreadScroller: NSViewRepresentable {
    var chatID: Int64?
    var latestID: Int64?
    var isSearching: Bool
    var isRailOpen: Bool

    func makeNSView(context: Context) -> MessagesThreadScrollerView {
        let view = MessagesThreadScrollerView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MessagesThreadScrollerView, context: Context) {
        let opened = view.chatID != chatID || (!view.isRailOpen && isRailOpen) || (view.isSearching && !isSearching)
        let newMessage = view.latestID != latestID && latestID != nil
        view.chatID = chatID
        view.latestID = latestID
        view.isSearching = isSearching
        view.isRailOpen = isRailOpen
        if opened || newMessage {
            view.pinToBottom()
        }
    }
}

private final class MessagesThreadScrollerView: NSView {
    var chatID: Int64?
    var latestID: Int64?
    var isSearching = false
    var isRailOpen = true

    private weak var observed: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    private var followsBottom = true
    private var settlingUntil: TimeInterval = 0

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObserving()
        guard window != nil else { return }
        observe()
        pinToBottom()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func stopObserving() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        observed = nil
    }

    private func observe() {
        guard observed == nil, let scroll = enclosingScrollView, let document = scroll.documentView else { return }
        observed = scroll
        let center = NotificationCenter.default
        document.postsFrameChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.layoutChanged() }
        })
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.layoutChanged() }
        })
        observers.append(center.addObserver(forName: NSScrollView.didLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
            self?.userScrolled()
        })
        observers.append(center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
            self?.settlingUntil = 0
        })
    }

    func pinToBottom() {
        guard !isSearching else { return }
        followsBottom = true
        settlingUntil = ProcessInfo.processInfo.systemUptime + 0.8
        DispatchQueue.main.async { [weak self] in
            self?.observe()
            self?.layoutChanged()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.layoutChanged() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.layoutChanged() }
    }

    private func userScrolled() {
        settlingUntil = 0
        followsBottom = distanceFromBottom() < 40
    }

    private func layoutChanged() {
        guard !isSearching, followsBottom else { return }
        guard ProcessInfo.processInfo.systemUptime < settlingUntil || distanceFromBottom() < 400 else { return }
        scrollToBottom()
    }

    private func bottomOrigin(_ scroll: NSScrollView, _ document: NSView) -> CGFloat {
        let clip = scroll.contentView.bounds.height
        let height = document.frame.height
        return document.isFlipped ? max(0, height - clip) : 0
    }

    private func distanceFromBottom() -> CGFloat {
        guard let scroll = enclosingScrollView, let document = scroll.documentView else { return 0 }
        return abs(scroll.contentView.bounds.origin.y - bottomOrigin(scroll, document))
    }

    private func scrollToBottom() {
        guard let scroll = enclosingScrollView, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let y = bottomOrigin(scroll, document)
        guard abs(clip.bounds.origin.y - y) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        scroll.reflectScrolledClipView(clip)
    }
}

/// Images in one Messages bubble. Drag a picture out as a file, or select it to move, resize, or rotate it.
private struct MessageImageBoard: View {
    let bubbleID: Int64
    let images: [PlacedImageItem]
    @ObservedObject private var store = MessagesStore.shared
    @State private var selectedID: UUID?

    var body: some View {
        let width = max(images.map { $0.x + $0.width }.max() ?? 180, 180)
        let height = max(images.map { $0.y + $0.height }.max() ?? 120, 80) + 24
        PlacedImageBoard(
            images: Binding(
                get: { store.bubbles.first(where: { $0.id == bubbleID })?.images ?? images },
                set: { next in
                    store.replaceBubbleImages(bubbleID: bubbleID, images: next)
                }
            ),
            selectedID: $selectedID,
            isFileExportable: true
        )
        .frame(width: width, height: height, alignment: .topLeading)
        .onAppear { MessageImageDeleteMonitor.install() }
        .onChange(of: selectedID) { _, id in
            MessageImageDeleteMonitor.selectedID = id
            MessageImageDeleteMonitor.deleteSelected = {
                guard let id else { return }
                var next = store.bubbles.first(where: { $0.id == bubbleID })?.images ?? images
                next.removeAll { $0.id == id }
                store.replaceBubbleImages(bubbleID: bubbleID, images: next)
                selectedID = nil
            }
        }
    }
}

/// Delete or Forward Delete removes the selected Messages image, unless the reply editor has the keyboard.
@MainActor
private enum MessageImageDeleteMonitor {
    static var selectedID: UUID?
    static var deleteSelected: (() -> Void)?
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 51 || event.keyCode == 117, !event.isARepeat else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            guard flags.isEmpty, NSApp.modalWindow == nil, selectedID != nil else { return event }
            if textInputHasFocus() || PhotoEditor.owns(event.window) { return event }
            deleteSelected?()
            selectedID = nil
            return nil
        }
    }

    private static func textInputHasFocus() -> Bool {
        var responder: NSResponder? = NSApp.keyWindow?.firstResponder
        while let current = responder {
            if current is NSTextView || current is NSTextField { return true }
            responder = current.nextResponder
        }
        return false
    }
}

extension MessagesRailView {
    /// Contact photo when the conversation matches a contact. Otherwise the default avatar.
    private func conversationAvatar(_ chat: MessageChat) -> some View {
        let contact = contact(for: chat)
        return ContactAvatarView(
            contact: contact,
            emailFallback: contact?.email ?? "",
            size: 36,
            showsContactMenu: contact != nil,
            allowsPhotoDrop: false,
            onTap: { store.selectChat(chat.id) }
        )
        .environmentObject(savedAddresses)
    }

    private func contact(for chat: MessageChat) -> SavedContact? {
        if let match = savedAddresses.contact(forHandle: chat.handle) {
            return match
        }
        return savedAddresses.contact(forHandle: chat.title)
    }

    /// Phone number or email this conversation can be saved as. Group chats have none.
    private func contactHandle(for chat: MessageChat) -> String? {
        if let handle = SavedAddressStore.contactHandle(from: chat.handle) {
            return handle
        }
        return SavedAddressStore.contactHandle(from: chat.title)
    }

    @ViewBuilder
    private func conversationContactMenu(_ chat: MessageChat) -> some View {
        if let handle = contactHandle(for: chat) {
            if contact(for: chat) == nil {
                Button("Create New Contact…") {
                    newContactName = ""
                    newContactEmail = handle.contains("@") ? handle : ""
                    createContactChat = chat
                }
                Button("Add to Contact…") {
                    contactPickerQuery = ""
                    addToContactChat = chat
                }
            } else if let contact = contact(for: chat) {
                Button("View Contact Card") {
                    viewingContact = contact
                }
            }
        }
    }

    /// Right-click menu for the avatar and name at the top of a conversation.
    @ViewBuilder
    private func threadContactMenu(_ chat: MessageChat) -> some View {
        if let contact = contact(for: chat) {
            Button("Go to Contact Information") {
                savedAddresses.revealInAddressBook(contact.id)
            }
        } else if contactHandle(for: chat) != nil {
            conversationContactMenu(chat)
        } else {
            Button("No Contact Information") {}
                .disabled(true)
        }
    }

    private func createContactSheet(_ chat: MessageChat) -> some View {
        let handle = contactHandle(for: chat) ?? chat.handle
        return VStack(alignment: .leading, spacing: 14) {
            Text("New Contact")
                .font(.headline)
            Text(handle)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            TextField("Name", text: $newContactName)
                .textFieldStyle(.roundedBorder)
            if !handle.contains("@") {
                TextField("Email (optional)", text: $newContactEmail)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer(minLength: 0)
                Button("Cancel") { createContactChat = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    _ = savedAddresses.addContact(
                        fromHandle: handle,
                        displayName: newContactName,
                        email: newContactEmail
                    )
                    createContactChat = nil
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    private func addToContactSheet(_ chat: MessageChat) -> some View {
        let handle = contactHandle(for: chat) ?? chat.handle
        let needle = contactPickerQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let choices = savedAddresses.contacts
            .filter { needle.isEmpty || $0.searchableBlob.contains(needle) || $0.rosterName.lowercased().contains(needle) }
            .sorted { $0.rosterName.localizedCaseInsensitiveCompare($1.rosterName) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Add to Contact")
                .font(.headline)
            Text(handle)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            TextField("Search contacts", text: $contactPickerQuery)
                .textFieldStyle(.roundedBorder)
                .searchClearButton($contactPickerQuery)
            if choices.isEmpty {
                Text(savedAddresses.contacts.isEmpty ? "No contacts yet." : "No matching contacts.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(choices) { contact in
                            Button {
                                _ = savedAddresses.addHandle(handle, toContactID: contact.id)
                                addToContactChat = nil
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(contact.rosterName)
                                        .font(.body.weight(.semibold))
                                    if !contact.email.isEmpty, contact.email != contact.rosterName {
                                        Text(contact.email)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else if contact.email.isEmpty, !contact.primaryPhoneNumber.isEmpty,
                                              contact.primaryPhoneNumber != contact.rosterName {
                                        Text(contact.primaryPhoneNumber)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().opacity(0.4)
                        }
                    }
                }
                .frame(minHeight: 180, maxHeight: 280)
            }
            HStack {
                Spacer(minLength: 0)
                Button("Cancel") { addToContactChat = nil }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    /// Contact name when this conversation is connected to the address book. Otherwise the Messages title.
    private func conversationTitle(_ chat: MessageChat) -> String {
        if let name = contactName(forHandle: chat.handle) {
            return name
        }
        if let name = contactName(forHandle: chat.title) {
            return name
        }
        let replaced = chat.title
            .split(separator: ",")
            .map { part -> String in
                let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
                return contactName(forHandle: piece) ?? piece
            }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        return replaced.isEmpty ? chat.title : replaced
    }

    private func contactName(forHandle raw: String) -> String? {
        guard let contact = savedAddresses.contact(forHandle: raw) else { return nil }
        let name = contact.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let company = contact.company.trimmingCharacters(in: .whitespacesAndNewlines)
        return company.isEmpty ? nil : company
    }

    /// Address-book match for an incoming text. Unknown senders stay without an avatar.
    private func contact(for bubble: MessageBubble) -> SavedContact? {
        let sender = bubble.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = savedAddresses.contact(forHandle: sender) {
            return match
        }
        guard sender.isEmpty, let handle = store.selectedChat?.handle else { return nil }
        return savedAddresses.contact(forHandle: handle)
    }

    private func statusBar(_ status: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(status)
                .font(appearance.sidebarListFont(.rightRailMessages))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.needsMessagesFolderAccess {
                Button("Choose Messages History…") {
                    store.chooseMessagesHistory()
                }
                .font(appearance.sidebarListFont(.rightRailMessages))
            }
            if store.needsPrivacyAccess {
                Button("Open Privacy Settings") {
                    store.openPrivacySettings()
                }
                .font(appearance.sidebarListFont(.rightRailMessages))
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
