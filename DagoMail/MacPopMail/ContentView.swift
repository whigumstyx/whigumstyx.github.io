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

    private var selectedMessage: MailMessage? {
        store.selectedMessage
    }

    /// Sidebar badges show unread only (hidden when zero).
    private var folderCounts: [MailFolder: Int] {
        Dictionary(uniqueKeysWithValues: store.allFolders.map { folder in
            (folder, store.messages(in: folder).filter { !$0.isRead }.count)
        })
    }

    private var toolbarModel: MailToolbarModel {
        MailToolbarModel(
            store: store,
            mailService: mailService,
            appearance: appearance,
            canReply: canReply,
            hasSelection: hasSelection,
            selectedMessage: selectedMessage,
            onToggleSidebar: toggleSidebar,
            onCompose: startCompose,
            onSend: startSend,
            onReply: startReply,
            onReplyAll: startReplyAll,
            onForward: startForward,
            onTrash: {
                if let id = store.selectedMessageID { trashMessage(id) }
            },
            onJunk: {
                if let id = store.selectedMessageID { markSpam(id) }
            },
            onShowAttachments: { showAttachments = true },
            onShowSettings: { showSettings = true },
            onPrint: printSelectedMessage,
            onMove: { destination in
                if let id = store.selectedMessageID {
                    _ = moveMessage(id, to: destination)
                }
            }
        )
    }

    var body: some View {
        mainSplit
            .tint(appearance.accentColor)
            .background(appearance.windowBackground)
            .preferredColorScheme(appearance.preferredColorScheme)
            .safeAreaInset(edge: .trailing, spacing: 0) {
                GameWeaverGamesRail()
                    .dagoLayoutOutline(
                        appearance.themeTemplate.linksOutline,
                        enabled: appearance.showsLayoutOutlines
                    )
            }
            .searchable(text: $searchText, placement: .toolbar, prompt: "Search")
            // New id resets any prior saved layout after items were un-grouped / spacers added.
            .toolbar(id: "dagomail.main.v2") {
                MailToolbarPrimary(model: toolbarModel)
                MailToolbarSecondary(model: toolbarModel)
            }
            .toolbarRole(.editor)
            .onAppear {
                if let toolbar = NSApp.keyWindow?.toolbar {
                    toolbar.allowsUserCustomization = true
                    toolbar.autosavesConfiguration = true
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
                .environmentObject(appearance)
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
                Task { await mailService.ensureAttachments(for: newValue) }
            }
    }

    private var mainSplit: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                selection: $store.selectedFolder,
                counts: folderCounts,
                onDropMessage: { id, destination in
                    moveMessage(id, to: destination)
                }
            )
            .dagoLayoutOutline(
                appearance.themeTemplate.mailboxOutline,
                enabled: appearance.showsLayoutOutlines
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
                onMoveToTrash: trashMessage,
                onMarkSpam: markSpam,
                onDeleteForever: deleteForever,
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
            .dagoLayoutOutline(
                appearance.themeTemplate.contentOutline,
                enabled: appearance.showsLayoutOutlines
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
            .dagoLayoutOutline(
                appearance.themeTemplate.contentOutline,
                enabled: appearance.showsLayoutOutlines
            )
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
