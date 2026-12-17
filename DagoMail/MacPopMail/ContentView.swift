import AppKit
import SwiftUI

private enum AppWorkspace: String, CaseIterable, Identifiable {
    case email = "Email"
    case calendar = "Calendar"
    case browser = "Browser"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .email: return "envelope.fill"
        case .calendar: return "calendar"
        case .browser: return "globe"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.openWindow) private var openWindow

    @State private var showSettings = false
    @State private var showAttachments = false
    @State private var searchText = ""
    @AppStorage("dagomail.workspace") private var workspaceRaw = AppWorkspace.email.rawValue
    /// Fixed mailbox column — NavigationSplitView was auto-hiding it when selecting messages.
    @State private var mailboxColumnWidth: CGFloat = 220
    @State private var mailboxResizeOrigin: CGFloat?

    private var workspace: AppWorkspace {
        get { AppWorkspace(rawValue: workspaceRaw) ?? .email }
        nonmutating set { workspaceRaw = newValue.rawValue }
    }

    private var folder: MailFolder {
        get { store.selectedFolder }
        nonmutating set { store.selectedFolder = newValue }
    }

    private var canReply: Bool {
        guard let message = selectedMessage else { return false }
        return message.folder != .drafts
    }

    private var hasSelection: Bool {
        !store.selectedMessageIDs.isEmpty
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
            onCompose: startCompose,
            onSend: startSend,
            onReply: startReply,
            onReplyAll: startReplyAll,
            onForward: startForward,
            onTrash: {
                trashMessages(Array(store.selectedMessageIDs))
            },
            onJunk: {
                markSpam(Array(store.selectedMessageIDs))
            },
            onShowAttachments: { showAttachments = true },
            onShowSettings: { showSettings = true },
            onPrint: printSelectedMessage,
            onMove: { destination in
                _ = moveMessages(Array(store.selectedMessageIDs), to: destination)
            }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Email keeps Calendar/Browser tabs in the inbox column header.
                if workspace != .email {
                    topMenuBar
                }
                Group {
                    switch workspace {
                    case .email:
                        HStack(spacing: 0) {
                            mainSplit
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            linksRail
                        }
                    case .calendar:
                        CalendarView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .browser:
                        BrowserView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tint(appearance.accentColor)
            .background(appearance.windowBackground)
            .preferredColorScheme(appearance.preferredColorScheme)
            .navigationTitle(workspaceTitle)
            .searchable(text: $searchText, placement: .toolbar, prompt: "Search mail")
            // Customizable macOS toolbar — View → Customize Toolbar… rearranges icons.
            .toolbar(id: "dagomail.main.v4") {
                MailToolbarPrimary(model: toolbarModel)
                MailToolbarSecondary(model: toolbarModel)
            }
            .toolbarRole(.editor)
            .safeAreaInset(edge: .bottom) {
                if workspace == .email {
                    statusBar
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
                .environmentObject(SignatureStore.shared)
                .environmentObject(SavedAddressStore.shared)
                .environmentObject(MailBlacklistStore.shared)
                .environmentObject(BrowserFavoritesStore.shared)
                .environmentObject(BrowserVisitHistoryStore.shared)
            }
            .sheet(isPresented: $showAttachments) {
                AttachmentsSheet(attachments: selectedMessage?.viewableAttachments ?? [])
            }
            .onAppear {
                if let toolbar = NSApp.keyWindow?.toolbar {
                    toolbar.allowsUserCustomization = true
                    toolbar.autosavesConfiguration = true
                }
                if store.selectedMessageIDs.isEmpty,
                   let first = store.messages(in: folder).first?.id {
                    store.selectMessages([first], focusing: first)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailSend)) { _ in
                startSend()
            }
            .onChange(of: store.focusedMessageID) { _, newValue in
                guard let newValue else { return }
                try? store.markRead(newValue, isRead: true)
                Task { await mailService.ensureAttachments(for: newValue) }
            }
        }
    }

    private var workspaceTitle: String {
        switch workspace {
        case .email: return store.displayName(for: folder)
        case .calendar: return "Calendar"
        case .browser: return "Browser"
        }
    }

    /// Workspace switcher for Calendar / Browser (Email hosts tabs in the inbox header).
    private var topMenuBar: some View {
        HStack(alignment: .center, spacing: 0) {
            workspaceTabs
                .padding(.leading, 8)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }

    /// Folder title + Email / Calendar / Browser tabs above the message list.
    private var inboxColumnHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            Label(store.displayName(for: folder), systemImage: folder.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .help(store.displayName(for: folder))

            Spacer(minLength: 8)

            workspaceTabs
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }

    private var workspaceTabs: some View {
        HStack(spacing: 3) {
            ForEach(AppWorkspace.allCases) { tab in
                let active = workspace == tab
                Button {
                    workspaceRaw = tab.rawValue
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 10, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .foregroundStyle(tabForeground(active: active))
                    .background(tabBackground(active: active))
                    .overlay {
                        if appearance.themeTemplate == .tron {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(
                                    active ? AppThemeTemplate.tronCyan : AppThemeTemplate.tronLine,
                                    lineWidth: 1
                                )
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: appearance.themeTemplate == .tron ? 2 : 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(tab.rawValue)
            }
        }
    }

    private func tabForeground(active: Bool) -> Color {
        if appearance.themeTemplate == .tron {
            return active ? AppThemeTemplate.tronPanel : AppThemeTemplate.tronCyanSoft
        }
        return active ? Color.primary : Color.secondary
    }

    private func tabBackground(active: Bool) -> Color {
        if appearance.themeTemplate == .tron {
            return active ? AppThemeTemplate.tronCyan : AppThemeTemplate.tronCyan.opacity(0.08)
        }
        return active ? Color.primary.opacity(0.1) : Color.clear
    }

    /// Trailing Weather | Games column.
    private var linksRail: some View {
        RightSideRail()
            .frame(maxHeight: .infinity)
    }

    private var mainSplit: some View {
        HStack(spacing: 0) {
            SidebarView(
                selection: $store.selectedFolder,
                counts: folderCounts,
                onDropMessage: { ids, destination in
                    moveMessages(ids, to: destination)
                }
            )
            .frame(width: mailboxColumnWidth)
            .frame(maxHeight: .infinity)
            .background(appearance.sidebarBackground)
            .dagoLayoutOutline(
                appearance.themeTemplate.mailboxOutline,
                enabled: appearance.showsLayoutOutlines
            )

            mailboxResizeHandle

            VStack(spacing: 0) {
                inboxColumnHeader
                MessageListView(
                    folder: folder,
                    messages: store.messages(in: folder),
                    searchText: searchText,
                    selectedIDs: $store.selectedMessageIDs,
                    onMove: { ids, destination in
                        _ = moveMessages(ids, to: destination)
                    },
                    onMoveToTrash: trashMessages,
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
                        presentCompose(.reply(message))
                    },
                    onReplyAll: { message in
                        presentCompose(.replyAll(message))
                    },
                    onForward: { message in
                        presentCompose(.forward(message))
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 280, idealWidth: 360, maxWidth: 480)
            .frame(maxHeight: .infinity)
            .background(appearance.themeTemplate.listBackground)
            .dagoLayoutOutline(
                appearance.themeTemplate.contentOutline,
                enabled: appearance.showsLayoutOutlines
            )
            .onChange(of: store.selectedFolder) { _, _ in
                if let first = store.messages(in: store.selectedFolder).first?.id {
                    store.selectMessages([first], focusing: first)
                } else {
                    store.clearMessageSelection()
                }
            }

            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .allowsHitTesting(false)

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
                    markSpam([message.id])
                },
                onTrash: { message in
                    trashMessages([message.id])
                },
                onDeleteForever: { message in
                    deleteForever([message.id])
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(appearance.themeTemplate.readerBackground)
            // No full-box outline on detail — that drew the dark bar across list + reading pane.
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var mailboxResizeHandle: some View {
        Rectangle()
            .fill(appearance.themeTemplate.hairline)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if mailboxResizeOrigin == nil {
                            mailboxResizeOrigin = mailboxColumnWidth
                        }
                        let origin = mailboxResizeOrigin ?? mailboxColumnWidth
                        mailboxColumnWidth = min(320, max(180, origin + value.translation.width))
                    }
                    .onEnded { _ in
                        mailboxResizeOrigin = nil
                    }
            )
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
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

    private func presentCompose(_ mode: ComposeMode) {
        let sessionID = ComposeSessionStore.shared.register(mode)
        openWindow(id: "compose", value: sessionID)
    }

    private func startCompose() {
        if folder == .drafts, let selectedMessage {
            presentCompose(.draft(selectedMessage))
        } else {
            presentCompose(.new)
        }
    }

    private func startSend() {
        if let selectedMessage, selectedMessage.folder == .drafts {
            presentCompose(.draft(selectedMessage))
        } else {
            presentCompose(.new)
        }
    }

    private func startReply() {
        guard let message = selectedMessage, canReply else { return }
        presentCompose(.reply(message))
    }

    private func startReplyAll() {
        guard let message = selectedMessage, canReply else { return }
        presentCompose(.replyAll(message))
    }

    private func startForward() {
        guard let message = selectedMessage, canReply else { return }
        presentCompose(.forward(message))
    }

    @discardableResult
    private func moveMessages(_ ids: [UUID], to destination: MailFolder) -> Bool {
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return false }
        let prior = store.messages(in: folder).map(\.id)
        var moved = Set<UUID>()
        do {
            for id in unique {
                guard let message = store.messages.first(where: { $0.id == id }) else { continue }
                guard message.folder != destination else { continue }
                try mailService.move(id, to: destination)
                moved.insert(id)
            }
            if !moved.isEmpty {
                store.selectNeighbor(afterRemoving: moved, fromOrderedIDs: prior)
            }
            return !moved.isEmpty
        } catch {
            mailService.lastError = error.localizedDescription
            if !moved.isEmpty {
                store.selectNeighbor(afterRemoving: moved, fromOrderedIDs: prior)
            }
            return !moved.isEmpty
        }
    }

    private func trashMessages(_ ids: [UUID]) {
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return }
        let prior = store.messages(in: folder).map(\.id)
        var removed = Set<UUID>()
        do {
            for id in unique {
                try mailService.moveToTrash(id)
                removed.insert(id)
            }
            store.selectNeighbor(afterRemoving: removed, fromOrderedIDs: prior)
        } catch {
            mailService.lastError = error.localizedDescription
            if !removed.isEmpty {
                store.selectNeighbor(afterRemoving: removed, fromOrderedIDs: prior)
            }
        }
    }

    private func markSpam(_ ids: [UUID]) {
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return }
        let prior = store.messages(in: folder).map(\.id)
        var removed = Set<UUID>()
        do {
            for id in unique {
                try mailService.markAsSpam(id)
                removed.insert(id)
            }
            store.selectNeighbor(afterRemoving: removed, fromOrderedIDs: prior)
        } catch {
            mailService.lastError = error.localizedDescription
            if !removed.isEmpty {
                store.selectNeighbor(afterRemoving: removed, fromOrderedIDs: prior)
            }
        }
    }

    private func deleteForever(_ ids: [UUID]) {
        let unique = Array(Set(ids))
        guard !unique.isEmpty else { return }
        let prior = store.messages(in: folder).map(\.id)
        var removed = Set<UUID>()
        do {
            for id in unique {
                try mailService.deleteForever(id)
                removed.insert(id)
            }
            store.selectNeighbor(afterRemoving: removed, fromOrderedIDs: prior)
        } catch {
            mailService.lastError = error.localizedDescription
            if !removed.isEmpty {
                store.selectNeighbor(afterRemoving: removed, fromOrderedIDs: prior)
            }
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
