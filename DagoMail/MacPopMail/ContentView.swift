import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum AppWorkspace: String, CaseIterable, Identifiable {
    case email = "Email"
    case contacts = "Address Book"
    case calendar = "Calendar"
    case browser = "Browser"
    case calculator = "Calculator"
    case map = "Map"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .email: return "envelope.fill"
        case .contacts: return "person.crop.rectangle.fill"
        case .calendar: return "calendar"
        case .browser: return "globe"
        case .calculator: return "plus.forwardslash.minus"
        case .map: return "map.fill"
        }
    }

    var searchPrompt: String {
        switch self {
        case .email: return "Search mail"
        case .contacts: return "Search contacts"
        case .calendar: return "Search calendar"
        case .browser: return "Search"
        case .calculator: return "Calculator"
        case .map: return "Search address"
        }
    }

    /// Stable default order for the top chrome tabs.
    static var defaultOrder: [AppWorkspace] { Array(allCases) }

    /// Parse a persisted comma-separated rawValue list; append any new tabs not yet stored.
    static func ordered(fromStored raw: String) -> [AppWorkspace] {
        let parsed = raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .compactMap { AppWorkspace(rawValue: $0) }
        var seen = Set<AppWorkspace>()
        var order: [AppWorkspace] = []
        for tab in parsed where seen.insert(tab).inserted {
            order.append(tab)
        }
        for tab in defaultOrder where seen.insert(tab).inserted {
            order.append(tab)
        }
        return order
    }

    static func storedOrder(from tabs: [AppWorkspace]) -> String {
        tabs.map(\.rawValue).joined(separator: ",")
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.openWindow) private var openWindow

    @State private var showSettings = false
    @State private var settingsTabHint: String?
    @State private var showAttachments = false
    @State private var searchText = ""
    /// Workspaces kept alive after first visit so switching tabs doesn’t reload / reset them.
    @State private var mountedWorkspaces: Set<AppWorkspace> = [.email]
    /// Toolbar search text remembered per workspace tab.
    @State private var searchTextByWorkspace: [String: String] = [:]
    @AppStorage("dagomail.workspace") private var workspaceRaw = AppWorkspace.email.rawValue
    /// Persisted top-tab order (comma-separated `AppWorkspace.rawValue`s).
    @AppStorage("dagomail.workspaceTabOrder") private var workspaceTabOrderRaw =
        AppWorkspace.storedOrder(from: AppWorkspace.defaultOrder)
    /// Drop target while rearranging top workspace tabs.
    @State private var workspaceTabReorderDropID: String?
    /// Auto Get Mail interval in minutes (`0` = manually only). See Get Mail toolbar menu.
    @AppStorage(GetMailMenuContent.storageKey) private var mailCheckIntervalMinutes = 0
    /// Mailbox / inbox / Weather-Games column widths (restored after relaunch).
    @AppStorage(ColumnLayoutStorage.mailboxWidthKey) private var mailboxColumnWidthStorage = ColumnLayoutStorage.mailboxDefault
    @AppStorage(ColumnLayoutStorage.messageListWidthKey) private var messageListColumnWidthStorage = ColumnLayoutStorage.messageListDefault

    private static let workspaceTabDragPrefix = "dagomail.workspace-tab:"

    private var orderedWorkspaceTabs: [AppWorkspace] {
        AppWorkspace.ordered(fromStored: workspaceTabOrderRaw)
    }

    private var mailboxColumnWidth: CGFloat {
        get { CGFloat(mailboxColumnWidthStorage) }
        nonmutating set { mailboxColumnWidthStorage = Double(newValue) }
    }

    private var messageListColumnWidth: CGFloat {
        get { CGFloat(messageListColumnWidthStorage) }
        nonmutating set { messageListColumnWidthStorage = Double(newValue) }
    }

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
            mailActionsEnabled: workspace == .email,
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
            ZStack {
                workspaceLayer(.email) {
                    HStack(spacing: 0) {
                        mainSplit
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        linksRail
                    }
                }
                workspaceLayer(.contacts) {
                    AddressBookView(searchText: searchText)
                }
                workspaceLayer(.calendar) {
                    CalendarView()
                }
                workspaceLayer(.browser) {
                    BrowserView()
                }
                workspaceLayer(.calculator) {
                    CalculatorView()
                }
                workspaceLayer(.map) {
                    MapWorkspaceView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tint(appearance.accentColor)
            .background(appearance.windowBackground)
            .preferredColorScheme(appearance.preferredColorScheme)
            // Title omitted — workspace name already appears in the leading tab switcher.
            .navigationTitle("")
            .searchable(text: $searchText, placement: .toolbar, prompt: workspace.searchPrompt)
            // Customizable macOS toolbar — View → Customize Toolbar… rearranges icons.
            // Keep mail item IDs present in every workspace so saved customizations
            // never call indexOfID on missing items (SwiftUI EXC_BREAKPOINT freeze).
            // Workspace tabs sit on the leading edge of the same toolbar row.
            .toolbar(id: "dagomail.main.v8") {
                ToolbarItem(id: "workspace-switcher", placement: .navigation) {
                    workspaceTabs
                }
                MailToolbarPrimary(model: toolbarModel)
                MailToolbarSecondary(model: toolbarModel)
            }
            .toolbarRole(.editor)
            .safeAreaInset(edge: .bottom) {
                if workspace == .email {
                    statusBar
                }
            }
            .sheet(isPresented: $showSettings, onDismiss: { settingsTabHint = nil }) {
                SettingsView(
                    accounts: store.accounts,
                    defaultAccountID: store.defaultAccountID,
                    onSave: { settings, password in
                        try store.saveAccount(settings)
                        if password.isEmpty {
                            try KeychainStore.deletePassword(accountID: settings.id)
                        } else {
                            try KeychainStore.savePassword(password, accountID: settings.id)
                        }
                    },
                    onAddAccount: {
                        try store.addAccount()
                    },
                    onDeleteAccount: { id in
                        try store.deleteAccount(id)
                    },
                    onSetDefaultAccount: { id in
                        try store.setDefaultAccount(id)
                    },
                    initialTabRaw: settingsTabHint
                )
                .environmentObject(appearance)
                .environmentObject(SignatureStore.shared)
                .environmentObject(SavedAddressStore.shared)
                .environmentObject(MailBlacklistStore.shared)
                .environmentObject(BrowserFavoritesStore.shared)
                .environmentObject(BrowserVisitHistoryStore.shared)
                .environmentObject(CalendarStore.shared)
                .frame(width: SettingsView.preferredWidth, height: SettingsView.preferredHeight)
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenSettingsTab)) { note in
                settingsTabHint = note.userInfo?["tab"] as? String
                showSettings = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenBrowserURL)) { note in
                let raw: String?
                if let string = note.userInfo?["url"] as? String {
                    raw = string
                } else if let url = note.userInfo?["url"] as? URL {
                    raw = url.absoluteString
                } else {
                    raw = nil
                }
                guard let raw, let url = URL(string: raw) else { return }
                BrowserSessionController.shared.openURLInNewTab(url, select: true)
                workspace = .browser
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenMapAddress)) { _ in
                workspace = .map
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenCalendar)) { _ in
                workspace = .calendar
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailImportCalendar)) { _ in
                workspace = .calendar
                importCalendarFilesFromPanel()
            }
            .onSubmit(of: .search) {
                guard workspace == .map else { return }
                let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return }
                MapSessionController.shared.openAddress(query)
            }
            .sheet(isPresented: $showAttachments) {
                AttachmentsSheet(attachments: selectedMessage?.viewableAttachments ?? [])
            }
            .task(id: mailCheckIntervalMinutes) {
                await runAutoMailCheckLoop()
            }
            .onAppear {
                // Do not mutate NSToolbar here — touching allowsUserCustomization /
                // autosavesConfiguration during SwiftUI applyItemCustomizations
                // (e.g. right after Customize Toolbar…) causes EXC_BREAKPOINT freezes.
                if store.selectedMessageIDs.isEmpty,
                   let first = store.messages(in: folder).first?.id {
                    store.selectMessages([first], focusing: first)
                }
                mountedWorkspaces.insert(workspace)
                if searchTextByWorkspace[workspaceRaw] == nil {
                    searchTextByWorkspace[workspaceRaw] = searchText
                } else {
                    searchText = searchTextByWorkspace[workspaceRaw] ?? ""
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailSend)) { _ in
                startSend()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailImportMail)) { _ in
                Task { await mailService.importMail(destination: store.selectedFolder) }
            }
            .onChange(of: store.focusedMessageID) { _, newValue in
                guard let newValue else { return }
                try? store.markRead(newValue, isRead: true)
                Task { await mailService.ensureAttachments(for: newValue) }
            }
            .onChange(of: searchText) { _, newValue in
                searchTextByWorkspace[workspaceRaw] = newValue
            }
            .onChange(of: workspaceRaw) { oldValue, newValue in
                searchTextByWorkspace[oldValue] = searchText
                searchText = searchTextByWorkspace[newValue] ?? ""
                if let tab = AppWorkspace(rawValue: newValue) {
                    mountedWorkspaces.insert(tab)
                }
            }
        }
    }

    /// Keep each visited workspace in the hierarchy (hidden) so pages don’t reload on tab switch.
    @ViewBuilder
    private func workspaceLayer<Content: View>(
        _ tab: AppWorkspace,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if mountedWorkspaces.contains(tab) || workspace == tab {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(workspace == tab ? 1 : 0)
                .allowsHitTesting(workspace == tab)
                .accessibilityHidden(workspace != tab)
                .zIndex(workspace == tab ? 1 : 0)
        }
    }

    /// Folder title above the message list (workspace switcher lives in the toolbar).
    private var inboxColumnHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            Label(store.displayName(for: folder), systemImage: folder.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .help(store.displayName(for: folder))
            Spacer(minLength: 0)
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

    /// Unread Inbox messages (shown on the Email workspace tab badge).
    private var totalUnreadEmailCount: Int {
        folderCounts[.inbox] ?? 0
    }

    /// Negative spacing so each workspace tab’s right flare tucks under the next (same as Browser page tabs).
    private var workspaceTabOverlap: CGFloat { -FolderTabShape.defaultFlare - 4 }

    /// Email / Calendar / Browser / Calculator / Map — folder-card tabs (drag to rearrange).
    private var workspaceTabs: some View {
        HStack(spacing: workspaceTabOverlap) {
            ForEach(Array(orderedWorkspaceTabs.enumerated()), id: \.element.id) { index, tab in
                workspaceTabChip(tab)
                    .zIndex(workspaceTabStackZIndex(for: tab, index: index))
            }
        }
        .padding(.leading, 2)
        .padding(.trailing, 10)
        .padding(.top, 4)
        .padding(.bottom, 0)
    }

    private func workspaceTabStackZIndex(for tab: AppWorkspace, index: Int) -> Double {
        if workspace == tab {
            return 1_000
        }
        return Double(orderedWorkspaceTabs.count - index)
    }

    private func workspaceTabChip(_ tab: AppWorkspace) -> some View {
        let active = workspace == tab
        let reorderTargeted = workspaceTabReorderDropID == tab.id
        let shape = FolderTabShape()
        let fillColor: Color = {
            if reorderTargeted {
                return appearance.mailboxIconColor.opacity(0.22)
            }
            if active {
                return Color(nsColor: .controlBackgroundColor).opacity(
                    appearance.preferredColorScheme == .dark
                        || appearance.themeTemplate == .italian
                        || appearance.themeTemplate == .tron
                        ? 0.55
                        : 0.95
                )
            }
            return Color.primary.opacity(0.1)
        }()
        let borderColor: Color = {
            if reorderTargeted || active {
                return appearance.mailboxIconColor
            }
            return appearance.themeTemplate.hairline.opacity(0.8)
        }()

        return Button {
            workspaceRaw = tab.rawValue
        } label: {
            HStack(spacing: 6) {
                workspaceTabLeadingIcon(for: tab)
                Text(tab.rawValue)
                    .font(appearance.workspaceTabFont)
                    .foregroundStyle(active || reorderTargeted ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
            }
            .padding(.leading, FolderTabShape.defaultFlare + 6)
            .padding(.trailing, FolderTabShape.defaultFlare + 10)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    shape.fill(fillColor)
                    shape.stroke(borderColor, lineWidth: (active || reorderTargeted) ? 1.75 : 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(workspaceTabHelp(for: tab))
        .onDrag {
            makeWorkspaceTabDragProvider(for: tab)
        }
        .onDrop(
            of: [.plainText, .text, .utf8PlainText],
            isTargeted: Binding(
                get: { workspaceTabReorderDropID == tab.id },
                set: { targeted in
                    if targeted {
                        workspaceTabReorderDropID = tab.id
                    } else if workspaceTabReorderDropID == tab.id {
                        workspaceTabReorderDropID = nil
                    }
                }
            )
        ) { providers in
            handleWorkspaceTabReorderDrop(providers: providers, before: tab)
        }
    }

    private func workspaceTabHelp(for tab: AppWorkspace) -> String {
        let base: String
        if tab == .email && totalUnreadEmailCount > 0 {
            base = "Email — \(totalUnreadEmailCount) unread"
        } else {
            base = tab.rawValue
        }
        return "\(base). Drag to rearrange."
    }

    private static func workspaceTabDragPayload(for tab: AppWorkspace) -> String {
        workspaceTabDragPrefix + tab.rawValue
    }

    private static func workspaceTab(fromDragPayload raw: String) -> AppWorkspace? {
        guard raw.hasPrefix(workspaceTabDragPrefix) else { return nil }
        return AppWorkspace(rawValue: String(raw.dropFirst(workspaceTabDragPrefix.count)))
    }

    private func makeWorkspaceTabDragProvider(for tab: AppWorkspace) -> NSItemProvider {
        let provider = NSItemProvider()
        let payload = Self.workspaceTabDragPayload(for: tab)
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.plainText.identifier,
            visibility: .all
        ) { completion in
            completion(payload.data(using: .utf8), nil)
            return nil
        }
        return provider
    }

    private func handleWorkspaceTabReorderDrop(
        providers: [NSItemProvider],
        before target: AppWorkspace
    ) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }) else { return false }

        provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
            let raw: String?
            if let string = item as? String {
                raw = string
            } else if let data = item as? Data {
                raw = String(data: data, encoding: .utf8)
            } else if let data = item as? NSData {
                raw = String(data: data as Data, encoding: .utf8)
            } else {
                raw = nil
            }
            guard let raw,
                  let dragged = Self.workspaceTab(
                    fromDragPayload: raw.trimmingCharacters(in: .whitespacesAndNewlines)
                  )
            else { return }
            DispatchQueue.main.async {
                moveWorkspaceTab(dragged, before: target)
                workspaceTabReorderDropID = nil
            }
        }
        return true
    }

    private func moveWorkspaceTab(_ tab: AppWorkspace, before target: AppWorkspace) {
        guard tab != target else { return }
        var order = orderedWorkspaceTabs
        guard let from = order.firstIndex(of: tab) else { return }
        order.remove(at: from)
        guard let to = order.firstIndex(of: target) else {
            order.append(tab)
            workspaceTabOrderRaw = AppWorkspace.storedOrder(from: order)
            return
        }
        order.insert(tab, at: to)
        workspaceTabOrderRaw = AppWorkspace.storedOrder(from: order)
    }

    @ViewBuilder
    private func workspaceTabLeadingIcon(for tab: AppWorkspace) -> some View {
        let iconSize = appearance.workspaceTabIconPointSize
        let icon = Image(systemName: tab.systemImage)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(appearance.mailboxIconColor)
            .frame(width: iconSize, height: iconSize)

        if tab == .email {
            // Badge sits on the corner so the larger envelope still reads clearly.
            ZStack(alignment: .topTrailing) {
                icon
                if totalUnreadEmailCount > 0 {
                    emailUnreadBadge
                        .offset(x: 5, y: -4)
                }
            }
            .frame(width: iconSize + 4, height: iconSize + 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                totalUnreadEmailCount > 0
                    ? "Email, \(totalUnreadEmailCount) unread"
                    : "Email"
            )
        } else {
            icon
        }
    }

    /// Compact opaque white badge — sized relative to the (larger) envelope, not the tab label.
    /// Hidden when unread is 0.
    private var emailUnreadBadge: some View {
        let count = totalUnreadEmailCount
        let label = count > 99 ? "99+" : "\(count)"
        let iconSize = appearance.workspaceTabIconPointSize
        let diameter = max(14, min(iconSize * 0.52, 18))
        let digitSize = max(9, diameter * 0.58)
        return Text(label)
            .font(.system(size: digitSize, weight: .semibold, design: .rounded))
            .foregroundStyle(appearance.mailboxIconColor)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(width: diameter, height: diameter)
            .background(
                Circle()
                    .fill(Color.white)
            )
            .accessibilityHidden(true)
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

            ColumnResizeHandle(
                width: Binding(
                    get: { mailboxColumnWidth },
                    set: { mailboxColumnWidth = $0 }
                ),
                minWidth: ColumnLayoutStorage.mailboxMin,
                maxWidth: ColumnLayoutStorage.mailboxMax,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize mailboxes"
            )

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
            .frame(width: messageListColumnWidth)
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

            ColumnResizeHandle(
                width: Binding(
                    get: { messageListColumnWidth },
                    set: { messageListColumnWidth = $0 }
                ),
                minWidth: ColumnLayoutStorage.messageListMin,
                maxWidth: ColumnLayoutStorage.messageListMax,
                hairline: appearance.themeTemplate.hairline,
                helpText: "Drag to resize message list"
            )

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

    /// Open-panel import for `.ics` / `.ical` / `.vcs` calendar files.
    private func importCalendarFilesFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [
            UTType(filenameExtension: "ics"),
            UTType(filenameExtension: "ical"),
            UTType(filenameExtension: "ifb"),
            UTType(filenameExtension: "vcs"),
            UTType.calendarEvent,
        ].compactMap { $0 }
        panel.message = "Choose calendar invite files (.ics, .ical, .vcs)"
        panel.prompt = "Import"
        guard panel.runModal() == .OK else { return }

        var total = 0
        var failures: [String] = []
        for url in panel.urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let imported = try CalendarStore.shared.importICSFile(at: url)
                total += imported.count
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if total > 0 {
            workspace = .calendar
        }
        if !failures.isEmpty {
            let alert = NSAlert()
            alert.messageText = total > 0 ? "Imported \(total) event(s) with some errors" : "Couldn’t import calendar file"
            alert.informativeText = failures.joined(separator: "\n")
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    /// Periodic Get Mail while an interval > 0 is selected in the Get Mail menu.
    private func runAutoMailCheckLoop() async {
        let minutes = mailCheckIntervalMinutes
        guard minutes > 0 else { return }
        let nanos = UInt64(minutes) * 60 * 1_000_000_000
        while !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: nanos)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await mailService.checkMail()
        }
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
