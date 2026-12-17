import AppKit
import SwiftUI

private enum AppWorkspace: String, CaseIterable, Identifiable {
    case email = "Email"
    case calendar = "Calendar"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .email: return "envelope.fill"
        case .calendar: return "calendar"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var calendarStore: CalendarStore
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
        NavigationStack {
            VStack(spacing: 0) {
                topMenuBar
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
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tint(appearance.accentColor)
            .background(appearance.windowBackground)
            .preferredColorScheme(appearance.preferredColorScheme)
            .navigationTitle(workspace == .email ? store.displayName(for: folder) : "Calendar")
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
    }

    /// Thunderbird-style workspace tabs (Email | Calendar) + mail action icons.
    private var topMenuBar: some View {
        HStack(alignment: .center, spacing: 0) {
            workspaceTabs
                .padding(.leading, 8)

            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(width: 1, height: 28)
                .padding(.horizontal, 8)

            if workspace == .email {
                MailSideToolbar(model: toolbarModel, searchText: $searchText, axis: .horizontal)
            } else {
                Text("Calendar")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }

    private var workspaceTabs: some View {
        HStack(spacing: 4) {
            ForEach(AppWorkspace.allCases) { tab in
                let active = workspace == tab
                Button {
                    workspaceRaw = tab.rawValue
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 11, weight: .semibold))
                        Text(tab.rawValue)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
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
                onDropMessage: { id, destination in
                    moveMessage(id, to: destination)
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
                    presentCompose(.reply(message))
                },
                onReplyAll: { message in
                    presentCompose(.replyAll(message))
                },
                onForward: { message in
                    presentCompose(.forward(message))
                }
            )
            .frame(minWidth: 280, idealWidth: 360, maxWidth: 480)
            .frame(maxHeight: .infinity)
            .background(appearance.themeTemplate.listBackground)
            .dagoLayoutOutline(
                appearance.themeTemplate.contentOutline,
                enabled: appearance.showsLayoutOutlines
            )
            .onChange(of: store.selectedFolder) { _, _ in
                store.selectedMessageID = store.messages(in: store.selectedFolder).first?.id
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
                    markSpam(message.id)
                },
                onTrash: { message in
                    trashMessage(message.id)
                },
                onDeleteForever: { message in
                    deleteForever(message.id)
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
