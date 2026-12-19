import Foundation

@MainActor
final class MailStore: ObservableObject {
    @Published private(set) var messages: [MailMessage] = []
    @Published private(set) var customFolders: [CustomMailFolder] = []
    @Published var account: AccountSettings = .empty
    /// Shared with the Folder menu and sidebar.
    @Published var selectedFolder: MailFolder = .inbox
    /// Multi-select in the message list (⌘/⇧ click).
    @Published var selectedMessageIDs: Set<UUID> = []
    /// Message shown in the reading pane (kept when multi-selecting if still selected).
    @Published var focusedMessageID: UUID?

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

    private var customFoldersURL: URL {
        rootURL.appendingPathComponent("custom-folders.json")
    }

    /// System mailboxes plus every user folder — for Move menus and counts.
    var allFolders: [MailFolder] {
        MailFolder.systemCases + customFolders.map(\.asFolder)
    }

    func load() {
        try? fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: messagesURL),
           let decoded = try? decoder.decode([MailMessage].self, from: data) {
            messages = decoded.sorted { $0.date > $1.date }
        }
        if let data = try? Data(contentsOf: accountURL),
           let decoded = try? decoder.decode(AccountSettings.self, from: data) {
            account = decoded
        }
        if let data = try? Data(contentsOf: customFoldersURL),
           let decoded = try? decoder.decode([CustomMailFolder].self, from: data) {
            customFolders = decoded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        pruneOrphanCustomFolderSelection()
    }

    func saveAccount(_ settings: AccountSettings) throws {
        account = settings
        try persistAccount()
    }

    func messages(in folder: MailFolder) -> [MailMessage] {
        messages.filter { $0.folder == folder }.sorted { $0.date > $1.date }
    }

    func displayName(for folder: MailFolder) -> String {
        folder.displayName(customFolders: customFolders)
    }

    func childFolders(of parentID: UUID?) -> [CustomMailFolder] {
        customFolders
            .filter { $0.parentID == parentID }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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
        let folder = CustomMailFolder(name: trimmed, parentID: parentID)
        customFolders.append(folder)
        customFolders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        try persistCustomFolders()
        return folder
    }

    func renameFolder(_ id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MailStoreError.emptyFolderName }
        guard let index = customFolders.firstIndex(where: { $0.id == id }) else { return }
        customFolders[index].name = trimmed
        customFolders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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
        }

        customFolders.removeAll { doomed.contains($0.id) }
        try persistCustomFolders()
        try persistMessages()

        if case .custom(let selectedID) = selectedFolder, doomed.contains(selectedID) {
            selectedFolder = .inbox
        }
    }

    func knownPOPUIDLs() -> Set<String> {
        knownRemoteUIDs()
    }

    /// Remote IDs from POP UIDL or IMAP UID (stored in `MailMessage.popUIDL`).
    func knownRemoteUIDs() -> Set<String> {
        Set(messages.compactMap(\.popUIDL))
    }

    @discardableResult
    func upsert(_ message: MailMessage) throws -> MailMessage {
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
        } else if let uidl = message.popUIDL,
                  let index = messages.firstIndex(where: { $0.popUIDL == uidl }) {
            var merged = message
            merged.id = messages[index].id
            merged.isRead = messages[index].isRead
            messages[index] = merged
        } else {
            messages.insert(message, at: 0)
        }
        messages.sort { $0.date > $1.date }
        try persistMessages()
        return message
    }

    func upsertMany(_ newMessages: [MailMessage]) throws {
        for message in newMessages {
            try upsert(message)
        }
    }

    func markRead(_ id: UUID, isRead: Bool = true) throws {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].isRead = isRead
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
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].folder = folder
        try persistMessages()
    }

    func deletePermanently(_ id: UUID) throws {
        messages.removeAll { $0.id == id }
        try persistMessages()
    }

    func replaceDraft(_ draft: MailMessage) throws {
        messages.removeAll { $0.id == draft.id }
        messages.insert(draft, at: 0)
        try persistMessages()
    }

    private func persistMessages() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(messages)
        try data.write(to: messagesURL, options: .atomic)
    }

    private func persistAccount() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(account)
        try data.write(to: accountURL, options: .atomic)
    }

    private func persistCustomFolders() throws {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try encoder.encode(customFolders)
        try data.write(to: customFoldersURL, options: .atomic)
    }

    private func pruneOrphanCustomFolderSelection() {
        if case .custom(let id) = selectedFolder,
           !customFolders.contains(where: { $0.id == id }) {
            selectedFolder = .inbox
        }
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
