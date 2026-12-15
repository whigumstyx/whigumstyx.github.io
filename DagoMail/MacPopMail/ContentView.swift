import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService

    @State private var showCompose = false
    @State private var showSettings = false
    @State private var composeMode: ComposeMode = .new
    @AppStorage(MailFontKind.emailKey) private var emailFontRaw = MailTypeface.system.rawValue
    @AppStorage(MailFontKind.chromeKey) private var chromeFontRaw = MailTypeface.system.rawValue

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

    var body: some View {
        HStack(spacing: 0) {
            NavigationSplitView {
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

            GameWeaverGamesRail()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await mailService.checkMail() }
                } label: {
                    Label("Get New Mail", systemImage: "envelope.badge")
                }
                .disabled(mailService.isBusy)
                .help("Get New Mail")

                Button {
                    startSend()
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .help("Write and send a message")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                MailFontPicker(title: "Email Font", selection: $emailFontRaw)
                MailFontPicker(title: "Menu & Folders", selection: $chromeFontRaw)

                Menu("Mailbox") {
                    Button("Get New Mail") {
                        Task { await mailService.checkMail() }
                    }
                    .disabled(mailService.isBusy)
                    Button("Send…") {
                        startSend()
                    }
                    Button("Compose") {
                        startCompose()
                    }
                    Divider()
                    Button("Settings…") {
                        showSettings = true
                    }
                }
                .font(MailTypeface.stored(chromeFontRaw).font(size: 13))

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
                .font(MailTypeface.stored(chromeFontRaw).font(size: 13))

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
                    .disabled(store.selectedMessageID == nil)
                    Button("Mark as Spam") {
                        if let id = store.selectedMessageID { markSpam(id) }
                    }
                    .disabled(store.selectedMessageID == nil || selectedMessage?.folder == .spam)
                }
                .font(MailTypeface.stored(chromeFontRaw).font(size: 13))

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
                    Label("Flag", systemImage: selectedMessage?.isFlagged == true ? "flag.fill" : "flag")
                }
                .disabled(store.selectedMessageID == nil)
                .tint(selectedMessage?.flagColor?.color)

                Button {
                    startCompose()
                } label: {
                    Label("Compose", systemImage: "square.and.pencil")
                }

                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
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
