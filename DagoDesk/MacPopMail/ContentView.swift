import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private enum AppWorkspace: String, CaseIterable, Identifiable {
    case email = "Email"
    case contacts = "Address Book"
    case calendar = "Calendar"
    case browser = "Browser"
    case video = "Video"
    case audio = "Audio"
    case download = "Download"
    case calculator = "Calculator"
    case map = "Map"
    case altirra = "Altirra"
    case systems = "Systems"
    case pdf = "PDF"
    case documents = "Documents"
    case stocks = "Stocks"
    case photo = "Photo"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .email: return "envelope.fill"
        case .contacts: return "person.crop.rectangle.fill"
        case .calendar: return "calendar"
        case .browser: return "globe"
        case .video: return "film"
        case .audio: return "waveform"
        case .download: return "arrow.down.circle.fill"
        case .calculator: return "plus.forwardslash.minus"
        case .map: return "map.fill"
        case .altirra: return "desktopcomputer"
        case .systems: return "server.rack"
        case .pdf: return "doc.richtext"
        case .documents: return "doc.on.doc"
        case .stocks: return "chart.line.uptrend.xyaxis"
        case .photo: return "photo.fill.on.rectangle.fill"
        }
    }

    var searchPrompt: String {
        switch self {
        case .email: return "Search mail"
        case .contacts: return "Search contacts"
        case .calendar: return "Search calendar"
        case .browser: return "Search"
        case .video: return "Video"
        case .audio: return "Audio"
        case .download: return "Paste a media link"
        case .calculator: return "Calculator"
        case .map: return "Search address"
        case .altirra: return "Altirra"
        case .systems: return "Systems"
        case .pdf: return "Find in PDF"
        case .documents: return "Search files"
        case .stocks: return "Add ticker"
        case .photo: return "Photo"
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

/// Built-in workspace or a user-pinned website top tab.
private struct ChromeTabColorEdit: Identifiable {
    var tab: ChromeTabItem
    var active: Bool

    var id: String { tab.storageToken + (active ? ".active" : ".inactive") }
}

private enum ChromeTabItem: Identifiable, Hashable {
    case builtin(AppWorkspace)
    case website(UUID)

    static let websiteTokenPrefix = "site:"

    var id: String { storageToken }

    var storageToken: String {
        switch self {
        case .builtin(let workspace):
            return workspace.rawValue
        case .website(let id):
            return Self.websiteTokenPrefix + id.uuidString
        }
    }

    static func from(storageToken raw: String) -> ChromeTabItem? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }
        if token.hasPrefix(websiteTokenPrefix) {
            let idString = String(token.dropFirst(websiteTokenPrefix.count))
            guard let id = UUID(uuidString: idString) else { return nil }
            return .website(id)
        }
        guard let workspace = AppWorkspace(rawValue: token) else { return nil }
        return .builtin(workspace)
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.openWindow) private var openWindow

    @State private var showSettings = false
    @State private var settingsTabHint: String?
    @State private var settingsAccountID: UUID?
    @State private var showAttachments = false
    @State private var searchText = ""
    /// Workspaces kept alive after first visit so switching tabs doesn’t reload / reset them.
    @State private var mountedWorkspaces: Set<AppWorkspace> = [.email]
    /// Pinned website top tabs kept alive after first visit.
    @State private var mountedWebsiteIDs: Set<UUID> = []
    /// Toolbar search text remembered per workspace tab.
    @State private var searchTextByWorkspace: [String: String] = [:]
    /// Selected top tab. Kept out of `@AppStorage` so a click does not notify every defaults observer before the page is shown.
    @State private var workspaceRaw = UserDefaults.standard.string(forKey: "dagomail.workspace") ?? AppWorkspace.email.rawValue
    @State private var workspacePersistScheduled = false
    /// Workspace actually on screen. Updated after the tab highlight paints, so a heavy page can load without stalling the click.
    @State private var shownWorkspaceRaw = UserDefaults.standard.string(forKey: "dagomail.workspace") ?? AppWorkspace.email.rawValue
    /// Persisted top-tab order (builtins by rawValue, websites as `site:<uuid>`).
    @AppStorage("dagomail.workspaceTabOrder") private var workspaceTabOrderRaw =
        AppWorkspace.storedOrder(from: AppWorkspace.defaultOrder)
    /// Custom labels for built-in top tabs, JSON `{ "Email": "Mail", ... }`.
    @AppStorage("dagomail.workspaceTabTitles") private var workspaceTabTitlesRaw = "{}"
    /// Drop target while rearranging / pinning onto top workspace tabs.
    @State private var workspaceTabReorderDropID: String?
    @State private var workspaceTabDropAtEnd = false
    /// Top tab under the pointer, for the light hover fill.
    @State private var hoveredWorkspaceTabID: String?
    /// Top tab being dragged, so the insertion line can skip the tab’s own slot.
    @State private var draggingWorkspaceTabID: String?
    @State private var workspaceTabWidthEaseReady = false
    @State private var renameChromeTab: ChromeTabItem?
    @State private var renameChromeTabText = ""
    @State private var chromeTabColorEdit: ChromeTabColorEdit?
    /// Auto Get Mail interval in minutes (`0` = manually only). See Get Mail toolbar menu.
    @AppStorage(GetMailMenuContent.storageKey) private var mailCheckIntervalMinutes = 0
    /// Mailbox / inbox / Weather-Games column widths (restored after relaunch).
    @AppStorage(ColumnLayoutStorage.mailboxWidthKey) private var mailboxColumnWidthStorage = ColumnLayoutStorage.mailboxDefault
    @AppStorage(ColumnLayoutStorage.messageListWidthKey) private var messageListColumnWidthStorage = ColumnLayoutStorage.messageListDefault

    @ObservedObject private var websiteWorkspaces = WebsiteWorkspaceStore.shared
    @ObservedObject private var tabSaveDrag = DocumentTabSaveDrag.shared

    private static let workspaceTabDragPrefix = "dagomail.workspace-tab:"
    /// One-shot recovery after the Calendar-only blank window (tabs missing / columns crushed).
    private static let chromeRestoreKey = "dagomail.chromeRestore.v250"

    private static func restoreChromeIfNeeded(workspaceRaw: Binding<String>) {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: chromeRestoreKey) == nil else { return }
        defaults.set(true, forKey: chromeRestoreKey)
        workspaceRaw.wrappedValue = AppWorkspace.email.rawValue
        defaults.set(
            ColumnLayoutStorage.calendarSidebarDefault,
            forKey: ColumnLayoutStorage.calendarSidebarWidthKey
        )
        defaults.set(
            ColumnLayoutStorage.calendarTasksDefault,
            forKey: ColumnLayoutStorage.calendarTasksWidthKey
        )
    }

    private var orderedChromeTabs: [ChromeTabItem] {
        let tokens = workspaceTabOrderRaw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var order: [ChromeTabItem] = []
        var seen = Set<ChromeTabItem>()
        let knownSites = Set(websiteWorkspaces.sites.map(\.id))

        for token in tokens {
            guard let item = ChromeTabItem.from(storageToken: token) else { continue }
            if case .website(let id) = item, !knownSites.contains(id) { continue }
            if seen.insert(item).inserted {
                order.append(item)
            }
        }
        for workspace in AppWorkspace.defaultOrder {
            let item = ChromeTabItem.builtin(workspace)
            if seen.insert(item).inserted {
                order.append(item)
            }
        }
        for site in websiteWorkspaces.sites {
            let item = ChromeTabItem.website(site.id)
            if seen.insert(item).inserted {
                order.append(item)
            }
        }
        return order
    }

    private var mailboxColumnWidth: CGFloat {
        get {
            ColumnLayoutStorage.sanitizedWidth(
                mailboxColumnWidthStorage,
                min: ColumnLayoutStorage.mailboxMin,
                max: ColumnLayoutStorage.mailboxMax,
                default: ColumnLayoutStorage.mailboxDefault
            )
        }
        nonmutating set { mailboxColumnWidthStorage = Double(newValue) }
    }

    private var messageListColumnWidth: CGFloat {
        get {
            ColumnLayoutStorage.sanitizedWidth(
                messageListColumnWidthStorage,
                min: ColumnLayoutStorage.messageListMin,
                max: ColumnLayoutStorage.messageListMax,
                default: ColumnLayoutStorage.messageListDefault
            )
        }
        nonmutating set { messageListColumnWidthStorage = Double(newValue) }
    }

    private var workspace: AppWorkspace {
        get { AppWorkspace(rawValue: workspaceRaw) ?? .email }
        nonmutating set { workspaceRaw = newValue.rawValue }
    }

    private var activeBuiltinWorkspace: AppWorkspace? {
        AppWorkspace(rawValue: workspaceRaw)
    }

    private var activeWebsiteID: UUID? {
        guard let item = ChromeTabItem.from(storageToken: workspaceRaw),
              case .website(let id) = item else { return nil }
        return id
    }

    private var selectedChromeTab: ChromeTabItem {
        ChromeTabItem.from(storageToken: workspaceRaw) ?? .builtin(.email)
    }

    private var chromeSearchPrompt: String {
        switch selectedChromeTab {
        case .builtin(let tab):
            return tab.searchPrompt
        case .website:
            return "Search"
        }
    }

    private func isShowingBuiltin(_ tab: AppWorkspace) -> Bool {
        shownWorkspaceRaw == tab.rawValue
    }

    private func isShowingWebsite(_ id: UUID) -> Bool {
        guard let item = ChromeTabItem.from(storageToken: shownWorkspaceRaw),
              case .website(let shownID) = item else { return false }
        return shownID == id
    }

    private var folder: MailFolder {
        get { store.selectedFolder }
        nonmutating set {
            if case .account(let accountID) = newValue {
                store.selectedFolder = .accountMailbox(accountID, .inbox)
            } else {
                store.selectedFolder = newValue
            }
        }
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
        store.unreadCounts()
    }

    private var toolbarModel: MailToolbarModel {
        MailToolbarModel(
            store: store,
            mailService: mailService,
            appearance: appearance,
            mailActionsEnabled: activeBuiltinWorkspace == .email,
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
            onPrintAsPDF: printSelectedMessageAsPDF,
            onMove: { destination in
                _ = moveMessages(Array(store.selectedMessageIDs), to: destination)
            }
        )
    }

    var body: some View {
        NavigationStack {
            decoratedWorkspace
        }
    }

    /// Split out of `body` so the compiler can type-check the workspace chrome.
    private var decoratedWorkspace: some View {
        workspaceLifecycle
    }

    private var workspaceChrome: some View {
        workspaceColumn
            .tint(appearance.accentColor)
            .background(appearance.windowBackground)
            .background(WindowMinimumWidth(width: windowMinimumWidth))
            .preferredColorScheme(appearance.preferredColorScheme)
            // Title omitted — workspace name already appears in the leading tab switcher.
            .navigationTitle("")
            .searchable(text: $searchText, placement: .toolbar, prompt: chromeSearchPrompt)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    ToolbarScreenshotControls()
                }
            }
            .safeAreaInset(edge: .bottom) {
                transferStatusBar
            }
    }

    private var workspaceSheets: some View {
        workspaceChrome
            .sheet(isPresented: $showSettings, onDismiss: {
                settingsTabHint = nil
                settingsAccountID = nil
            }) {
                settingsSheet
            }
            .sheet(isPresented: $showAttachments) {
                AttachmentsSheet(attachments: selectedMessage?.viewableAttachments ?? [])
            }
            .sheet(item: $renameChromeTab) { tab in
                chromeTabRenameSheet(for: tab)
            }
            .sheet(item: $chromeTabColorEdit) { edit in
                chromeTabColorSheet(for: edit)
            }
    }

    private var photoNotifications: some View {
        workspaceSheets
            .onReceive(NotificationCenter.default.publisher(for: .dagoDeskOpenPhotoEditor)) { _ in
                workspace = .photo
            }
    }

    private var workspaceNotifications: some View {
        photoNotifications
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenSettingsTab), perform: handleOpenSettings)
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenBrowserURL), perform: handleOpenBrowserURL)
            .onReceive(NotificationCenter.default.publisher(for: .dagoDeskShowBrowserFavorites)) { _ in
                workspace = .browser
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoDeskOpenContact), perform: handleOpenContact)
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenMapAddress)) { _ in
                workspace = .map
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenCalendar)) { _ in
                workspace = .calendar
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenPDF)) { _ in
                workspace = .pdf
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenDocuments)) { _ in
                workspace = .documents
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenVideoEditor)) { _ in
                workspace = .video
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailOpenAudioEditor)) { _ in
                workspace = .audio
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailImportCalendar)) { _ in
                workspace = .calendar
                importCalendarFilesFromPanel()
            }
    }

    private var workspaceLifecycle: some View {
        workspaceNotifications
            .onSubmit(of: .search) {
                handleSearchSubmit()
            }
            .task(id: mailCheckIntervalMinutes) {
                await runAutoMailCheckLoop()
            }
            .task {
                await preloadChromeWorkspaces()
            }
            .onAppear {
                handleAppear()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailSend)) { _ in
                startSend()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailImportMail)) { _ in
                startMailImport()
            }
            .onChange(of: store.focusedMessageID) { _, newValue in
                handleFocusedMessageChange(newValue)
            }
            .onChange(of: searchText) { _, newValue in
                searchTextByWorkspace[workspaceRaw] = newValue
            }
            .onChange(of: workspaceRaw, handleWorkspaceChange)
            .onChange(of: shownWorkspaceRaw) { _, newValue in
                FilesSpacePreview.shared.noteWorkspace(newValue)
            }
    }

    private func startMailImport() {
        searchTextByWorkspace[AppWorkspace.email.rawValue] = ""
        if workspaceRaw == AppWorkspace.email.rawValue {
            searchText = ""
        } else {
            workspace = .email
        }
        Task { await mailService.importMail() }
    }

    private func handleOpenContact(_ note: Notification) {
        searchTextByWorkspace[AppWorkspace.contacts.rawValue] = ""
        if workspaceRaw == AppWorkspace.contacts.rawValue {
            searchText = ""
        } else {
            workspace = .contacts
        }
    }

    private func handleOpenSettings(_ note: Notification) {
        settingsTabHint = note.userInfo?["tab"] as? String
        if let raw = note.userInfo?["accountID"] as? String {
            settingsAccountID = UUID(uuidString: raw)
        } else {
            settingsAccountID = nil
        }
        showSettings = true
    }

    private func handleOpenBrowserURL(_ note: Notification) {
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

    private func handleSearchSubmit() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if activeBuiltinWorkspace == .map {
            MapSessionController.shared.openAddress(query)
        } else if activeBuiltinWorkspace == .pdf {
            PDFViewerSession.shared.find(query)
        } else if activeBuiltinWorkspace == .stocks {
            StockBoard.shared.addTicker(query)
            searchText = ""
        }
    }

    private func handleAppear() {
        store.loadIfNeeded()
        appearance.adoptSharedWorkspaceTabColors(for: orderedChromeTabs.map(\.storageToken))
        Self.restoreChromeIfNeeded(workspaceRaw: $workspaceRaw)
        persistWorkspace()
        if store.selectedMessageIDs.isEmpty,
           let first = store.messages(in: folder).first?.id {
            store.selectMessages([first], focusing: first)
        }
        shownWorkspaceRaw = workspaceRaw
        FilesSpacePreview.shared.noteWorkspace(shownWorkspaceRaw)
        if let builtin = activeBuiltinWorkspace {
            mountedWorkspaces.insert(builtin)
        }
        if let siteID = activeWebsiteID {
            mountedWebsiteIDs.insert(siteID)
        }
        if searchTextByWorkspace[workspaceRaw] == nil {
            searchTextByWorkspace[workspaceRaw] = searchText
        } else {
            searchText = searchTextByWorkspace[workspaceRaw] ?? ""
        }
        EditorSpacebarMonitor.install()
        StockBoard.shared.start()
    }

    private func handleFocusedMessageChange(_ newValue: UUID?) {
        guard let newValue else { return }
        // Let the row highlight and reading pane paint before the mailbox update.
        Task { @MainActor in
            await Task.yield()
            guard store.focusedMessageID == newValue else { return }
            try? store.markRead(newValue, isRead: true)
        }
        Task { await mailService.ensureAttachments(for: newValue) }
    }

    private func handleWorkspaceChange(_ oldValue: String, _ newValue: String) {
        searchTextByWorkspace[oldValue] = searchText
        searchText = searchTextByWorkspace[newValue] ?? ""
        // A workspace that is already prepared can appear with the tab.
        if chromeWorkspaceIsMounted(newValue) {
            showChromeWorkspace(newValue)
            scheduleWorkspacePersist()
            return
        }
        // Let the selected tab paint before a first visit starts loading.
        DispatchQueue.main.async {
            guard workspaceRaw == newValue else { return }
            showChromeWorkspace(newValue)
            scheduleWorkspacePersist()
        }
    }

    /// Save the selected tab after the destination has had a turn to paint.
    /// Writing this during the click made every `@AppStorage` view update first.
    private func scheduleWorkspacePersist() {
        guard !workspacePersistScheduled else { return }
        workspacePersistScheduled = true
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                self.workspacePersistScheduled = false
                self.persistWorkspace()
            }
        }
    }

    private func persistWorkspace() {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: "dagomail.workspace") != workspaceRaw else { return }
        defaults.set(workspaceRaw, forKey: "dagomail.workspace")
    }

    private var settingsSheet: some View {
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
                if settings.isConfigured {
                    store.selectedFolder = .accountMailbox(settings.id, .inbox)
                    Task { await mailService.checkMail() }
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
            initialTabRaw: settingsTabHint,
            initialAccountID: settingsAccountID
        )
        .environmentObject(appearance)
        .environmentObject(SignatureStore.shared)
        .environmentObject(SavedAddressStore.shared)
        .environmentObject(MailBlacklistStore.shared)
        .environmentObject(BrowserFavoritesStore.shared)
        .environmentObject(BrowserVisitHistoryStore.shared)
        .environmentObject(CalendarStore.shared)
        .environmentObject(SavedWebsitesStore.shared)
        .environmentObject(WebsiteWorkspaceStore.shared)
        .frame(width: SettingsView.preferredWidth, height: SettingsView.preferredHeight)
    }

    /// Tabs above the active workspace and the right side rail.
    private var workspaceColumn: some View {
        WindowWidthReader { _ in
            workspaceColumnStack
        }
    }

    private var workspaceColumnStack: some View {
        VStack(spacing: 0) {
            // Hard chrome — not toolbar / safeAreaInset (those were disappearing on macOS).
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    workspaceTabs
                }
                .onAppear {
                    revealSelectedChromeTab(proxy)
                }
                .onChange(of: shownWorkspaceRaw) { _, _ in
                    revealSelectedChromeTab(proxy)
                }
            }
            .frame(height: workspaceTabBarHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appearance.themeTemplate.chromeBackground)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(appearance.themeTemplate.hairline)
                    .frame(height: 1)
            }
            .lineShadow()

            HStack(spacing: 0) {
                workspaceCanvas
                if showsRightSideRail {
                    linksRail
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Built-in workspaces and pinned website tabs, kept alive after the first visit.
    /// Hidden pages stay mounted in their own hosting views and are not laid out again until shown.
    private var workspaceCanvas: some View {
        KeptAliveWorkspaceCanvas(
            visibleID: shownWorkspaceRaw,
            pages: keptAliveCanvasPages,
            store: store,
            mailService: mailService,
            appearance: appearance
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .messagesCalendarDropShield(isEnabled: !isShowingBuiltin(.calendar) && !isShowingBuiltin(.documents))
        .zIndex(0)
    }

    private var keptAliveCanvasPages: [KeptAliveCanvasPage] {
        var pages: [KeptAliveCanvasPage] = []
        for tab in AppWorkspace.allCases where mountedWorkspaces.contains(tab) || isShowingBuiltin(tab) {
            pages.append(
                KeptAliveCanvasPage(id: tab.rawValue) {
                    AnyView(self.builtinCanvasContent(tab))
                }
            )
        }
        for site in websiteWorkspaces.sites where mountedWebsiteIDs.contains(site.id) || isShowingWebsite(site.id) {
            let siteID = site.id
            pages.append(
                KeptAliveCanvasPage(id: ChromeTabItem.website(siteID).storageToken) {
                    AnyView(self.websiteCanvasContent(siteID))
                }
            )
        }
        return pages
    }

    @ViewBuilder
    private func builtinCanvasContent(_ tab: AppWorkspace) -> some View {
        switch tab {
        case .email: emailWorkspace
        case .contacts: contactsWorkspace
        case .calendar: calendarWorkspace
        case .browser: browserWorkspace
        case .video: videoWorkspace
        case .audio: audioWorkspace
        case .download: downloadWorkspace
        case .calculator: calculatorWorkspace
        case .map: mapWorkspace
        case .altirra: altirraWorkspace
        case .systems: systemsWorkspace
        case .pdf: pdfWorkspace
        case .documents: documentsWorkspace
        case .stocks: stocksWorkspace
        case .photo: photoWorkspace
        }
    }

    @ViewBuilder
    private func websiteCanvasContent(_ id: UUID) -> some View {
        if let site = websiteWorkspaces.sites.first(where: { $0.id == id }) {
            websiteLayer(site.id) {
                WebsiteWorkspaceView(site: site, isWorkspaceVisible: isShowingWebsite(site.id))
            }
        }
    }

    private var emailWorkspace: some View {
        workspaceLayer(.email) {
            VStack(spacing: 0) {
                MailTopToolbar(model: toolbarModel)
                mainSplit
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var contactsWorkspace: some View {
        workspaceLayer(.contacts) {
            AddressBookView(searchText: $searchText, isWorkspaceVisible: isShowingBuiltin(.contacts))
        }
    }

    private var calendarWorkspace: some View {
        workspaceLayer(.calendar) {
            CalendarView(isWorkspaceVisible: isShowingBuiltin(.calendar))
        }
    }

    private var browserWorkspace: some View {
        workspaceLayer(.browser) {
            BrowserView(isWorkspaceVisible: isShowingBuiltin(.browser))
        }
    }

    private var videoWorkspace: some View {
        workspaceLayer(.video) {
            WorkspaceFilesLayout(kind: .video, isVisible: isShowingBuiltin(.video)) {
                MediaDownloadSidebarLayout(kind: .video, isVisible: isShowingBuiltin(.video)) {
                    VideoEditorView(isWorkspaceVisible: isShowingBuiltin(.video))
                }
            }
        }
    }

    private var audioWorkspace: some View {
        workspaceLayer(.audio) {
            WorkspaceFilesLayout(kind: .audio, isVisible: isShowingBuiltin(.audio)) {
                MediaDownloadSidebarLayout(kind: .audio, isVisible: isShowingBuiltin(.audio)) {
                    AudioEditorView(isWorkspaceVisible: isShowingBuiltin(.audio))
                }
            }
        }
    }

    private var downloadWorkspace: some View {
        workspaceLayer(.download) {
            MediaDownloadView()
        }
    }

    private var calculatorWorkspace: some View {
        workspaceLayer(.calculator) {
            CalculatorView(isWorkspaceVisible: isShowingBuiltin(.calculator))
        }
    }

    private var mapWorkspace: some View {
        workspaceLayer(.map) {
            MapWorkspaceView()
        }
    }

    private var altirraWorkspace: some View {
        workspaceLayer(.altirra) {
            EmulatorWorkspaceView(isWorkspaceVisible: isShowingBuiltin(.altirra))
        }
    }

    private var systemsWorkspace: some View {
        workspaceLayer(.systems) {
            OSEmulatorWorkspaceView(isWorkspaceVisible: isShowingBuiltin(.systems))
        }
    }

    private var pdfWorkspace: some View {
        workspaceLayer(.pdf) {
            WorkspaceFilesLayout(kind: .pdf, isVisible: isShowingBuiltin(.pdf)) {
                PDFViewerView(isWorkspaceVisible: isShowingBuiltin(.pdf))
            }
        }
    }

    private var documentsWorkspace: some View {
        workspaceLayer(.documents) {
            OfficeWorkspaceView(
                isWorkspaceVisible: isShowingBuiltin(.documents),
                searchText: searchText
            )
        }
    }

    private var stocksWorkspace: some View {
        workspaceLayer(.stocks) {
            StocksView(isWorkspaceVisible: isShowingBuiltin(.stocks))
        }
    }

    private var photoWorkspace: some View {
        workspaceLayer(.photo) {
            WorkspaceFilesLayout(kind: .photo, isVisible: isShowingBuiltin(.photo)) {
                MediaDownloadSidebarLayout(kind: .image, isVisible: isShowingBuiltin(.photo)) {
                    PhotoWorkspaceView(isWorkspaceVisible: isShowingBuiltin(.photo))
                }
            }
        }
    }

    /// Keep each visited workspace alive so pages don’t reload on tab switch.
    /// The canvas shows one page and leaves the others hidden, with their state kept.
    @ViewBuilder
    private func workspaceLayer<Content: View>(
        _ tab: AppWorkspace,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let visible = isShowingBuiltin(tab)
        if mountedWorkspaces.contains(tab) || visible {
            content()
                .ambientEffects(enabled: visible)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
        }
    }

    @ViewBuilder
    private func websiteLayer<Content: View>(
        _ id: UUID,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let visible = isShowingWebsite(id)
        if mountedWebsiteIDs.contains(id) || visible {
            content()
                .ambientEffects(enabled: visible)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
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
        .lineShadow()
    }

    /// Unread Inbox messages (Email workspace tab badge + Dock badge).
    private var totalUnreadEmailCount: Int {
        store.unreadInboxCount
    }

    /// Each workspace tab overlaps the tab on its right, including when that tab is active.
    private var workspaceTabOverlap: CGFloat { FolderTabShape.defaultFlare * 2 }

    /// Fixed strip height so the horizontal tab scroll view cannot stretch the window.
    private var workspaceTabBarHeight: CGFloat {
        max(48, appearance.workspaceTabIconPointSize + 32)
    }

    /// Email / Calendar / Browser / Calculator / Map / pinned websites — folder-card tabs.
    private var workspaceTabRow: some View {
        OverlappingTabLayout(overlap: workspaceTabOverlap) {
            ForEach(Array(orderedChromeTabs.enumerated()), id: \.element.id) { index, tab in
                chromeTabChip(tab, isLeftmost: index == 0)
                    .tabWidthEase(animateFromZero: workspaceTabWidthEaseReady)
                    .id(tab.id)
                    .topTabBounds()
                    .zIndex(
                        chromeTabStackZIndex(for: tab, index: index)
                            + (workspaceTabShowsInsertionLine(tab) ? 100 : 0)
                    )
            }

            Color.clear
                .frame(width: 28, height: 36)
                .overlay(alignment: .leading) {
                    if workspaceTabDropAtEnd {
                        TabReorderWhiteLine(edge: .leading)
                    }
                }
                .onDrop(
                    of: [.plainText, .text, .utf8PlainText, .url],
                    isTargeted: $workspaceTabDropAtEnd
                ) { providers in
                    handleChromeTabBarDrop(providers: providers, before: nil)
                }
        }
    }

    private var workspaceTabs: some View {
        workspaceTabRow
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .padding(.top, 4)
            .padding(.bottom, 0)
            .onAppear {
                DispatchQueue.main.async {
                    workspaceTabWidthEaseReady = true
                }
            }
            .topTabLights()
            .background {
                // Whole strip accepts Browser favorite / page-tab drops.
                Color.clear
                    .onDrop(
                        of: [.plainText, .text, .utf8PlainText, .url],
                        isTargeted: .constant(false)
                    ) { providers in
                        handleChromeTabBarDrop(providers: providers, before: nil)
                    }
            }
    }

    private func chromeTabStackZIndex(for tab: ChromeTabItem, index: Int) -> Double {
        // Each tab draws above the tab on its right, including the selected tab.
        Double(orderedChromeTabs.count - index)
    }

    private func chromeTabChip(_ tab: ChromeTabItem, isLeftmost: Bool) -> some View {
        let active = selectedChromeTab == tab
        let shape = FolderTabShape()
        let title = chromeTabTitle(tab)
        let darkChrome = TabReorderChrome.darkChrome(appearance)
        let hovering = hoveredWorkspaceTabID == tab.id
        let photoVideoDrop = tab == .builtin(.video) && tabSaveDrag.hoveredVideoTab
        let fillColor: Color = {
            if active || photoVideoDrop {
                if let custom = appearance.workspaceTabActiveFill(for: tab.storageToken) {
                    return custom
                }
                return appearance.mailboxIconColor.opacity(
                    appearance.preferredColorScheme == .dark
                        || appearance.themeTemplate == .italian
                        || appearance.themeTemplate == .tron
                        ? 0.62
                        : 0.78
                )
            }
            if hovering {
                return TabReorderChrome.hoverFill(darkChrome: darkChrome)
            }
            if let custom = appearance.workspaceTabInactiveFill(for: tab.storageToken) {
                return custom
            }
            return Color.primary.opacity(0.1)
        }()
        let borderColor: Color = {
            return appearance.themeTemplate.hairline.opacity(0.8)
        }()

        let chip = Button {
            selectChromeTab(tab)
        } label: {
            HStack(spacing: 6) {
                chromeTabLeadingIcon(for: tab, active: active)
                Text(title)
                    .font(appearance.workspaceTabFont)
                    .foregroundStyle(
                        active
                            ? Color.primary
                            : Color.primary.opacity(0.85)
                    )
                    .lineLimit(1)
            }
            .padding(.leading, FolderTabShape.defaultFlare + 12)
            .padding(.trailing, FolderTabShape.defaultFlare + 16)
            .padding(.vertical, 10)
            .background {
                ZStack {
                    shape.fill(appearance.themeTemplate.chromeBackground)
                    shape.fill(fillColor)
                    // The leftmost Email tab keeps its fill. Its outline reads as a stray frame, so it is left off.
                    if !(isLeftmost && tab == .builtin(.email)) {
                        shape.stroke(
                            borderColor,
                            lineWidth: 1
                        )
                    }
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .folderTabRightShadow()
        .overlay {
            if workspaceTabShowsInsertionLine(tab) {
                TabReorderWhiteLine(edge: .leading)
            }
        }
        .overlay {
            if photoVideoDrop {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.12, green: 0.72, blue: 0.28))
                    Image(systemName: "plus")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 16, height: 16)
                .allowsHitTesting(false)
            }
        }
        .background {
            if tab == .builtin(.video) {
                VideoWorkspaceTabDropTarget()
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredWorkspaceTabID = tab.id
            } else if hoveredWorkspaceTabID == tab.id {
                hoveredWorkspaceTabID = nil
            }
        }
        .help(chromeTabHelp(for: tab))
        .contextMenu { chromeTabMenu(tab) }
        return chromeTabInteractions(chip, tab: tab)
    }

    private func workspaceTabShowsInsertionLine(_ tab: ChromeTabItem) -> Bool {
        workspaceTabReorderDropID == tab.id && draggingWorkspaceTabID != tab.id
    }

    private func chromeTabInteractions<Content: View>(_ chip: Content, tab: ChromeTabItem) -> some View {
        chip
            .overlay {
                ImmediateTabClick(stackOrder: chromeTabStackZIndex(for: tab, index: orderedChromeTabs.firstIndex(of: tab) ?? 0)) {
                    selectChromeTab(tab)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }
            .onDrag {
                draggingWorkspaceTabID = tab.id
                return makeChromeTabDragProvider(for: tab)
            }
            .onDrop(
                of: [.plainText, .text, .utf8PlainText, .url],
                isTargeted: Binding(
                    get: { workspaceTabReorderDropID == tab.id },
                    set: { targeted in
                        if targeted {
                            workspaceTabReorderDropID = tab.id
                            workspaceTabDropAtEnd = false
                        } else if workspaceTabReorderDropID == tab.id {
                            workspaceTabReorderDropID = nil
                        }
                    }
                )
            ) { providers in
                handleChromeTabBarDrop(providers: providers, before: tab)
            }
            .messagesCalendarDrop(
                isEnabled: tab == .builtin(.calendar) || tab == .builtin(.documents),
                inset: FolderTabShape.defaultFlare
            ) { pasteboard in
                dropMessagesCalendarEvent(pasteboard, on: tab)
            }
            .dagoDeskFileTabDrop(
                program: fileProgram(for: tab),
                inset: FolderTabShape.defaultFlare,
                onHoverMatch: { selectChromeTab(tab) }
            ) { pasteboard in
                dropFiles(pasteboard, on: tab)
            }
    }

    private func fileProgram(for tab: ChromeTabItem) -> DagoDeskFileProgram? {
        guard case .builtin(let workspace) = tab else { return nil }
        return DagoDeskFileProgram(rawValue: workspace.rawValue)
    }

    /// Opens a matching file dropped on its program tab. Other tabs leave the file closed.
    private func dropFiles(_ pasteboard: NSPasteboard, on tab: ChromeTabItem) -> Bool {
        guard let program = fileProgram(for: tab) else { return false }
        let opened = DagoDeskFileOpening.openDropped(pasteboard, on: program)
        if opened { selectChromeTab(tab) }
        return opened
    }

    /// Calendar imports a Messages event dropped on its tab. Documents saves it in the Files folder.
    private func dropMessagesCalendarEvent(_ pasteboard: NSPasteboard, on tab: ChromeTabItem) -> Bool {
        let handled = tab == .builtin(.documents)
            ? MessagesCalendarDrop.saveToDocuments(pasteboard)
            : MessagesCalendarDrop.importDrop(pasteboard)
        if handled { selectChromeTab(tab) }
        return handled
    }

    @ViewBuilder
    private func chromeTabMenu(_ tab: ChromeTabItem) -> some View {
        Button("Rename…") {
            beginRenameChromeTab(tab)
        }
        if chromeTabHasCustomTitle(tab) {
            Button("Reset Name") {
                resetChromeTabTitle(tab)
            }
        }
        Divider()
        Button("Active Tab Color…") {
            chromeTabColorEdit = ChromeTabColorEdit(tab: tab, active: true)
        }
        Button("Inactive Tab Color…") {
            chromeTabColorEdit = ChromeTabColorEdit(tab: tab, active: false)
        }
        if appearance.hasCustomWorkspaceTabColors(for: tab.storageToken) {
            Button("Reset Tab Colors") {
                appearance.resetWorkspaceTabColors(for: tab.storageToken)
            }
        }
        if case .website(let id) = tab {
            Divider()
            Button("Remove from Top Tabs", role: .destructive) {
                removeWebsiteChromeTab(id)
            }
        }
    }

    private func chromeTabTitle(_ tab: ChromeTabItem) -> String {
        switch tab {
        case .builtin(let workspace):
            if let custom = customBuiltinTabTitle(for: workspace) {
                return custom
            }
            return workspace.rawValue
        case .website(let id):
            return websiteWorkspaces.site(id: id)?.displayTitle ?? "Website"
        }
    }

    private func chromeTabHelp(for tab: ChromeTabItem) -> String {
        switch tab {
        case .builtin(let workspace):
            let base: String
            if workspace == .email && totalUnreadEmailCount > 0 {
                base = "\(chromeTabTitle(tab)) — \(totalUnreadEmailCount) unread"
            } else {
                base = chromeTabTitle(tab)
            }
            return "\(base). Drag to rearrange. Right-click to rename or change tab colors. Drop a favorite or page tab here to pin a website."
        case .website(let id):
            let title = websiteWorkspaces.site(id: id)?.displayTitle ?? "Website"
            return "\(title). Drag to rearrange. Right-click to rename, change tab colors, or remove."
        }
    }

    private var storedBuiltinTabTitles: [String: String] {
        get {
            guard let data = workspaceTabTitlesRaw.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([String: String].self, from: data)
            else { return [:] }
            return decoded
        }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue),
               let raw = String(data: data, encoding: .utf8) {
                workspaceTabTitlesRaw = raw
            }
        }
    }

    private func customBuiltinTabTitle(for workspace: AppWorkspace) -> String? {
        let trimmed = storedBuiltinTabTitles[workspace.rawValue]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func chromeTabHasCustomTitle(_ tab: ChromeTabItem) -> Bool {
        switch tab {
        case .builtin(let workspace):
            return customBuiltinTabTitle(for: workspace) != nil
        case .website(let id):
            guard let site = websiteWorkspaces.site(id: id) else { return false }
            let host = URL(string: site.urlString)?.host ?? ""
            let title = site.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return !title.isEmpty && title != host && title != "Website"
        }
    }

    private func beginRenameChromeTab(_ tab: ChromeTabItem) {
        renameChromeTabText = chromeTabTitle(tab)
        renameChromeTab = tab
    }

    private func applyChromeTabRename() {
        guard let tab = renameChromeTab else { return }
        let trimmed = renameChromeTabText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch tab {
        case .builtin(let workspace):
            var titles = storedBuiltinTabTitles
            if trimmed == workspace.rawValue {
                titles.removeValue(forKey: workspace.rawValue)
            } else {
                titles[workspace.rawValue] = trimmed
            }
            storedBuiltinTabTitles = titles
        case .website(let id):
            websiteWorkspaces.update(id: id, title: trimmed)
        }
        renameChromeTab = nil
    }

    private func resetChromeTabTitle(_ tab: ChromeTabItem) {
        switch tab {
        case .builtin(let workspace):
            var titles = storedBuiltinTabTitles
            titles.removeValue(forKey: workspace.rawValue)
            storedBuiltinTabTitles = titles
        case .website(let id):
            guard let site = websiteWorkspaces.site(id: id) else { return }
            let fallback = WebsiteWorkspaceStore.preferredTitle("", urlString: site.urlString)
            websiteWorkspaces.update(id: id, title: fallback)
        }
    }

    private func chromeTabColorSheet(for edit: ChromeTabColorEdit) -> some View {
        let selected = appearance.workspaceTabColorRGB(for: edit.tab.storageToken, active: edit.active)
        return VStack(alignment: .leading, spacing: 16) {
            Text(edit.active ? "Active Tab Color" : "Inactive Tab Color")
                .font(.headline)
            Text("Standard")
                .font(.subheadline.weight(.semibold))
            chromeTabSwatchRow(AppearanceSettings.workspaceTabStandardColors, selected: selected, edit: edit)
            Text("Pastel")
                .font(.subheadline.weight(.semibold))
            chromeTabSwatchRow(AppearanceSettings.workspaceTabPastelColors, selected: selected, edit: edit)
            HStack {
                Button("Default") {
                    appearance.setWorkspaceTabColor(-1, for: edit.tab.storageToken, active: edit.active)
                    chromeTabColorEdit = nil
                }
                Spacer()
                Button("Done") { chromeTabColorEdit = nil }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func chromeTabSwatchRow(
        _ colors: [(name: String, rgb: UInt32)],
        selected: Int,
        edit: ChromeTabColorEdit
    ) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
            ForEach(colors, id: \.rgb) { swatch in
                let isSelected = selected == Int(swatch.rgb)
                Button {
                    appearance.setWorkspaceTabColor(Int(swatch.rgb), for: edit.tab.storageToken, active: edit.active)
                } label: {
                    VStack(spacing: 4) {
                        Circle()
                            .fill(AppearanceSettings.color(fromRGB: swatch.rgb))
                            .frame(width: 26, height: 26)
                            .overlay {
                                Circle()
                                    .strokeBorder(isSelected ? Color.primary : Color.primary.opacity(0.25), lineWidth: isSelected ? 2.5 : 1)
                            }
                        Text(swatch.name)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .help(swatch.name)
            }
        }
    }

    private func chromeTabRenameSheet(for tab: ChromeTabItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Tab")
                .font(.headline)
            TextField("Tab name", text: $renameChromeTabText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(applyChromeTabRename)
            HStack {
                Spacer()
                Button("Cancel") { renameChromeTab = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: applyChromeTabRename)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(appearance.accentColor)
                    .disabled(renameChromeTabText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear {
            if renameChromeTabText.isEmpty {
                renameChromeTabText = chromeTabTitle(tab)
            }
        }
    }

    /// Keeps the selected top tab’s full label on screen when the row is wider than the window.
    private func revealSelectedChromeTab(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            proxy.scrollTo(shownWorkspaceRaw)
        }
    }

    private func selectChromeTab(_ tab: ChromeTabItem) {
        let token = tab.storageToken
        let alreadySelected = workspaceRaw == token
        guard !alreadySelected else { return }
        // Switch the workspace on this press. Animating the rest of the window made the tab feel late.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            workspaceRaw = token
            if chromeWorkspaceIsMounted(token) {
                shownWorkspaceRaw = token
            }
        }
    }

    private func chromeWorkspaceIsMounted(_ token: String) -> Bool {
        if let tab = AppWorkspace(rawValue: token) {
            return mountedWorkspaces.contains(tab)
        }
        if let item = ChromeTabItem.from(storageToken: token),
           case .website(let id) = item {
            return mountedWebsiteIDs.contains(id)
        }
        return false
    }

    private func showChromeWorkspace(_ token: String) {
        shownWorkspaceRaw = token
        if let tab = AppWorkspace(rawValue: token) {
            mountedWorkspaces.insert(tab)
        }
        if let item = ChromeTabItem.from(storageToken: token),
           case .website(let id) = item {
            mountedWebsiteIDs.insert(id)
        }
    }

    /// Prepare the other top tabs after the opening workspace is on screen, so opening one shows a page that is already built.
    private func preloadChromeWorkspaces() async {
        try? await Task.sleep(nanoseconds: 450_000_000)
        let builtins = [AppWorkspace.browser] + AppWorkspace.allCases.filter { $0 != .browser && $0 != .email }
        for tab in builtins {
            guard !Task.isCancelled else { return }
            if !mountedWorkspaces.contains(tab) {
                mountedWorkspaces.insert(tab)
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
        }
        for site in websiteWorkspaces.sites {
            guard !Task.isCancelled else { return }
            if !mountedWebsiteIDs.contains(site.id) {
                mountedWebsiteIDs.insert(site.id)
            }
            try? await Task.sleep(nanoseconds: 180_000_000)
        }
    }

    private static func chromeTabDragPayload(for tab: ChromeTabItem) -> String {
        workspaceTabDragPrefix + tab.storageToken
    }

    private static func chromeTab(fromDragPayload raw: String) -> ChromeTabItem? {
        guard raw.hasPrefix(workspaceTabDragPrefix) else { return nil }
        return ChromeTabItem.from(
            storageToken: String(raw.dropFirst(workspaceTabDragPrefix.count))
        )
    }

    private func makeChromeTabDragProvider(for tab: ChromeTabItem) -> NSItemProvider {
        let provider = NSItemProvider()
        let payload = Self.chromeTabDragPayload(for: tab)
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.plainText.identifier,
            visibility: .all
        ) { completion in
            completion(payload.data(using: .utf8), nil)
            return nil
        }
        return provider
    }

    private func handleChromeTabBarDrop(
        providers: [NSItemProvider],
        before target: ChromeTabItem?
    ) -> Bool {
        let dragging = NSPasteboard(name: .drag)
        if MessagesImageExport.isDragging, MessagesCalendarDrop.isCalendarDrag(dragging) {
            workspaceTabReorderDropID = nil
            workspaceTabDropAtEnd = false
            draggingWorkspaceTabID = nil
            guard let target, target == .builtin(.calendar) || target == .builtin(.documents) else { return false }
            return dropMessagesCalendarEvent(dragging, on: target)
        }
        if DagoDeskFileOpening.isFileDrag(dragging) {
            workspaceTabReorderDropID = nil
            workspaceTabDropAtEnd = false
            draggingWorkspaceTabID = nil
            guard let target else { return false }
            return dropFiles(dragging, on: target)
        }
        if let textProvider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }) {
            textProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let raw = Self.string(fromDropItem: item)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async {
                    defer {
                        workspaceTabReorderDropID = nil
                        workspaceTabDropAtEnd = false
                        draggingWorkspaceTabID = nil
                    }
                    guard let raw else { return }
                    if let dragged = Self.chromeTab(fromDragPayload: raw) {
                        moveChromeTab(dragged, before: target)
                        return
                    }
                    if let site = resolveWebsiteDrop(fromPlainText: raw) {
                        pinWebsiteTab(title: site.title, urlString: site.url, before: target)
                    }
                }
            }
            return true
        }

        if let urlProvider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.url.identifier)
        }) {
            urlProvider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                let url: URL?
                if let value = item as? URL {
                    url = value
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }
                guard let url else { return }
                DispatchQueue.main.async {
                    workspaceTabReorderDropID = nil
                    workspaceTabDropAtEnd = false
                    draggingWorkspaceTabID = nil
                    pinWebsiteTab(
                        title: url.host ?? "Website",
                        urlString: url.absoluteString,
                        before: target
                    )
                }
            }
            return true
        }
        return false
    }

    private func resolveWebsiteDrop(fromPlainText raw: String) -> (title: String, url: String)? {
        if let tabID = BrowserDragPayload.tabID(fromDragPayload: raw),
           let tab = BrowserSessionController.shared.tabs.first(where: { $0.id == tabID }) {
            return (tab.displayTitle, tab.urlString)
        }
        if let favoriteID = BrowserDragPayload.favoriteID(fromDragPayload: raw),
           let favorite = BrowserFavoritesStore.shared.favorites.first(where: { $0.id == favoriteID }) {
            return (favorite.displayTitle, favorite.urlString)
        }
        if raw.hasPrefix(Self.workspaceTabDragPrefix) {
            return nil
        }
        let normalized = BrowserFavoritesStore.normalizedURLString(raw)
        guard !normalized.isEmpty,
              let url = URL(string: normalized),
              url.scheme == "http" || url.scheme == "https"
        else { return nil }
        return (url.host ?? "Website", normalized)
    }

    private func pinWebsiteTab(title: String, urlString: String, before target: ChromeTabItem?) {
        guard let site = websiteWorkspaces.add(title: title, urlString: urlString) else { return }
        let item = ChromeTabItem.website(site.id)
        var order = orderedChromeTabs
        if let existing = order.firstIndex(of: item) {
            order.remove(at: existing)
        }
        if let target, let to = order.firstIndex(of: target) {
            order.insert(item, at: to)
        } else {
            order.append(item)
        }
        persistChromeTabOrder(order)
        selectChromeTab(item)
    }

    private func removeWebsiteChromeTab(_ id: UUID) {
        if activeWebsiteID == id {
            workspaceRaw = AppWorkspace.browser.rawValue
        }
        websiteWorkspaces.remove(id: id)
        mountedWebsiteIDs.remove(id)
        var order = orderedChromeTabs.filter {
            if case .website(let siteID) = $0 { return siteID != id }
            return true
        }
        // Ensure builtins remain present.
        for workspace in AppWorkspace.defaultOrder {
            let item = ChromeTabItem.builtin(workspace)
            if !order.contains(item) {
                order.append(item)
            }
        }
        persistChromeTabOrder(order)
    }

    private func moveChromeTab(_ tab: ChromeTabItem, before target: ChromeTabItem?) {
        if let target, tab == target { return }
        var order = orderedChromeTabs
        guard let from = order.firstIndex(of: tab) else { return }
        order.remove(at: from)
        if let target, let to = order.firstIndex(of: target) {
            order.insert(tab, at: to)
        } else {
            order.append(tab)
        }
        persistChromeTabOrder(order)
    }

    private func persistChromeTabOrder(_ order: [ChromeTabItem]) {
        workspaceTabOrderRaw = order.map(\.storageToken).joined(separator: ",")
    }

    private static func string(fromDropItem item: NSSecureCoding?) -> String? {
        if let string = item as? String { return string }
        if let data = item as? Data { return String(data: data, encoding: .utf8) }
        if let data = item as? NSData { return String(data: data as Data, encoding: .utf8) }
        return nil
    }

    @ViewBuilder
    private func chromeTabLeadingIcon(for tab: ChromeTabItem, active: Bool) -> some View {
        let iconSize = appearance.workspaceTabIconPointSize
        let iconColor = active ? Color.white : appearance.mailboxIconColor
        switch tab {
        case .builtin(let workspace):
            let icon = Image(systemName: workspace.systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: iconSize, height: iconSize)

            if workspace == .email {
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
                        ? "\(chromeTabTitle(.builtin(.email))), \(totalUnreadEmailCount) unread"
                        : chromeTabTitle(.builtin(.email))
                )
            } else {
                icon
            }
        case .website:
            Image(systemName: "globe")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: iconSize, height: iconSize)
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

    /// The window can be narrowed. Side columns shrink so the left and right edges stay visible.
    private var windowMinimumWidth: CGFloat { 720 }

    /// Trailing Weather | Games | Messages column on Email, Address Book, Calendar, and Browser.
    private var showsRightSideRail: Bool {
        switch AppWorkspace(rawValue: shownWorkspaceRaw) {
        case .email, .contacts, .calendar, .browser:
            return true
        default:
            return false
        }
    }

    /// Trailing Weather | Games | Messages column.
    private var linksRail: some View {
        RightSideRail(page: shownWorkspaceRaw)
            .frame(maxHeight: .infinity)
    }

    private var mainSplit: some View {
        WorkspacePaneReader {
            mailColumns
        }
    }

    private var mailColumns: some View {
        MailColumnSplit(
            mailboxWidth: mailboxColumnWidth,
            listWidth: messageListColumnWidth
        ) { mailbox, list in
            mailSplit(mailboxWidth: mailbox, listWidth: list)
        }
    }

    private func mailSplit(mailboxWidth: CGFloat, listWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            SidebarView(
                selection: $store.selectedFolder,
                counts: folderCounts,
                onDropMessage: { ids, destination in
                    moveMessages(ids, to: destination)
                }
            )
            .frame(width: mailboxWidth)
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

            mailListColumn(width: listWidth)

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

            mailDetailColumn
            // No full-box outline on detail — that drew the dark bar across list + reading pane.
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func mailListColumn(width listWidth: CGFloat) -> some View {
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
                },
                onOpenMessage: { message in
                    openMessageFromList(message)
                }
            )
            .id(folder.id)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: listWidth)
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
    }

    private var mailDetailColumn: some View {
        MessageDetailView(
            message: selectedMessage,
            isWorkspaceVisible: isShowingBuiltin(.email),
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
    }

    private func printSelectedMessage() {
        guard let message = selectedMessage else { return }
        MailMessagePrinter.print(message)
    }

    private func printSelectedMessageAsPDF() {
        guard let message = selectedMessage else { return }
        MailMessagePrinter.savePDF(message)
    }

    private func presentCompose(_ mode: ComposeMode) {
        let sessionID = ComposeSessionStore.shared.register(mode)
        openWindow(id: "compose", value: sessionID)
    }

    /// Single click still shows the reading pane. Double-click opens a separate window,
    /// or compose when the row is a draft.
    private func openMessageFromList(_ message: MailMessage) {
        if message.folder == .drafts {
            presentCompose(.draft(message))
            return
        }
        presentMessageReader(message.id)
    }

    private func presentMessageReader(_ messageID: UUID) {
        if MessageReaderWindows.bringExistingToFront(messageID: messageID) {
            return
        }
        openWindow(id: "message-reader", value: messageID)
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
        let urls = panel.urls
        let showBar = !urls.isEmpty
        if showBar {
            TransferStatus.beginImport(
                title: "Importing calendar…",
                detail: TransferStatusController.count(urls.count, "file"),
                fraction: 0
            )
        }
        Task { await finishCalendarImport(urls, showBar: showBar) }
    }

    private func finishCalendarImport(_ urls: [URL], showBar: Bool) async {
        var total = 0
        var failures: [String] = []
        for (index, url) in urls.enumerated() {
            if showBar {
                TransferStatus.step(
                    title: "Importing \(url.lastPathComponent)…",
                    detail: "\(index + 1) of \(urls.count)",
                    done: index,
                    total: urls.count
                )
            }
            let accessed = url.startAccessingSecurityScopedResource()
            let data = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: url)
            }.value
            if accessed { url.stopAccessingSecurityScopedResource() }
            do {
                guard let data else { throw CalendarICSImporter.ImportError.unreadable }
                let imported = try CalendarStore.shared.importICSData(data)
                total += imported.count
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if total > 0 {
            workspace = .calendar
        }
        if showBar {
            if failures.isEmpty {
                TransferStatus.succeed(
                    "Imported \(TransferStatusController.count(total, "event"))",
                    detail: urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
                )
            } else if total > 0 {
                TransferStatus.fail(
                    "Imported \(total) event(s) with some errors",
                    detail: failures.joined(separator: " ")
                )
            } else {
                TransferStatus.fail("Couldn’t import calendar file", detail: failures.joined(separator: " "))
            }
        } else if !failures.isEmpty {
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
        if folder.storageFolder == .drafts, let selectedMessage {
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
        guard !unique.isEmpty, !destination.isAccountMailbox else { return false }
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

    private var transferStatusBar: some View {
        VStack(spacing: 0) {
            MailImportStatusView()
            if activeBuiltinWorkspace == .email {
                statusBar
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
            .font(.system(size: 14))
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }
}

/// Space starts or pauses the visible Video or Audio player. Typing and web pages keep the key.
/// A file selected in the visible Files sidebar takes the spacebar for preview first.
private enum EditorSpacebarMonitor {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 49, !event.isARepeat else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            guard flags.isEmpty else { return event }
            guard NSApp.modalWindow == nil else { return event }
            let previewHandled = MainActor.assumeIsolated { () -> Bool in
                if FilesSpacePreview.shared.isPreviewOpen {
                    return FilesSpacePreview.shared.handleSpacebar()
                }
                // A file just clicked in the Files sidebar keeps the spacebar, even if the editor puts a text field back in focus.
                if textInputHasFocus() && !FilesSpacePreview.shared.sidebarReservedSpace {
                    return false
                }
                return FilesSpacePreview.shared.handleSpacebar()
            }
            if previewHandled { return nil }
            if textInputHasFocus() { return event }

            let workspace = MainActor.assumeIsolated { FilesSpacePreview.shared.currentWorkspace }
            if workspace == AppWorkspace.video.rawValue {
                MainActor.assumeIsolated {
                    VideoEditorSession.shared.togglePlay()
                }
                return nil
            }
            if workspace == AppWorkspace.audio.rawValue {
                MainActor.assumeIsolated {
                    AudioEditorSession.shared.togglePlay()
                }
                return nil
            }
            return event
        }
    }

    private static func textInputHasFocus() -> Bool {
        var responder: NSResponder? = NSApp.keyWindow?.firstResponder
        while let current = responder {
            if current is NSTextView || current is NSTextField || current is WKWebView {
                return true
            }
            responder = current.nextResponder
        }
        return false
    }
}
