import Foundation

@MainActor
final class MailStore: ObservableObject {
    @Published private(set) var messages: [MailMessage] = [] {
        didSet { clearFolderCaches() }
    }
    private var didLoadMailbox = false
    private var folderMessageCache: [MailFolder: [MailMessage]] = [:]
    private var cachedUnreadCounts: [MailFolder: Int]?
    @Published private(set) var customFolders: [CustomMailFolder] = []
    @Published private(set) var favoriteFolders: [FavoriteMailFolder] = []
    /// All configured mail accounts. Get Mail checks every configured account.
    @Published private(set) var accounts: [AccountSettings] = [] {
        didSet { clearFolderCaches() }
    }
    /// Account used for new compose / send when a message has no `accountID`.
    @Published private(set) var defaultAccountID: UUID? {
        didSet { clearFolderCaches() }
    }
    /// Shared with the Folder menu and sidebar.
    @Published var selectedFolder: MailFolder = .inbox
    /// Multi-select in the message list (⌘/⇧ click).
    @Published var selectedMessageIDs: Set<UUID> = []
    /// Message shown in the reading pane (kept when multi-selecting if still selected).
    @Published var focusedMessageID: UUID?

    /// Default / primary account (compose + legacy call sites).
    var account: AccountSettings {
        account(for: defaultAccountID) ?? accounts.first ?? .empty
    }

    /// Primary selection used by menus/toolbars that act on one message when needed.
    var selectedMessageID: UUID? {
        get { focusedMessageID }
        set {
            focusedMessageID = newValue
            if let newValue {
                selectedMessageIDs = [newValue]
            } else {
                selectedMessageIDs = []
            }
        }
    }

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
    /// Compact mailbox writes. Pretty-printing every message (including HTML and attachments)
    /// made each click wait on a full disk rewrite.
    private let messageEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private var messagePersistEpoch = 0
    private var messagePersistTask: Task<Void, Never>?

    private var rootURL: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("MacPopMail", isDirectory: true)
    }

    private var messagesURL: URL {
        rootURL.appendingPathComponent("messages.json")
    }

    private var accountURL: URL {
        rootURL.appendingPathComponent("account.json")
    }

    private var accountsURL: URL {
        rootURL.appendingPathComponent("accounts.json")
    }

    /// Remote IDs of permanently deleted mail, so Get Mail does not download it again.
    private var deletedRemoteUIDs: [String: Set<String>] = [:]

    private var deletedRemoteUIDsURL: URL {
        rootURL.appendingPathComponent("deleted-remote-ids.json")
    }

    private var customFoldersURL: URL {
        rootURL.appendingPathComponent("custom-folders.json")
    }

    private var favoriteFoldersURL: URL {
        rootURL.appendingPathComponent("favorite-folders.json")
    }

    /// Each account’s mailboxes, plus every user folder — for Move menus and counts.
    var allFolders: [MailFolder] {
        let boxes = accounts.filter(\.isConfigured).flatMap { account in
            MailFolder.systemCases.map { MailFolder.accountMailbox(account.id, $0) }
        }
        return boxes + customFolders.map(\.asFolder) + favoriteFolders.map(\.asFolder)
    }

    /// Inbox row for the default account, or the shared Inbox when no account is configured.
    var defaultInboxFolder: MailFolder {
        if let id = defaultAccountID, accounts.contains(where: { $0.id == id && $0.isConfigured }) {
            return .accountMailbox(id, .inbox)
        }
        if let account = accounts.first(where: \.isConfigured) {
            return .accountMailbox(account.id, .inbox)
        }
        return .inbox
    }

    func account(for id: UUID?) -> AccountSettings? {
        guard let id else { return nil }
        return accounts.first { $0.id == id }
    }

    func loadIfNeeded() {
        guard !didLoadMailbox else { return }
        didLoadMailbox = true
        load()
    }

    func load() {
        didLoadMailbox = true
        try? fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: messagesURL),
           let decoded = try? decoder.decode([MailMessage].self, from: data) {
            var loaded = decoded.sorted { $0.date > $1.date }
            var migrated = false
            for index in loaded.indices where loaded[index].mimeVersion == RFC822Parser.legacyMIMEVersion {
                RFC822Parser.migrateLegacy(&loaded[index])
                migrated = true
            }
            messages = loaded
            if migrated { schedulePersistMessages() }
        }
        if let data = try? Data(contentsOf: deletedRemoteUIDsURL),
           let decoded = try? decoder.decode([String: Set<String>].self, from: data) {
            deletedRemoteUIDs = decoded
        }
        loadAccounts()
        assignUntaggedMessagesToDefaultAccount()
        if let data = try? Data(contentsOf: customFoldersURL),
           let decoded = try? decoder.decode([CustomMailFolder].self, from: data) {
            customFolders = decoded
            normalizeCustomFolderOrder()
        }
        if let data = try? Data(contentsOf: favoriteFoldersURL),
           let decoded = try? decoder.decode([FavoriteMailFolder].self, from: data) {
            favoriteFolders = decoded
            normalizeFavoriteFolderOrder()
            pruneBrokenFavoriteFolders()
        }
        pruneOrphanCustomFolderSelection()
        if selectedFolder.scopedAccountID == nil, MailFolder.systemCases.contains(selectedFolder) {
            selectedFolder = accountMailbox(for: selectedFolder)
        } else if case .account(let accountID) = selectedFolder {
            selectedFolder = .accountMailbox(accountID, .inbox)
        }
        publishUnreadInboxCount()
    }

    /// Upsert one account (by `id`) and persist.
    func saveAccount(_ settings: AccountSettings) throws {
        if let index = accounts.firstIndex(where: { $0.id == settings.id }) {
            let old = accounts[index]
            let movedMailbox = old.emailAddress != settings.emailAddress || old.username != settings.username
                || old.authMethod != settings.authMethod || old.receiveProtocol != settings.receiveProtocol
                || old.popHost != settings.popHost || old.imapHost != settings.imapHost
            if movedMailbox, deletedRemoteUIDs.removeValue(forKey: settings.id.uuidString) != nil {
                persistDeletedRemoteUIDs()
            }
            accounts[index] = settings
        } else {
            accounts.append(settings)
        }
        if defaultAccountID == nil || !accounts.contains(where: { $0.id == defaultAccountID }) {
            defaultAccountID = settings.id
        }
        try persistAccounts()
    }

    @discardableResult
    func addAccount() throws -> AccountSettings {
        let created = AccountSettings.makeEmpty()
        accounts.append(created)
        if defaultAccountID == nil {
            defaultAccountID = created.id
        }
        try persistAccounts()
        return created
    }

    func deleteAccount(_ id: UUID) throws {
        guard accounts.contains(where: { $0.id == id }) else { return }
        accounts.removeAll { $0.id == id }
        try? KeychainStore.deletePassword(accountID: id)
        try? KeychainStore.deleteMicrosoftTokens(accountID: id)
        try? KeychainStore.deleteYahooTokens(accountID: id)
        try? KeychainStore.deleteYahooClientSecret(accountID: id)
        if deletedRemoteUIDs.removeValue(forKey: id.uuidString) != nil {
            persistDeletedRemoteUIDs()
        }
        if defaultAccountID == id {
            defaultAccountID = accounts.first?.id
        }
        if selectedFolder.scopedAccountID == id {
            selectedFolder = defaultInboxFolder
        }
        if accounts.isEmpty {
            let placeholder = AccountSettings.makeEmpty()
            accounts = [placeholder]
            defaultAccountID = placeholder.id
        }
        try persistAccounts()
    }

    func setDefaultAccount(_ id: UUID) throws {
        guard accounts.contains(where: { $0.id == id }) else { return }
        defaultAccountID = id
        try persistAccounts()
    }

    func messages(in folder: MailFolder) -> [MailMessage] {
        if let cached = folderMessageCache[folder] { return cached }
        let resolved = accountScopedFolder(resolvedMailFolder(folder))
        let box = resolved.storageFolder
        let matched: [MailMessage]
        if let accountID = resolved.scopedAccountID {
            matched = messages.filter { message in
                message.folder == box && ownerAccountID(for: message) == accountID
            }
        } else {
            matched = messages.filter { $0.folder == box }
        }
        let ordered = matched.sorted { $0.date > $1.date }
        folderMessageCache[folder] = ordered
        return ordered
    }

    func hasMessages(in folder: MailFolder) -> Bool {
        if let cached = folderMessageCache[folder] { return !cached.isEmpty }
        let resolved = accountScopedFolder(resolvedMailFolder(folder))
        let box = resolved.storageFolder
        let accountID = resolved.scopedAccountID
        return messages.contains { message in
            message.folder == box && (accountID == nil || ownerAccountID(for: message) == accountID)
        }
    }

    /// Whether every one of these messages already lives in this mailbox.
    func holdsAll(_ ids: [UUID], in folder: MailFolder) -> Bool {
        let wanted = Set(ids)
        let resolved = accountScopedFolder(resolvedMailFolder(folder))
        let box = resolved.storageFolder
        let accountID = resolved.scopedAccountID
        return !messages.contains { message in
            guard wanted.contains(message.id) else { return false }
            return message.folder != box || (accountID != nil && ownerAccountID(for: message) != accountID)
        }
    }

    private func clearFolderCaches() {
        folderMessageCache.removeAll(keepingCapacity: true)
        cachedUnreadCounts = nil
    }

    /// A system mailbox with no account belongs to the default account once accounts exist.
    private func accountScopedFolder(_ folder: MailFolder) -> MailFolder {
        if folder.scopedAccountID != nil { return folder }
        guard MailFolder.systemCases.contains(folder) else { return folder }
        return accountMailbox(for: folder)
    }

    private func accountMailbox(for box: MailFolder) -> MailFolder {
        if let id = defaultAccountID, accounts.contains(where: { $0.id == id && $0.isConfigured }) {
            return .accountMailbox(id, box)
        }
        if let account = accounts.first(where: \.isConfigured) {
            return .accountMailbox(account.id, box)
        }
        return box.storageFolder
    }

    /// Messages saved before accounts were tagged belong to the default account only.
    private func ownerAccountID(for message: MailMessage) -> UUID? {
        message.accountID ?? defaultAccountID
    }

    private func assignUntaggedMessagesToDefaultAccount() {
        guard let defaultAccountID else { return }
        var changed = false
        for index in messages.indices where messages[index].accountID == nil {
            messages[index].accountID = defaultAccountID
            changed = true
        }
        if changed {
            try? persistMessages()
        }
    }

    /// Unread messages currently in Inbox — used for the Email tab and Dock badge.
    var unreadInboxCount: Int {
        messages.reduce(0) { partial, message in
            partial + ((message.folder == .inbox && !message.isRead) ? 1 : 0)
        }
    }

    /// Unread counts for sidebar badges. One pass — selecting a message used to
    /// filter and sort the whole mailbox once per folder.
    func unreadCounts() -> [MailFolder: Int] {
        if let cachedUnreadCounts { return cachedUnreadCounts }
        var counts: [MailFolder: Int] = [:]
        let untaggedAccount = defaultAccountID
        for message in messages where !message.isRead {
            counts[message.folder, default: 0] += 1
            let owner = ownerAccountID(for: message) ?? untaggedAccount
            guard let owner, MailFolder.systemCases.contains(message.folder) else { continue }
            counts[MailFolder.accountMailbox(owner, message.folder), default: 0] += 1
            if message.folder == .inbox {
                counts[.account(owner), default: 0] += 1
            }
        }
        for favorite in favoriteFolders where customFolders.contains(where: { $0.id == favorite.targetFolderID }) {
            let target = MailFolder.custom(favorite.targetFolderID)
            if let count = counts[target] {
                counts[favorite.asFolder, default: 0] += count
            }
        }
        cachedUnreadCounts = counts
        return counts
    }

    func displayName(for folder: MailFolder) -> String {
        if case .account(let accountID) = folder {
            return account(for: accountID)?.listLabel ?? "Account"
        }
        if case .accountBox(let accountID, let box) = folder {
            let accountName = account(for: accountID)?.listLabel ?? "Account"
            let boxName = MailFolder.systemFolder(named: box).displayName(customFolders: customFolders)
            return "\(accountName) — \(boxName)"
        }
        if case .favorite(let favoriteID) = folder {
            return favoriteFolders.first(where: { $0.id == favoriteID })?.name ?? "Favorite Folder"
        }
        return folder.displayName(customFolders: customFolders)
    }

    func resolvedMailFolder(_ folder: MailFolder) -> MailFolder {
        if case .favorite(let favoriteID) = folder,
           let targetID = favoriteFolders.first(where: { $0.id == favoriteID })?.targetFolderID,
           customFolders.contains(where: { $0.id == targetID }) {
            return .custom(targetID)
        }
        if case .favorite = folder {
            return .inbox
        }
        return folder
    }

    func targetCustomFolder(for favoriteID: UUID) -> CustomMailFolder? {
        guard let favorite = favoriteFolders.first(where: { $0.id == favoriteID }) else { return nil }
        return customFolders.first(where: { $0.id == favorite.targetFolderID })
    }

    func sortedFavoriteFolders() -> [FavoriteMailFolder] {
        favoriteFolders.sorted(by: Self.favoriteDisplayOrder)
    }

    func childFolders(of parentID: UUID?) -> [CustomMailFolder] {
        customFolders
            .filter { $0.parentID == parentID }
            .sorted(by: Self.folderDisplayOrder)
    }

    /// True when `folderID` can become a child of `parentID` (nil is the top level).
    func canPlaceFolder(_ folderID: UUID, under parentID: UUID?) -> Bool {
        guard customFolders.contains(where: { $0.id == folderID }) else { return false }
        guard let parentID else { return true }
        guard parentID != folderID else { return false }
        guard customFolders.contains(where: { $0.id == parentID }) else { return false }
        return !isCustomFolder(parentID, descendantOf: folderID)
    }

    /// Moves a local folder and its messages. Only the folder’s place in the tree changes.
    @discardableResult
    func moveFolder(_ id: UUID, to placement: MailFolderPlacement) -> Bool {
        guard let movingIndex = customFolders.firstIndex(where: { $0.id == id }) else { return false }
        let oldParent = customFolders[movingIndex].parentID

        let newParent: UUID?
        var insertAt: Int
        switch placement {
        case .into(let parentID):
            guard canPlaceFolder(id, under: parentID) else { return false }
            newParent = parentID
            insertAt = childFolders(of: parentID).filter { $0.id != id }.count
        case .before(let targetID):
            guard targetID != id,
                  let target = customFolders.first(where: { $0.id == targetID }),
                  canPlaceFolder(id, under: target.parentID) else { return false }
            newParent = target.parentID
            let siblings = childFolders(of: newParent).filter { $0.id != id }
            insertAt = siblings.firstIndex(where: { $0.id == targetID }) ?? siblings.count
        case .after(let targetID):
            guard targetID != id,
                  let target = customFolders.first(where: { $0.id == targetID }),
                  canPlaceFolder(id, under: target.parentID) else { return false }
            newParent = target.parentID
            let siblings = childFolders(of: newParent).filter { $0.id != id }
            if let index = siblings.firstIndex(where: { $0.id == targetID }) {
                insertAt = index + 1
            } else {
                insertAt = siblings.count
            }
        case .topLevel:
            guard canPlaceFolder(id, under: nil) else { return false }
            newParent = nil
            insertAt = childFolders(of: nil).filter { $0.id != id }.count
        }

        customFolders[movingIndex].parentID = newParent
        var siblings = childFolders(of: newParent).filter { $0.id != id }
        insertAt = min(max(insertAt, 0), siblings.count)
        siblings.insert(customFolders[movingIndex], at: insertAt)
        reindexCustomFolders(siblings)
        if oldParent != newParent {
            reindexCustomFolders(childFolders(of: oldParent))
        }
        do {
            try persistCustomFolders()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func createFolder(named name: String, parentID: UUID? = nil) throws -> CustomMailFolder {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MailStoreError.emptyFolderName
        }
        if let parentID {
            guard customFolders.contains(where: { $0.id == parentID }) else {
                throw MailStoreError.missingParentFolder
            }
        }
        let nextIndex = (childFolders(of: parentID).compactMap(\.sortIndex).max() ?? -1) + 1
        let folder = CustomMailFolder(name: trimmed, parentID: parentID, sortIndex: nextIndex)
        customFolders.append(folder)
        try persistCustomFolders()
        return folder
    }

    func renameFolder(_ id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MailStoreError.emptyFolderName }
        guard let index = customFolders.firstIndex(where: { $0.id == id }) else { return }
        customFolders[index].name = trimmed
        try persistCustomFolders()
    }

    /// Saves a local folder’s icon and color. Nil restores the default folder look for that choice.
    func customizeFolder(_ id: UUID, iconName: String?, folderColor: String?) throws {
        guard let index = customFolders.firstIndex(where: { $0.id == id }) else { return }
        let trimmedIcon = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
        customFolders[index].iconName = (trimmedIcon?.isEmpty == false) ? trimmedIcon : nil
        let trimmedColor = folderColor?.trimmingCharacters(in: .whitespacesAndNewlines)
        customFolders[index].folderColor = (trimmedColor?.isEmpty == false) ? trimmedColor : nil
        try persistCustomFolders()
    }

    /// Deletes a custom folder and its descendants. Messages move to Inbox.
    func deleteFolder(_ id: UUID) throws {
        var doomed = Set<UUID>()
        func collect(_ folderID: UUID) {
            doomed.insert(folderID)
            for child in customFolders where child.parentID == folderID {
                collect(child.id)
            }
        }
        collect(id)
        guard !doomed.isEmpty else { return }

        for index in messages.indices {
            if case .custom(let folderID) = messages[index].folder, doomed.contains(folderID) {
                messages[index].folder = .inbox
            }
            if case .custom(let folderID) = messages[index].originFolder, doomed.contains(folderID) {
                messages[index].originFolder = .inbox
            }
        }

        favoriteFolders.removeAll { favorite in
            doomed.contains(favorite.targetFolderID)
        }
        customFolders.removeAll { doomed.contains($0.id) }
        try persistFavoriteFolders()
        try persistCustomFolders()
        try persistMessages()

        if case .custom(let selectedID) = selectedFolder, doomed.contains(selectedID) {
            selectedFolder = defaultInboxFolder
        }
        pruneOrphanCustomFolderSelection()
    }

    @discardableResult
    func createFavoriteFolder(for targetFolderID: UUID) throws -> FavoriteMailFolder {
        guard let target = customFolders.first(where: { $0.id == targetFolderID }) else {
            throw MailStoreError.missingParentFolder
        }
        let nextIndex = (favoriteFolders.compactMap(\.sortIndex).max() ?? -1) + 1
        let favorite = FavoriteMailFolder(
            name: target.name,
            targetFolderID: targetFolderID,
            sortIndex: nextIndex
        )
        favoriteFolders.append(favorite)
        try persistFavoriteFolders()
        return favorite
    }

    func renameFavoriteFolder(_ id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MailStoreError.emptyFolderName }
        guard let index = favoriteFolders.firstIndex(where: { $0.id == id }) else { return }
        favoriteFolders[index].name = trimmed
        try persistFavoriteFolders()
    }

    func customizeFavoriteFolder(_ id: UUID, iconName: String?, folderColor: String?) throws {
        guard let index = favoriteFolders.firstIndex(where: { $0.id == id }) else { return }
        let trimmedIcon = iconName?.trimmingCharacters(in: .whitespacesAndNewlines)
        favoriteFolders[index].iconName = (trimmedIcon?.isEmpty == false) ? trimmedIcon : nil
        let trimmedColor = folderColor?.trimmingCharacters(in: .whitespacesAndNewlines)
        favoriteFolders[index].folderColor = (trimmedColor?.isEmpty == false) ? trimmedColor : nil
        try persistFavoriteFolders()
    }

    func deleteFavoriteFolder(_ id: UUID) throws {
        favoriteFolders.removeAll { $0.id == id }
        try persistFavoriteFolders()
        if case .favorite(let selectedID) = selectedFolder, selectedID == id {
            selectedFolder = defaultInboxFolder
        }
    }

    @discardableResult
    func moveFavoriteFolder(_ id: UUID, to placement: FavoriteMailFolderPlacement) -> Bool {
        guard let movingIndex = favoriteFolders.firstIndex(where: { $0.id == id }) else { return false }
        let moving = favoriteFolders[movingIndex]
        var siblings = sortedFavoriteSiblings(excluding: id, like: moving)
        var insertAt: Int
        switch placement {
        case .before(let targetID):
            guard targetID != id,
                  let index = siblings.firstIndex(where: { $0.id == targetID }) else { return false }
            insertAt = index
        case .after(let targetID):
            guard targetID != id,
                  let index = siblings.firstIndex(where: { $0.id == targetID }) else { return false }
            insertAt = index + 1
        }
        insertAt = min(max(insertAt, 0), siblings.count)
        if moving.mailboxAccountID == nil {
            favoriteFolders[movingIndex].pinnedInFavoriteSection = true
        }
        siblings.insert(favoriteFolders[movingIndex], at: insertAt)
        reindexFavoriteFolders(siblings)
        do {
            try persistFavoriteFolders()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func assignFavoriteFolder(_ id: UUID, to mailbox: MailFolder) -> Bool {
        guard let index = favoriteFolders.firstIndex(where: { $0.id == id }) else { return false }
        favoriteFolders[index].pinnedInFavoriteSection = true
        switch mailbox {
        case .accountBox(let accountID, let box):
            favoriteFolders[index].mailboxAccountID = accountID
            favoriteFolders[index].mailboxBox = box
        case .inbox, .sent, .drafts, .spam, .trash:
            if let accountID = defaultAccountID ?? accounts.first(where: \.isConfigured)?.id {
                favoriteFolders[index].mailboxAccountID = accountID
                favoriteFolders[index].mailboxBox = mailbox.id
            } else {
                favoriteFolders[index].mailboxAccountID = nil
                favoriteFolders[index].mailboxBox = nil
            }
        default:
            favoriteFolders[index].mailboxAccountID = nil
            favoriteFolders[index].mailboxBox = nil
        }
        do {
            try persistFavoriteFolders()
            return true
        } catch {
            return false
        }
    }

    /// Favorite aliases that should appear directly under a local folder row.
    func inlineFavoriteFolders(after folderID: UUID) -> [FavoriteMailFolder] {
        sortedFavoriteFolders().filter { favorite in
            favorite.mailboxAccountID == nil
                && favorite.pinnedInFavoriteSection != true
                && favorite.targetFolderID == folderID
        }
    }

    /// Favorites in the section below custom folders (not assigned to a mailbox).
    func favoriteSectionFolders() -> [FavoriteMailFolder] {
        sortedFavoriteFolders().filter { favorite in
            favorite.pinnedInFavoriteSection == true && favorite.mailboxAccountID == nil
        }
    }

    /// Favorite aliases shown under one account mailbox row.
    func favoriteFolders(mailboxAccountID: UUID, mailboxBox: String) -> [FavoriteMailFolder] {
        sortedFavoriteFolders().filter { favorite in
            favorite.mailboxAccountID == mailboxAccountID && favorite.mailboxBox == mailboxBox
        }
    }

    func pinFavoriteInSection(_ id: UUID) {
        guard let index = favoriteFolders.firstIndex(where: { $0.id == id }) else { return }
        favoriteFolders[index].pinnedInFavoriteSection = true
        try? persistFavoriteFolders()
    }

    func knownPOPUIDLs() -> Set<String> {
        knownRemoteUIDs()
    }

    /// Remote IDs from POP UIDL or IMAP UID (stored in `MailMessage.popUIDL`).
    func knownRemoteUIDs() -> Set<String> {
        Set(messages.compactMap(\.popUIDL))
    }

    /// Remote IDs already stored for one account (plus legacy untagged messages for the default account).
    func knownRemoteUIDs(for accountID: UUID) -> Set<String> {
        let treatUntaggedAsThisAccount =
            defaultAccountID == accountID
            || (defaultAccountID == nil && accounts.first?.id == accountID)
        let stored = Set(messages.compactMap { message -> String? in
            guard let uid = message.popUIDL else { return nil }
            if message.accountID == accountID { return uid }
            if message.accountID == nil, treatUntaggedAsThisAccount { return uid }
            return nil
        })
        guard let deleted = deletedRemoteUIDs[accountID.uuidString] else { return stored }
        return stored.union(deleted)
    }

    /// Remote IDs of messages repaired after the older MIME decoder, refetched once in small batches.
    func pendingBodyRefetch(for accountID: UUID, limit: Int = 25) -> Set<String> {
        var ids: [String] = []
        for message in messages where message.mimeVersion == RFC822Parser.refetchMIMEVersion {
            guard ownerAccountID(for: message) == accountID, let uid = message.popUIDL else { continue }
            ids.append(uid)
            if ids.count >= limit { break }
        }
        return Set(ids)
    }

    /// Replaces only the decoded content of refetched messages. Returns the messages that are new.
    func applyBodyRefetch(_ fetched: [MailMessage], requested: Set<String>, accountID: UUID, complete: Bool) throws -> [MailMessage] {
        guard !requested.isEmpty else { return fetched }
        var replacements: [String: MailMessage] = [:]
        var fresh: [MailMessage] = []
        for message in fetched {
            if let uid = message.popUIDL, requested.contains(uid) {
                replacements[uid] = message
            } else {
                fresh.append(message)
            }
        }
        var updated = messages
        var changed = false
        for index in updated.indices {
            let old = updated[index]
            guard old.mimeVersion == RFC822Parser.refetchMIMEVersion,
                  ownerAccountID(for: old) == accountID,
                  let uid = old.popUIDL, requested.contains(uid) else { continue }
            if let new = replacements[uid] {
                let sameMessage = old.rfcMessageID.isEmpty || new.rfcMessageID.isEmpty
                    || old.rfcMessageID == new.rfcMessageID
                if sameMessage {
                    updated[index].body = new.body
                    updated[index].htmlBody = new.htmlBody
                    updated[index].attachments = new.attachments
                    updated[index].remoteHasAttachments = new.remoteHasAttachments
                    updated[index].attachmentsProbed = true
                    if !new.from.isEmpty { updated[index].from = new.from }
                    if !new.to.isEmpty { updated[index].to = new.to }
                    if !new.cc.isEmpty { updated[index].cc = new.cc }
                    if !new.replyTo.isEmpty { updated[index].replyTo = new.replyTo }
                    if !new.subject.isEmpty { updated[index].subject = new.subject }
                }
            } else if !complete {
                continue
            }
            updated[index].mimeVersion = RFC822Parser.currentMIMEVersion
            changed = true
        }
        if changed {
            messages = updated
            try persistMessages()
        }
        return fresh
    }

    @discardableResult
    func upsert(_ message: MailMessage) throws -> MailMessage {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            var updated = message
            // Keep the original home unless the caller is re-homing (origin == folder),
            // e.g. draft → Sent after send.
            if message.originFolder != message.folder {
                updated.originFolder = messages[index].originFolder
            }
            messages[index] = updated
        } else if let uidl = message.popUIDL,
                  let index = messages.firstIndex(where: {
                      $0.popUIDL == uidl && Self.sameAccount($0.accountID, message.accountID)
                  }) {
            var merged = message
            merged.id = messages[index].id
            merged.isRead = messages[index].isRead
            // Keep the original home folder across re-downloads / merges.
            merged.originFolder = messages[index].originFolder
            if merged.accountID == nil {
                merged.accountID = messages[index].accountID
            }
            messages[index] = merged
        } else {
            var inserted = message
            // First insert: pin origin to the landing folder (not Trash/Spam → Inbox).
            if inserted.originFolder != inserted.folder,
               inserted.folder != .trash,
               inserted.folder != .spam {
                inserted.originFolder = inserted.folder
            }
            messages.insert(inserted, at: 0)
        }
        messages.sort { $0.date > $1.date }
        try persistMessages()
        return message
    }

    // MARK: - Import

    private static func importPrefix(_ folderID: UUID) -> String {
        "import:\(folderID.uuidString):"
    }

    /// Identities already imported from each source path.
    func importedIdentities() -> [String: Set<String>] {
        var sources: [String: String] = [:]
        for folder in customFolders {
            if let source = folder.importSource { sources[folder.id.uuidString] = source }
        }
        guard !sources.isEmpty else { return [:] }
        var known: [String: Set<String>] = [:]
        for message in messages {
            guard let (folderID, identity) = Self.splitImportID(message.popUIDL),
                  let source = sources[folderID] else { continue }
            known[source, default: []].insert(identity)
        }
        return known
    }

    private static func splitImportID(_ uid: String?) -> (String, String)? {
        guard let uid, uid.hasPrefix("import:") else { return nil }
        let rest = uid.dropFirst("import:".count)
        guard rest.count > 37 else { return nil }
        let folderID = String(rest.prefix(36))
        let tail = rest.dropFirst(36)
        guard tail.first == ":", UUID(uuidString: folderID) != nil else { return nil }
        return (folderID, String(tail.dropFirst()))
    }

    struct ImportCommit {
        var imported: [MailMessage] = []
        var duplicates = 0
        var folders: [CustomMailFolder] = []
    }

    /// Adds imported mailboxes under Folders and saves everything in one write.
    func commitImport(_ mailboxes: [MailImportReader.ImportedMailbox]) async throws -> ImportCommit {
        var commit = ImportCommit()
        var folders = customFolders
        var existing: [String: Set<String>] = [:]
        for message in messages {
            if let (folderID, identity) = Self.splitImportID(message.popUIDL) {
                existing[folderID, default: []].insert(identity)
            }
        }
        let owner = account.id

        for mailbox in mailboxes {
            guard let leaf = mailbox.path.last else { continue }
            let target: CustomMailFolder
            if let match = folders.first(where: { $0.importSource == leaf.source }) {
                target = match
            } else {
                var parentID: UUID?
                var resolved: CustomMailFolder?
                for step in mailbox.path {
                    if let index = folders.firstIndex(where: { $0.importSource == step.source }) {
                        resolved = folders[index]
                    } else if let index = folders.firstIndex(where: {
                        $0.parentID == parentID
                            && $0.name.caseInsensitiveCompare(step.name) == .orderedSame
                    }) {
                        folders[index].importSource = step.source
                        resolved = folders[index]
                    } else {
                        let nextIndex = (folders.filter { $0.parentID == parentID }.compactMap(\.sortIndex).max() ?? -1) + 1
                        let created = CustomMailFolder(
                            name: step.name,
                            parentID: parentID,
                            importSource: step.source,
                            sortIndex: nextIndex
                        )
                        folders.append(created)
                        resolved = created
                    }
                    parentID = resolved?.id
                }
                guard let resolved else { continue }
                target = resolved
            }

            let key = target.id.uuidString
            var seen = existing[key] ?? []
            commit.duplicates += mailbox.duplicates
            let prefix = Self.importPrefix(target.id)
            for var message in mailbox.messages {
                let identity = message.popUIDL ?? ""
                guard seen.insert(identity).inserted else {
                    commit.duplicates += 1
                    continue
                }
                message.folder = target.asFolder
                message.originFolder = target.asFolder
                message.popUIDL = prefix + identity
                message.accountID = owner
                commit.imported.append(message)
            }
            existing[key] = seen
            commit.folders.append(target)
        }

        if folders != customFolders {
            customFolders = folders
            normalizeCustomFolderOrder()
            try persistCustomFolders()
        }
        if !commit.imported.isEmpty {
            messages = (messages + commit.imported).sorted { $0.date > $1.date }
            try await persistMessagesInBackground()
        }
        return commit
    }

    private func persistMessagesInBackground() async throws {
        messagePersistTask?.cancel()
        messagePersistTask = nil
        messagePersistEpoch += 1
        let epoch = messagePersistEpoch
        let snapshot = messages
        let url = messagesURL
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let staging = rootURL.appendingPathComponent("messages-import-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: staging) }
        try await Task.detached(priority: .userInitiated) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(snapshot).write(to: staging)
        }.value
        guard epoch == messagePersistEpoch else {
            try persistMessages()
            return
        }
        if fileManager.fileExists(atPath: url.path) {
            _ = try fileManager.replaceItemAt(url, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: url)
        }
        publishUnreadInboxCount()
    }

    func upsertMany(_ newMessages: [MailMessage]) throws {
        for message in newMessages {
            try upsert(message)
        }
    }

    func markRead(_ id: UUID, isRead: Bool = true) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        if isRead {
            // Already-read mail is the common click. Skip the mailbox publish and disk write.
            guard !messages[index].isRead else { return }
            messages[index].isRead = true
            publishUnreadInboxCount()
            schedulePersistMessages()
            return
        }
        messages[index].isRead = false
        // Mark as Unread from any mailbox → restore to the message’s original folder.
        let home = messages[index].originFolder
        let moved = messages[index].folder != home
        messages[index].folder = home
        if moved, selectedMessageIDs.contains(id) || focusedMessageID == id {
            if let accountID = messages[index].accountID, MailFolder.systemCases.contains(home) {
                selectedFolder = .accountMailbox(accountID, home)
            } else {
                selectedFolder = home
            }
        }
        try persistMessages()
    }

    func setFlag(_ id: UUID, color: MessageFlagColor?) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].flagColor = color
        try persistMessages()
    }

    func toggleFlag(_ id: UUID, defaultColor: MessageFlagColor = .orange) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        if messages[index].flagColor == nil {
            messages[index].flagColor = defaultColor
        } else {
            messages[index].flagColor = nil
        }
        try persistMessages()
    }

    var selectedMessage: MailMessage? {
        guard let focusedMessageID else { return nil }
        return messages.first { $0.id == focusedMessageID }
    }

    /// Keep the reading-pane focus inside the current multi-selection.
    func reconcileFocusedSelection() {
        if let focusedMessageID, selectedMessageIDs.contains(focusedMessageID) {
            return
        }
        focusedMessageID = selectedMessageIDs.first
    }

    func clearMessageSelection() {
        selectedMessageIDs = []
        focusedMessageID = nil
    }

    func selectMessages(_ ids: Set<UUID>, focusing focus: UUID? = nil) {
        selectedMessageIDs = ids
        if let focus, ids.contains(focus) {
            focusedMessageID = focus
        } else {
            reconcileFocusedSelection()
        }
    }

    /// After removing messages, select a neighbor using the pre-removal list order.
    func selectNeighbor(afterRemoving removed: Set<UUID>, fromOrderedIDs prior: [UUID]) {
        let remaining = prior.filter { !removed.contains($0) }
        if remaining.isEmpty {
            clearMessageSelection()
            return
        }
        if let focusedMessageID, remaining.contains(focusedMessageID) {
            selectedMessageIDs = selectedMessageIDs.subtracting(removed).intersection(Set(remaining))
            if selectedMessageIDs.isEmpty {
                selectMessages([focusedMessageID], focusing: focusedMessageID)
            }
            return
        }
        let anchor = removed.compactMap { id -> Int? in prior.firstIndex(of: id) }.min() ?? 0
        let nextIndex = min(anchor, remaining.count - 1)
        let next = remaining[nextIndex]
        selectMessages([next], focusing: next)
    }

    func move(_ id: UUID, to folder: MailFolder) throws {
        guard !folder.isAccountMailbox else { return }
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        // A favorite is an alias: dropped mail stays in the target folder.
        let destination = resolvedMailFolder(folder)
        messages[index].folder = destination.storageFolder
        if let accountID = destination.scopedAccountID ?? folder.scopedAccountID {
            messages[index].accountID = accountID
        }
        try persistMessages()
    }

    func deletePermanently(_ id: UUID) throws {
        rememberDeleted(messages.filter { $0.id == id })
        messages.removeAll { $0.id == id }
        try persistMessages()
    }

    /// Clears messages out of one mailbox in a single write. Returns how many were cleared.
    @discardableResult
    func emptyMailbox(_ folder: MailFolder, ids: Set<UUID>, permanently: Bool) throws -> Int {
        let doomed = Set(messages(in: folder).map(\.id)).intersection(ids)
        guard !doomed.isEmpty else { return 0 }
        if permanently {
            rememberDeleted(messages.filter { doomed.contains($0.id) })
            messages.removeAll { doomed.contains($0.id) }
        } else {
            var updated = messages
            for index in updated.indices where doomed.contains(updated[index].id) {
                updated[index].folder = .trash
            }
            messages = updated
        }
        if !selectedMessageIDs.isDisjoint(with: doomed) || focusedMessageID.map(doomed.contains) == true {
            selectedMessageIDs.subtract(doomed)
            reconcileFocusedSelection()
        }
        try persistMessages()
        return doomed.count
    }

    private func rememberDeleted(_ deleted: [MailMessage]) {
        var changed = false
        for message in deleted {
            guard let uid = message.popUIDL, !uid.isEmpty,
                  let owner = ownerAccountID(for: message) ?? accounts.first?.id else { continue }
            deletedRemoteUIDs[owner.uuidString, default: []].insert(uid)
            changed = true
        }
        if changed { persistDeletedRemoteUIDs() }
    }

    private func persistDeletedRemoteUIDs() {
        try? fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(deletedRemoteUIDs) else { return }
        try? data.write(to: deletedRemoteUIDsURL, options: .atomic)
    }

    func replaceDraft(_ draft: MailMessage) throws {
        messages.removeAll { $0.id == draft.id }
        messages.insert(draft, at: 0)
        try persistMessages()
    }

    private static func sameAccount(_ a: UUID?, _ b: UUID?) -> Bool {
        switch (a, b) {
        case (nil, nil):
            return true
        case let (x?, y?):
            return x == y
        default:
            // Allow matching a newly tagged download against a legacy untagged copy.
            return a == nil || b == nil
        }
    }

    private func loadAccounts() {
        if let data = try? Data(contentsOf: accountsURL),
           let decoded = try? decoder.decode(AccountsFile.self, from: data),
           !decoded.accounts.isEmpty {
            accounts = decoded.accounts
            if let preferred = decoded.defaultAccountID,
               accounts.contains(where: { $0.id == preferred }) {
                defaultAccountID = preferred
            } else {
                defaultAccountID = accounts.first?.id
            }
            return
        }

        // Migrate legacy single-account file.
        if let data = try? Data(contentsOf: accountURL),
           let decoded = try? decoder.decode(AccountSettings.self, from: data) {
            var migrated = decoded
            if migrated.id == AccountSettings.empty.id {
                migrated.id = UUID()
            }
            accounts = [migrated]
            defaultAccountID = migrated.id
            KeychainStore.migrateLegacySecrets(to: migrated.id)
            try? persistAccounts()
            return
        }

        let placeholder = AccountSettings.makeEmpty()
        accounts = [placeholder]
        defaultAccountID = placeholder.id
    }

    private func persistMessages() throws {
        messagePersistTask?.cancel()
        messagePersistTask = nil
        messagePersistEpoch += 1
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try messageEncoder.encode(messages)
        try data.write(to: messagesURL, options: Data.WritingOptions.atomic)
        publishUnreadInboxCount()
    }

    /// Mark-as-read updates the list immediately and writes the mailbox after the click paints.
    private func schedulePersistMessages() {
        messagePersistEpoch += 1
        let epoch = messagePersistEpoch
        let snapshot = messages
        let root = rootURL
        let url = messagesURL
        messagePersistTask?.cancel()
        messagePersistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, epoch == self.messagePersistEpoch else { return }
            let data: Data
            do {
                data = try await Task.detached(priority: .utility) {
                    let encoder = JSONEncoder()
                    encoder.dateEncodingStrategy = .iso8601
                    return try encoder.encode(snapshot)
                }.value
            } catch {
                return
            }
            guard epoch == self.messagePersistEpoch else { return }
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private func publishUnreadInboxCount() {
        NotificationCenter.default.post(
            name: .dagoMailUnreadInboxCountDidChange,
            object: nil,
            userInfo: ["unreadInbox": unreadInboxCount]
        )
    }

    private func persistAccounts() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let payload = AccountsFile(accounts: accounts, defaultAccountID: defaultAccountID)
        let data = try encoder.encode(payload)
        try data.write(to: accountsURL, options: Data.WritingOptions.atomic)
        // Keep a best-effort legacy mirror so older tooling still sees something.
        if let primary = accounts.first(where: { $0.id == defaultAccountID }) ?? accounts.first {
            let legacy = try encoder.encode(primary)
            try legacy.write(to: accountURL, options: Data.WritingOptions.atomic)
        }
    }

    /// Older saves have no sort index. Keep their alphabetical order until the user rearranges them.
    private func normalizeCustomFolderOrder() {
        let parents = Set(customFolders.map(\.parentID))
        for parent in parents {
            var siblings = customFolders.filter { $0.parentID == parent }
            guard siblings.contains(where: { $0.sortIndex == nil }) else { continue }
            siblings.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            reindexCustomFolders(siblings)
        }
    }

    private func reindexCustomFolders(_ siblings: [CustomMailFolder]) {
        for (index, folder) in siblings.enumerated() {
            guard let stored = customFolders.firstIndex(where: { $0.id == folder.id }) else { continue }
            customFolders[stored].sortIndex = index
        }
    }

    private func isCustomFolder(_ folderID: UUID, descendantOf ancestorID: UUID) -> Bool {
        var current = customFolders.first(where: { $0.id == folderID })?.parentID
        var seen: Set<UUID> = [folderID]
        while let id = current, seen.insert(id).inserted {
            if id == ancestorID { return true }
            current = customFolders.first(where: { $0.id == id })?.parentID
        }
        return false
    }

    private static func folderDisplayOrder(_ lhs: CustomMailFolder, _ rhs: CustomMailFolder) -> Bool {
        let left = lhs.sortIndex ?? Int.max
        let right = rhs.sortIndex ?? Int.max
        if left != right { return left < right }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }

    private func persistCustomFolders() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(customFolders)
        try data.write(to: customFoldersURL, options: Data.WritingOptions.atomic)
    }

    private func pruneOrphanCustomFolderSelection() {
        if case .custom(let id) = selectedFolder,
           !customFolders.contains(where: { $0.id == id }) {
            selectedFolder = defaultInboxFolder
        }
        if case .favorite(let id) = selectedFolder {
            if favoriteFolders.first(where: { $0.id == id }) == nil
                || targetCustomFolder(for: id) == nil {
                selectedFolder = defaultInboxFolder
            }
        }
        if let accountID = selectedFolder.scopedAccountID,
           !accounts.contains(where: { $0.id == accountID }) {
            selectedFolder = defaultInboxFolder
        }
    }

    private func pruneBrokenFavoriteFolders() {
        let validTargets = Set(customFolders.map(\.id))
        let trimmed = favoriteFolders.filter { validTargets.contains($0.targetFolderID) }
        if trimmed.count != favoriteFolders.count {
            favoriteFolders = trimmed
            try? persistFavoriteFolders()
        }
    }

    private func normalizeFavoriteFolderOrder() {
        guard favoriteFolders.contains(where: { $0.sortIndex == nil }) else { return }
        let ordered = sortedFavoriteFolders()
        reindexFavoriteFolders(ordered)
    }

    private func reindexFavoriteFolders(_ siblings: [FavoriteMailFolder]) {
        for (index, folder) in siblings.enumerated() {
            guard let stored = favoriteFolders.firstIndex(where: { $0.id == folder.id }) else { continue }
            favoriteFolders[stored].sortIndex = index
        }
    }

    private func persistFavoriteFolders() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(favoriteFolders)
        try data.write(to: favoriteFoldersURL, options: Data.WritingOptions.atomic)
    }

    private static func favoriteDisplayOrder(_ lhs: FavoriteMailFolder, _ rhs: FavoriteMailFolder) -> Bool {
        let left = lhs.sortIndex ?? Int.max
        let right = rhs.sortIndex ?? Int.max
        if left != right { return left < right }
        return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }

    private func sortedFavoriteSiblings(excluding excludedID: UUID, like favorite: FavoriteMailFolder) -> [FavoriteMailFolder] {
        let pool: [FavoriteMailFolder]
        if let accountID = favorite.mailboxAccountID, let box = favorite.mailboxBox {
            pool = favoriteFolders(mailboxAccountID: accountID, mailboxBox: box)
        } else if favorite.pinnedInFavoriteSection == true {
            pool = favoriteSectionFolders()
        } else {
            pool = sortedFavoriteFolders()
        }
        return pool.filter { $0.id != excludedID }
    }
}

enum MailStoreError: LocalizedError {
    case emptyFolderName
    case missingParentFolder

    var errorDescription: String? {
        switch self {
        case .emptyFolderName:
            return "Folder name can’t be empty."
        case .missingParentFolder:
            return "Parent folder wasn’t found."
        }
    }
}
