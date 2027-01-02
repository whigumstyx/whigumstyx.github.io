import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Built-in web browser workspace with multiple page tabs.
struct BrowserView: View {
    /// False while another top tab is showing. Hidden pages stay loaded and stop drawing.
    var isWorkspaceVisible: Bool = true

    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var favorites: BrowserFavoritesStore
    @EnvironmentObject private var visitHistory: BrowserVisitHistoryStore
    @ObservedObject private var session = BrowserSessionController.shared
    @State private var addressText = ""
    @State private var showFavoritesManager = false
    @State private var favoritesDropTargeted = false
    /// Tab under a reorder drop (insert before this tab).
    @State private var tabReorderDropID: UUID?
    /// Dropping onto the trailing “Create New Tab” chip → move to end.
    @State private var tabReorderDropAtEnd = false
    @ObservedObject private var pageTabDrag = BrowserPageTabDrag.shared
    /// Page tab under the pointer, for the light hover fill.
    @State private var hoveredPageTabID: UUID?
    /// Favorite under a reorder drop (insert before this favorite).
    @State private var favoriteReorderDropID: UUID?
    @State private var favoriteReorderDropAtEnd = false
    /// Favorite under the pointer, for the light hover fill.
    @State private var hoveredFavoriteID: UUID?
    /// Favorite being dragged, so the insertion line can skip that favorite’s own slot.
    @State private var draggingFavoriteID: UUID?
    /// Makes sure one click on a favorite opens only one tab.
    @State private var favoriteClickGuard = SingleTabClickGuard()
    @State private var confirmClearHistory = false
    @State private var browserButtonsCustomizing = false
    @ObservedObject private var buttonBars = ButtonBarLayout.shared
    @ObservedObject private var downloads = BrowserDownloadStore.shared
    @ObservedObject private var pageMedia = BrowserPageMediaStore.shared
    @State private var renamingTabGroupID: UUID?
    @State private var tabGroupNameDraft = ""
    @State private var confirmClearCache = false
    @State private var confirmClearSiteData = false
    @State private var privacyStatus: String?
    @State private var showSiteSecurityPopover = false
    @State private var trackingProtectionOn = BrowserPrivacy.trackingProtectionEnabled
    /// Keep re-selecting the omnibox after Create New Tab until the web view finishes stealing focus.
    @State private var pendingAddressBarSelectAll = false
    @FocusState private var addressFocused: Bool
    @ObservedObject private var searchHistory = BrowserSearchHistoryStore.shared
    @State private var showAddressSuggestions = false
    @State private var addressQueryEdited = false
    @State private var syncingAddressText = false
    @State private var applyingSuggestionPreview = false
    @State private var addressDropdownHovered = false
    @State private var typedAddressQuery = ""
    @State private var relatedSearches: [String] = []
    @State private var relatedSearchQuery = ""
    @State private var highlightedSuggestionID: String?
    @State private var relatedSearchTask: Task<Void, Never>?
    @State private var addressSuggestionKeys = BrowserAddressSuggestionKeys()
    /// Window frames used to tell a click inside the address dropdown from a click outside it.
    @State private var addressFieldWindowFrame = CGRect.zero
    @State private var addressDropdownWindowFrame = CGRect.zero
    /// Address-bar height, used to place the recent-URL dropdown below the field.
    @State private var addressBarHeight: CGFloat = 32
    /// Create New Tab focuses the URL without opening the list over the tab row.
    @State private var holdAddressSuggestionsClosed = false
    @State private var findBarVisible = true
    @State private var findQuery = ""
    @State private var findMatchIndex = 0
    @State private var findMatchCount = 0
    @State private var findHasMatch = false
    @State private var findDidSearch = false
    @State private var findSearchTask: Task<Void, Never>?
    @State private var findGeneration = 0
    @FocusState private var findFocused: Bool
    /// Tabs whose width is easing shut before the session removes them.
    @State private var collapsingPageTabIDs: Set<UUID> = []
    /// After the first tab row layout, new tabs grow in instead of snapping open.
    @State private var pageTabWidthEaseReady = false
    /// Favorites grow in after the favorites row has appeared once.
    @State private var favoriteTabWidthEaseReady = false
    /// Favorites easing shut before they leave the bar.
    @State private var collapsingFavoriteIDs: Set<UUID> = []
    private static let pageTabWidthEaseDuration: Double = 0.28

    /// Drag payload so page-tab reorder doesn’t collide with favorites URL drops.
    private static let tabDragPrefix = BrowserDragPayload.tabPrefix
    /// Drag payload for rearranging favorites on the bar.
    private static let favoriteDragPrefix = BrowserDragPayload.favoritePrefix

    @ObservedObject private var savedWebsites = SavedWebsitesStore.shared

    private var activeBridge: BrowserBridge {
        session.bridge(for: session.selectedTabID)
    }

    private var activePageURL: String {
        activeBridge.pageURL?.absoluteString
            ?? session.activeTab?.urlString
            ?? addressText
    }

    private var isCurrentPageFavorited: Bool {
        favorites.contains(urlString: activePageURL)
    }

    /// URL dragged from the address field / current page onto Favorites.
    private var activeDragURL: URL? {
        Self.favoriteURL(from: activePageURL)
    }

    @AppStorage("dagomail.browser.favoritesBarVisible") private var favoritesBarVisible = true
    @AppStorage("dagomail.browser.savedWebsitesColumnExpanded") private var savedWebsitesColumnExpanded = true
    @AppStorage(RightSidebarTitles.savedKey) private var savedWebsitesBarTitle = ""
    @State private var showSavedBarRename = false
    @State private var savedBarRenameText = ""
    @AppStorage(ColumnLayoutStorage.savedWebsitesWidthKey) private var savedWebsitesColumnWidthStorage =
        ColumnLayoutStorage.savedWebsitesDefault

    private var savedWebsitesColumnWidth: CGFloat {
        get { CGFloat(savedWebsitesColumnWidthStorage) }
        nonmutating set { savedWebsitesColumnWidthStorage = Double(newValue) }
    }

    @Environment(\.workspacePaneWidth) private var paneWidth

    /// Saved column width that still fits beside the page.
    private var displayedSavedWebsitesWidth: CGFloat {
        ColumnFit.cappedWidth(
            preferred: savedWebsitesColumnWidth,
            minimum: ColumnLayoutStorage.savedWebsitesMin,
            containerWidth: paneWidth,
            reserved: 280
        )
    }

    var body: some View {
        WorkspacePaneReader {
            browserColumns
        }
    }

    private var browserColumns: some View {
        browserColumnsWithStatus
    }

    /// Page, favorites, tabs, and the saved-websites column. Split so the compiler can type-check each piece.
    private var browserColumnStack: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                navigationBar
                    .zIndex(showAddressSuggestions ? 30 : 0)
                browserFindBar
                browserFavoritesRow
                browserPageTabRow
                webStack
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .zIndex(0)

            savedWebsitesPopOutColumn
                .overlappingRightSidebar(stackOrder: 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var browserFindBar: some View {
        if findBarVisible {
            BrowserFindBar(
                query: $findQuery,
                focused: $findFocused,
                canSearch: canFindOnCurrentPage,
                statusText: findStatusText,
                onQueryChange: { scheduleFind(fromStart: true) },
                onNext: { runFind(backwards: false, fromStart: false) },
                onPrevious: { runFind(backwards: true, fromStart: false) },
                onClose: { closeFindBar() }
            )
        }
    }

    @ViewBuilder
    private var browserFavoritesRow: some View {
        if favoritesBarVisible {
            favoritesBar
        }
    }

    private var browserPageTabRow: some View {
        HStack(alignment: .top, spacing: 0) {
            pageTabBar
                .frame(maxWidth: .infinity)
            if !favoritesBarVisible {
                favoritesBarButton(systemImage: "arrow.down", title: "Expand", help: "Expand favorites") {
                    favoritesBarVisible = true
                }
                .fixedSize()
                .padding(.leading, 6)
                .padding(.trailing, 8)
                .frame(height: localPageTabs.isEmpty ? regularPageTabBarHeight : greenPageTabBarHeight)
            }
        }
        .background(appearance.themeTemplate.chromeBackground)
    }

    private var browserColumnsWithLifecycle: some View {
        browserColumnStack
            .sheet(isPresented: $showSavedBarRename) {
                RightSidebarRenameSheet(
                    title: "Rename Bar",
                    text: $savedBarRenameText,
                    onCancel: { showSavedBarRename = false },
                    onSave: {
                        let trimmed = savedBarRenameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        savedWebsitesBarTitle = (trimmed == "Saved" || trimmed == "Saved websites") ? "" : trimmed
                        showSavedBarRename = false
                    }
                )
            }
            .onAppear {
                syncAddressFromActiveTab()
                trackingProtectionOn = BrowserPrivacy.trackingProtectionEnabled
                Task { await BrowserPrivacy.ensureTrackingRuleList() }
                BrowserAddressBarMenu.shared.start(
                    frame: { addressFieldWindowFrame },
                    onRightClick: {
                        holdAddressSuggestionsClosed = true
                        dismissAddressSuggestions()
                    }
                )
                BrowserReloadShortcuts.update(active: isWorkspaceVisible)
                BrowserFindBarFocus.shared.isOpen = findBarVisible
                pageMedia.scan(webView: activeBridge.webView, pageURL: activeBridge.pageURL)
            }
            .onChange(of: isWorkspaceVisible) { _, visible in
                BrowserReloadShortcuts.update(active: visible)
                BrowserFindBarFocus.shared.isOpen = visible && findBarVisible
                if visible {
                    pageMedia.scan(webView: activeBridge.webView, pageURL: activeBridge.pageURL)
                }
            }
            .onChange(of: findBarVisible) { _, visible in
                BrowserFindBarFocus.shared.isOpen = isWorkspaceVisible && visible
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoDeskBrowserFind)) { _ in
                openFindBar()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoDeskBrowserFindClose)) { _ in
                closeFindBar()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoDeskShowBrowserFavorites)) { _ in
                favoritesBarVisible = true
            }
            .task {
                await session.preloadRemainingTabs()
            }
            .onDisappear {
                addressSuggestionKeys.stop()
                relatedSearchTask?.cancel()
                findSearchTask?.cancel()
                BrowserAddressBarMenu.shared.stop()
                BrowserReloadShortcuts.update(active: false)
                BrowserFindBarFocus.shared.isOpen = false
            }
            .onChange(of: savedWebsites.siteSaveProgress == nil) { _, finished in
                if finished, let status = savedWebsites.lastStatusMessage {
                    showPrivacyStatus(status)
                }
            }
    }

    private var browserColumnsWithNavigation: some View {
        browserColumnsWithLifecycle
            .onChange(of: session.selectedTabID) { oldID, _ in
                syncAddressFromActiveTab()
                let tabID = session.selectedTabID
                clearFindHighlights(on: oldID)
                // Let the selected tab and its page paint before reading the web view.
                DispatchQueue.main.async {
                    guard session.selectedTabID == tabID else { return }
                    activeBridge.refreshNavigationState()
                    pageMedia.scan(webView: activeBridge.webView, pageURL: activeBridge.pageURL)
                    if pendingAddressBarSelectAll || isActiveTabBlank {
                        focusAddressBarSelectingAll()
                    }
                    if findBarVisible, !findQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        scheduleFind(fromStart: true)
                    } else {
                        findMatchIndex = 0
                        findMatchCount = 0
                        findHasMatch = false
                        findDidSearch = false
                    }
                }
            }
            .onChange(of: activeBridge.pageURL) { _, url in
                guard let url else { return }
                if Self.isBlankURL(url.absoluteString) {
                    pageMedia.clear()
                    setAddressText("")
                    session.updateActiveTab(url: BrowserSessionController.blankURL, title: activeBridge.pageTitle)
                    if pendingAddressBarSelectAll {
                        focusAddressBarSelectingAll()
                    }
                    return
                }
                setAddressText(url.absoluteString)
                session.updateActiveTab(url: url.absoluteString, title: activeBridge.pageTitle)
                visitHistory.record(urlString: url.absoluteString, title: activeBridge.pageTitle)
                pageMedia.scan(webView: activeBridge.webView, pageURL: url)
                // Homepage (and other loads) often steal first responder — re-select if requested.
                if pendingAddressBarSelectAll {
                    focusAddressBarSelectingAll()
                }
                if findBarVisible, !findQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    scheduleFind(fromStart: true)
                }
            }
            .onChange(of: activeBridge.isLoading) { _, loading in
                if !loading, findBarVisible, !findQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    scheduleFind(fromStart: true)
                }
            }
            .onChange(of: activeBridge.pageTitle) { _, title in
                session.updateActiveTab(url: activeBridge.pageURL?.absoluteString, title: title)
                if let url = activeBridge.pageURL?.absoluteString {
                    visitHistory.record(urlString: url, title: title)
                }
            }
    }

    private var browserColumnsWithDialogs: some View {
        browserColumnsWithNavigation
            .sheet(isPresented: $showFavoritesManager) {
                BrowserFavoritesManagerView(favorites: favorites, showsDoneButton: true)
                    .environmentObject(appearance)
            }
            .alert(
                "Rename Tab Group",
                isPresented: Binding(
                    get: { renamingTabGroupID != nil },
                    set: { if !$0 { renamingTabGroupID = nil } }
                )
            ) {
                TextField("Group name", text: $tabGroupNameDraft)
                Button("Cancel", role: .cancel) {
                    renamingTabGroupID = nil
                }
                Button("Save") {
                    if let id = renamingTabGroupID {
                        session.renameTabGroup(id, name: tabGroupNameDraft)
                    }
                    renamingTabGroupID = nil
                }
            }
            .confirmationDialog(
                "Clear browsing history?",
                isPresented: $confirmClearHistory,
                titleVisibility: .visible
            ) {
                Button("Clear History", role: .destructive) {
                    performClearHistory()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes Back/Forward history, address autofill visits, and recent searches. Open tabs and favorites stay. Cookies are kept.")
            }
            .confirmationDialog(
                "Clear browser cache?",
                isPresented: $confirmClearCache,
                titleVisibility: .visible
            ) {
                Button("Clear Cache", role: .destructive) {
                    Task { await performClearCache() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Clears temporary website files (disk and memory cache). Open tabs and favorites stay.")
            }
            .confirmationDialog(
                "Clear cookies and site data?",
                isPresented: $confirmClearSiteData,
                titleVisibility: .visible
            ) {
                Button("Clear Site Data", role: .destructive) {
                    Task { await performClearSiteData() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                if let host = currentPageHost {
                    Text("Removes cookies and stored data for \(host). You may need to sign in again.")
                } else {
                    Text("Removes cookies and stored data for this site. You may need to sign in again.")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailClearBrowserHistory)) { note in
                if note.object as? String == "done" {
                    showPrivacyStatus("Browsing history cleared")
                    syncAddressFromActiveTab()
                } else {
                    confirmClearHistory = true
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .dagoMailClearBrowserCache)) { note in
                if note.object as? String == "done" {
                    showPrivacyStatus("Browser cache cleared")
                } else {
                    confirmClearCache = true
                }
            }
    }

    private var browserColumnsWithStatus: some View {
        browserColumnsWithDialogs
            .overlay(alignment: .bottom) {
                if let progress = savedWebsites.siteSaveProgress {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text(progress)
                            .font(.callout)
                        Button("Stop") {
                            savedWebsites.stopSavingEntireWebsite()
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(12)
                } else if let privacyStatus {
                    Text(privacyStatus)
                        .font(.caption)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .padding(12)
                        .transition(.opacity)
                }
            }
    }

    private func performClearHistory() {
        BrowserPrivacy.clearNavigationHistory()
        syncAddressFromActiveTab()
        showPrivacyStatus("Browsing history cleared")
    }

    private func performClearCache() async {
        await BrowserPrivacy.clearCaches()
        showPrivacyStatus("Browser cache cleared")
    }

    private var currentPageHost: String? {
        guard let url = activeBridge.pageURL ?? URL(string: activePageURL),
              let host = url.host,
              !host.isEmpty else { return nil }
        return host
    }

    private var connectionIsSecure: Bool {
        if activeBridge.isSecure { return true }
        if let url = activeBridge.pageURL ?? URL(string: activePageURL) {
            return url.scheme?.lowercased() == "https"
        }
        return false
    }

    private func performClearSiteData() async {
        guard let host = currentPageHost else {
            showPrivacyStatus("No site to clear")
            return
        }
        await BrowserPrivacy.clearCookiesAndSiteData(forHost: host)
        activeBridge.reload()
        showPrivacyStatus("Site data cleared for \(host)")
    }

    private func showPrivacyStatus(_ message: String) {
        privacyStatus = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if privacyStatus == message {
                privacyStatus = nil
            }
        }
    }

    // MARK: - Favorites bar

    /// Folder tabs need room for the favorite font, with the same height as the Word and Spreadsheet tabs.
    private var favoritesBarHeight: CGFloat {
        max(46, CGFloat(appearance.browserFavoriteFontSize) + 32)
    }

    private var favoritesBar: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                Group {
                    if favorites.favorites.isEmpty {
                        Text("Drop a URL here — or drag favorites to rearrange")
                            .font(appearance.browserFavoriteFont)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    } else {
                        OverlappingTabLayout(overlap: FolderTabShape.defaultFlare * 2) {
                            ForEach(Array(favorites.favorites.enumerated()), id: \.element.id) { index, favorite in
                                favoriteChip(favorite, index: index)
                                    .tabWidthEase(
                                        collapsed: collapsingFavoriteIDs.contains(favorite.id),
                                        animateFromZero: favoriteTabWidthEaseReady
                                    )
                                    .zIndex(
                                        Double(favorites.favorites.count - index)
                                            + (favoriteShowsInsertionLine(favorite) ? 100 : 0)
                                    )
                            }
                            // Drop zone at end → move favorite to the end / add new URL.
                            Color.clear
                                .frame(width: 28, height: 24)
                                .contentShape(Rectangle())
                                .overlay(alignment: .leading) {
                                    if favoriteReorderDropAtEnd {
                                        TabReorderWhiteLine(edge: .leading)
                                    }
                                }
                                .onDrop(
                                    of: [.plainText, .text, .utf8PlainText, .url],
                                    isTargeted: Binding(
                                        get: { favoriteReorderDropAtEnd },
                                        set: { favoriteReorderDropAtEnd = $0 }
                                    )
                                ) { providers in
                                    handleFavoriteBarDrop(providers: providers, before: nil)
                                }
                                .zIndex(0.4)
                        }
                        .padding(.leading, 8)
                        .padding(.trailing, 14)
                        .padding(.top, 8)
                        .padding(.bottom, 0)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .onAppear {
                            DispatchQueue.main.async {
                                favoriteTabWidthEaseReady = true
                            }
                        }
                    }
                }
            }
            .scrollClipDisabled()

            HStack(spacing: 6) {
                favoritesBarButton(systemImage: "arrow.up", title: "Hide", help: "Hide favorites") {
                    favoritesBarVisible = false
                }
                favoritesBarButton(systemImage: "list.bullet", help: "Manage favorites") {
                    showFavoritesManager = true
                }
            }
            .fixedSize()
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .background(appearance.themeTemplate.chromeBackground)
        }
        .background(
            favoritesDropTargeted
                ? Color.accentColor.opacity(0.16)
                : appearance.themeTemplate.chromeBackground
        )
        .overlay {
            if favoritesDropTargeted {
                RoundedRectangle(cornerRadius: 0)
                    .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 2)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            dropURLsOntoFavorites(urls)
        } isTargeted: { targeted in
            favoritesDropTargeted = targeted
        }
        .dropDestination(for: String.self) { strings, _ in
            dropStringsOntoFavorites(strings)
        } isTargeted: { targeted in
            favoritesDropTargeted = targeted
        }
        .contextMenu {
            favoritesContextMenu
        }
        .frame(height: favoritesBarHeight)
        .fixedSize(horizontal: false, vertical: true)
        .help("Drop a web address to save it. Drag favorites to rearrange.")
    }

    /// A rounded favorites bar control about the height of a favorite tab.
    private func favoritesBarButton(
        systemImage: String,
        title: String? = nil,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: FolderTabShape.defaultCornerRadius, style: .continuous)
        let fontSize = CGFloat(appearance.browserFavoriteFontSize)
        let side = min(favoritesBarHeight - 8, max(13, fontSize * 1.2) + 18)
        let iconSide = title == nil ? side * 0.45 : max(12, fontSize * 0.85)
        return Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.semibold)
                    .frame(width: iconSide, height: iconSide)
                if let title {
                    Text(title)
                        .font(appearance.font(
                            named: appearance.browserFavoriteFontName,
                            size: appearance.browserFavoriteFontSize,
                            weight: .regular
                        ))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(Color.primary.opacity(0.85))
            .padding(.horizontal, title == nil ? 0 : 10)
            .frame(width: title == nil ? side : nil, height: side)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(Color.primary.opacity(0.1 / 3))
                shape.strokeBorder(Color.white.opacity(0.82), lineWidth: 1.5)
            }
        }
        .help(help)
        .accessibilityLabel(help)
    }

    private var favoritesBarToggleTitle: String {
        favoritesBarVisible ? "Hide Favorites Bar" : "Show Favorites Bar"
    }

    @ViewBuilder
    private var favoritesContextMenu: some View {
        Button("Add Current Page to Favorites") {
            addCurrentPageToFavorites()
        }
        .disabled(activeDragURL == nil || isCurrentPageFavorited)

        Button("Save Current Website…") {
            saveCurrentWebsiteToFolder()
        }
        .disabled(isActiveTabBlank)

        Button("Save Entire Website…") {
            savedWebsites.saveEntireWebsite(
                title: session.activeTab?.displayTitle ?? activeBridge.pageTitle,
                urlString: activePageURL
            )
        }
        .disabled(!Self.canSaveEntireWebsite(activePageURL) || savedWebsites.siteSaveProgress != nil)

        if isCurrentPageFavorited {
            Button("Remove Current Page from Favorites", role: .destructive) {
                if let existing = favorites.favorite(matchingURL: activePageURL) {
                    favorites.remove(id: existing.id)
                }
            }
        }

        Divider()
        Button(favoritesBarToggleTitle) {
            favoritesBarVisible.toggle()
        }
        Button("Manage Favorites…") {
            showFavoritesManager = true
        }
        Button("Import Favorites…") {
            BrowserFavoritesImport.chooseAndImport()
        }
    }

    private func favoriteChip(_ favorite: BrowserFavorite, index: Int) -> some View {
        let active = favorites.favorite(matchingURL: activePageURL)?.id == favorite.id
        let shape = FolderTabShape()
        let darkChrome = TabReorderChrome.darkChrome(appearance)
        let outline = Color.white
        let hovering = hoveredFavoriteID == favorite.id
        let fill: Color = {
            if active {
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            }
            if hovering {
                return TabReorderChrome.hoverFill(darkChrome: darkChrome)
            }
            return Color.primary.opacity(0.1 / 3)
        }()
        return Button {
            if favoriteClickGuard.claimButtonClick() {
                openFavoriteInNewTab(favorite)
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "star.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0, green: 122 / 255, blue: 1))
                Text(favorite.displayTitle)
                    .font(appearance.font(
                        named: appearance.browserFavoriteFontName,
                        size: appearance.browserFavoriteFontSize,
                        weight: active ? .semibold : .regular
                    ))
                    .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .frame(maxWidth: 180, alignment: .leading)
            }
            .padding(.leading, FolderTabShape.defaultFlare + 8)
            .padding(.trailing, FolderTabShape.defaultFlare + 12)
            .padding(.vertical, 9)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(fill)
                FolderTabOutline()
                    .stroke(
                        active ? outline : outline.opacity(0.82),
                        style: StrokeStyle(
                            lineWidth: active ? 2.25 : 1.5,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
            }
        }
        .folderTabRightShadow()
        .overlay {
            ImmediateTabClick(
                stackOrder: Double(favorites.favorites.count - index),
                isEnabled: isWorkspaceVisible,
                onceGuard: favoriteClickGuard
            ) {
                openFavoriteInNewTab(favorite)
            }
            .allowsHitTesting(false)
        }
        .overlay {
            if favoriteShowsInsertionLine(favorite) {
                TabReorderWhiteLine(edge: .leading)
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredFavoriteID = favorite.id
            } else if hoveredFavoriteID == favorite.id {
                hoveredFavoriteID = nil
            }
        }
        .help("\(favorite.urlString) — drag to rearrange")
        .onDrag {
            draggingFavoriteID = favorite.id
            return makeFavoriteDragProvider(for: favorite)
        }
        .onDrop(
            of: [.plainText, .text, .utf8PlainText, .url],
            isTargeted: Binding(
                get: { favoriteReorderDropID == favorite.id },
                set: { targeted in
                    if targeted {
                        favoriteReorderDropID = favorite.id
                        favoriteReorderDropAtEnd = false
                    } else if favoriteReorderDropID == favorite.id {
                        favoriteReorderDropID = nil
                    }
                }
            )
        ) { providers in
            handleFavoriteBarDrop(providers: providers, before: favorite.id)
        }
        .contextMenu {
            Button("Open") { navigate(to: favorite.urlString) }
            Button("Open in New Tab") {
                session.addTab(urlString: favorite.urlString, select: true)
                addressText = favorite.urlString
            }
            Button("Save Website…") {
                Task {
                    _ = await savedWebsites.saveRemotePage(
                        title: favorite.displayTitle,
                        urlString: favorite.urlString
                    )
                }
            }
            Button("Save Entire Website…") {
                savedWebsites.saveEntireWebsite(title: favorite.displayTitle, urlString: favorite.urlString)
            }
            .disabled(!Self.canSaveEntireWebsite(favorite.urlString) || savedWebsites.siteSaveProgress != nil)
            Divider()
            Button("Remove from Favorites", role: .destructive) {
                removeFavoriteEasing(favorite.id)
            }
            Button(favoritesBarToggleTitle) {
                favoritesBarVisible.toggle()
            }
            Button("Manage Favorites…") {
                showFavoritesManager = true
            }
        }
    }

    private func favoriteShowsInsertionLine(_ favorite: BrowserFavorite) -> Bool {
        favoriteReorderDropID == favorite.id && draggingFavoriteID != favorite.id
    }

    private func openFavoriteInNewTab(_ favorite: BrowserFavorite) {
        let trimmed = favorite.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let url = BrowserSessionController.resolveURL(from: trimmed).absoluteString
        pendingAddressBarSelectAll = false
        session.addTab(urlString: url, title: favorite.displayTitle, select: true)
        setAddressText(url)
        visitHistory.record(urlString: url, title: favorite.displayTitle)
        dismissAddressSuggestions()
    }

    /// Current page URL, falling back to the address field.
    private var urlToCopy: String {
        let page = activePageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !page.isEmpty, !Self.isBlankURL(page) { return page }
        let typed = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty, !Self.isBlankURL(typed) { return typed }
        return ""
    }

    private func copyCurrentURL() {
        let url = urlToCopy
        guard !url.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    private func toggleCurrentFavorite() {
        if isCurrentPageFavorited {
            if let existing = favorites.favorite(matchingURL: activePageURL) {
                favorites.remove(id: existing.id)
            }
        } else {
            addCurrentPageToFavorites()
        }
    }

    @discardableResult
    private func addCurrentPageToFavorites() -> Bool {
        addFavorite(
            urlString: activePageURL,
            title: activeBridge.pageTitle.isEmpty
                ? (session.activeTab?.title ?? "")
                : activeBridge.pageTitle
        )
    }

    private static func canSaveEntireWebsite(_ urlString: String) -> Bool {
        guard !isBlankURL(urlString),
              let scheme = URL(string: BrowserFavoritesStore.normalizedURLString(urlString))?.scheme?.lowercased()
        else { return false }
        return scheme == "http" || scheme == "https"
    }

    private func saveCurrentWebsiteToFolder() {
        guard !isActiveTabBlank else { return }
        let title = activeBridge.pageTitle.isEmpty
            ? (session.activeTab?.displayTitle ?? "Website")
            : activeBridge.pageTitle
        let urlString = activePageURL
        let format = savedWebsites.preferredFormat
        let store = savedWebsites

        if let webView = activeBridge.webView, format == .webArchive {
            let pendingID = store.hasSaveFolder ? store.beginPendingSave(title: title, urlString: urlString) : nil
            webView.createWebArchiveData { result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let data):
                        _ = store.savePage(
                            title: title,
                            urlString: urlString,
                            data: data,
                            format: .webArchive,
                            pendingID: pendingID
                        )
                        store.endPendingSave(pendingID)
                    case .failure(let error):
                        store.lastStatusMessage = error.localizedDescription
                        Task {
                            await store.saveRemotePage(title: title, urlString: urlString, pendingID: pendingID)
                        }
                    }
                }
            }
            return
        }

        if let webView = activeBridge.webView {
            let pendingID = store.hasSaveFolder ? store.beginPendingSave(title: title, urlString: urlString) : nil
            webView.evaluateJavaScript(
                "(function(){try{return document.documentElement.outerHTML}catch(e){return ''}})()"
            ) { result, _ in
                DispatchQueue.main.async {
                    if let html = result as? String, !html.isEmpty,
                       let data = html.data(using: .utf8) {
                        let base: Data
                        if let pageURL = URL(string: BrowserFavoritesStore.normalizedURLString(urlString)) {
                            base = SavedWebsitesStore.htmlDocument(
                                from: data,
                                response: URLResponse(
                                    url: pageURL,
                                    mimeType: "text/html",
                                    expectedContentLength: data.count,
                                    textEncodingName: "utf-8"
                                ),
                                sourceURL: pageURL
                            )
                        } else {
                            base = data
                        }
                        _ = store.savePage(
                            title: title,
                            urlString: urlString,
                            data: base,
                            format: .html,
                            pendingID: pendingID
                        )
                        store.endPendingSave(pendingID)
                    } else {
                        Task {
                            await store.saveRemotePage(title: title, urlString: urlString, pendingID: pendingID)
                        }
                    }
                }
            }
            return
        }

        Task { await savedWebsites.saveRemotePage(title: title, urlString: urlString) }
    }

    @discardableResult
    private func addFavorite(urlString: String, title: String = "") -> Bool {
        guard let url = Self.favoriteURL(from: urlString) else { return false }
        let resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return favorites.add(
            title: resolvedTitle.isEmpty ? (url.host ?? "Favorite") : resolvedTitle,
            urlString: url.absoluteString
        ) != nil
    }

    private func dropURLsOntoFavorites(_ urls: [URL]) -> Bool {
        var added = false
        for url in urls {
            if addFavorite(urlString: url.absoluteString, title: url.host ?? "") {
                added = true
            }
        }
        return added
    }

    private func dropStringsOntoFavorites(_ strings: [String]) -> Bool {
        var added = false
        for raw in strings {
            // Ignore in-app reorder payloads.
            if raw.hasPrefix(Self.tabDragPrefix) { continue }
            if raw.hasPrefix(Self.favoriteDragPrefix) {
                if let id = Self.favoriteID(fromDragPayload: raw) {
                    favorites.move(id, before: nil)
                    return true
                }
                continue
            }
            if addFavorite(urlString: raw) {
                added = true
            }
        }
        return added
    }

    private static func tabID(fromDragPayload raw: String) -> UUID? {
        guard raw.hasPrefix(tabDragPrefix) else { return nil }
        return UUID(uuidString: String(raw.dropFirst(tabDragPrefix.count)))
    }

    private static func favoriteDragPayload(for id: UUID) -> String {
        favoriteDragPrefix + id.uuidString
    }

    private static func favoriteID(fromDragPayload raw: String) -> UUID? {
        guard raw.hasPrefix(favoriteDragPrefix) else { return nil }
        return UUID(uuidString: String(raw.dropFirst(favoriteDragPrefix.count)))
    }

    private func makeFavoriteDragProvider(for favorite: BrowserFavorite) -> NSItemProvider {
        let provider = NSItemProvider()
        let payload = Self.favoriteDragPayload(for: favorite.id)
        provider.registerDataRepresentation(
            forTypeIdentifier: UTType.plainText.identifier,
            visibility: .all
        ) { completion in
            completion(payload.data(using: .utf8), nil)
            return nil
        }
        if let url = Self.favoriteURL(from: favorite.urlString) {
            provider.registerObject(url as NSURL, visibility: .all)
        }
        return provider
    }

    private func handleFavoriteBarDrop(
        providers: [NSItemProvider],
        before targetID: UUID?
    ) -> Bool {
        if let textProvider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }) {
            textProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                let raw = Self.string(fromDropItem: item)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async {
                    defer {
                        favoriteReorderDropID = nil
                        favoriteReorderDropAtEnd = false
                        draggingFavoriteID = nil
                    }
                    guard let raw else { return }
                    if let id = Self.favoriteID(fromDragPayload: raw) {
                        favorites.move(id, before: targetID)
                        return
                    }
                    if raw.hasPrefix(Self.tabDragPrefix) { return }
                    _ = addFavorite(urlString: raw)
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
                    favoriteReorderDropID = nil
                    favoriteReorderDropAtEnd = false
                    draggingFavoriteID = nil
                    _ = addFavorite(urlString: url.absoluteString, title: url.host ?? "")
                }
            }
            return true
        }
        return false
    }

    private static func string(fromDropItem item: NSSecureCoding?) -> String? {
        if let string = item as? String { return string }
        if let data = item as? Data { return String(data: data, encoding: .utf8) }
        if let data = item as? NSData { return String(data: data as Data, encoding: .utf8) }
        return nil
    }

    private func handleTabReorderDrop(
        providers: [NSItemProvider],
        before targetID: UUID?
    ) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }) else { return false }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.plainText.identifier) { data, _ in
            guard let data, let raw = String(data: data, encoding: .utf8),
                  let id = Self.tabID(fromDragPayload: raw.trimmingCharacters(in: .whitespacesAndNewlines))
            else { return }
            DispatchQueue.main.async {
                session.moveTab(id, before: targetID)
                tabReorderDropID = nil
                tabReorderDropAtEnd = false
                pageTabDrag.cancel()
            }
        }
        return true
    }

    /// Accepts full URLs or hostnames for favorites (not bare search queries).
    private static func favoriteURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = BrowserFavoritesStore.normalizedURLString(trimmed)
        if let url = URL(string: normalized), url.scheme != nil, url.host != nil {
            return url
        }
        if trimmed.contains("."), !trimmed.contains(" "),
           let url = URL(string: "https://\(trimmed)"), url.host != nil {
            return url
        }
        return nil
    }

    // MARK: - Page tabs

    /// Each page tab overlaps the tab on its right, including when that tab is active.
    private var pageTabOverlap: CGFloat { FolderTabShape.defaultFlare * 2 }

    private var regularPageTabs: [BrowserTabItem] {
        session.tabs.filter { !$0.isLocal }
    }

    private var localPageTabs: [BrowserTabItem] {
        session.tabs.filter(\.isLocal)
    }

    /// Keep page tabs a fixed chrome height so horizontal ScrollViews cannot steal
    /// vertical space from the web view (which pushed the strip mid-window).
    /// Grows with the page-tab font so larger labels stay inside the strip.
    private var pageTabBarHeight: CGFloat {
        max(50, CGFloat(appearance.browserTabFontSize) + 37)
    }

    /// The green saved-page strip sits a little taller than the blue one.
    private var tallerPageTabExtra: CGFloat { 6 }

    /// Vertical padding of blue page tabs, blue-row group chips, and Create New Tab.
    private var regularPageTabPadding: CGFloat { 11 }

    /// Vertical padding of green saved-page tabs and their group chips.
    private var greenPageTabPadding: CGFloat { 14 }

    /// Height of a page tab's title row, including the close button and favicon.
    private var pageTabContentHeight: CGFloat {
        max(ordinaryFaviconSize, appearance.browserTabLineHeight)
    }

    /// Favicon size next to the website name on an ordinary page tab.
    /// Twice the earlier 12-point icon.
    private var ordinaryFaviconSize: CGFloat { 24 }

    /// Favicon size on a pinned tab. Same size as an ordinary tab favicon.
    private var pinnedFaviconSize: CGFloat { max(24, ordinaryFaviconSize) }

    /// Pushpin image is about the same size as the favicon.
    private var pinnedPushpinSize: CGFloat { pinnedFaviconSize }

    /// Needle tip of the pushpin image, as a fraction of the square pin frame.
    /// Measured on the 96-pixel @2x asset: the sharp point sits near (70.5, 94.5).
    private var pinnedPushpinTipXFraction: CGFloat { 70.5 / 96.0 }
    private var pinnedPushpinTipYFraction: CGFloat { 94.5 / 96.0 }

    /// Pin point sits toward the left of the pinned tab, about 12 points below the top edge
    /// and 7 points right of the earlier left placement.
    private var pinnedPushpinPointX: CGFloat { 21 }

    /// Overlay is top-leading, so this offset puts the needle tip on `pinnedPushpinPointX`.
    private var pinnedPushpinOffsetX: CGFloat {
        pinnedPushpinPointX - pinnedPushpinSize * pinnedPushpinTipXFraction
    }

    /// How far the needle tip sits below the tab's top edge.
    private var pinnedPushpinLowerBy: CGFloat { 12 }

    /// Overlay is top-leading, so this offset puts the needle tip `pinnedPushpinLowerBy`
    /// points below the tab's top edge.
    private var pinnedPushpinOffsetY: CGFloat {
        -pinnedPushpinSize * pinnedPushpinTipYFraction + pinnedPushpinLowerBy
    }

    /// Pinned favicon sits a little lower so the pushpin does not cover it.
    private var pinnedFaviconDownshift: CGFloat { 5 }

    private var regularPageTabTopInset: CGFloat {
        // Room above the tab so the whole pushpin stays visible above the top edge.
        regularPageTabs.contains(where: \.isPinned) ? 28 : 8
    }
    private var greenPageTabTopInset: CGFloat { 6 }

    /// Vertical padding for one page tab, pinned or not.
    private func pageTabVerticalPadding(for tab: BrowserTabItem) -> CGFloat {
        tab.isLocal ? greenPageTabPadding : regularPageTabPadding
    }

    private func pageTabGroupPadding(for group: BrowserTabGroup) -> CGFloat {
        let isLocal = localPageTabs.contains { $0.groupID == group.id }
        return isLocal ? greenPageTabPadding : regularPageTabPadding
    }

    /// Room reserved for an unpinned tab's title row, with a little spare for
    /// emoji and bold labels.
    private var pageTabReservedContentHeight: CGFloat {
        pageTabContentHeight + 3
    }

    private var regularPageTabBarHeight: CGFloat {
        let tallest = pageTabReservedContentHeight + regularPageTabPadding * 2
        return max(pageTabBarHeight, tallest + regularPageTabTopInset)
    }

    private var greenPageTabBarHeight: CGFloat {
        let tallest = pageTabReservedContentHeight + greenPageTabPadding * 2
        return max(pageTabBarHeight + tallerPageTabExtra, tallest + greenPageTabTopInset)
    }

    private var pageTabBar: some View {
        // The green row is omitted entirely when no local saved-page tabs are open —
        // no reserved empty strip. Regular tabs stay on the lower row.
        let showGreenTabRow = !localPageTabs.isEmpty
        return VStack(spacing: 0) {
            // Top row: green saved-page tabs, only when at least one is open.
            if showGreenTabRow {
                GeometryReader { geo in
                    ScrollView(.horizontal, showsIndicators: false) {
                        OverlappingTabLayout(overlap: pageTabOverlap) {
                            ForEach(pageTabStripEntries(tabs: localPageTabs, indexBase: regularPageTabs.count)) { entry in
                                pageTabStripEntry(entry)
                            }
                        }
                        .animation(.easeInOut(duration: Self.pageTabWidthEaseDuration), value: localPageTabs.map(\.id))
                        .padding(.leading, 8)
                        .padding(.trailing, 14)
                        .padding(.top, greenPageTabTopInset)
                        .padding(.bottom, 0)
                        .frame(minWidth: geo.size.width, maxHeight: .infinity, alignment: .trailing)
                    }
                    .scrollClipDisabled()
                }
                .frame(height: greenPageTabBarHeight)
            }

            // Bottom row: normal + pinned tabs grow from the left; Create New Tab stays with them.
            ScrollView(.horizontal, showsIndicators: false) {
                OverlappingTabLayout(overlap: pageTabOverlap) {
                    ForEach(pageTabStripEntries(tabs: regularPageTabs, indexBase: 0)) { entry in
                        pageTabStripEntry(entry)
                    }
                    createNewTabChip
                        .tabWidthEase(
                            collapsed: false,
                            animateFromZero: pageTabWidthEaseReady
                        )
                        .zIndex(0.5)
                }
                .animation(.easeInOut(duration: Self.pageTabWidthEaseDuration), value: regularPageTabs.map(\.id))
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .padding(.top, regularPageTabTopInset)
                .padding(.bottom, 0)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .scrollClipDisabled()
            .frame(height: regularPageTabBarHeight)
        }
        // Height follows content: one row when no green tabs, two when any are open.
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
        .background(appearance.themeTemplate.chromeBackground)
        .background(BrowserPageTabDragMarker(slot: .strip))
        .animation(.easeInOut(duration: 0.15), value: showGreenTabRow)
        .onAppear {
            DispatchQueue.main.async {
                pageTabWidthEaseReady = true
            }
        }
    }

    /// Eases a favorite shut, then removes it so the remaining favorites can widen.
    private func removeFavoriteEasing(_ id: UUID) {
        guard !collapsingFavoriteIDs.contains(id) else { return }
        collapsingFavoriteIDs.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pageTabWidthEaseDuration) {
            favorites.remove(id: id)
            collapsingFavoriteIDs.remove(id)
        }
    }

    /// Eases a page tab shut, then removes it so the remaining tabs can widen.
    private func closePageTabEasing(_ id: UUID) {
        guard session.tabs.count > 1 else { return }
        guard !collapsingPageTabIDs.contains(id) else { return }
        collapsingPageTabIDs.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pageTabWidthEaseDuration) {
            session.closeTab(id)
            collapsingPageTabIDs.remove(id)
            syncAddressFromActiveTab()
        }
    }

    /// Folder-style “Create New Tab” chip — plus in the same slot as the globe on page tabs.
    private var createNewTabChip: some View {
        let shape = FolderTabShape()
        return Button {
            pendingAddressBarSelectAll = true
            holdAddressSuggestionsClosed = true
            dismissAddressSuggestions()
            session.addHomeTab()
            setAddressText(BrowserSessionController.homeURL)
            focusAddressBarSelectingAll()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                Text("Create New Tab")
                    .font(appearance.browserTabFont)
                    .lineLimit(1)
                    .foregroundStyle(Color.primary.opacity(0.85))
            }
            .padding(.leading, FolderTabShape.defaultFlare + 6)
            .padding(.trailing, FolderTabShape.defaultFlare + 10)
            .frame(minHeight: pageTabContentHeight)
            .padding(.vertical, regularPageTabPadding)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(Color.primary.opacity(0.08 / 3))
                shape
                    .stroke(
                        appearance.themeTemplate.hairline.opacity(0.75),
                        lineWidth: 1
                    )
            }
        }
        .folderTabRightShadow()
        .overlay {
            if tabReorderDropAtEnd || pageTabDrag.insertAtEnd {
                TabReorderWhiteLine(edge: .leading)
            }
        }
        .background(BrowserPageTabDragMarker(slot: .end))
        .onDrop(
            of: [.plainText, .text, .utf8PlainText],
            isTargeted: Binding(
                get: { tabReorderDropAtEnd },
                set: { tabReorderDropAtEnd = $0 }
            )
        ) { providers in
            handleTabReorderDrop(providers: providers, before: nil)
        }
        .help("New blank tab — drop a tab here to move it to the end")
    }

    private func tabStackZIndex(for tab: BrowserTabItem, index: Int) -> Double {
        // Each tab draws above the tab on its right, including the selected tab.
        Double(session.tabs.count - index)
    }

    private enum PageTabStripEntry: Identifiable {
        case group(BrowserTabGroup)
        case tab(BrowserTabItem, index: Int)

        var id: String {
            switch self {
            case .group(let group):
                return "group-\(group.id.uuidString)"
            case .tab(let tab, _):
                return tab.id.uuidString
            }
        }
    }

    private func pageTabStripEntries(tabs: [BrowserTabItem], indexBase: Int) -> [PageTabStripEntry] {
        var entries: [PageTabStripEntry] = []
        var seenGroups = Set<UUID>()
        var index = indexBase
        for tab in tabs {
            if let groupID = tab.groupID, let group = session.tabGroup(groupID) {
                if seenGroups.insert(groupID).inserted {
                    entries.append(.group(group))
                }
                if group.isCollapsed, tab.id != session.selectedTabID {
                    continue
                }
            }
            entries.append(.tab(tab, index: index))
            index += 1
        }
        return entries
    }

    @ViewBuilder
    private func pageTabStripEntry(_ entry: PageTabStripEntry) -> some View {
        switch entry {
        case .group(let group):
            pageTabGroupChip(group)
                .tabWidthEase(
                    collapsed: false,
                    animateFromZero: pageTabWidthEaseReady
                )
                .zIndex(Double(session.tabs.count) + 1)
        case .tab(let tab, let index):
            pageTabChip(tab, index: index)
                .tabWidthEase(
                    collapsed: collapsingPageTabIDs.contains(tab.id),
                    animateFromZero: pageTabWidthEaseReady
                )
                .overlay(alignment: .topLeading) {
                    if tab.isPinned {
                        BrowserPinnedPushpin(
                            colorIndex: tab.pinColorIndex ?? 0,
                            size: pinnedPushpinSize,
                            placementOffsetX: pinnedPushpinOffsetX,
                            flyIn: session.pendingPinFlyIDs.contains(tab.id)
                        ) {
                            session.finishPinFly(tab.id)
                        }
                        .offset(x: pinnedPushpinOffsetX, y: pinnedPushpinOffsetY)
                        .allowsHitTesting(false)
                    }
                }
                .zIndex(
                    tabStackZIndex(for: tab, index: index)
                        + (pageTabInsertionEdge(for: tab) != nil ? 100 : 0)
                        + (session.pendingPinFlyIDs.contains(tab.id) ? 1000 : 0)
                )
        }
    }

    private func pageTabGroupChip(_ group: BrowserTabGroup) -> some View {
        let shape = FolderTabShape()
        let color = BrowserTabGroup.color(group.colorIndex)
        let memberCount = session.tabs.filter { $0.groupID == group.id }.count
        let verticalPadding = pageTabGroupPadding(for: group)
        return Button {
            session.setTabGroupCollapsed(group.id, collapsed: !group.isCollapsed)
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(group.displayName)
                    .font(appearance.browserTabFont(weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .frame(maxWidth: 120, alignment: .leading)
                if group.isCollapsed {
                    Text("\(memberCount)")
                        .font(appearance.browserTabFont)
                        .foregroundStyle(Color.primary.opacity(0.7))
                }
            }
            .padding(.leading, FolderTabShape.defaultFlare + 6)
            .padding(.trailing, FolderTabShape.defaultFlare + 10)
            .frame(minHeight: pageTabContentHeight)
            .padding(.vertical, verticalPadding)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(color.opacity(pageTabDrag.hoveredGroupID == group.id ? 0.5 : 0.28))
                FolderTabOutline()
                    .stroke(
                        color,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .contentShape(shape)
        .folderTabRightShadow()
        .background(BrowserPageTabDragMarker(slot: .group(group.id)))
        .help(group.isCollapsed ? "\(group.displayName). Click to show the tabs in this group." : "\(group.displayName). Click to hide the tabs in this group.")
        .onDrop(
            of: [.plainText, .text, .utf8PlainText],
            isTargeted: nil
        ) { providers in
            handleTabGroupDrop(providers: providers, groupID: group.id)
        }
        .contextMenu {
            Button("Rename Tab Group…") {
                beginRenamingTabGroup(group.id)
            }
            Button(group.isCollapsed ? "Show Tabs" : "Hide Tabs") {
                session.setTabGroupCollapsed(group.id, collapsed: !group.isCollapsed)
            }
            Divider()
            Button("Ungroup") {
                session.ungroupTabGroup(group.id)
            }
        }
        .accessibilityLabel("Tab group \(group.displayName)")
    }

    private func tabGroupsAvailable(for tab: BrowserTabItem) -> [BrowserTabGroup] {
        session.tabGroups.filter { group in
            group.id != tab.groupID
                && session.tabs.contains {
                    $0.groupID == group.id && $0.isLocal == tab.isLocal && $0.isPinned == tab.isPinned
                }
        }
    }

    private func beginRenamingTabGroup(_ id: UUID) {
        tabGroupNameDraft = session.tabGroup(id)?.displayName ?? "Tab Group"
        renamingTabGroupID = id
    }

    private func handleTabGroupDrop(providers: [NSItemProvider], groupID: UUID) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        }) else { return false }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.plainText.identifier) { data, _ in
            guard let data, let raw = String(data: data, encoding: .utf8),
                  let id = Self.tabID(fromDragPayload: raw.trimmingCharacters(in: .whitespacesAndNewlines))
            else { return }
            DispatchQueue.main.async {
                session.addTab(id, toGroup: groupID)
                tabReorderDropID = nil
                tabReorderDropAtEnd = false
            }
        }
        return true
    }

    /// Green accent for locally saved page tabs (icon and outline).
    private var localTabGreen: Color {
        Color(red: 0.22, green: 0.62, blue: 0.32)
    }

    private func selectPageTab(_ id: UUID) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            session.selectTab(id)
        }
    }

    private func pageTabChip(_ tab: BrowserTabItem, index: Int) -> some View {
        let selected = tab.id == session.selectedTabID
        let tabURL = Self.favoriteURL(from: tab.urlString)
        let alreadyFavorite = favorites.contains(urlString: tab.urlString)
        let shape = FolderTabShape()
        let titleMaxWidth: CGFloat = 140
        let iconColor: Color = {
            if tab.isLocal {
                return selected ? localTabGreen : localTabGreen.opacity(0.85)
            }
            return selected ? appearance.mailboxIconColor : Color.secondary
        }()
        let darkChrome = TabReorderChrome.darkChrome(appearance)
        let hovering = hoveredPageTabID == tab.id
        // Regular tabs outline in blue; saved-page tabs outline in green.
        // A tab in a group uses that group's color.
        let outlineColor: Color = {
            if let groupID = tab.groupID, let group = session.tabGroup(groupID) {
                return BrowserTabGroup.color(group.colorIndex)
            }
            return tab.isLocal
                ? localTabGreen
                : Color(red: 0, green: 122 / 255, blue: 1)
        }()
        let fillColor: Color = {
            if selected {
                // Two-thirds more transparent than the earlier frosted fill.
                return Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
            }
            if hovering {
                return TabReorderChrome.hoverFill(darkChrome: darkChrome)
            }
            return Color.primary.opacity(0.1 / 3)
        }()
        let borderColor: Color = {
            if selected {
                return outlineColor
            }
            return outlineColor.opacity(0.82)
        }()
        let borderWidth: CGFloat = selected ? 2.25 : 1.5
        let verticalPadding = pageTabVerticalPadding(for: tab)

        return HStack(spacing: 6) {
            Button {
                selectPageTab(tab.id)
            } label: {
                HStack(spacing: 6) {
                    BrowserTabFaviconView(
                        bridge: session.bridge(for: tab.id),
                        fallbackColor: iconColor,
                        size: tab.isPinned ? pinnedFaviconSize : ordinaryFaviconSize
                    )
                    .offset(y: tab.isPinned ? pinnedFaviconDownshift : 0)
                    if !tab.isPinned {
                        Text(tab.displayTitle)
                            .font(appearance.browserTabFont(weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                            .lineLimit(1)
                            .frame(maxWidth: titleMaxWidth, alignment: .leading)
                    }
                }
                .contentShape(Rectangle())
                .accessibilityLabel(tab.isPinned ? "Pinned, \(tab.displayTitle)" : tab.displayTitle)
            }
            .buttonStyle(.plain)

            // Pinned tabs stay compact — close from the context menu (or unpin first).
            if !tab.isPinned, session.tabs.count > 1 {
                Button {
                    closePageTabEasing(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close tab")
            }
        }
        .padding(.leading, FolderTabShape.defaultFlare + 6)
        .padding(.trailing, tab.isPinned ? FolderTabShape.defaultFlare + 6 : FolderTabShape.defaultFlare + 12)
        .padding(.vertical, verticalPadding)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(fillColor)
                if selected {
                    shape.fill(outlineColor.opacity(darkChrome ? 0.14 / 3 : 0.1 / 3))
                }
                // Folder tabs keep the blue or green outline on the sides and top.
                // The closed bottom edge is left off so those tabs do not draw a
                // colored line underneath.
                FolderTabOutline()
                    .stroke(
                        borderColor,
                        style: StrokeStyle(lineWidth: borderWidth, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .contentShape(shape)
        .background(alignment: .trailing) {
            FolderTabRightShadow()
        }
        .help(
            tab.isLocal
                ? "Local saved page — \(tab.displayTitle). Drag to rearrange."
                : tab.isPinned
                    ? "Pinned — \(tab.displayTitle). Drag to rearrange."
                    : "\(tab.displayTitle). Drag to rearrange."
        )
        .overlay {
            ImmediateTabClick(
                stackOrder: tabStackZIndex(for: tab, index: index),
                isEnabled: isWorkspaceVisible,
                browserTabID: tab.id
            ) {
                selectPageTab(tab.id)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
        .overlay {
            if let edge = pageTabInsertionEdge(for: tab) {
                TabReorderWhiteLine(edge: edge)
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredPageTabID = tab.id
            } else if hoveredPageTabID == tab.id {
                hoveredPageTabID = nil
            }
        }
        .onDrop(
            of: [.plainText, .text, .utf8PlainText],
            isTargeted: Binding(
                get: { tabReorderDropID == tab.id },
                set: { targeted in
                    if targeted {
                        tabReorderDropID = tab.id
                        tabReorderDropAtEnd = false
                    } else if tabReorderDropID == tab.id {
                        tabReorderDropID = nil
                    }
                }
            )
        ) { providers in
            handleTabReorderDrop(providers: providers, before: tab.id)
        }
        .contextMenu {
            pageTabContextMenu(tab, tabURL: tabURL, alreadyFavorite: alreadyFavorite)
        }
    }

    /// White line on the edge where the dragged page tab will land.
    private func pageTabInsertionEdge(for tab: BrowserTabItem) -> TabReorderWhiteLine.Edge? {
        if pageTabDrag.insertAfterID == tab.id { return .trailing }
        if pageTabDrag.insertBeforeID == tab.id { return .leading }
        guard tabReorderDropID == tab.id, let draggedID = pageTabDrag.draggedID, draggedID != tab.id else {
            return nil
        }
        guard let from = session.tabs.firstIndex(where: { $0.id == draggedID }),
              let to = session.tabs.firstIndex(where: { $0.id == tab.id })
        else { return .leading }
        return TabReorderChrome.insertionEdge(from: from, to: to, insertsBeforeTarget: false)
    }

    @ViewBuilder
    private func pageTabContextMenu(
        _ tab: BrowserTabItem,
        tabURL: URL?,
        alreadyFavorite: Bool
    ) -> some View {
        Button("Add to Favorites") {
            addFavorite(urlString: tab.urlString, title: tab.title)
        }
        .disabled(tabURL == nil || alreadyFavorite)

        Button("Save Website…") {
            if tab.id == session.selectedTabID {
                saveCurrentWebsiteToFolder()
            } else {
                Task {
                    _ = await savedWebsites.saveRemotePage(
                        title: tab.displayTitle,
                        urlString: tab.urlString
                    )
                }
            }
        }
        .disabled(Self.isBlankURL(tab.urlString))

        Button("Save Entire Website…") {
            let urlString = tab.id == session.selectedTabID ? activePageURL : tab.urlString
            savedWebsites.saveEntireWebsite(title: tab.displayTitle, urlString: urlString)
        }
        .disabled(!Self.canSaveEntireWebsite(tab.urlString) || savedWebsites.siteSaveProgress != nil)

        Button("Duplicate Tab") {
            session.duplicateTab(tab.id, select: true)
            syncAddressFromActiveTab()
        }

        if !tab.isLocal {
            if tab.isPinned {
                Button("Unpin Tab") {
                    session.setTabPinned(tab.id, pinned: false)
                }
            } else {
                Button("Pin Tab") {
                    session.setTabPinned(tab.id, pinned: true)
                }
            }
        }

        Divider()

        Button("Create Tab Group") {
            if let groupID = session.createTabGroup(containing: tab.id) {
                beginRenamingTabGroup(groupID)
            }
        }

        if !tabGroupsAvailable(for: tab).isEmpty {
            Menu("Add to Group") {
                ForEach(tabGroupsAvailable(for: tab)) { group in
                    Button(group.displayName) {
                        session.addTab(tab.id, toGroup: group.id)
                    }
                }
            }
        }

        if let groupID = tab.groupID {
            Button("Rename Tab Group…") {
                beginRenamingTabGroup(groupID)
            }
            Button("Remove from Group") {
                session.removeTabFromGroup(tab.id)
            }
            Button("Ungroup") {
                session.ungroupTabGroup(groupID)
            }
        }

        Divider()

        Button("Close Tab") {
            closePageTabEasing(tab.id)
        }
        .disabled(session.tabs.count <= 1)
    }

    // MARK: - Navigation

    @ViewBuilder
    private func addressField(bridge: BrowserBridge) -> some View {
        let corner: CGFloat = appearance.themeTemplate == .tron ? 2 : 8
        let secure = bridge.isSecure || connectionIsSecure
        HStack(spacing: 6) {
            Button {
                showSiteSecurityPopover = true
            } label: {
                Image(systemName: trackingProtectionOn ? "checkmark.shield.fill" : "shield.slash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(trackingProtectionOn ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(
                trackingProtectionOn
                    ? "Tracking protection is on — site info"
                    : "Tracking protection is off — site info"
            )

            Button {
                showSiteSecurityPopover = true
            } label: {
                Image(systemName: secure ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(secure ? Color.secondary : Color.orange)
                    .frame(width: 16, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(secure ? "Connection secure — site info" : "Connection not secure — site info")

            BrowserTabFaviconView(
                bridge: bridge,
                fallbackColor: Color.secondary,
                size: 16
            )

            TextField("Search or enter address", text: $addressText)
                .textFieldStyle(.plain)
                .font(appearance.browserFont)
                .focused($addressFocused)
                .onTapGesture {
                    // A new tab leaves the field focused with the list closed.
                    // Clicking the field opens the list under the URL.
                    holdAddressSuggestionsClosed = false
                    presentAddressSuggestions()
                }
                .onSubmit {
                    submitAddress()
                }
                .onChange(of: addressText) { _, _ in
                    handleAddressTextChange()
                }
                .searchClearButton($addressText)
                .onChange(of: addressFocused) { _, focused in
                    if focused {
                        addressQueryEdited = false
                        if addressFocusCameFromRightClick {
                            holdAddressSuggestionsClosed = true
                            dismissAddressSuggestions()
                        } else if !holdAddressSuggestionsClosed {
                            presentAddressSuggestions()
                        }
                        // Select the current URL so the next keystroke replaces it.
                        DispatchQueue.main.async {
                            self.selectAllInAddressField()
                        }
                    } else if pendingAddressBarSelectAll {
                        // Web view stole focus during new-tab load — reclaim shortly.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            guard self.pendingAddressBarSelectAll else { return }
                            self.focusAddressBarSelectingAll()
                        }
                    } else {
                        holdAddressSuggestionsClosed = false
                        scheduleAddressSuggestionDismiss()
                    }
                }

            Button {
                copyCurrentURL()
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy URL")
            .disabled(urlToCopy.isEmpty)

            Button {
                toggleCurrentFavorite()
            } label: {
                Image(systemName: isCurrentPageFavorited ? "star.fill" : "star")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isCurrentPageFavorited ? Color.accentColor : Color.secondary)
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isCurrentPageFavorited ? "Remove from favorites" : "Add page to favorites")
            .disabled(activePageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || Self.isBlankURL(activePageURL))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(appearance.themeTemplate.hairline, lineWidth: 1)
        )
        .popover(isPresented: $showSiteSecurityPopover, arrowEdge: .bottom) {
            siteSecurityPopover(secure: secure)
        }
        .modifier(OptionalURLDragModifier(url: Self.favoriteURL(from: addressText) ?? activeDragURL))
        .help("Search or enter an address. Shield/lock open site security. Copy copies the URL. Star saves the page.")
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrowserWindowFrameReader { frame in
            addressFieldWindowFrame = frame
            BrowserAddressBarMenu.shared.noteFrame(frame)
        })
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { addressBarHeight = geo.size.height }
                    .onChange(of: geo.size.height) { _, height in
                        addressBarHeight = height
                    }
            }
        }
        .overlay(alignment: .topLeading) {
            if showAddressSuggestions, !addressSuggestions.isEmpty {
                addressSuggestionDropdown
                    .background(BrowserWindowFrameReader { addressDropdownWindowFrame = $0 })
                    .offset(y: addressBarHeight + 4)
                    .zIndex(40)
            }
        }
        .zIndex(showAddressSuggestions ? 40 : 0)
    }

    /// A right-click focuses the address field. That focus should leave the suggestion list closed.
    private var addressFocusCameFromRightClick: Bool {
        guard let event = NSApp.currentEvent else { return false }
        if event.type == .rightMouseDown { return true }
        return event.type == .leftMouseDown && event.modifierFlags.contains(.control)
    }

    @ViewBuilder
    private func siteSecurityPopover(secure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: secure ? "lock.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(secure ? Color.primary : Color.orange)
                Text(secure ? "Connection secure" : "Connection not secure")
                    .font(.headline)
                Spacer(minLength: 0)
            }
            .padding(14)

            Divider().lineShadow()

            HStack(alignment: .top, spacing: 12) {
                Image(systemName: trackingProtectionOn ? "checkmark.shield.fill" : "shield")
                    .font(.system(size: 28))
                    .foregroundStyle(trackingProtectionOn ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(
                        trackingProtectionOn
                            ? "DagoDesk is on guard. You’re protected."
                            : "Tracking protection is off for Browser."
                    )
                    .font(.callout.weight(.semibold))
                    Text(
                        trackingProtectionOn
                            ? "Common trackers and ad beacons are blocked while you browse."
                            : "Turn protection on to block common trackers and ad beacons."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.12))

            Divider().lineShadow()

            Toggle(isOn: $trackingProtectionOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        trackingProtectionOn
                            ? "Enhanced Tracking Protection is on"
                            : "Enhanced Tracking Protection is off"
                    )
                    .font(.callout)
                    Text("If something looks broken on this site, try turning off protections.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .padding(14)
            .onChange(of: trackingProtectionOn) { _, enabled in
                Task {
                    await BrowserPrivacy.setTrackingProtectionEnabled(enabled)
                    showPrivacyStatus(
                        enabled
                            ? "Tracking protection on"
                            : "Tracking protection off"
                    )
                }
            }

            Divider().lineShadow()

            VStack(spacing: 0) {
                Button {
                    showSiteSecurityPopover = false
                    confirmClearSiteData = true
                } label: {
                    HStack {
                        Text("Clear cookies and site data")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(currentPageHost == nil)

                Divider().lineShadow().padding(.leading, 14)

                Button {
                    showSiteSecurityPopover = false
                    NotificationCenter.default.post(
                        name: .dagoMailOpenSettingsTab,
                        object: nil,
                        userInfo: ["tab": "browser"]
                    )
                } label: {
                    HStack {
                        Text("Privacy Settings")
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 320)
    }

    /// Back / Forward / Reload / Home — 1.5× the prior control size.
    private static let navChromeSymbolPoints: CGFloat = 19.5
    private static let navChromeHitSize: CGFloat = 42

    private var navigationBar: some View {
        let bridge = activeBridge
        return HStack(alignment: .top, spacing: 8) {
            ForEach(buttonBars.visibleIDs(bar: "browser.nav", entries: Self.browserNavEntries).filter { Self.browserLeadingIDs.contains($0) }, id: \.self) { id in
                browserNavButton(id, bridge: bridge)
                    .buttonBarDragReorder(bar: "browser.nav", id: id, entries: Self.browserNavEntries)
            }

            addressField(bridge: bridge)

            Button {
                openFindBar()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: Self.navChromeSymbolPoints, weight: .medium))
                    .foregroundStyle(findBarVisible ? Color.blue : Color(red: 118 / 255, green: 174 / 255, blue: 255 / 255))
                    .frame(width: Self.navChromeHitSize, height: Self.navChromeHitSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BrowserFindToolbarButtonStyle(highlighted: findBarVisible))
            .disabled(!canFindOnCurrentPage)
            .help("Find on page")
            .accessibilityLabel("Find on page")
            .accessibilityAddTraits(findBarVisible ? .isSelected : [])

            ForEach(buttonBars.visibleIDs(bar: "browser.nav", entries: Self.browserNavEntries).filter { Self.browserTrailingIDs.contains($0) }, id: \.self) { id in
                browserNavButton(id, bridge: bridge)
                    .buttonBarDragReorder(bar: "browser.nav", id: id, entries: Self.browserNavEntries)
            }

            if !pageMedia.files.isEmpty {
                BrowserPageMediaButton()
            }

            if !downloads.items.isEmpty {
                browserDownloadsButton
            }

            if bridge.isLoading {
                ProgressView()
                    .controlSize(.small)
                    .padding(.leading, 2)
            }
        }
        .buttonStyle(EmulatorBarButtonStyle())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .zIndex(showAddressSuggestions ? 30 : 0)
        .sheet(isPresented: $browserButtonsCustomizing) {
            ButtonBarCustomizeSheet(bar: "browser.nav", title: "Browser Buttons", entries: Self.browserNavEntries)
        }
        .contextMenu {
            Button("Add to Favorites") {
                addCurrentPageToFavorites()
            }
            .disabled(activeDragURL == nil || isCurrentPageFavorited)

            Button("Save Website…") {
                saveCurrentWebsiteToFolder()
            }
            .disabled(isActiveTabBlank)

            Button("Save Entire Website…") {
                savedWebsites.saveEntireWebsite(
                    title: session.activeTab?.displayTitle ?? activeBridge.pageTitle,
                    urlString: activePageURL
                )
            }
            .disabled(!Self.canSaveEntireWebsite(activePageURL) || savedWebsites.siteSaveProgress != nil)

            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(activePageURL, forType: .string)
            }
            .disabled(activePageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Divider()
            Button("Customize Buttons…") {
                browserButtonsCustomizing = true
            }
            Button("Reset Buttons") {
                ButtonBarLayout.shared.reset(bar: "browser.nav")
            }
            Divider()
            Button("Clear History…") {
                confirmClearHistory = true
            }
            Button("Clear Cache…") {
                confirmClearCache = true
            }
            Divider()
            Button(favoritesBarToggleTitle) {
                favoritesBarVisible.toggle()
            }
            Button("Manage Favorites…") {
                showFavoritesManager = true
            }
        }
    }

    private static let browserNavEntries = [
        ButtonBarEntry(id: "back", title: "Back"),
        ButtonBarEntry(id: "forward", title: "Forward"),
        ButtonBarEntry(id: "reload", title: "Reload"),
        ButtonBarEntry(id: "home", title: "Home"),
        ButtonBarEntry(id: "go", title: "Go"),
        ButtonBarEntry(id: "print", title: "Print"),
        ButtonBarEntry(id: "printAsPDF", title: "Print as PDF"),
        ButtonBarEntry(id: "menu", title: "Browser menu")
    ]

    private static let browserLeadingIDs: Set<String> = ["back", "forward", "reload", "home"]
    private static let browserTrailingIDs: Set<String> = ["go", "print", "printAsPDF", "menu"]

    @ViewBuilder
    private func browserNavButton(_ id: String, bridge: BrowserBridge) -> some View {
        switch id {
        case "back":
            Button { bridge.goBack() } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: Self.navChromeSymbolPoints, weight: .medium))
                    .frame(width: Self.navChromeHitSize, height: Self.navChromeHitSize)
                    .contentShape(Rectangle())
            }
            .disabled(!bridge.canGoBack)
            .help("Back")
        case "forward":
            Button { bridge.goForward() } label: {
                Image(systemName: "chevron.forward")
                    .font(.system(size: Self.navChromeSymbolPoints, weight: .medium))
                    .frame(width: Self.navChromeHitSize, height: Self.navChromeHitSize)
                    .contentShape(Rectangle())
            }
            .disabled(!bridge.canGoForward)
            .help("Forward")
        case "reload":
            Button { bridge.reload() } label: {
                Image(systemName: bridge.isLoading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: Self.navChromeSymbolPoints, weight: .medium))
                    .frame(width: Self.navChromeHitSize, height: Self.navChromeHitSize)
                    .contentShape(Rectangle())
            }
            .help(bridge.isLoading ? "Stop" : "Reload")
        case "home":
            Button {
                navigate(to: BrowserSessionController.homeURL)
            } label: {
                Image(systemName: "house")
                    .font(.system(size: Self.navChromeSymbolPoints, weight: .medium))
                    .frame(width: Self.navChromeHitSize, height: Self.navChromeHitSize)
                    .contentShape(Rectangle())
            }
            .help("Home")
        case "go":
            Button("Go", action: submitAddress)
                .frame(height: Self.navChromeHitSize)
                .disabled(addressText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(addressText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
        case "print":
            Button("Print") { printCurrentPage() }
                .frame(height: Self.navChromeHitSize)
                .disabled(!canPrintCurrentPage)
                .opacity(canPrintCurrentPage ? 1 : 0.45)
                .help("Print")
                .accessibilityLabel("Print")
        case "printAsPDF":
            Button("Print as PDF") { printCurrentPageAsPDF() }
                .frame(height: Self.navChromeHitSize)
                .disabled(!canPrintCurrentPage)
                .opacity(canPrintCurrentPage ? 1 : 0.45)
                .help("Print as PDF")
                .accessibilityLabel("Print as PDF")
        case "menu":
            Menu {
                BrowserFontMenuContent(appearance: appearance)
                Divider()
                Button(favoritesBarToggleTitle) { favoritesBarVisible.toggle() }
                Divider()
                Button("Clear History…") { confirmClearHistory = true }
                Button("Clear Cache…") { confirmClearCache = true }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: 28, height: 28)
            }
            .menuStyle(.button)
            .buttonStyle(EmulatorBarButtonStyle())
            .frame(height: Self.navChromeHitSize)
            .help("Browser menu")
            .menuIndicator(.hidden)
        default:
            EmptyView()
        }
    }

    /// Shown while the Browser has downloads. Clicking opens the list, newest on top.
    private var browserDownloadsButton: some View {
        Menu {
            ForEach(downloads.items) { item in
                Button(item.menuTitle) {
                    downloads.open(item)
                }
                .disabled(!item.canOpen)
            }
            Divider()
            Button("Show Downloads Folder") {
                downloads.revealDownloadsFolder()
            }
            Button("Clear Downloads") {
                downloads.clearFinished()
            }
        } label: {
            Image("BrowserDownloads")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
                .frame(width: Self.navChromeHitSize, height: Self.navChromeHitSize)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(EmulatorBarButtonStyle())
        .menuIndicator(.hidden)
        .frame(height: Self.navChromeHitSize)
        .help("Downloads")
    }

    private var webStack: some View {
        ZStack {
            ForEach(session.tabs) { tab in
                let bridge = session.bridge(for: tab.id)
                // Only tabs that have been opened create a web view. Loading every saved tab at once stalled the Browser.
                if session.loadedTabIDs.contains(tab.id) {
                BrowserWebView(
                    bridge: bridge,
                    initialURL: tab.urlString,
                    isActive: isWorkspaceVisible && tab.id == session.selectedTabID,
                    onOpenInNewTab: { url in
                        session.addTab(urlString: url.absoluteString, select: true, isLocal: false)
                        addressText = url.absoluteString
                    }
                )
                .id("\(tab.id.uuidString)-\(session.webViewEpoch)")
                .allowsHitTesting(isWorkspaceVisible && tab.id == session.selectedTabID)
                .zIndex(tab.id == session.selectedTabID ? 1 : 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.themeTemplate.readerBackground)
        .contextMenu {
            Button("Add Page to Favorites") {
                addCurrentPageToFavorites()
            }
            .disabled(activeDragURL == nil || isCurrentPageFavorited)

            Button("Save Website…") {
                saveCurrentWebsiteToFolder()
            }
            .disabled(isActiveTabBlank)

            Button("Save Entire Website…") {
                savedWebsites.saveEntireWebsite(
                    title: session.activeTab?.displayTitle ?? activeBridge.pageTitle,
                    urlString: activePageURL
                )
            }
            .disabled(!Self.canSaveEntireWebsite(activePageURL) || savedWebsites.siteSaveProgress != nil)

            Divider()
            Button("Clear History…") {
                confirmClearHistory = true
            }
            Button("Clear Cache…") {
                confirmClearCache = true
            }
            Divider()
            Button(favoritesBarToggleTitle) {
                favoritesBarVisible.toggle()
            }
            Button("Manage Favorites…") {
                showFavoritesManager = true
            }
        }
    }

    /// Trailing pop-out listing websites copied into the local save folder.
    private var savedWebsitesPopOutColumn: some View {
        let collapsedWidth = max(48, appearance.sidebarBarFontSize(.savedWebsites) + 34)
        // Resize handle is 1pt plus 2pt of padding on each side.
        let expandedWidth = displayedSavedWebsitesWidth + 5
        return RightSidebarSlide(
            isExpanded: savedWebsitesColumnExpanded,
            collapsedWidth: collapsedWidth,
            expandedWidth: expandedWidth
        ) {
            savedWebsitesExpandedColumn
        } collapsed: {
            savedWebsitesCollapsedStrip
        }
    }

    private var savedWebsitesExpandedColumn: some View {
            HStack(spacing: 0) {
                ColumnResizeHandle(
                    width: Binding(
                        get: { savedWebsitesColumnWidth },
                        set: { savedWebsitesColumnWidth = $0 }
                    ),
                    minWidth: ColumnLayoutStorage.savedWebsitesMin,
                    maxWidth: ColumnLayoutStorage.savedWebsitesMax,
                    growsWithPositiveTranslation: false,
                    hairline: appearance.themeTemplate.hairline,
                    helpText: "Drag to resize saved websites",
                    castsShadow: false
                )

                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                            .foregroundStyle(localTabGreen)
                        EmbeddedSidebarName(
                            text: RightSidebarTitles.savedExpandedName(savedWebsitesBarTitle),
                            font: appearance.sidebarTitleFont(.savedWebsites, weight: .semibold)
                        )
                        Spacer(minLength: 0)
                        Button {
                            withAnimation(RightSidebarMotion.animation) {
                                savedWebsitesColumnExpanded = false
                            }
                        } label: {
                            ColumnChevron(pointsLeft: false)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help("Collapse saved websites")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                    Divider().overlay(appearance.themeTemplate.hairline).lineShadow()

                    Picker(
                        "Sort",
                        selection: Binding(
                            get: { savedWebsites.sort },
                            set: { savedWebsites.sort = $0 }
                        )
                    ) {
                        ForEach(SavedWebsiteSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    if !savedWebsites.hasSaveFolder {
                        Text("Choose a save folder in Settings → Saved websites.")
                            .font(appearance.sidebarListFont(.savedWebsites))
                            .foregroundStyle(.secondary)
                            .padding(12)
                        Spacer(minLength: 0)
                    } else if savedWebsites.records.isEmpty && savedWebsites.pendingSaves.isEmpty {
                        Text("No saved websites yet.\nRight-click a page → Save Website…")
                            .font(appearance.sidebarListFont(.savedWebsites))
                            .foregroundStyle(.secondary)
                            .padding(12)
                        Spacer(minLength: 0)
                    } else {
                        savedWebsitesList
                    }

                    if let status = savedWebsites.lastStatusMessage {
                        Divider().overlay(appearance.themeTemplate.hairline).lineShadow()
                        Text(status)
                            .font(appearance.sidebarListFont(.savedWebsites, delta: -1))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .padding(10)
                    }

                    SidebarColumnFontControls(appearance: appearance, column: .savedWebsites)
                }
                .frame(width: displayedSavedWebsitesWidth)
                .frame(maxHeight: .infinity)
                .background(appearance.themeTemplate.chromeBackground)
                .overlay {
                    SidebarBorderLights(paused: !isWorkspaceVisible || !savedWebsitesColumnExpanded)
                }
                .contextMenu {
                    savedBarMenu
                }
            }
            .background(appearance.themeTemplate.chromeBackground)
    }

    private var savedWebsitesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(savedWebsites.sortedListItems) { item in
                        savedWebsiteListRow(item)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .onChange(of: savedWebsites.pendingSaves.map(\.id)) { oldIDs, newIDs in
                guard let added = newIDs.last(where: { !oldIDs.contains($0) }) else { return }
                withAnimation { proxy.scrollTo(added) }
            }
        }
    }

    @ViewBuilder
    private func savedWebsiteListRow(_ item: SavedWebsiteListItem) -> some View {
        switch item {
        case .saved(let record):
            savedWebsiteRow(record)
        case .saving(let pending):
            // The hidden card gives the placeholder the same size as the finished one.
            savedWebsiteRow(pending.record)
                .hidden()
                .disabled(true)
                .accessibilityHidden(true)
                .overlay {
                    PendingSavedWebsiteCard(
                        title: pending.displayTitle,
                        paused: !isWorkspaceVisible || !savedWebsitesColumnExpanded
                    )
                }
        }
    }

    private var savedWebsitesCollapsedStrip: some View {
            Button {
                withAnimation(RightSidebarMotion.animation) {
                    savedWebsitesColumnExpanded = true
                }
            } label: {
                VStack(spacing: 12) {
                    ColumnChevron(pointsLeft: true)
                        .frame(width: 32, height: 32)
                        .padding(.top, 10)
                    EmbeddedSidebarName(
                        text: RightSidebarTitles.savedCollapsedName(savedWebsitesBarTitle),
                        font: appearance.sidebarBarFont(.savedWebsites, weight: .semibold),
                        vertical: true
                    )
                    .frame(height: 140, alignment: .top)
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(localTabGreen)
                    Spacer(minLength: 0)
                }
                .frame(width: max(48, appearance.sidebarBarFontSize(.savedWebsites) + 34))
                .frame(maxHeight: .infinity)
                .background(appearance.themeTemplate.chromeBackground)
                .overlay {
                    SidebarBorderLights(paused: !isWorkspaceVisible || savedWebsitesColumnExpanded)
                }
            }
            .buttonStyle(.plain)
            .help("Show \(RightSidebarTitles.savedCollapsedName(savedWebsitesBarTitle))")
            .contextMenu {
                savedBarMenu
            }
    }

    @ViewBuilder
    private var savedBarMenu: some View {
        Button("Rename…") {
            savedBarRenameText = RightSidebarTitles.savedCollapsedName(savedWebsitesBarTitle)
            showSavedBarRename = true
        }
        if !savedWebsitesBarTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button("Reset Name") {
                savedWebsitesBarTitle = ""
            }
        }
        RightSidebarFontMenu(appearance: appearance, column: .savedWebsites)
    }

    @ViewBuilder
    private func savedWebsiteActions(_ record: SavedWebsiteRecord, stacked: Bool) -> some View {
        if stacked {
            VStack(alignment: .leading, spacing: 6) {
                savedWebsiteActionButtons(record)
            }
        } else {
            HStack(spacing: 8) {
                savedWebsiteActionButtons(record)
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private func savedWebsiteActionButtons(_ record: SavedWebsiteRecord) -> some View {
        Button("Open page") {
            openSavedWebsite(record)
        }
        .buttonStyle(.borderedProminent)
        .tint(localTabGreen)
        .controlSize(.small)

        Button("Reveal") {
            savedWebsites.reveal(record)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)

        Menu {
            Button("Uncategorized") {
                savedWebsites.setCategory(for: record.id, categoryID: nil)
            }
            if !savedWebsites.sortedCategories.isEmpty {
                Divider()
                ForEach(savedWebsites.sortedCategories) { category in
                    Button(category.name) {
                        savedWebsites.setCategory(for: record.id, categoryID: category.id)
                    }
                }
            }
        } label: {
            Text("Category")
                .font(.caption)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Assign a category (create categories in Settings → Saved websites)")

        Button(role: .destructive) {
            savedWebsites.remove(record)
        } label: {
            Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .help("Remove saved website")
    }

    private func savedWebsiteRow(_ record: SavedWebsiteRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "folder")
                    .foregroundStyle(localTabGreen)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.displayTitle)
                        .font(appearance.sidebarListFont(.savedWebsites, weight: .semibold))
                        .lineLimit(2)
                    Text(record.folderDisplayName)
                        .font(appearance.sidebarListFont(.savedWebsites, delta: -1))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(record.folderDisplayName)
                    Text(savedWebsites.categoryName(for: record.categoryID))
                        .font(appearance.sidebarListFont(.savedWebsites, delta: -1, weight: .medium))
                        .foregroundStyle(localTabGreen.opacity(0.95))
                        .lineLimit(1)
                    Text(record.savedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(appearance.sidebarListFont(.savedWebsites, delta: -1))
                        .foregroundStyle(.secondary.opacity(0.85))
                }
                Spacer(minLength: 0)
            }

            ViewThatFits(in: .horizontal) {
                savedWebsiteActions(record, stacked: false)
                savedWebsiteActions(record, stacked: true)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(localTabGreen.opacity(0.35), lineWidth: 1)
        )
        .sidebarRowHover(cornerRadius: 8)
    }

    private func openSavedWebsite(_ record: SavedWebsiteRecord) {
        guard let urls = savedWebsites.localOpenURLs(for: record) else { return }
        session.openLocalSavedPage(
            title: record.displayTitle,
            fileURL: urls.fileURL,
            readAccessURL: urls.readAccessURL,
            savedWebsiteID: record.id,
            select: true
        )
        addressText = urls.fileURL.absoluteString
    }

    private var isActiveTabBlank: Bool {
        let raw = activeBridge.pageURL?.absoluteString
            ?? session.activeTab?.urlString
            ?? ""
        return Self.isBlankURL(raw)
    }

    private var canPrintCurrentPage: Bool {
        activeBridge.webView != nil && !isActiveTabBlank
    }

    private func printCurrentPage() {
        guard canPrintCurrentPage, let webView = activeBridge.webView else { return }
        let title = session.activeTab?.displayTitle ?? activeBridge.pageTitle
        WebPagePrinter.print(webView, jobTitle: title.isEmpty ? "Page" : title)
    }

    private func printCurrentPageAsPDF() {
        guard canPrintCurrentPage, let webView = activeBridge.webView else { return }
        let title = session.activeTab?.displayTitle ?? activeBridge.pageTitle
        let stem = (title.isEmpty ? "Page" : title)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        WebPagePrinter.savePDF(webView, suggestedName: "\(stem).pdf", jobTitle: title.isEmpty ? "Page" : title)
    }

    /// Find needs a loaded page. A blank tab has nothing to search.
    private var canFindOnCurrentPage: Bool {
        !isActiveTabBlank && activeBridge.webView != nil
    }

    private var findStatusText: String {
        let trimmed = findQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard findBarVisible, !trimmed.isEmpty else { return "" }
        guard canFindOnCurrentPage else { return "" }
        if findHasMatch, findMatchCount > 0 {
            let index = min(max(findMatchIndex, 1), findMatchCount)
            return "\(index) of \(findMatchCount)"
        }
        if findDidSearch, !findHasMatch {
            return "No matches"
        }
        return ""
    }

    private func openFindBar() {
        guard isWorkspaceVisible else { return }
        findBarVisible = true
        BrowserFindBarFocus.shared.isOpen = true
        DispatchQueue.main.async {
            self.findFocused = true
        }
        if !findQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scheduleFind(fromStart: true)
        }
    }

    private func closeFindBar() {
        findSearchTask?.cancel()
        findGeneration += 1
        findQuery = ""
        findMatchIndex = 0
        findMatchCount = 0
        findHasMatch = false
        findDidSearch = false
        findFocused = false
        findBarVisible = false
        BrowserFindBarFocus.shared.isOpen = false
        clearFindHighlights(on: session.selectedTabID)
        clearFindHighlightsOnAllTabs()
    }

    private func scheduleFind(fromStart: Bool) {
        findSearchTask?.cancel()
        let query = findQuery
        findSearchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            guard findQuery == query else { return }
            runFind(backwards: false, fromStart: fromStart)
        }
    }

    private func runFind(backwards: Bool, fromStart: Bool) {
        findSearchTask?.cancel()
        let trimmed = findQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canFindOnCurrentPage, let webView = activeBridge.webView else {
            findMatchIndex = 0
            findMatchCount = 0
            findHasMatch = false
            findDidSearch = false
            return
        }
        guard !trimmed.isEmpty else {
            findMatchIndex = 0
            findMatchCount = 0
            findHasMatch = false
            findDidSearch = false
            clearFindHighlights(on: session.selectedTabID)
            return
        }
        findGeneration += 1
        let generation = findGeneration
        let tabID = session.selectedTabID
        findSearchTask = Task { @MainActor in
            let outcome = await BrowserPageFind.search(
                in: webView,
                query: trimmed,
                backwards: backwards,
                fromStart: fromStart
            )
            guard !Task.isCancelled, generation == findGeneration, session.selectedTabID == tabID else { return }
            findDidSearch = true
            findHasMatch = outcome.matchFound
            findMatchCount = outcome.matchCount
            if outcome.matchFound {
                if fromStart || findMatchIndex == 0 {
                    findMatchIndex = 1
                } else if backwards {
                    findMatchIndex = findMatchIndex <= 1 ? max(findMatchCount, 1) : findMatchIndex - 1
                } else {
                    findMatchIndex = findMatchIndex >= findMatchCount ? 1 : findMatchIndex + 1
                }
            } else {
                findMatchIndex = 0
            }
        }
    }

    private func clearFindHighlights(on tabID: UUID?) {
        guard let tabID else { return }
        guard let webView = session.bridge(for: tabID).webView else { return }
        Task { @MainActor in
            await BrowserPageFind.clear(in: webView)
        }
    }

    private func clearFindHighlightsOnAllTabs() {
        for tab in session.tabs {
            clearFindHighlights(on: tab.id)
        }
    }

    private static func isBlankURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || trimmed == BrowserSessionController.blankURL
    }

    /// Focus the omnibox and select its contents so typing replaces the address immediately.
    private func focusAddressBarSelectingAll() {
        addressFocused = true
        // WebView / tab swap often steals first responder; re-assert after layout + load.
        let delays: [TimeInterval] = [0, 0.05, 0.18, 0.4]
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                // Keep reclaiming while a new tab asked for select-all; otherwise only while focused.
                guard self.pendingAddressBarSelectAll || self.addressFocused else { return }
                self.addressFocused = true
                self.selectAllInAddressField()
                if delay >= 0.4, self.pendingAddressBarSelectAll {
                    self.pendingAddressBarSelectAll = false
                }
            }
        }
    }

    private func selectAllInAddressField() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        if let text = window.firstResponder as? NSText {
            text.selectAll(nil)
            return
        }
        if let field = window.firstResponder as? NSTextField {
            field.selectText(nil)
            return
        }
        if let editor = window.fieldEditor(false, for: nil) {
            editor.selectAll(nil)
        }
    }

    private func syncAddressFromActiveTab() {
        let raw = activeBridge.pageURL?.absoluteString
            ?? session.activeTab?.urlString
            ?? ""
        if Self.isBlankURL(raw) {
            setAddressText("")
        } else {
            setAddressText(raw)
        }
    }

    private func submitAddress() {
        pendingAddressBarSelectAll = false
        holdAddressSuggestionsClosed = false
        if showAddressSuggestions,
           let id = highlightedSuggestionID,
           let suggestion = addressSuggestions.first(where: { $0.id == id }) {
            activateAddressSuggestion(suggestion)
            return
        }
        navigate(to: addressText)
        dismissAddressSuggestions()
        addressFocused = false
    }

    private func navigate(to raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if BrowserSearchHistoryStore.isSearchQuery(trimmed) {
            searchHistory.record(trimmed)
        }
        let url = BrowserSessionController.resolveURL(from: trimmed)
        setAddressText(url.absoluteString)
        session.updateActiveTab(url: url.absoluteString, title: nil)
        visitHistory.record(urlString: url.absoluteString, title: nil)
        activeBridge.load(url)
        dismissAddressSuggestions()
    }

    private func setAddressText(_ value: String) {
        syncingAddressText = true
        addressText = value
        DispatchQueue.main.async {
            self.syncingAddressText = false
        }
    }

    private func handleAddressTextChange() {
        guard addressFocused, !syncingAddressText, !applyingSuggestionPreview else { return }
        if holdAddressSuggestionsClosed {
            // New-tab focus keeps the homepage URL selected. Typing replaces it and opens the list.
            guard addressText != BrowserSessionController.homeURL else { return }
            holdAddressSuggestionsClosed = false
        }
        addressQueryEdited = true
        typedAddressQuery = addressText
        presentAddressSuggestions()
        scheduleRelatedSearches()
    }

    private func presentAddressSuggestions() {
        guard !holdAddressSuggestionsClosed else { return }
        showAddressSuggestions = true
        highlightedSuggestionID = defaultSuggestionID
        addressSuggestionKeys.start(
            onUp: { self.moveSuggestionHighlight(-1) },
            onDown: { self.moveSuggestionHighlight(1) },
            onEscape: { self.dismissAddressSuggestions(); self.addressFocused = false },
            onMouseDown: { windowPoint in
                self.dismissAddressSuggestionsIfClickIsOutside(windowPoint)
            }
        )
        if addressQueryEdited {
            scheduleRelatedSearches()
        }
    }

    private func scheduleAddressSuggestionDismiss() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            guard !self.addressFocused, !self.addressDropdownHovered else { return }
            self.dismissAddressSuggestions()
        }
    }

    private func dismissAddressSuggestions() {
        showAddressSuggestions = false
        highlightedSuggestionID = nil
        addressDropdownHovered = false
        addressDropdownWindowFrame = .zero
        addressSuggestionKeys.stop()
        relatedSearchTask?.cancel()
    }

    /// A click outside the address field and its dropdown closes the dropdown.
    /// The click itself still reaches the page, tab, or button under the pointer.
    private func dismissAddressSuggestionsIfClickIsOutside(_ windowPoint: CGPoint) {
        guard showAddressSuggestions else { return }
        let padding: CGFloat = 2
        if addressFieldWindowFrame.insetBy(dx: -padding, dy: -padding).contains(windowPoint) {
            return
        }
        // Wait until the dropdown has a real frame so the first click on a row still selects it.
        guard addressDropdownWindowFrame.width > 1 else { return }
        if addressDropdownWindowFrame.insetBy(dx: -padding, dy: -padding).contains(windowPoint) {
            return
        }
        pendingAddressBarSelectAll = false
        dismissAddressSuggestions()
        addressFocused = false
    }

    private var suggestionQuery: String {
        addressQueryEdited ? typedAddressQuery.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    private var addressSuggestions: [BrowserAddressSuggestion] {
        let query = suggestionQuery
        var rows: [BrowserAddressSuggestion] = []
        var seenSearches = Set<String>()

        for search in searchHistory.matching(query, limit: 6) {
            let key = search.query.lowercased()
            seenSearches.insert(key)
            rows.append(.recentSearch(search.query))
        }

        if addressQueryEdited, relatedSearchQuery == query {
            for phrase in relatedSearches where !seenSearches.contains(phrase.lowercased()) {
                seenSearches.insert(phrase.lowercased())
                rows.append(.relatedSearch(phrase))
            }
        }

        var seenURLs = Set<String>()
        if query.isEmpty {
            for visit in visitHistory.suggestions(matching: "", limit: 5) {
                let key = visit.urlString.lowercased()
                guard seenURLs.insert(key).inserted else { continue }
                rows.append(.page(title: visit.displayTitle, url: visit.urlString))
            }
        } else {
            for favorite in favorites.favorites where favoriteMatches(favorite, query: query) {
                let key = favorite.urlString.lowercased()
                guard seenURLs.insert(key).inserted else { continue }
                rows.append(.page(title: favorite.displayTitle, url: favorite.urlString))
                if seenURLs.count >= 4 { break }
            }
            for visit in visitHistory.suggestions(matching: query, limit: 6) {
                let key = visit.urlString.lowercased()
                guard seenURLs.insert(key).inserted else { continue }
                rows.append(.page(title: visit.displayTitle, url: visit.urlString))
            }
        }

        let tabMatches = matchingOpenTabs(query: query)
        if !tabMatches.isEmpty {
            rows.append(.section("tabs"))
            rows.append(contentsOf: tabMatches)
        }

        if !query.isEmpty {
            rows.append(.search(query))
        }
        return rows
    }

    private var defaultSuggestionID: String? {
        let rows = addressSuggestions
        if let search = rows.last(where: { if case .search = $0 { return true }; return false }) {
            return search.id
        }
        return rows.first(where: { !$0.isSection })?.id
    }

    private func favoriteMatches(_ favorite: BrowserFavorite, query: String) -> Bool {
        let needle = query.lowercased()
        return favorite.displayTitle.lowercased().contains(needle)
            || favorite.urlString.lowercased().contains(needle)
    }

    private func matchingOpenTabs(query: String) -> [BrowserAddressSuggestion] {
        let needle = query.lowercased()
        return session.tabs.compactMap { tab in
            let url = tab.urlString
            guard !Self.isBlankURL(url) else { return nil }
            if !needle.isEmpty {
                let title = tab.title.lowercased()
                guard title.contains(needle) || url.lowercased().contains(needle) else { return nil }
            }
            let title = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return .tab(
                id: tab.id,
                title: title.isEmpty || title == "New Tab" ? url : title,
                url: url
            )
        }
        .prefix(query.isEmpty ? 3 : 4)
        .map { $0 }
    }

    private func scheduleRelatedSearches() {
        let query = typedAddressQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        relatedSearchTask?.cancel()
        guard addressQueryEdited, BrowserSearchHistoryStore.isSearchQuery(query) else {
            relatedSearches = []
            relatedSearchQuery = ""
            return
        }
        relatedSearchTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let phrases = await BrowserSearchHistoryStore.relatedSearches(for: query)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.typedAddressQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query else { return }
                self.relatedSearches = phrases
                self.relatedSearchQuery = query
                if self.highlightedSuggestionID == nil || self.addressSuggestions.contains(where: { $0.id == self.highlightedSuggestionID }) == false {
                    self.highlightedSuggestionID = self.defaultSuggestionID
                }
            }
        }
    }

    private func moveSuggestionHighlight(_ delta: Int) {
        let selectable = addressSuggestions.filter { !$0.isSection }
        guard !selectable.isEmpty else { return }
        let current = selectable.firstIndex(where: { $0.id == highlightedSuggestionID }) ?? (delta > 0 ? -1 : 0)
        let next = (current + delta + selectable.count) % selectable.count
        let suggestion = selectable[next]
        highlightedSuggestionID = suggestion.id
        if let preview = suggestion.previewText {
            applyingSuggestionPreview = true
            addressText = preview
            DispatchQueue.main.async {
                self.applyingSuggestionPreview = false
            }
        }
    }

    private func activateAddressSuggestion(_ suggestion: BrowserAddressSuggestion) {
        switch suggestion {
        case .section:
            return
        case .recentSearch(let query), .relatedSearch(let query), .search(let query):
            navigate(to: query)
            addressFocused = false
        case .page(_, let url):
            navigate(to: url)
            addressFocused = false
        case .tab(let id, _, _):
            session.selectTab(id)
            syncAddressFromActiveTab()
            dismissAddressSuggestions()
            addressFocused = false
        }
    }

    private var addressSuggestionDropdown: some View {
        let corner: CGFloat = appearance.themeTemplate == .tron ? 2 : 10
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(addressSuggestions) { suggestion in
                if suggestion.isSection {
                    Text(suggestion.sectionTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .padding(.bottom, 2)
                } else {
                    Button {
                        activateAddressSuggestion(suggestion)
                    } label: {
                        addressSuggestionRow(suggestion, highlighted: suggestion.id == highlightedSuggestionID)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 6)
        .frame(minWidth: 420, maxWidth: 640, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(appearance.themeTemplate.hairline, lineWidth: 1)
        )
        .onHover { hovering in
            addressDropdownHovered = hovering
            if !hovering, !addressFocused {
                scheduleAddressSuggestionDismiss()
            }
        }
    }

    @ViewBuilder
    private func addressSuggestionRow(_ suggestion: BrowserAddressSuggestion, highlighted: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: suggestion.symbolName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            switch suggestion {
            case .page(let title, let url), .tab(_, let title, let url):
                HStack(spacing: 6) {
                    Text(title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(Self.displaySuggestionURL(url))
                        .foregroundStyle(appearance.themeTemplate.linkColor)
                        .lineLimit(1)
                }
            case .recentSearch, .relatedSearch:
                Text(suggestion.rowTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            case .search(let query):
                Text(query)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("Search with DuckDuckGo")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            case .section:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .font(appearance.browserFont)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? Color.primary.opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
    }

    private static func displaySuggestionURL(_ raw: String) -> String {
        var text = raw
        if text.hasPrefix("https://") {
            text.removeFirst(8)
        } else if text.hasPrefix("http://") {
            text.removeFirst(7)
        }
        if text.hasPrefix("www.") {
            text.removeFirst(4)
        }
        if text.count > 72 {
            return String(text.prefix(69)) + "…"
        }
        return text
    }
}

private enum BrowserAddressSuggestion: Identifiable, Hashable {
    case recentSearch(String)
    case relatedSearch(String)
    case page(title: String, url: String)
    case tab(id: UUID, title: String, url: String)
    case section(String)
    case search(String)

    var id: String {
        switch self {
        case .recentSearch(let query): return "recent:\(query.lowercased())"
        case .relatedSearch(let query): return "related:\(query.lowercased())"
        case .page(_, let url): return "page:\(url.lowercased())"
        case .tab(let id, _, _): return "tab:\(id.uuidString)"
        case .section(let title): return "section:\(title)"
        case .search(let query): return "search:\(query.lowercased())"
        }
    }

    var isSection: Bool {
        if case .section = self { return true }
        return false
    }

    var sectionTitle: String {
        if case .section(let title) = self { return title }
        return ""
    }

    var rowTitle: String {
        switch self {
        case .recentSearch(let query), .relatedSearch(let query), .search(let query):
            return query
        case .page(let title, _), .tab(_, let title, _):
            return title
        case .section(let title):
            return title
        }
    }

    var previewText: String? {
        switch self {
        case .recentSearch(let query), .relatedSearch(let query), .search(let query):
            return query
        case .page(_, let url), .tab(_, _, let url):
            return url
        case .section:
            return nil
        }
    }

    var symbolName: String {
        switch self {
        case .recentSearch: return "clock"
        case .relatedSearch, .search: return "magnifyingglass"
        case .page: return "globe"
        case .tab: return "macwindow"
        case .section: return ""
        }
    }
}

/// Right-click in the Browser address bar keeps the suggestion list closed and adds Font to the text menu.
@MainActor
private final class BrowserAddressBarMenu: NSObject {
    static let shared = BrowserAddressBarMenu()

    private var mouseMonitor: Any?
    private var menuObserver: NSObjectProtocol?
    private var frame: () -> CGRect = { .zero }
    private var latestFrame = CGRect.zero
    private var onRightClick: () -> Void = {}
    private var menuPending = false

    func noteFrame(_ frame: CGRect) {
        latestFrame = frame
    }

    func start(frame: @escaping () -> CGRect, onRightClick: @escaping () -> Void) {
        self.frame = frame
        self.onRightClick = onRightClick
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.noteMouseDown(event)
                return event
            }
        }
        if menuObserver == nil {
            menuObserver = NotificationCenter.default.addObserver(
                forName: NSMenu.didBeginTrackingNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let menu = notification.object as? NSMenu else { return }
                MainActor.assumeIsolated {
                    self?.addFontMenu(to: menu)
                }
            }
        }
    }

    func stop() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        if let menuObserver {
            NotificationCenter.default.removeObserver(menuObserver)
        }
        mouseMonitor = nil
        menuObserver = nil
        menuPending = false
        frame = { .zero }
        onRightClick = {}
    }

    private func noteMouseDown(_ event: NSEvent) {
        let rightClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard rightClick else { return }
        let current = latestFrame.width > 1 ? latestFrame : frame()
        let hit = current.insetBy(dx: -2, dy: -2).contains(event.locationInWindow)
        menuPending = hit
        if hit {
            onRightClick()
        }
    }

    private func addFontMenu(to menu: NSMenu) {
        guard menuPending else { return }
        menuPending = false
        let looksLikeTextMenu = menu.items.contains { $0.action == #selector(NSText.cut(_:)) }
            && menu.items.contains { $0.action == #selector(NSText.paste(_:)) }
        guard looksLikeTextMenu else { return }
        guard !menu.items.contains(where: { $0.title == "Font" }) else { return }

        let appearance = AppearanceSettings.shared
        let fontItem = NSMenuItem(title: "Font", action: nil, keyEquivalent: "")
        let fontMenu = NSMenu(title: "Font")

        let familyItem = NSMenuItem(title: "Family", action: nil, keyEquivalent: "")
        let familyMenu = NSMenu(title: "Family")
        for name in AppearanceSettings.fontChoices {
            let item = NSMenuItem(title: name, action: #selector(setFamily(_:)), keyEquivalent: "")
            item.target = self
            item.state = appearance.browserFontName == name ? .on : .off
            familyMenu.addItem(item)
        }
        familyItem.submenu = familyMenu
        fontMenu.addItem(familyItem)

        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu(title: "Size")
        for value in AppearanceSettings.browserSizes {
            let item = NSMenuItem(title: "\(Int(value)) pt", action: #selector(setSize(_:)), keyEquivalent: "")
            item.target = self
            item.tag = Int(value)
            item.state = appearance.browserFontSize == value ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        fontMenu.addItem(sizeItem)

        fontItem.submenu = fontMenu
        menu.addItem(.separator())
        menu.addItem(fontItem)
    }

    @objc private func setFamily(_ sender: NSMenuItem) {
        AppearanceSettings.shared.browserFontName = sender.title
    }

    @objc private func setSize(_ sender: NSMenuItem) {
        AppearanceSettings.shared.browserFontSize = Double(sender.tag)
    }
}

/// Arrow keys and Escape while the Browser address dropdown is open.
@MainActor
private final class BrowserAddressSuggestionKeys {
    private var monitor: Any?
    private var mouseMonitor: Any?
    private var onUp: (() -> Void)?
    private var onDown: (() -> Void)?
    private var onEscape: (() -> Void)?
    private var onMouseDown: ((CGPoint) -> Void)?

    func start(
        onUp: @escaping () -> Void,
        onDown: @escaping () -> Void,
        onEscape: @escaping () -> Void,
        onMouseDown: @escaping (CGPoint) -> Void
    ) {
        self.onUp = onUp
        self.onDown = onDown
        self.onEscape = onEscape
        self.onMouseDown = onMouseDown
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard NSApp.modalWindow == nil else { return event }
                self?.onMouseDown?(event.locationInWindow)
                return event
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, NSApp.modalWindow == nil else { return event }
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if modifiers.contains(.command) || modifiers.contains(.option) || modifiers.contains(.control) {
                return event
            }
            switch event.keyCode {
            case 126:
                self.onUp?()
                return nil
            case 125:
                self.onDown?()
                return nil
            case 53:
                self.onEscape?()
                return nil
            default:
                return event
            }
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        monitor = nil
        mouseMonitor = nil
        onUp = nil
        onDown = nil
        onEscape = nil
        onMouseDown = nil
    }
}

/// Reports a view’s frame in window coordinates, matching `NSEvent.locationInWindow`.
/// Reorders Browser page tabs while one is dragged along the tab bar.
@MainActor
final class BrowserPageTabDrag: ObservableObject {
    static let shared = BrowserPageTabDrag()

    @Published private(set) var draggedID: UUID?
    @Published private(set) var hoveredGroupID: UUID?
    /// Tab whose leading edge is the landing place.
    @Published private(set) var insertBeforeID: UUID?
    /// Tab whose trailing edge is the landing place.
    @Published private(set) var insertAfterID: UUID?
    /// Landing place is the end of the regular tab strip.
    @Published private(set) var insertAtEnd = false

    fileprivate let markers = NSHashTable<BrowserPageTabDragMarkerView>.weakObjects()
    /// Tab the dragged page tab will move to on release. Nil with `pendingAtEnd` means the end of the strip.
    private var pendingBefore: UUID?
    private var pendingAtEnd = false
    private var hasPendingMove = false

    func begin(_ id: UUID) {
        draggedID = id
        hoveredGroupID = nil
        clearPendingMove()
        clearInsertion()
    }

    func cancel() {
        draggedID = nil
        hoveredGroupID = nil
        clearPendingMove()
        clearInsertion()
    }

    /// Keeps the dragged tab id after the pointer leaves the strip, so a drop back onto a tab can still mark the landing place.
    func detachFromStrip() {
        hoveredGroupID = nil
        clearPendingMove()
        clearInsertion()
    }

    private func clearPendingMove() {
        pendingBefore = nil
        pendingAtEnd = false
        hasPendingMove = false
    }

    private func clearInsertion() {
        insertBeforeID = nil
        insertAfterID = nil
        insertAtEnd = false
    }

    private func markInsertion(before target: UUID?, atEnd: Bool, from: Int, tabs: [BrowserTabItem]) {
        insertAtEnd = atEnd
        insertBeforeID = nil
        insertAfterID = nil
        pendingBefore = target
        pendingAtEnd = atEnd
        hasPendingMove = atEnd || target != nil
        guard let target, let to = tabs.firstIndex(where: { $0.id == target }) else { return }
        if let edge = TabReorderChrome.insertionEdge(from: from, to: to, insertsBeforeTarget: false) {
            if edge == .trailing {
                insertAfterID = target
            } else {
                insertBeforeID = target
            }
        }
    }

    /// Returns false when the pointer has left the tab bar and a regular drag should take over.
    func update(at point: NSPoint, in window: NSWindow, tabFrames: [UUID: CGRect]) -> Bool {
        guard let draggedID else { return true }
        if let strip = markerFrame(.strip, in: window),
           point.y < strip.minY - 28 || point.y > strip.maxY + 28 {
            clearPendingMove()
            clearInsertion()
            return false
        }

        let group = groupID(at: point, in: window)
        if hoveredGroupID != group { hoveredGroupID = group }
        guard group == nil, let draggedFrame = tabFrames[draggedID] else {
            clearPendingMove()
            clearInsertion()
            return true
        }

        let session = BrowserSessionController.shared
        guard let from = session.tabs.firstIndex(where: { $0.id == draggedID }) else { return true }
        let dragged = session.tabs[from]
        guard point.y >= draggedFrame.minY - 28, point.y <= draggedFrame.maxY + 28 else {
            clearPendingMove()
            clearInsertion()
            return true
        }

        var target: UUID?
        for (index, tab) in session.tabs.enumerated() where tab.id != draggedID {
            guard tab.isPinned == dragged.isPinned, tab.isLocal == dragged.isLocal,
                  let frame = tabFrames[tab.id] else { continue }
            if index > from, point.x > frame.midX {
                target = tab.id
            } else if index < from, point.x < frame.midX, target == nil {
                target = tab.id
            }
        }
        if let target {
            markInsertion(before: target, atEnd: false, from: from, tabs: session.tabs)
        } else if let end = markerFrame(.end, in: window),
                  point.x >= end.minX - 8,
                  !dragged.isPinned, !dragged.isLocal {
            markInsertion(before: nil, atEnd: true, from: from, tabs: session.tabs)
        } else {
            clearPendingMove()
            clearInsertion()
        }
        return true
    }

    func finish(at point: NSPoint, in window: NSWindow, tabFrames: [UUID: CGRect]) {
        guard let draggedID else { return }
        defer { cancel() }
        let session = BrowserSessionController.shared
        guard let dragged = session.tabs.first(where: { $0.id == draggedID }) else { return }

        if let group = groupID(at: point, in: window) {
            if dragged.groupID != group {
                session.addTab(draggedID, toGroup: group)
            }
            return
        }
        if let end = markerFrame(.end, in: window),
           end.insetBy(dx: FolderTabShape.defaultFlare, dy: 0).contains(point),
           dragged.isPinned || dragged.isLocal {
            session.moveTab(draggedID, before: nil)
            return
        }
        let otherSection = session.tabs.first { tab in
            tab.id != draggedID
                && (tab.isPinned != dragged.isPinned || tab.isLocal != dragged.isLocal)
                && (tabFrames[tab.id]?.insetBy(dx: FolderTabShape.defaultFlare, dy: 0).contains(point) ?? false)
        }
        if let otherSection, !(tabFrames[draggedID]?.contains(point) ?? false) {
            session.moveTab(draggedID, before: otherSection.id)
            return
        }
        if hasPendingMove {
            session.moveTab(draggedID, before: pendingAtEnd ? nil : pendingBefore)
        }
    }

    private func markerFrame(_ slot: BrowserPageTabDragSlot, in window: NSWindow) -> CGRect? {
        markers.allObjects.first { $0.slot == slot && $0.window === window }.map { $0.convert($0.bounds, to: nil) }
    }

    private func groupID(at point: NSPoint, in window: NSWindow) -> UUID? {
        for marker in markers.allObjects where marker.window === window {
            guard case .group(let id) = marker.slot else { continue }
            let frame = marker.convert(marker.bounds, to: nil).insetBy(dx: FolderTabShape.defaultFlare, dy: 0)
            if frame.contains(point) { return id }
        }
        return nil
    }
}

fileprivate enum BrowserPageTabDragSlot: Equatable {
    case strip
    case end
    case group(UUID)
}

private struct BrowserPageTabDragMarker: NSViewRepresentable {
    var slot: BrowserPageTabDragSlot

    func makeNSView(context: Context) -> BrowserPageTabDragMarkerView {
        let view = BrowserPageTabDragMarkerView()
        view.slot = slot
        BrowserPageTabDrag.shared.markers.add(view)
        return view
    }

    func updateNSView(_ view: BrowserPageTabDragMarkerView, context: Context) {
        view.slot = slot
    }

    static func dismantleNSView(_ view: BrowserPageTabDragMarkerView, coordinator: ()) {
        BrowserPageTabDrag.shared.markers.remove(view)
    }
}

fileprivate final class BrowserPageTabDragMarkerView: NSView {
    var slot: BrowserPageTabDragSlot = .strip

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct BrowserWindowFrameReader: NSViewRepresentable {
    var onChange: (CGRect) -> Void

    func makeNSView(context: Context) -> BrowserWindowFrameView {
        let view = BrowserWindowFrameView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: BrowserWindowFrameView, context: Context) {
        nsView.onChange = onChange
        nsView.reportFrame()
    }
}

private final class BrowserWindowFrameView: NSView {
    var onChange: ((CGRect) -> Void)?

    override func layout() {
        super.layout()
        reportFrame()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportFrame()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func reportFrame() {
        guard window != nil else { return }
        let frame = convert(bounds, to: nil)
        DispatchQueue.main.async { [weak self] in
            self?.onChange?(frame)
        }
    }
}

/// Places tabs left to right. Each tab overlaps the tab on its right.
/// Draw order is controlled by each child’s zIndex, so the left tab stays in front
/// even when the tab on its right is active.
struct OverlappingTabLayout: Layout {
    var overlap: CGFloat
    /// When true, the tabs share the proposed width so the row reaches both edges.
    var fillsWidth: Bool = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let height = sizes.map(\.height).max() ?? 0
        var width = sizes.reduce(CGFloat.zero) { $0 + $1.width }
        if sizes.count > 1 {
            width -= overlap * CGFloat(sizes.count - 1)
        }
        let ideal = max(0, width)
        if fillsWidth, let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            return CGSize(width: proposed, height: height)
        }
        // A horizontal scroll view asks with no width. Any other parent gets a width that fits the window.
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            return CGSize(width: min(ideal, proposed), height: height)
        }
        return CGSize(width: ideal, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let widths = fittedWidths(sizes.map(\.width), in: bounds.width)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            let size = sizes[index]
            let width = widths[index]
            subview.place(
                at: CGPoint(x: x, y: bounds.maxY),
                anchor: .bottomLeading,
                proposal: ProposedViewSize(width: width, height: size.height)
            )
            x += width - overlap
        }
    }

    private func fittedWidths(_ sizes: [CGFloat], in available: CGFloat) -> [CGFloat] {
        guard fillsWidth, !sizes.isEmpty, available > 0 else { return sizes }
        let gaps = overlap * CGFloat(max(sizes.count - 1, 0))
        let current = sizes.reduce(0, +)
        let target = available + gaps
        guard current > 0 else { return sizes }
        let scale = target / current
        return sizes.map { max(24, $0 * scale) }
    }
}

private struct TabMeasuredWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Eases a tab's width so the trailing edge of the row moves smoothly.
struct TabWidthEase: ViewModifier {
    var collapsed: Bool
    var animateFromZero: Bool
    @State private var displayedWidth: CGFloat?
    @State private var measuredWidth: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .frame(width: displayedWidth, alignment: .leading)
            .clipped()
            .background(alignment: .topLeading) {
                // Measure the tab's natural width without letting the eased frame shrink the reading.
                content
                    .fixedSize(horizontal: true, vertical: false)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: TabMeasuredWidthKey.self, value: geo.size.width)
                        }
                    )
            }
            .onPreferenceChange(TabMeasuredWidthKey.self) { width in
                guard width > 1 else { return }
                measuredWidth = width
                applyTarget(width)
            }
            .onChange(of: collapsed) { _, _ in
                applyTarget(measuredWidth)
            }
            .allowsHitTesting(!collapsed)
    }

    private func applyTarget(_ open: CGFloat) {
        let target = collapsed ? 0 : open
        guard target > 0 || collapsed else { return }
        if displayedWidth == nil {
            if animateFromZero, !collapsed {
                displayedWidth = 0
                withAnimation(.easeInOut(duration: 0.28)) {
                    displayedWidth = target
                }
            } else {
                displayedWidth = target
            }
            return
        }
        guard abs((displayedWidth ?? 0) - target) > 0.5 else { return }
        withAnimation(.easeInOut(duration: 0.28)) {
            displayedWidth = target
        }
    }
}

extension View {
    /// Eases this tab's width when it is added, closed, renamed, or otherwise resized.
    func tabWidthEase(collapsed: Bool = false, animateFromZero: Bool) -> some View {
        modifier(TabWidthEase(collapsed: collapsed, animateFromZero: animateFromZero))
    }
}

// MARK: - Folder tab outline

/// Overlapping file-folder browser tab: rounded top + flared concave bottoms on both sides
/// so neighboring tabs shingle (Safari / classic index-card style).
struct FolderTabShape: Shape {
    static let defaultFlare: CGFloat = 6
    static let defaultCornerRadius: CGFloat = 9

    var cornerRadius: CGFloat = FolderTabShape.defaultCornerRadius
    /// Horizontal width of each bottom flare that tucks under the neighbor.
    var flare: CGFloat = FolderTabShape.defaultFlare

    func path(in rect: CGRect) -> Path {
        let f = min(max(flare, 4), rect.width * 0.32)
        let bodyWidth = max(0, rect.width - 2 * f)
        let r = min(cornerRadius, rect.height / 2.4, bodyWidth / 2)
        let left = rect.minX + f
        let right = rect.maxX - f

        var path = Path()
        // Bottom-left tip → curve up into left body (concave flare).
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: left, y: rect.minY + r),
            control1: CGPoint(x: rect.minX + f * 0.12, y: rect.maxY),
            control2: CGPoint(x: left, y: rect.maxY - f * 0.42)
        )
        // Rounded top-left.
        path.addQuadCurve(
            to: CGPoint(x: left + r, y: rect.minY),
            control: CGPoint(x: left, y: rect.minY)
        )
        // Top edge.
        path.addLine(to: CGPoint(x: right - r, y: rect.minY))
        // Rounded top-right.
        path.addQuadCurve(
            to: CGPoint(x: right, y: rect.minY + r),
            control: CGPoint(x: right, y: rect.minY)
        )
        // Curve down into bottom-right tip (mirror of left flare).
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control1: CGPoint(x: right, y: rect.maxY - f * 0.42),
            control2: CGPoint(x: rect.maxX - f * 0.12, y: rect.maxY)
        )
        path.closeSubpath()
        return path
    }

    /// Same folder outline, without the bottom edge that joins the two flares.
    func openOutline(in rect: CGRect) -> Path {
        let f = min(max(flare, 4), rect.width * 0.32)
        let bodyWidth = max(0, rect.width - 2 * f)
        let r = min(cornerRadius, rect.height / 2.4, bodyWidth / 2)
        let left = rect.minX + f
        let right = rect.maxX - f

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: left, y: rect.minY + r),
            control1: CGPoint(x: rect.minX + f * 0.12, y: rect.maxY),
            control2: CGPoint(x: left, y: rect.maxY - f * 0.42)
        )
        path.addQuadCurve(
            to: CGPoint(x: left + r, y: rect.minY),
            control: CGPoint(x: left, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: right - r, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: right, y: rect.minY + r),
            control: CGPoint(x: right, y: rect.minY)
        )
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control1: CGPoint(x: right, y: rect.maxY - f * 0.42),
            control2: CGPoint(x: rect.maxX - f * 0.12, y: rect.maxY)
        )
        return path
    }
}

/// Open folder-tab outline used by the blue and green Browser tabs.
struct FolderTabOutline: Shape {
    func path(in rect: CGRect) -> Path {
        FolderTabShape().openOutline(in: rect)
    }
}

/// Shared hover fill and insertion line for tabs that can be dragged to a new order.
@MainActor
enum TabReorderChrome {
    static func darkChrome(_ appearance: AppearanceSettings) -> Bool {
        appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
    }

    /// Same light fill as an active DagoDocs / DagoDigits tab.
    static func hoverFill(darkChrome: Bool) -> Color {
        Color.white.opacity(darkChrome ? 0.2 / 3 : 0.62 / 3)
    }

    /// Where a dragged tab lands on `target`. Workspace tabs and favorites insert
    /// before the target. Browser page tabs and the right-rail tabs land after the
    /// target when moving right, and before it when moving left.
    static func insertionEdge(from: Int, to: Int, insertsBeforeTarget: Bool) -> TabReorderWhiteLine.Edge? {
        guard from != to else { return nil }
        if insertsBeforeTarget { return .leading }
        return from < to ? .trailing : .leading
    }
}

/// White vertical line at the slot where a dragged tab will land.
struct TabReorderWhiteLine: View {
    enum Edge { case leading, trailing }
    var edge: Edge

    var body: some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: 3)
            .padding(.vertical, 3)
            .shadow(color: Color.black.opacity(0.55), radius: 1)
            .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: edge == .leading ? .leading : .trailing
            )
            .offset(x: edge == .leading ? 1 : -1)
            .allowsHitTesting(false)
    }
}

/// Colored pushpin that sits on the upper part of a pinned Browser tab.
private struct BrowserPinnedPushpin: View {
    var colorIndex: Int
    var size: CGFloat
    /// Parent offset that places the needle. The reader sees the pin before that offset.
    var placementOffsetX: CGFloat
    var flyIn: Bool
    var onLanded: () -> Void
    /// Latest resting leading edge reported by the pin, in screen coordinates.
    @State private var latestScreenX: CGFloat?
    /// Screen X captured when the flight starts. Later reports are ignored so the pin can move.
    @State private var restingScreenX: CGFloat?
    @State private var flightStart: Date?
    @State private var flightFinished = false

    private static let imageNames = [
        "BrowserPushpinBlue",
        "BrowserPushpinGreen",
        "BrowserPushpinRed",
        "BrowserPushpinOrange",
        "BrowserPushpinYellow"
    ]

    private static let flightDuration: TimeInterval = 0.9

    var body: some View {
        let name = Self.imageNames[abs(colorIndex) % Self.imageNames.count]
        // Drive the ease from the clock so the tab-strip animation cannot cancel the flight.
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: flightStart == nil || flightFinished)) { timeline in
            Image(name)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .background(
                    PinRestingEdgeReader { screenX in
                        noteRestingEdge(screenX)
                    }
                )
                .offset(x: displayedOffset(at: timeline.date))
                .opacity(pinOpacity)
                .transaction { transaction in
                    // The offset is already eased. A parent animation would lag or cancel it.
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
        }
        .onAppear {
            guard !flyIn else { return }
            flightFinished = true
        }
        .onChange(of: flyIn) { _, isFlying in
            guard !isFlying else { return }
            flightFinished = true
            flightStart = nil
        }
        .accessibilityHidden(true)
    }

    /// Hide the pin until its left-edge start is known, so it does not flash on the tab first.
    private var pinOpacity: Double {
        if flyIn && !flightFinished && flightStart == nil { return 0 }
        return 1
    }

    /// Offset drawn this frame. Uses the clock, not the timeline date, so a paused
    /// timeline cannot treat the flight as already finished.
    private func displayedOffset(at date: Date) -> CGFloat {
        _ = date
        guard flyIn, !flightFinished, let flightStart, let restingScreenX else { return 0 }
        let startOffset = Self.offsetFromScreenLeft(restingScreenX: restingScreenX)
        let elapsed = Date().timeIntervalSince(flightStart)
        if elapsed >= Self.flightDuration { return 0 }
        let progress = max(0, elapsed / Self.flightDuration)
        // Ease-out: leaves the left edge quickly, then settles onto the tab.
        let eased = 1 - pow(1 - progress, 3)
        return startOffset * (1 - eased)
    }

    /// First appearance after pinning: start at the left side of the screen and ease into place.
    /// Pins that are already placed stay put and do not replay this flight.
    private func noteRestingEdge(_ screenX: CGFloat) {
        guard flyIn, !flightFinished, flightStart == nil else { return }
        // The first layout pass can report the window origin before the pin is placed.
        // Wait until two readings agree so the flight uses the tab, not that early origin.
        if let latestScreenX, abs(latestScreenX - screenX) < 0.5 {
            beginFlight(restingScreenX: screenX)
            return
        }
        latestScreenX = screenX
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard flyIn, !flightFinished, flightStart == nil, let latestScreenX else { return }
            beginFlight(restingScreenX: latestScreenX)
        }
    }

    private func beginFlight(restingScreenX: CGFloat) {
        guard flyIn, !flightFinished, flightStart == nil else { return }
        // The reader measures the pin before the parent placement offset is applied.
        let placedScreenX = restingScreenX + placementOffsetX
        self.restingScreenX = placedScreenX
        flightStart = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.flightDuration + 0.05) {
            guard !flightFinished else { return }
            flightFinished = true
            flightStart = nil
            onLanded()
        }
    }

    /// Distance from the pin's resting leading edge back to the left side of the screen.
    private static func offsetFromScreenLeft(restingScreenX: CGFloat) -> CGFloat {
        let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible)
        let screen = window?.screen ?? NSScreen.main
        let screenLeft = screen?.frame.minX ?? 0
        let windowLeft = window?.frame.minX ?? 0
        // Start on the left edge of the screen, or the window if the window is inset.
        let startScreenX = max(screenLeft, windowLeft) + 2
        return startScreenX - restingScreenX
    }
}

/// Reports the pin image's resting leading edge in screen coordinates.
private struct PinRestingEdgeReader: NSViewRepresentable {
    var onScreenX: (CGFloat) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onScreenX = onScreenX
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {
        view.onScreenX = onScreenX
        view.reportIfReady()
    }

    final class ReaderView: NSView {
        var onScreenX: ((CGFloat) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportIfReady()
        }

        override func layout() {
            super.layout()
            reportIfReady()
        }

        func reportIfReady() {
            guard let window, bounds.width > 1 else { return }
            let inWindow = convert(bounds, to: nil)
            let onScreen = window.convertToScreen(inWindow)
            let screenX = onScreen.minX
            DispatchQueue.main.async { [weak self] in
                self?.onScreenX?(screenX)
            }
        }
    }
}

/// Shadow under the right flare so a tab reads as sitting over the tab on its right.
private struct FolderTabRightShadow: View {
    var body: some View {
        FolderTabShape()
            .fill(Color.black.opacity(0.78))
            .blur(radius: 3.6)
            .offset(x: 3.5, y: 1.5)
            .mask {
                HStack(spacing: 0) {
                    Color.clear
                    Rectangle()
                        .frame(width: 20)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Adds the right-side overlap shadow used by every folder tab.
    func folderTabRightShadow() -> some View {
        background(alignment: .trailing) {
            FolderTabRightShadow()
        }
    }
}

// MARK: - Session / tabs

struct BrowserTabGroup: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var colorIndex: Int
    var isCollapsed: Bool

    init(
        id: UUID = UUID(),
        name: String = "Tab Group",
        colorIndex: Int = 0,
        isCollapsed: Bool = false
    ) {
        self.id = id
        self.name = name
        self.colorIndex = colorIndex
        self.isCollapsed = isCollapsed
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, colorIndex, isCollapsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Tab Group"
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        isCollapsed = try c.decodeIfPresent(Bool.self, forKey: .isCollapsed) ?? false
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Tab Group" : trimmed
    }

    static func color(_ index: Int) -> Color {
        let palette: [Color] = [
            Color(red: 0.20, green: 0.48, blue: 0.96),
            Color(red: 0.55, green: 0.32, blue: 0.90),
            Color(red: 0.10, green: 0.62, blue: 0.72),
            Color(red: 0.22, green: 0.62, blue: 0.32),
            Color(red: 0.90, green: 0.62, blue: 0.12),
            Color(red: 0.90, green: 0.38, blue: 0.16),
            Color(red: 0.86, green: 0.24, blue: 0.38),
            Color(red: 0.42, green: 0.46, blue: 0.54)
        ]
        let safe = abs(index) % palette.count
        return palette[safe]
    }
}

struct BrowserTabItem: Identifiable, Codable, Hashable {
    var id: UUID
    var urlString: String
    var title: String
    /// Pinned tabs stay on the left of the tab bar.
    var isPinned: Bool
    /// Opened from a locally saved website folder — green icon and green outline.
    var isLocal: Bool
    /// Tab group this page belongs to, if any.
    var groupID: UUID?
    /// Saved website this tab was opened from, if any.
    var savedWebsiteID: UUID?
    /// Pushpin color while this tab stays pinned: blue, green, red, orange, or yellow.
    var pinColorIndex: Int?

    init(
        id: UUID = UUID(),
        urlString: String,
        title: String = "New Tab",
        isPinned: Bool = false,
        isLocal: Bool = false,
        groupID: UUID? = nil,
        savedWebsiteID: UUID? = nil,
        pinColorIndex: Int? = nil
    ) {
        self.id = id
        self.urlString = urlString
        self.title = title
        self.isPinned = isPinned
        self.isLocal = isLocal
        self.groupID = groupID
        self.savedWebsiteID = savedWebsiteID
        self.pinColorIndex = pinColorIndex
    }

    private enum CodingKeys: String, CodingKey {
        case id, urlString, title, isPinned, isLocal, groupID, savedWebsiteID, pinColorIndex
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        urlString = try c.decode(String.self, forKey: .urlString)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "New Tab"
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        isLocal = try c.decodeIfPresent(Bool.self, forKey: .isLocal) ?? false
        groupID = try c.decodeIfPresent(UUID.self, forKey: .groupID)
        savedWebsiteID = try c.decodeIfPresent(UUID.self, forKey: .savedWebsiteID)
        pinColorIndex = try c.decodeIfPresent(Int.self, forKey: .pinColorIndex)
    }

    static let pinColorCount = 5

    static func randomPinColorIndex() -> Int {
        Int.random(in: 0..<pinColorCount)
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != "New Tab" { return trimmed }
        if urlString == BrowserSessionController.blankURL || urlString.isEmpty {
            return "New Tab"
        }
        if let url = URL(string: urlString) {
            if url.isFileURL {
                let name = url.deletingLastPathComponent().lastPathComponent
                if !name.isEmpty, name != "/" { return name }
            }
            if let host = url.host, !host.isEmpty { return host }
        }
        return "New Tab"
    }
}

@MainActor
final class BrowserSessionController: ObservableObject {
    static let shared = BrowserSessionController()

    /// Safe for default arguments / nonisolated helpers.
    nonisolated static let homeURL = "https://www.duckduckgo.com"
    nonisolated static let blankURL = "about:blank"

    @Published var tabs: [BrowserTabItem]
    @Published var tabGroups: [BrowserTabGroup]
    @Published var selectedTabID: UUID
    /// Tabs that have been shown. Other saved tabs stay in the tab bar and load when selected.
    @Published private(set) var loadedTabIDs: Set<UUID> = []
    /// Bumped to recreate WKWebViews (clears back/forward lists).
    @Published private(set) var webViewEpoch: Int = 0
    /// Tabs whose pushpin should fly in because the tab was just pinned.
    @Published private(set) var pendingPinFlyIDs: Set<UUID> = []
    private var persistScheduled = false

    private var bridges: [UUID: BrowserBridge] = [:]

    private enum Keys {
        static let tabs = "dagomail.browser.tabs"
        static let tabGroups = "dagomail.browser.tabGroups"
        static let selected = "dagomail.browser.selectedTab"
        /// Migrates the old single-URL AppStorage key.
        static let legacyURL = "dagomail.browser.url"
    }

    private init() {
        let defaults = UserDefaults.standard
        let loadedTabs: [BrowserTabItem]
        if let data = defaults.data(forKey: Keys.tabs),
           let decoded = try? JSONDecoder().decode([BrowserTabItem].self, from: data),
           !decoded.isEmpty {
            loadedTabs = Self.orderedWithPinnedFirst(decoded)
        } else {
            let start = defaults.string(forKey: Keys.legacyURL) ?? Self.homeURL
            loadedTabs = [BrowserTabItem(urlString: start)]
        }

        let loadedGroups: [BrowserTabGroup]
        if let data = defaults.data(forKey: Keys.tabGroups),
           let decoded = try? JSONDecoder().decode([BrowserTabGroup].self, from: data) {
            loadedGroups = decoded
        } else {
            loadedGroups = []
        }
        let knownGroupIDs = Set(loadedGroups.map(\.id))
        var restoredTabs = loadedTabs
        for index in restoredTabs.indices {
            if let groupID = restoredTabs[index].groupID, !knownGroupIDs.contains(groupID) {
                restoredTabs[index].groupID = nil
            }
        }

        let selected: UUID
        if let raw = defaults.string(forKey: Keys.selected),
           let id = UUID(uuidString: raw),
           restoredTabs.contains(where: { $0.id == id }) {
            selected = id
        } else {
            selected = restoredTabs[0].id
        }

        tabs = Self.orderedTabs(restoredTabs)
        tabGroups = loadedGroups
        selectedTabID = selected
        loadedTabIDs = [selected]
        assignMissingPinColors()
        pruneEmptyTabGroups()

        for tab in tabs {
            _ = bridge(for: tab.id)
        }
    }

    var activeTab: BrowserTabItem? {
        tabs.first { $0.id == selectedTabID }
    }

    func bridge(for id: UUID) -> BrowserBridge {
        if let existing = bridges[id] { return existing }
        let created = BrowserBridge()
        created.onStateChange = { [weak self] bridge in
            self?.applyBridgeState(bridge, tabID: id)
        }
        bridges[id] = created
        return created
    }

    func allBridges() -> [BrowserBridge] {
        Array(bridges.values)
    }

    private func applyBridgeState(_ bridge: BrowserBridge, tabID: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var tab = tabs[index]
        if let url = bridge.pageURL?.absoluteString, !url.isEmpty {
            tab.urlString = url
        }
        let title = bridge.pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            tab.title = title
        }
        if tabs[index] != tab {
            tabs[index] = tab
            schedulePersist()
        }
    }

    func selectTab(_ id: UUID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        loadedTabIDs.insert(id)
        guard selectedTabID != id else { return }
        selectedTabID = id
        // Selection only needs the id. Rewriting every tab on each click stalled the tab bar.
        UserDefaults.standard.set(id.uuidString, forKey: Keys.selected)
    }

    /// Load the other page tabs one at a time after the selected page, so opening a tab can show a page that is already there.
    func preloadRemainingTabs() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        await waitForTabToSettle(selectedTabID)
        while !Task.isCancelled {
            guard let next = tabs.first(where: { !loadedTabIDs.contains($0.id) })?.id else { return }
            loadedTabIDs.insert(next)
            await waitForTabToSettle(next)
        }
    }

    private func waitForTabToSettle(_ id: UUID) async {
        let bridge = bridge(for: id)
        var waited = 0
        // The web view is created on the next update.
        while bridge.webView == nil && waited < 15 && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 80_000_000)
            waited += 1
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
        waited = 0
        while bridge.isLoading && waited < 25 && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 80_000_000)
            waited += 1
        }
    }

    /// Opens a new tab on the homepage (DuckDuckGo) after the current right-most tab.
    func addHomeTab(select: Bool = true) {
        addTab(urlString: Self.homeURL, title: "Home", select: select)
    }

    /// Legacy name — new tabs open the homepage.
    func addBlankTab(select: Bool = true) {
        addHomeTab(select: select)
    }

    /// Inserts a normal tab before the local (right-side) block; local tabs append on the right.
    func addTab(
        urlString: String = BrowserSessionController.homeURL,
        title: String = "New Tab",
        select: Bool = true,
        isLocal: Bool = false
    ) {
        let tab = BrowserTabItem(
            urlString: urlString,
            title: title,
            isPinned: false,
            isLocal: isLocal
        )
        if isLocal {
            tabs.append(tab)
        } else if let localStart = tabs.firstIndex(where: \.isLocal) {
            tabs.insert(tab, at: localStart)
        } else {
            tabs.append(tab)
        }
        tabs = Self.orderedTabs(tabs)
        _ = bridge(for: tab.id)
        if select {
            loadedTabIDs.insert(tab.id)
            selectedTabID = tab.id
        }
        persist()
    }

    /// Opens `url` in a new page tab, selects it, and loads immediately when a bridge exists.
    func openURLInNewTab(_ url: URL, select: Bool = true) {
        let resolved = Self.resolveURL(from: url.absoluteString)
        let hostTitle = resolved.host ?? "New Tab"
        addTab(urlString: resolved.absoluteString, title: hostTitle, select: select, isLocal: false)
        if select, let id = tabs.last(where: { !$0.isLocal })?.id {
            bridge(for: id).load(resolved)
        }
    }

    /// Opens a locally saved page in a new tab on the right side with green local chrome.
    func openLocalSavedPage(
        title: String,
        fileURL: URL,
        readAccessURL: URL,
        savedWebsiteID: UUID? = nil,
        select: Bool = true
    ) {
        let tab = BrowserTabItem(
            urlString: fileURL.absoluteString,
            title: title,
            isPinned: false,
            isLocal: true,
            savedWebsiteID: savedWebsiteID
        )
        tabs.append(tab)
        tabs = Self.orderedTabs(tabs)
        let bridge = bridge(for: tab.id)
        if select {
            loadedTabIDs.insert(tab.id)
            selectedTabID = tab.id
        }
        persist()
        bridge.loadLocalFile(fileURL, allowingReadAccessTo: readAccessURL)
    }

    /// Inserts an unpinned copy after the source (or just after the pinned block if the source is pinned).
    func duplicateTab(_ id: UUID, select: Bool = true) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let source = tabs[index]
        let copy = BrowserTabItem(
            urlString: source.urlString,
            title: source.title,
            isPinned: false,
            isLocal: source.isLocal,
            groupID: source.isPinned ? nil : source.groupID,
            savedWebsiteID: source.savedWebsiteID
        )
        let insertAt: Int
        if source.isPinned {
            insertAt = tabs.lastIndex(where: \.isPinned).map { $0 + 1 } ?? tabs.count
        } else {
            insertAt = index + 1
        }
        tabs.insert(copy, at: insertAt)
        tabs = Self.orderedTabs(tabs)
        _ = bridge(for: copy.id)
        if select {
            loadedTabIDs.insert(copy.id)
            selectedTabID = copy.id
        }
        persist()
    }

    /// Pins or unpins a tab and keeps pinned on the left (local tabs stay on the right).
    func setTabPinned(_ id: UUID, pinned: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        var tab = tabs[index]
        guard tab.isPinned != pinned else { return }
        // Local saved-page tabs stay on the right — pinning clears local chrome.
        if pinned {
            tab.isLocal = false
        }
        tabs.remove(at: index)
        tab.isPinned = pinned
        // A group stays on one side of the tab bar, so pinning or unpinning leaves the group.
        tab.groupID = nil
        if pinned {
            if tab.pinColorIndex == nil {
                tab.pinColorIndex = BrowserTabItem.randomPinColorIndex()
            }
            pendingPinFlyIDs.insert(id)
        } else {
            tab.pinColorIndex = nil
            pendingPinFlyIDs.remove(id)
        }
        tabs.insert(tab, at: 0)
        tabs = Self.orderedTabs(tabs)
        pruneEmptyTabGroups()
        persist()
    }

    func finishPinFly(_ id: UUID) {
        pendingPinFlyIDs.remove(id)
    }

    /// Older pinned tabs had no saved pin color. Give each one a color and keep it.
    private func assignMissingPinColors() {
        var changed = false
        for index in tabs.indices where tabs[index].isPinned && tabs[index].pinColorIndex == nil {
            tabs[index].pinColorIndex = BrowserTabItem.randomPinColorIndex()
            changed = true
        }
        if changed { persist() }
    }

    /// Moves `id` into the place of `targetID` (or to the end when `targetID` is nil).
    /// Moving right lands after the target, and moving left lands before it.
    /// Dropping onto a neighbor adopts that pin/local group (Chrome-like).
    func moveTab(_ id: UUID, before targetID: UUID?) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        if let targetID, targetID == id { return }
        let originalTarget = targetID.flatMap { target in tabs.firstIndex(where: { $0.id == target }) }

        var tab = tabs.remove(at: from)
        if let targetID, let target = tabs.first(where: { $0.id == targetID }) {
            let wasPinned = tab.isPinned
            tab.isPinned = target.isPinned
            tab.isLocal = target.isLocal
            if tab.isLocal {
                tab.isPinned = false
                tab.pinColorIndex = nil
                pendingPinFlyIDs.remove(tab.id)
            }
            if tab.isPinned, !wasPinned {
                if tab.pinColorIndex == nil {
                    tab.pinColorIndex = BrowserTabItem.randomPinColorIndex()
                }
                pendingPinFlyIDs.insert(tab.id)
            } else if !tab.isPinned {
                tab.pinColorIndex = nil
                pendingPinFlyIDs.remove(tab.id)
            }
            // Dropping onto a tab joins that tab's group, or leaves the group when the target has none.
            tab.groupID = target.groupID
        } else {
            // Trailing drop (Create New Tab chip) → end of normal (non-local) strip.
            tab.isPinned = false
            tab.pinColorIndex = nil
            pendingPinFlyIDs.remove(tab.id)
            tab.isLocal = false
            tab.groupID = nil
        }

        let insertAt: Int
        if let originalTarget {
            insertAt = originalTarget
        } else if let localStart = tabs.firstIndex(where: \.isLocal) {
            insertAt = localStart
        } else {
            insertAt = tabs.count
        }
        tabs.insert(tab, at: min(insertAt, tabs.count))
        tabs = Self.orderedTabs(tabs)
        if let groupID = tab.groupID, let groupIndex = tabGroups.firstIndex(where: { $0.id == groupID }) {
            tabGroups[groupIndex].isCollapsed = false
        }
        pruneEmptyTabGroups()
        persist()
    }

    /// Closes every tab opened from a saved website that was removed.
    func closeTabs(forSavedWebsite record: SavedWebsiteRecord, location: URL?) {
        let locationPath = location?.standardizedFileURL.path
        let matches = tabs.filter { tab in
            if let savedID = tab.savedWebsiteID { return savedID == record.id }
            guard tab.isLocal, let url = URL(string: tab.urlString) else { return false }
            if url.isFileURL, let locationPath {
                let path = url.standardizedFileURL.path
                return path == locationPath || path.hasPrefix(locationPath + "/")
            }
            return !url.isFileURL && tab.urlString == record.urlString
        }
        guard !matches.isEmpty else { return }
        if matches.count == tabs.count {
            addHomeTab(select: true)
        }
        for tab in matches {
            closeTab(tab.id)
        }
    }

    func closeTab(_ id: UUID) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        bridges[id]?.disposeWebView()
        bridges[id] = nil
        loadedTabIDs.remove(id)
        if selectedTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            selectedTabID = tabs[nextIndex].id
            loadedTabIDs.insert(selectedTabID)
        }
        pruneEmptyTabGroups()
        persist()
    }

    func tabGroup(_ id: UUID) -> BrowserTabGroup? {
        tabGroups.first { $0.id == id }
    }

    /// Puts `id` in a new tab group and returns that group's id.
    @discardableResult
    func createTabGroup(containing id: UUID) -> UUID? {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let nextNumber = tabGroups.count + 1
        let name = nextNumber == 1 ? "Tab Group" : "Tab Group \(nextNumber)"
        let group = BrowserTabGroup(name: name, colorIndex: tabGroups.count)
        tabGroups.append(group)
        tabs[index].groupID = group.id
        pruneEmptyTabGroups()
        tabs = Self.orderedTabs(tabs)
        persist()
        return group.id
    }

    func addTab(_ id: UUID, toGroup groupID: UUID) {
        guard tabGroups.contains(where: { $0.id == groupID }),
              let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let members = tabs.filter { $0.groupID == groupID && $0.id != id }
        var tab = tabs[index]
        if let sample = members.first {
            guard sample.isLocal == tab.isLocal, sample.isPinned == tab.isPinned else { return }
        }
        tabs.remove(at: index)
        tab.groupID = groupID
        if let last = tabs.lastIndex(where: { $0.groupID == groupID }) {
            tabs.insert(tab, at: last + 1)
        } else if let localStart = tabs.firstIndex(where: \.isLocal), !tab.isLocal {
            tabs.insert(tab, at: localStart)
        } else {
            tabs.append(tab)
        }
        tabs = Self.orderedTabs(tabs)
        if let groupIndex = tabGroups.firstIndex(where: { $0.id == groupID }) {
            tabGroups[groupIndex].isCollapsed = false
        }
        pruneEmptyTabGroups()
        persist()
    }

    func removeTabFromGroup(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].groupID = nil
        pruneEmptyTabGroups()
        tabs = Self.orderedTabs(tabs)
        persist()
    }

    func ungroupTabGroup(_ id: UUID) {
        for index in tabs.indices where tabs[index].groupID == id {
            tabs[index].groupID = nil
        }
        tabGroups.removeAll { $0.id == id }
        tabs = Self.orderedTabs(tabs)
        persist()
    }

    func renameTabGroup(_ id: UUID, name: String) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tabGroups[index].name = trimmed.isEmpty ? "Tab Group" : trimmed
        persist()
    }

    func setTabGroupCollapsed(_ id: UUID, collapsed: Bool) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        guard tabGroups[index].isCollapsed != collapsed else { return }
        tabGroups[index].isCollapsed = collapsed
        persist()
    }

    private func pruneEmptyTabGroups() {
        let used = Set(tabs.compactMap(\.groupID))
        let kept = tabGroups.filter { used.contains($0.id) }
        if kept.count != tabGroups.count {
            tabGroups = kept
        }
    }

    /// Pinned (left) → normal → local saved pages (right).
    private static func orderedTabs(_ tabs: [BrowserTabItem]) -> [BrowserTabItem] {
        let pinned = tabs.filter { $0.isPinned && !$0.isLocal }
        let normal = tabs.filter { !$0.isPinned && !$0.isLocal }
        let local = tabs.filter(\.isLocal).map { tab -> BrowserTabItem in
            var copy = tab
            copy.isPinned = false
            copy.pinColorIndex = nil
            return copy
        }
        return clusterGroupedTabs(pinned) + clusterGroupedTabs(normal) + clusterGroupedTabs(local)
    }

    /// Keeps tabs that share a group next to each other, at the first tab of that group.
    private static func clusterGroupedTabs(_ tabs: [BrowserTabItem]) -> [BrowserTabItem] {
        var result: [BrowserTabItem] = []
        var emitted = Set<UUID>()
        for tab in tabs {
            if let groupID = tab.groupID {
                if emitted.contains(groupID) { continue }
                emitted.insert(groupID)
                result.append(contentsOf: tabs.filter { $0.groupID == groupID })
            } else {
                result.append(tab)
            }
        }
        return result
    }

    /// Backward-compatible name used by init migration.
    private static func orderedWithPinnedFirst(_ tabs: [BrowserTabItem]) -> [BrowserTabItem] {
        orderedTabs(tabs)
    }

    func updateActiveTab(url: String?, title: String?) {
        guard let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        var tab = tabs[index]
        if let url, !url.isEmpty {
            tab.urlString = url
        }
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                tab.title = trimmed
            }
        }
        tabs[index] = tab
        persist()
    }

    /// Keeps open tabs at their current pages but wipes Back/Forward by recreating web views.
    func clearNavigationHistory() {
        for index in tabs.indices {
            let id = tabs[index].id
            if let url = bridges[id]?.pageURL?.absoluteString, !url.isEmpty {
                tabs[index].urlString = url
            }
            if let title = bridges[id]?.pageTitle {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    tabs[index].title = trimmed
                }
            }
        }
        for bridge in bridges.values {
            bridge.disposeWebView()
        }
        bridges.removeAll()
        webViewEpoch += 1
        for tab in tabs {
            _ = bridge(for: tab.id)
        }
        persist()
    }

    nonisolated static func resolveURL(from input: String) -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme != nil, url.host != nil {
            return url
        }
        if trimmed.contains(".") && !trimmed.contains(" "),
           let url = URL(string: "https://\(trimmed)") {
            return url
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "duckduckgo.com"
        components.path = "/"
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        if let url = components.url {
            return url
        }
        return URL(string: homeURL) ?? URL(string: "https://duckduckgo.com/") ?? URL(fileURLWithPath: "/")
    }

    private func schedulePersist() {
        guard !persistScheduled else { return }
        persistScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.persistScheduled = false
            self?.persist()
        }
    }

    private func persist() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(tabs) {
            defaults.set(data, forKey: Keys.tabs)
        }
        if let data = try? JSONEncoder().encode(tabGroups) {
            defaults.set(data, forKey: Keys.tabGroups)
        }
        defaults.set(selectedTabID.uuidString, forKey: Keys.selected)
        if let active = activeTab {
            defaults.set(active.urlString, forKey: Keys.legacyURL)
        }
    }
}

/// Applies `.draggable` only when a URL is available (avoids dragging empty addresses).
private struct OptionalURLDragModifier: ViewModifier {
    let url: URL?

    func body(content: Content) -> some View {
        if let url {
            content.draggable(url)
        } else {
            content
        }
    }
}

/// Site favicon (or globe fallback) drawn as a rounded square, like a macOS app icon.
private struct BrowserTabFaviconView: View {
    @ObservedObject var bridge: BrowserBridge
    let fallbackColor: Color
    var size: CGFloat = 24

    /// Continuous corner radius used by macOS app icons, about 22% of the side.
    private var cornerRadius: CGFloat { size * 0.22 }

    private var iconShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            // Keep the white tile only when the favicon itself has no transparent pixels.
            // A transparent favicon shows the tab through those pixels.
            if showsWhiteTile {
                iconShape.fill(Color.white)
            }
            if let image = bridge.favicon {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: size * 0.58, weight: .semibold))
                    .foregroundStyle(fallbackColor)
            }
        }
        .frame(width: size, height: size)
        .clipShape(iconShape)
        .accessibilityHidden(true)
    }

    /// Globe fallback keeps the tile. A loaded favicon keeps it only when every pixel is opaque.
    private var showsWhiteTile: Bool {
        guard bridge.favicon != nil else { return true }
        return !bridge.faviconHasTransparentPixels
    }
}

/// True when an image has any pixel that is not fully opaque.
enum BrowserFaviconTransparency {
    static func hasTransparentPixels(_ image: NSImage) -> Bool {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return bitmapHasTransparentPixels(image)
        }
        switch cgImage.alphaInfo {
        case .none, .noneSkipLast, .noneSkipFirst:
            return false
        default:
            break
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return false }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return bitmapHasTransparentPixels(image) }
        for index in stride(from: 3, to: pixels.count, by: 4) {
            if pixels[index] < 255 {
                return true
            }
        }
        return false
    }

    private static func bitmapHasTransparentPixels(_ image: NSImage) -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              rep.hasAlpha else {
            return false
        }
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent < 0.999 {
                    return true
                }
            }
        }
        return false
    }
}

@MainActor
final class BrowserBridge: ObservableObject {
    /// Strong retain so the page survives leaving the Browser workspace (ContentView tears down BrowserView).
    /// Fully private — callers use `webView` / `attachWebView(_:)` so the setter is never accessed externally.
    private var storedWebView: WKWebView?
    var webView: WKWebView? { storedWebView }
    var onStateChange: ((BrowserBridge) -> Void)?

    @Published var pageURL: URL?
    @Published var pageTitle: String = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var isSecure = false
    @Published var favicon: NSImage? {
        didSet {
            faviconHasTransparentPixels = favicon.map(BrowserFaviconTransparency.hasTransparentPixels) ?? false
        }
    }
    /// True when the current favicon image has transparent pixels.
    @Published private(set) var faviconHasTransparentPixels = false

    private var faviconHostKey: String?
    private var faviconGeneration = 0
    private var navigationRefreshScheduled = false

    /// Queued until `attachWebView` when Open page races ahead of NSView creation.
    private var pendingLocalLoad: (fileURL: URL, readAccessURL: URL)?

    /// Attach / replace the retained WKWebView (NSViewRepresentable uses this).
    func attachWebView(_ webView: WKWebView?) {
        storedWebView = webView
        guard let webView, let pending = pendingLocalLoad else { return }
        pendingLocalLoad = nil
        Self.applyLocalFileLoad(fileURL: pending.fileURL, readAccessURL: pending.readAccessURL, in: webView)
    }

    func load(_ url: URL) {
        if url.isFileURL {
            let access = url.deletingLastPathComponent()
            loadLocalFile(url, allowingReadAccessTo: access)
            return
        }
        pendingLocalLoad = nil
        storedWebView?.load(URLRequest(url: url))
    }

    func loadLocalFile(_ fileURL: URL, allowingReadAccessTo readAccessURL: URL) {
        pendingLocalLoad = (fileURL, readAccessURL)
        guard let webView = storedWebView else {
            // WebView not attached yet — flushed from attachWebView / makeNSView.
            return
        }
        pendingLocalLoad = nil
        Self.applyLocalFileLoad(fileURL: fileURL, readAccessURL: readAccessURL, in: webView)
    }

    /// Loads HTML via `loadFileURL`, or `.webarchive` via the archive MIME type
    /// (`loadFileURL` leaves webarchives blank in WKWebView).
    static func applyLocalFileLoad(fileURL: URL, readAccessURL: URL, in webView: WKWebView) {
        if fileURL.pathExtension.lowercased() == "webarchive" {
            guard let data = try? Data(contentsOf: fileURL) else { return }
            webView.load(
                data,
                mimeType: "application/x-webarchive",
                characterEncodingName: "utf-8",
                baseURL: readAccessURL
            )
            return
        }
        webView.loadFileURL(fileURL, allowingReadAccessTo: readAccessURL)
    }

    func goBack() {
        storedWebView?.goBack()
    }

    func goForward() {
        storedWebView?.goForward()
    }

    func reload() {
        guard let webView = storedWebView else { return }
        // Stop when WKWebView is loading OR our chrome flag is stuck true.
        if webView.isLoading || isLoading {
            webView.stopLoading()
            if isLoading { isLoading = false }
            refreshNavigationState()
            return
        }
        webView.reload()
    }

    /// Reloads the current page even while it is loading. Uses the retained web view,
    /// including when WebViewHost has detached it.
    func reloadPage() {
        storedWebView?.reload()
    }

    /// Reloads from the origin and bypasses the cache.
    func reloadFromOrigin() {
        storedWebView?.reloadFromOrigin()
    }

    func disposeWebView() {
        storedWebView?.navigationDelegate = nil
        storedWebView?.uiDelegate = nil
        storedWebView?.stopLoading()
        storedWebView = nil
        pendingLocalLoad = nil
        pageURL = nil
        pageTitle = ""
        canGoBack = false
        canGoForward = false
        isLoading = false
        isSecure = false
        favicon = nil
        faviconHostKey = nil
        faviconGeneration += 1
    }

    func refreshNavigationState() {
        guard storedWebView != nil, !navigationRefreshScheduled else { return }
        navigationRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.navigationRefreshScheduled = false
            self?.publishNavigationState()
        }
    }

    private func publishNavigationState() {
        guard let webView = storedWebView else { return }
        let back = webView.canGoBack
        let forward = webView.canGoForward
        let loading = webView.isLoading
        let url = webView.url
        let title = webView.title ?? ""
        let secure = webView.hasOnlySecureContent
        // Only publish changed values — reduces SwiftUI churn while pages load.
        if canGoBack != back { canGoBack = back }
        if canGoForward != forward { canGoForward = forward }
        if isLoading != loading { isLoading = loading }
        if pageURL != url { pageURL = url }
        if pageTitle != title { pageTitle = title }
        if isSecure != secure { isSecure = secure }
        onStateChange?(self)
        // Opportunistic cache hit while the page is still loading.
        if let url = webView.url {
            applyCachedFaviconIfNeeded(for: url)
        }
    }

    /// Resolve and load the page favicon after navigation finishes.
    func refreshFavicon() {
        guard let webView = storedWebView else { return }
        guard let pageURL = webView.url,
              let scheme = pageURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = pageURL.host, !host.isEmpty else {
            favicon = nil
            faviconHostKey = nil
            return
        }

        let hostKey = host.lowercased()
        if let cached = BrowserFaviconCache.shared.image(forHost: hostKey) {
            favicon = cached
            faviconHostKey = hostKey
        }

        faviconGeneration += 1
        let generation = faviconGeneration
        Task { @MainActor in
            let documentIcon = await Self.documentFaviconURL(from: webView)
            let image = await BrowserFaviconCache.shared.load(
                host: hostKey,
                pageURL: pageURL,
                documentIconURL: documentIcon
            )
            guard generation == self.faviconGeneration else { return }
            self.favicon = image
            self.faviconHostKey = hostKey
        }
    }

    private func applyCachedFaviconIfNeeded(for url: URL) {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return }
        if faviconHostKey == host, favicon != nil { return }
        if let cached = BrowserFaviconCache.shared.image(forHost: host) {
            favicon = cached
            faviconHostKey = host
        } else if faviconHostKey != host {
            favicon = nil
            faviconHostKey = host
        }
    }

    private static func documentFaviconURL(from webView: WKWebView) async -> URL? {
        let script = """
        (function() {
          var nodes = Array.prototype.slice.call(
            document.querySelectorAll('link[rel*="icon"], link[rel="shortcut icon"], link[rel="apple-touch-icon"]')
          );
          if (!nodes.length) return '';
          nodes.sort(function(a, b) {
            function rank(el) {
              var rel = (el.getAttribute('rel') || '').toLowerCase();
              // Home-screen icons are usually opaque tiles. Prefer the site favicon.
              var apple = rel.indexOf('apple-touch-icon') >= 0 ? 1 : 0;
              var sizes = parseInt(el.getAttribute('sizes') || '0', 10) || 0;
              var sizeScore = sizes === 0 ? 32 : Math.abs(sizes - 64);
              return apple * 10000 + sizeScore;
            }
            return rank(a) - rank(b);
          });
          return nodes[0].href || '';
        })()
        """
        return await withCheckedContinuation { (continuation: CheckedContinuation<URL?, Never>) in
            webView.evaluateJavaScript(script) { result, _ in
                guard let href = result as? String,
                      !href.isEmpty,
                      let url = URL(string: href) else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: url)
            }
        }
    }
}

/// In-memory favicon cache keyed by hostname.
@MainActor
final class BrowserFaviconCache {
    static let shared = BrowserFaviconCache()

    private var images: [String: NSImage] = [:]
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    private init() {}

    func image(forHost host: String) -> NSImage? {
        images[host.lowercased()]
    }

    func load(host: String, pageURL: URL, documentIconURL: URL?) async -> NSImage? {
        let key = host.lowercased()
        if let cached = images[key] { return cached }
        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<NSImage?, Never> { @MainActor in
            defer { self.inFlight[key] = nil }
            var candidates: [URL] = []
            if let documentIconURL {
                candidates.append(documentIconURL)
            }
            if var components = URLComponents(url: pageURL, resolvingAgainstBaseURL: false) {
                components.path = "/favicon.ico"
                components.query = nil
                components.fragment = nil
                if let ico = components.url {
                    candidates.append(ico)
                }
            }
            // Public fallback when the site has no discoverable icon.
            if let google = URL(string: "https://www.google.com/s2/favicons?sz=64&domain=\(key)") {
                candidates.append(google)
            }

            for candidate in candidates {
                if let image = await Self.downloadImage(from: candidate) {
                    self.images[key] = image
                    return image
                }
            }
            return nil
        }
        inFlight[key] = task
        return await task.value
    }

    private static func downloadImage(from url: URL) async -> NSImage? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            guard data.count > 16, let image = NSImage(data: data), image.isValid else {
                return nil
            }
            return image
        } catch {
            return nil
        }
    }
}

private struct BrowserWebView: NSViewRepresentable {
    @ObservedObject var bridge: BrowserBridge
    let initialURL: String
    /// Hidden with AppKit `isHidden`. SwiftUI opacity on WKWebView composites every open tab.
    var isActive: Bool = true
    var onOpenInNewTab: ((URL) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(bridge: bridge, onOpenInNewTab: onOpenInNewTab)
    }

    func makeNSView(context: Context) -> WebViewHost {
        if let existing = bridge.webView {
            // Re-attach after leaving/returning to the Browser workspace — do not reload.
            existing.navigationDelegate = context.coordinator
            existing.uiDelegate = context.coordinator
            context.coordinator.observe(existing)
            if isActive {
                bridge.refreshNavigationState()
                if bridge.favicon == nil {
                    bridge.refreshFavicon()
                }
            }
            let host = WebViewHost(webView: existing)
            host.setActive(isActive)
            return host
        }

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.websiteDataStore = .default()
        DDTextHighlight.prepare(config)
        BrowserPrivacy.applyTrackingRulesSync(to: config)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.setValue(true, forKey: "drawsBackground")
        // Safari-like UA so sites that gate on browser detection keep loading.
        webView.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

        context.coordinator.observe(webView)
        bridge.attachWebView(webView)

        Task { @MainActor in
            await BrowserPrivacy.configure(webView.configuration)
        }

        // attachWebView may have flushed a pending local open; only load if still blank.
        if webView.url == nil, let url = URL(string: initialURL) {
            if url.isFileURL {
                BrowserBridge.applyLocalFileLoad(
                    fileURL: url,
                    readAccessURL: url.deletingLastPathComponent(),
                    in: webView
                )
            } else {
                webView.load(URLRequest(url: url))
            }
        }
        let host = WebViewHost(webView: webView)
        host.setActive(isActive)
        return host
    }

    func updateNSView(_ host: WebViewHost, context: Context) {
        let webView = host.webView
        if bridge.webView !== webView {
            bridge.attachWebView(webView)
        }
        host.setActive(isActive)
        context.coordinator.bridge = bridge
        context.coordinator.onOpenInNewTab = onOpenInNewTab
    }

    static func dismantleNSView(_ host: WebViewHost, coordinator: Coordinator) {
        host.setActive(false)
        // Keep the WKWebView alive on the bridge so returning to Browser does not reload.
        coordinator.invalidateObservations()
        host.webView.navigationDelegate = nil
        host.webView.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var bridge: BrowserBridge
        var onOpenInNewTab: ((URL) -> Void)?
        private var observations: [NSKeyValueObservation] = []

        init(bridge: BrowserBridge, onOpenInNewTab: ((URL) -> Void)?) {
            self.bridge = bridge
            self.onOpenInNewTab = onOpenInNewTab
        }

        func invalidateObservations() {
            observations.forEach { $0.invalidate() }
            observations = []
        }

        func observe(_ webView: WKWebView) {
            invalidateObservations()
            observations = [
                webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                },
                webView.observe(\.hasOnlySecureContent, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor in self?.bridge.refreshNavigationState() }
                }
            ]
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if navigationResponse.isForMainFrame, PDFOpening.openBrowserResponse(navigationResponse.response) {
                decisionHandler(.cancel)
                return
            }
            if !navigationResponse.canShowMIMEType {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            navigationAction: WKNavigationAction,
            didBecome download: WKDownload
        ) {
            MainActor.assumeIsolated {
                BrowserDownloadStore.shared.begin(download)
            }
        }

        func webView(
            _ webView: WKWebView,
            navigationResponse: WKNavigationResponse,
            didBecome download: WKDownload
        ) {
            MainActor.assumeIsolated {
                BrowserDownloadStore.shared.begin(download)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if bridge.isLoading { bridge.isLoading = false }
            bridge.refreshNavigationState()
            bridge.refreshFavicon()
            BrowserPageMediaStore.shared.scan(webView: webView, pageURL: webView.url)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if bridge.isLoading { bridge.isLoading = false }
            bridge.refreshNavigationState()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if bridge.isLoading { bridge.isLoading = false }
            bridge.refreshNavigationState()
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
                if let onOpenInNewTab {
                    onOpenInNewTab(url)
                } else {
                    webView.load(URLRequest(url: url))
                }
            }
            return nil
        }
    }
}

/// Font and size dropdowns for the Browser URL, Favorites, and Tabs fields.
struct BrowserFontMenuContent: View {
    @ObservedObject var appearance: AppearanceSettings

    var body: some View {
        fontMenu(
            title: "URL",
            family: $appearance.browserFontName,
            size: $appearance.browserFontSize
        )
        fontMenu(
            title: "Favorites",
            family: $appearance.browserFavoriteFontName,
            size: $appearance.browserFavoriteFontSize
        )
        fontMenu(
            title: "Tabs",
            family: $appearance.browserTabFontName,
            size: $appearance.browserTabFontSize
        )
    }

    private func fontMenu(title: String, family: Binding<String>, size: Binding<Double>) -> some View {
        Menu(title) {
            Picker("Font", selection: family) {
                ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            Picker("Size", selection: size) {
                ForEach(AppearanceSettings.browserSizes, id: \.self) { value in
                    Text("\(Int(value)) pt").tag(value)
                }
            }
        }
    }
}

/// One file the Browser saved from a page.
struct BrowserDownloadItem: Identifiable, Codable, Equatable {
    var id: UUID
    var filename: String
    var filePath: String
    var startedAt: Date
    var isFinished: Bool
    var failed: Bool
    var progress: Double

    var canOpen: Bool {
        isFinished && !failed && FileManager.default.fileExists(atPath: filePath)
    }

    var menuTitle: String {
        if failed { return "\(filename) — failed" }
        if !isFinished {
            let percent = Int((progress * 100).rounded())
            return "\(filename) — \(percent)%"
        }
        if !FileManager.default.fileExists(atPath: filePath) {
            return "\(filename) — missing"
        }
        return filename
    }
}

/// Browser downloads. The list stays newest first, and finished files stay until they are cleared.
@MainActor
final class BrowserDownloadStore: NSObject, ObservableObject, WKDownloadDelegate {
    static let shared = BrowserDownloadStore()

    @Published private(set) var items: [BrowserDownloadItem] = []

    private var downloads: [ObjectIdentifier: WKDownload] = [:]
    private var itemIDs: [ObjectIdentifier: UUID] = [:]
    private var observations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private let defaultsKey = "dagomail.browser.downloads"

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([BrowserDownloadItem].self, from: data) {
            items = saved
                .filter { $0.isFinished && !$0.failed && FileManager.default.fileExists(atPath: $0.filePath) }
                .sorted { $0.startedAt > $1.startedAt }
        }
    }

    func begin(_ download: WKDownload) {
        download.delegate = self
        let key = ObjectIdentifier(download)
        downloads[key] = download
        let name = download.originalRequest?.url?.lastPathComponent.removingPercentEncoding
        let filename = (name?.isEmpty == false && name != "/") ? name! : "Download"
        let item = BrowserDownloadItem(
            id: UUID(),
            filename: filename,
            filePath: "",
            startedAt: Date(),
            isFinished: false,
            failed: false,
            progress: 0
        )
        itemIDs[key] = item.id
        items.insert(item, at: 0)
        observations[key] = download.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor in
                self?.setProgress(value, for: key)
            }
        }
    }

    func open(_ item: BrowserDownloadItem) {
        guard item.canOpen else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: item.filePath))
    }

    func revealDownloadsFolder() {
        guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        NSWorkspace.shared.open(folder)
    }

    func clearFinished() {
        items.removeAll { $0.isFinished || $0.failed }
        persist()
    }

    nonisolated func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let destination = Self.uniqueDownloadURL(suggestedFilename: suggestedFilename)
        let key = ObjectIdentifier(download)
        Task { @MainActor in
            self.setDestination(destination, filename: destination.lastPathComponent, for: key)
        }
        completionHandler(destination)
    }

    nonisolated func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        Task { @MainActor in
            self.finish(key, failed: false)
        }
    }

    nonisolated func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        Task { @MainActor in
            self.finish(key, failed: true)
        }
        _ = error
        _ = resumeData
    }

    private func setProgress(_ value: Double, for key: ObjectIdentifier) {
        guard let id = itemIDs[key], let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].progress = value
    }

    private func setDestination(_ url: URL, filename: String, for key: ObjectIdentifier) {
        guard let id = itemIDs[key], let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].filePath = url.path
        items[index].filename = filename
    }

    private func finish(_ key: ObjectIdentifier, failed: Bool) {
        observations[key]?.invalidate()
        observations[key] = nil
        downloads[key] = nil
        if let id = itemIDs[key], let index = items.firstIndex(where: { $0.id == id }) {
            items[index].isFinished = true
            items[index].failed = failed
            items[index].progress = failed ? items[index].progress : 1
        }
        itemIDs[key] = nil
        persist()
    }

    private func persist() {
        let saved = items.filter { $0.isFinished && !$0.failed }
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    nonisolated static func uniqueDownloadURL(suggestedFilename: String) -> URL {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
        let cleaned = suggestedFilename.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Download" : cleaned
        var candidate = folder.appendingPathComponent(base)
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            candidate = folder.appendingPathComponent(name)
            n += 1
        }
        return candidate
    }
}
