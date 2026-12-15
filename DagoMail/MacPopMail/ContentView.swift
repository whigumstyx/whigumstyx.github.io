import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService
    @EnvironmentObject private var appearance: AppearanceSettings

    @State private var showCompose = false
    @State private var showSettings = false
    @State private var showAttachments = false
    @State private var composeMode: ComposeMode = .new
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var searchText = ""

    private var folder: MailFolder {
        get { store.selectedFolder }
        nonmutating set { store.selectedFolder = newValue }
    }

    private var selectedID: UUID? {
        get { store.selectedMessageID }
        nonmutating set { store.selectedMessageID = newValue }
    }

    private var canReply: Bool {
        guard let message = selectedMessage else { return false }
        return message.folder != .drafts
    }

    private var hasSelection: Bool {
        store.selectedMessageID != nil
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                selection: $store.selectedFolder,
                counts: folderCounts,
                onDropMessage: { id, destination in
                    moveMessage(id, to: destination)
                }
            )
            .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 260)
        } content: {
            MessageListView(
                folder: folder,
                messages: store.messages(in: folder),
                searchText: searchText,
                selectedID: $store.selectedMessageID,
                onMove: { id, destination in
                    _ = moveMessage(id, to: destination)
                },
                onMoveToTrash: { id in
                    trashMessage(id)
                },
                onMarkSpam: { id in
                    markSpam(id)
                },
                onDeleteForever: { id in
                    deleteForever(id)
                },
                onToggleRead: { id, isRead in
                    try? store.markRead(id, isRead: isRead)
                },
                onSetFlag: { id, color in
                    try? mailService.setFlag(id, color: color)
                },
                onToggleFlag: { id in
                    try? mailService.toggleFlag(id)
                },
                onReply: { message in
                    composeMode = .reply(message)
                    showCompose = true
                },
                onReplyAll: { message in
                    composeMode = .replyAll(message)
                    showCompose = true
                },
                onForward: { message in
                    composeMode = .forward(message)
                    showCompose = true
                }
            )
            .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 480)
            .onChange(of: store.selectedFolder) { _, _ in
                store.selectedMessageID = store.messages(in: store.selectedFolder).first?.id
            }
        } detail: {
            MessageDetailView(
                message: selectedMessage,
                onReply: { _ in startReply() },
                onReplyAll: { _ in startReplyAll() },
                onForward: { _ in startForward() },
                onSetFlag: { message, color in
                    try? mailService.setFlag(message.id, color: color)
                },
                onToggleFlag: { message in
                    try? mailService.toggleFlag(message.id)
                },
                onMarkSpam: { message in
                    markSpam(message.id)
                },
                onTrash: { message in
                    trashMessage(message.id)
                },
                onDeleteForever: { message in
                    deleteForever(message.id)
                }
            )
        }
        .safeAreaInset(edge: .trailing, spacing: 0) {
            GameWeaverGamesRail()
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search")
        .toolbar(id: "dagomail.main") {
            // Default set first — macOS Customize Toolbar uses these ids.
            ToolbarItem(id: "sidebar", placement: .navigation) {
                Button {
                    toggleSidebar()
                } label: {
                    Label("Sidebar", systemImage: "sidebar.left")
                }
                .help("Show or hide the mailbox sidebar")
            }

            ToolbarItem(id: "get-mail") {
                Button {
                    Task { await mailService.checkMail() }
                } label: {
                    Label("Get Mail", systemImage: "envelope")
                }
                .disabled(mailService.isBusy)
                .help("Get New Mail")
            }

            ToolbarItem(id: "new-message") {
                Button {
                    startCompose()
                } label: {
                    Label("New Message", systemImage: "square.and.pencil")
                }
                .help("Compose a new message")
            }

            ToolbarItem(id: "send") {
                Button {
                    startSend()
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                }
                .help("Write and send a message")
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "reply-group") {
                ControlGroup {
                    Button {
                        startReply()
                    } label: {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                    }
                    .disabled(!canReply)
                    .help("Reply")

                    Button {
                        startReplyAll()
                    } label: {
                        Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                    }
                    .disabled(!canReply)
                    .help("Reply All")

                    Button {
                        startForward()
                    } label: {
                        Label("Forward", systemImage: "arrowshape.turn.up.right")
                    }
                    .disabled(!canReply)
                    .help("Forward")
                }
            }

            ToolbarItem(id: "reply") {
                Button {
                    startReply()
                } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
                .disabled(!canReply)
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "reply-all") {
                Button {
                    startReplyAll()
                } label: {
                    Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                }
                .disabled(!canReply)
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "forward") {
                Button {
                    startForward()
                } label: {
                    Label("Forward", systemImage: "arrowshape.turn.up.right")
                }
                .disabled(!canReply)
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "delete-junk-group") {
                ControlGroup {
                    Button {
                        if let id = store.selectedMessageID { trashMessage(id) }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(!hasSelection)
                    .help("Move to Trash")

                    Button {
                        if let id = store.selectedMessageID { markSpam(id) }
                    } label: {
                        Label("Junk", systemImage: "xmark.bin")
                    }
                    .disabled(!hasSelection || selectedMessage?.folder == .spam)
                    .help("Mark as Spam")
                }
            }

            ToolbarItem(id: "delete") {
                Button {
                    if let id = store.selectedMessageID { trashMessage(id) }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(!hasSelection)
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "junk") {
                Button {
                    if let id = store.selectedMessageID { markSpam(id) }
                } label: {
                    Label("Junk", systemImage: "xmark.bin")
                }
                .disabled(!hasSelection || selectedMessage?.folder == .spam)
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "read-unread-group") {
                ControlGroup {
                    Button {
                        if let id = store.selectedMessageID {
                            try? store.markRead(id, isRead: false)
                        }
                    } label: {
                        Label("Unread", systemImage: "envelope.badge")
                    }
                    .disabled(!hasSelection || selectedMessage?.isRead == false)
                    .help("Mark as Unread")

                    Button {
                        if let id = store.selectedMessageID {
                            try? store.markRead(id, isRead: true)
                        }
                    } label: {
                        Label("Read", systemImage: "envelope.open")
                    }
                    .disabled(!hasSelection || selectedMessage?.isRead == true)
                    .help("Mark as Read")
                }
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "flag") {
                Menu {
                    FlagMenuContent(
                        current: selectedMessage?.flagColor,
                        onSet: { color in
                            guard let id = store.selectedMessageID else { return }
                            try? mailService.setFlag(id, color: color)
                        },
                        onToggle: {
                            guard let id = store.selectedMessageID else { return }
                            try? mailService.toggleFlag(id)
                        }
                    )
                } label: {
                    if let flag = selectedMessage?.flagColor {
                        Label {
                            Text("Flag")
                        } icon: {
                            Image(nsImage: flag.menuFlagImage)
                        }
                    } else {
                        Label("Flag", systemImage: "flag")
                    }
                }
                .disabled(!hasSelection)
                .help("Flag")
            }

            ToolbarItem(id: "attachments") {
                Button {
                    showAttachments = true
                } label: {
                    Label("Attachments", systemImage: "paperclip")
                }
                .disabled(!(selectedMessage?.hasViewableAttachments ?? false))
                .help("View attachments")
            }

            ToolbarItem(id: "body-font") {
                Menu {
                    Section("Message body font") {
                        ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                            Button {
                                appearance.bodyFontName = name
                            } label: {
                                HStack {
                                    Text(name)
                                    if appearance.bodyFontName == name {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    Section("Body size") {
                        ForEach(AppearanceSettings.bodySizes, id: \.self) { size in
                            Button {
                                appearance.bodyFontSize = size
                            } label: {
                                HStack {
                                    Text("\(Int(size)) pt")
                                    if abs(appearance.bodyFontSize - size) < 0.1 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Label("Body Font", systemImage: "textformat")
                }
                .help("Font for the email body")
            }

            ToolbarItem(id: "ui-font") {
                Menu {
                    Section("Menu & folder font") {
                        ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                            Button {
                                appearance.uiFontName = name
                            } label: {
                                HStack {
                                    Text(name)
                                    if appearance.uiFontName == name {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                    Divider()
                    Section("UI size") {
                        ForEach(AppearanceSettings.uiSizes, id: \.self) { size in
                            Button {
                                appearance.uiFontSize = size
                            } label: {
                                HStack {
                                    Text("\(Int(size)) pt")
                                    if abs(appearance.uiFontSize - size) < 0.1 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Label("UI Font", systemImage: "textformat.size")
                }
                .help("Font for menus, folders, and message list")
            }

            ToolbarItem(id: "font-sizes") {
                ControlGroup {
                    Button {
                        appearance.bumpBodySize(-1)
                    } label: {
                        Label("Smaller", systemImage: "textformat.size.smaller")
                    }
                    .help("Smaller body text")

                    Button {
                        appearance.bumpBodySize(1)
                    } label: {
                        Label("Bigger", systemImage: "textformat.size.larger")
                    }
                    .help("Bigger body text")
                }
            }

            ToolbarItem(id: "move") {
                Menu {
                    ForEach(MailFolder.allCases) { destination in
                        Button {
                            if let id = store.selectedMessageID {
                                _ = moveMessage(id, to: destination)
                            }
                        } label: {
                            Label(destination.rawValue, systemImage: destination.systemImage)
                        }
                        .disabled(!hasSelection || selectedMessage?.folder == destination)
                    }
                } label: {
                    Label("Move", systemImage: "folder")
                }
                .disabled(!hasSelection)
                .help("Move to folder")
            }

            ToolbarItem(id: "move-to") {
                Menu {
                    ForEach(MailFolder.allCases) { destination in
                        Button {
                            if let id = store.selectedMessageID {
                                _ = moveMessage(id, to: destination)
                            }
                        } label: {
                            Label(destination.rawValue, systemImage: destination.systemImage)
                        }
                        .disabled(!hasSelection || selectedMessage?.folder == destination)
                    }
                } label: {
                    Label("Move to…", systemImage: "folder")
                }
                .disabled(!hasSelection)
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "print") {
                Button {
                    printSelectedMessage()
                } label: {
                    Label("Print", systemImage: "printer")
                }
                .disabled(!hasSelection)
                .help("Print")
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "settings") {
                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Settings")
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "mailbox-menu") {
                Menu("Mailbox") {
                    Button("Get New Mail") {
                        Task { await mailService.checkMail() }
                    }
                    .disabled(mailService.isBusy)
                    Button("Send…") { startSend() }
                    Button("Compose") { startCompose() }
                    Divider()
                    Button("Settings…") { showSettings = true }
                }
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "folder-menu") {
                Menu("Folder") {
                    ForEach(MailFolder.allCases) { item in
                        Button {
                            store.selectedFolder = item
                        } label: {
                            HStack {
                                Text(item.rawValue)
                                if store.selectedFolder == item {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "message-menu") {
                Menu("Message") {
                    Button("Send…") { startSend() }
                    Divider()
                    Button("Reply") { startReply() }
                        .disabled(!canReply)
                    Button("Reply All") { startReplyAll() }
                        .disabled(!canReply)
                    Button("Forward") { startForward() }
                        .disabled(!canReply)
                    Divider()
                    Button("Move to Trash", role: .destructive) {
                        if let id = store.selectedMessageID { trashMessage(id) }
                    }
                    .disabled(!hasSelection)
                    Button("Mark as Spam") {
                        if let id = store.selectedMessageID { markSpam(id) }
                    }
                    .disabled(!hasSelection || selectedMessage?.folder == .spam)
                }
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "spacer") {
                Spacer()
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)

            ToolbarItem(id: "flexible-space") {
                Spacer()
            }
            .defaultCustomization(.hidden, options: .alwaysAvailable)
        }
        .toolbarRole(.editor)
        .safeAreaInset(edge: .bottom) {
            statusBar
        }
        .sheet(isPresented: $showCompose) {
            NavigationStack {
                MailComposeView(
                    mode: composeMode,
                    accountEmail: store.account.emailAddress,
                    onSend: { draft in
                        await mailService.send(draft)
                    },
                    onSaveDraft: { draft in
                        try mailService.saveDraft(draft)
                    }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: store.account) { settings, password in
                try store.saveAccount(settings)
                if password.isEmpty {
                    try KeychainStore.deletePassword()
                } else {
                    try KeychainStore.savePassword(password)
                }
            }
        }
        .sheet(isPresented: $showAttachments) {
            AttachmentsSheet(attachments: selectedMessage?.viewableAttachments ?? [])
        }
        .onAppear {
            if store.selectedMessageID == nil {
                store.selectedMessageID = store.messages(in: folder).first?.id
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dagoMailSend)) { _ in
            startSend()
        }
        .onChange(of: store.selectedMessageID) { _, newValue in
            guard let newValue else { return }
            try? store.markRead(newValue, isRead: true)
        }
    }

    private func toggleSidebar() {
        withAnimation {
            if columnVisibility == .detailOnly {
                columnVisibility = .all
            } else {
                columnVisibility = .detailOnly
            }
        }
    }

    private func printSelectedMessage() {
        guard let message = selectedMessage else { return }
        let text = """
        From: \(message.from)
        To: \(message.to)
        Date: \(message.date.formatted())
        Subject: \(message.displaySubject)

        \(message.body.isEmpty ? message.preview : message.body)
        """
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        view.string = text
        let printInfo = NSPrintInfo.shared
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        let op = NSPrintOperation(view: view, printInfo: printInfo)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.run()
    }

    private func startCompose() {
        if folder == .drafts, let selectedMessage {
            composeMode = .draft(selectedMessage)
        } else {
            composeMode = .new
        }
        showCompose = true
    }

    /// Top Send button: open the composer (draft if one is selected, otherwise new).
    private func startSend() {
        if let selectedMessage, selectedMessage.folder == .drafts {
            composeMode = .draft(selectedMessage)
        } else {
            composeMode = .new
        }
        showCompose = true
    }

    private func startReply() {
        guard let message = selectedMessage, canReply else { return }
        composeMode = .reply(message)
        showCompose = true
    }

    private func startReplyAll() {
        guard let message = selectedMessage, canReply else { return }
        composeMode = .replyAll(message)
        showCompose = true
    }

    private func startForward() {
        guard let message = selectedMessage, canReply else { return }
        composeMode = .forward(message)
        showCompose = true
    }

    @discardableResult
    private func moveMessage(_ id: UUID, to destination: MailFolder) -> Bool {
        guard let message = store.messages.first(where: { $0.id == id }) else { return false }
        guard message.folder != destination else { return false }
        do {
            try mailService.move(id, to: destination)
            if selectedID == id {
                store.selectedMessageID = nil
            }
            return true
        } catch {
            mailService.lastError = error.localizedDescription
            return false
        }
    }

    private func trashMessage(_ id: UUID) {
        do {
            try mailService.moveToTrash(id)
            if selectedID == id { store.selectedMessageID = nil }
        } catch {
            mailService.lastError = error.localizedDescription
        }
    }

    private func markSpam(_ id: UUID) {
        do {
            try mailService.markAsSpam(id)
            if selectedID == id { store.selectedMessageID = nil }
        } catch {
            mailService.lastError = error.localizedDescription
        }
    }

    private func deleteForever(_ id: UUID) {
        do {
            try mailService.deleteForever(id)
            if selectedID == id { store.selectedMessageID = nil }
        } catch {
            mailService.lastError = error.localizedDescription
        }
    }

    private var selectedMessage: MailMessage? {
        store.selectedMessage
    }

    private var folderCounts: [MailFolder: Int] {
        Dictionary(uniqueKeysWithValues: MailFolder.allCases.map { folder in
            (folder, store.messages(in: folder).count)
        })
    }

    @ViewBuilder
    private var statusBar: some View {
        if mailService.isBusy || mailService.statusMessage != nil || mailService.lastError != nil {
            HStack(spacing: 10) {
                if mailService.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                if let error = mailService.lastError {
                    Text(error)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else if let status = mailService.statusMessage {
                    Text(status)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}
