import AppKit
import Darwin
import Foundation
import SQLite3
import UniformTypeIdentifiers

struct MessageChat: Identifiable, Hashable {
    var id: Int64
    var guid: String
    var handle: String
    var title: String
    var preview: String
    var date: Date
    var service: String
}

struct MessageBubble: Identifiable, Hashable {
    var id: Int64
    var text: String
    var date: Date
    var isFromMe: Bool
    var sender: String
    var images: [PlacedImageItem] = []
    var files: [MessageFile] = []
    var events: [MessageCalendarEvent] = []
}

/// A non-picture file attached to a message in the thread.
struct MessageFile: Identifiable, Hashable {
    var url: URL
    var name: String
    var id: String { url.path }
}

struct MessagesAttachment: Identifiable, Hashable {
    var id: UUID
    var url: URL
    var name: String
    /// Where a dropped or chosen file came from, so the same file is attached once.
    var source: URL? = nil
    var preview: Data? = nil
}

/// Reads the Mac Messages history and sends replies through Messages.app.
@MainActor
final class MessagesStore: ObservableObject {
    static let shared = MessagesStore()

    @Published private(set) var chats: [MessageChat] = []
    @Published private(set) var bubbles: [MessageBubble] = []
    @Published var selectedChatID: Int64?
    @Published private(set) var status: String?
    @Published private(set) var needsPrivacyAccess = false
    @Published private(set) var needsMessagesFolderAccess = false
    @Published var draft = "" {
        didSet {
            if isEditingMessage, draft.isEmpty { isEditingMessage = false }
        }
    }
    /// True while the reply box holds a message chosen with Edit and Resend.
    @Published private(set) var isEditingMessage = false
    static let editedNote = "(edited)"
    /// Changes when the reply editor should take the keyboard.
    @Published private(set) var draftFocusRequest = 0
    @Published private(set) var attachments: [MessagesAttachment] = []
    @Published private(set) var isSending = false

    @Published private(set) var isLoadingThread = false

    private var refreshTask: Task<Void, Never>?
    private var loadingChatID: Int64?
    private var refreshQueued = false
    /// Pictures the user moved or edited. They survive the periodic reload of the thread.
    private var editedImages: [Int64: [PlacedImageItem]] = [:]
    private var loadedImageIDs: [Int64: Set<UUID>] = [:]

    var selectedChat: MessageChat? {
        guard let selectedChatID else { return nil }
        return chats.first { $0.id == selectedChatID }
    }

    func refresh() {
        let selected = selectedChatID
        if refreshTask != nil, loadingChatID == selected {
            // Let the running load land, then catch up once.
            refreshQueued = true
            return
        }
        refreshTask?.cancel()
        refreshQueued = false
        loadingChatID = selected
        refreshTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                MessagesLibrary.load(selectedChatID: selected)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.refreshTask = nil
            guard self.selectedChatID == selected else {
                self.refresh()
                return
            }
            if self.chats != result.chats { self.chats = result.chats }
            let next = self.mergingEdits(into: result.bubbles)
            if self.bubbles != next { self.bubbles = next }
            if self.isLoadingThread { self.isLoadingThread = false }
            if self.status != result.status { self.status = result.status }
            if self.needsPrivacyAccess != result.needsPrivacyAccess { self.needsPrivacyAccess = result.needsPrivacyAccess }
            if self.needsMessagesFolderAccess != result.needsMessagesFolderAccess {
                self.needsMessagesFolderAccess = result.needsMessagesFolderAccess
            }
            if let selected, !result.chats.contains(where: { $0.id == selected }) {
                self.selectedChatID = nil
                self.bubbles = []
            }
            if self.refreshQueued {
                self.refreshQueued = false
                self.refresh()
            }
        }
    }

    /// Periodic reload. Skips a turn while a load is still running.
    func poll() {
        guard refreshTask == nil else { return }
        refresh()
    }

    func selectChat(_ id: Int64?) {
        if selectedChatID != id {
            bubbles = []
            isLoadingThread = id != nil
        }
        selectedChatID = id
        editedImages = [:]
        loadedImageIDs = [:]
        isEditingMessage = false
        draft = ""
        attachments = []
        refresh()
    }

    var canSend: Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return selectedChat != nil && !isSending && (!text.isEmpty || !attachments.isEmpty)
    }

    func attach(urls: [URL]) {
        let showBar = TransferStatusController.showsImport(fileCount: urls.count)
        if showBar {
            TransferStatus.beginImport(
                title: "Importing attachments…",
                detail: TransferStatusController.count(urls.count, "file"),
                fraction: 0
            )
        }
        var attached = 0
        for (index, url) in urls.enumerated() {
            if showBar {
                TransferStatus.step(
                    title: "Importing \(url.lastPathComponent)…",
                    detail: "\(index + 1) of \(urls.count)",
                    done: index,
                    total: urls.count
                )
            }
            guard url.isFileURL else { continue }
            let file = url.standardizedFileURL
            if attachments.contains(where: { $0.url == file || $0.source == file }) { continue }
            if MessagesImageCodec.isImage(at: file) {
                let accessed = file.startAccessingSecurityScopedResource()
                let data = try? Data(contentsOf: file)
                if accessed { file.stopAccessingSecurityScopedResource() }
                if let data, attachImage(data: data, name: file.lastPathComponent, source: file) {
                    attached += 1
                    continue
                }
            }
            attachments.append(
                MessagesAttachment(id: UUID(), url: file, name: file.lastPathComponent)
            )
            attached += 1
        }
        if showBar {
            if attached > 0 {
                TransferStatus.succeed("Imported \(TransferStatusController.count(attached, "attachment"))")
            } else {
                TransferStatus.fail("Couldn’t import attachments", detail: "No files were attached.")
            }
        }
    }

    /// Saves image data where Messages can read it and attaches it with a preview.
    @discardableResult
    func attachImage(data: Data, name: String? = nil, source: URL? = nil) -> Bool {
        guard let image = MessagesImageCodec.outgoing(data) else { return false }
        let fileName = MessagesImageCodec.fileName(name, extension: image.ext)
        do {
            let file = try MessagesLibrary.saveOutgoingImage(data: image.data, name: fileName)
            let preview = MessagesImageCodec.thumbnail(data: image.data, maxPixels: 240)?.data
            attachments.append(
                MessagesAttachment(id: UUID(), url: file, name: fileName, source: source, preview: preview)
            )
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    func chooseFiles(imagesOnly: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = imagesOnly
            ? "Choose photos to send with Messages."
            : "Choose files to send with Messages."
        panel.prompt = "Attach"
        if imagesOnly {
            panel.allowedContentTypes = [.image]
        }
        guard panel.runModal() == .OK else { return }
        attach(urls: panel.urls)
    }

    /// Downloads a Giphy link and attaches the GIF so Messages can send the file.
    func attachGiphyLink(_ raw: String) async {
        guard let media = GiphyService.mediaURL(fromLink: raw) else {
            status = "Paste a Giphy link, such as a giphy.com GIF page or a direct GIF address."
            return
        }
        do {
            let data = try await GiphyService.downloadData(from: media)
            let file = try MessagesLibrary.saveOutgoingFile(data: data, name: "giphy.gif")
            attach(urls: [file])
            status = "GIF attached. Send to place it in the conversation."
        } catch {
            status = error.localizedDescription
        }
    }

    func attachGiphyGIF(_ gif: GiphyService.GIF) async {
        do {
            let data = try await GiphyService.downloadData(from: gif.insertURL)
            let safe = gif.title
                .replacingOccurrences(of: "/", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (safe.isEmpty ? "giphy" : String(safe.prefix(40))) + ".gif"
            let file = try MessagesLibrary.saveOutgoingFile(data: data, name: name)
            attach(urls: [file])
            status = "GIF attached. Send to place it in the conversation."
        } catch {
            status = error.localizedDescription
        }
    }

    /// Puts a message’s text in the reply box so it can be changed and sent again.
    func editAndResend(_ bubble: MessageBubble) {
        var text = bubble.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(Self.editedNote) {
            text = String(text.dropLast(Self.editedNote.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        draft = text
        isEditingMessage = !text.isEmpty
        draftFocusRequest += 1
    }

    /// Adds text after whatever is already in the reply and gives the reply the keyboard.
    func appendToDraft(_ text: String) {
        let existing = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = existing.isEmpty ? text : existing + "\n\n" + text
        // Wait a turn so a reply box that is just opening sees the request.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.draftFocusRequest += 1
        }
    }

    func cancelEditingMessage() {
        isEditingMessage = false
    }

    func sendDraft() {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, let chat = selectedChat else { return }
        if isEditingMessage, !text.isEmpty, !text.hasSuffix(Self.editedNote) {
            text += " " + Self.editedNote
        }
        isSending = true
        status = nil
        // AppleScript to Messages has to run on the main thread.
        var error: String?
        if !text.isEmpty {
            error = MessagesLibrary.send(text, chat: chat)
        }
        if error == nil {
            for attachment in attachments {
                let accessed = attachment.url.startAccessingSecurityScopedResource()
                let fileError = MessagesLibrary.sendFile(attachment.url, chat: chat)
                if accessed {
                    attachment.url.stopAccessingSecurityScopedResource()
                }
                if let fileError {
                    error = fileError
                    break
                }
            }
        }
        isSending = false
        if let error {
            status = error
        } else {
            draft = ""
            attachments = []
            refresh()
        }
    }

    func noteStatus(_ message: String) {
        status = message
    }

    func updateBubbleImage(bubbleID: Int64, image: PlacedImageItem) {
        guard let bubbleIndex = bubbles.firstIndex(where: { $0.id == bubbleID }),
              let imageIndex = bubbles[bubbleIndex].images.firstIndex(where: { $0.id == image.id }) else { return }
        bubbles[bubbleIndex].images[imageIndex] = image
        editedImages[bubbleID] = bubbles[bubbleIndex].images
    }

    func replaceBubbleImages(bubbleID: Int64, images: [PlacedImageItem]) {
        guard let bubbleIndex = bubbles.firstIndex(where: { $0.id == bubbleID }) else { return }
        bubbles[bubbleIndex].images = images
        editedImages[bubbleID] = images
    }

    private func mergingEdits(into loaded: [MessageBubble]) -> [MessageBubble] {
        loaded.map { bubble in
            let known = loadedImageIDs[bubble.id] ?? []
            loadedImageIDs[bubble.id] = known.union(bubble.images.map(\.id))
            guard var edited = editedImages[bubble.id] else { return bubble }
            edited.append(contentsOf: bubble.images.filter { !known.contains($0.id) })
            editedImages[bubble.id] = edited
            var next = bubble
            next.images = edited
            return next
        }
    }

    func openPrivacySettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        ]
        for raw in urls {
            if let url = URL(string: raw) {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// Lets the user pick the Messages folder when the sandbox hides chat.db.
    func chooseMessagesHistory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = MessagesLibrary.messagesDirectoryURL()
        panel.message = "Choose the Messages folder, or chat.db inside it, so DagoDesk can read your conversations."
        panel.prompt = "Allow"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        MessagesLibrary.saveAccessBookmark(for: url)
        MessagesLibrary.releaseHeldAccess()
        refresh()
    }

    /// Keeps the saved Messages folder readable so attachment files can be opened or dragged.
    nonisolated static func beginMessagesFileAccess() {
        MessagesLibrary.holdAccess()
    }
}

private enum MessagesLibrary {
    struct LoadResult: Sendable {
        var chats: [MessageChat]
        var bubbles: [MessageBubble]
        var status: String?
        var needsPrivacyAccess: Bool
        var needsMessagesFolderAccess: Bool
    }

    static func load(selectedChatID: Int64?) -> LoadResult {
        let access = openDatabase()
        guard let db = access.db else {
            return LoadResult(
                chats: [],
                bubbles: [],
                status: access.status,
                needsPrivacyAccess: true,
                needsMessagesFolderAccess: true
            )
        }
        defer {
            sqlite3_close(db)
            access.stopAccess()
        }

        do {
            let chats = try loadChats(db)
            let bubbles: [MessageBubble]
            if let selectedChatID {
                bubbles = try loadBubbles(db, chatID: selectedChatID)
            } else {
                bubbles = []
            }
            let status = chats.isEmpty ? "No conversations are in Messages on this Mac yet." : nil
            return LoadResult(
                chats: chats,
                bubbles: bubbles,
                status: status,
                needsPrivacyAccess: false,
                needsMessagesFolderAccess: false
            )
        } catch {
            return LoadResult(
                chats: [],
                bubbles: [],
                status: "Messages history could not be read. Choose the Messages folder, or grant Full Disk Access, then click Refresh.",
                needsPrivacyAccess: true,
                needsMessagesFolderAccess: true
            )
        }
    }

    static func send(_ text: String, chat: MessageChat) -> String? {
        let escapedText = appleScriptString(text)
        let escapedGUID = appleScriptString(chat.guid)
        let chatScript = """
        tell application "Messages"
            send "\(escapedText)" to chat id "\(escapedGUID)"
        end tell
        """
        if runAppleScript(chatScript) == nil {
            return nil
        }
        let handle = chat.handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !handle.isEmpty else {
            return "Messages could not send that reply. Allow DagoDesk to control Messages in System Settings → Privacy & Security → Automation."
        }
        let escapedHandle = appleScriptString(handle)
        let service = chat.service.uppercased().contains("SMS") ? "SMS" : "iMessage"
        let buddyScript = """
        tell application "Messages"
            set targetService to 1st service whose service type = \(service)
            set targetBuddy to buddy "\(escapedHandle)" of targetService
            send "\(escapedText)" to targetBuddy
        end tell
        """
        if let error = runAppleScript(buddyScript) {
            return error
        }
        return nil
    }

    static func sendFile(_ url: URL, chat: MessageChat) -> String? {
        let escapedPath = appleScriptString(url.path)
        let escapedGUID = appleScriptString(chat.guid)
        let chatScript = """
        tell application "Messages"
            send (POSIX file "\(escapedPath)") to chat id "\(escapedGUID)"
        end tell
        """
        if runAppleScript(chatScript) == nil {
            return nil
        }
        let handle = chat.handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !handle.isEmpty else {
            return "Messages could not send \(url.lastPathComponent). Allow DagoDesk to control Messages in System Settings → Privacy & Security → Automation."
        }
        let escapedHandle = appleScriptString(handle)
        let service = chat.service.uppercased().contains("SMS") ? "SMS" : "iMessage"
        let buddyScript = """
        tell application "Messages"
            set targetService to 1st service whose service type = \(service)
            set targetBuddy to buddy "\(escapedHandle)" of targetService
            send (POSIX file "\(escapedPath)") to targetBuddy
        end tell
        """
        if let error = runAppleScript(buddyScript) {
            return "Messages could not send \(url.lastPathComponent). \(error)"
        }
        return nil
    }

    /// Copies a downloaded GIF into Downloads so Messages, which reads the file itself, can open it.
    static func saveOutgoingFile(data: Data, name: String) throws -> URL {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = DagoDeskStorage.folder(in: folder, named: "DagoDesk Messages", legacyName: "DagoMail Messages")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        try data.write(to: file, options: .atomic)
        return file
    }

    static func saveOutgoingImage(data: Data, name: String) throws -> URL {
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = DagoDeskStorage.folder(in: folder, named: "DagoDesk Messages", legacyName: "DagoMail Messages")
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        try data.write(to: file, options: .atomic)
        return file
    }

    private struct OpenedDatabase {
        var db: OpaquePointer?
        var status: String
        var scopedURL: URL?

        func stopAccess() {
            scopedURL?.stopAccessingSecurityScopedResource()
        }
    }

    private static let bookmarkKey = "dagomail.messages.historyBookmark"
    private static let accessLock = NSLock()
    /// Folder grant kept open so Messages attachments stay readable after the history load finishes.
    private static var heldAccess: URL?

    /// Starts the saved Messages folder grant and leaves it open for later file reads.
    static func holdAccess() {
        accessLock.lock()
        defer { accessLock.unlock() }
        guard let resolved = resolvedBookmark() else { return }
        if let heldAccess, heldAccess.path == resolved.path { return }
        heldAccess?.stopAccessingSecurityScopedResource()
        heldAccess = nil
        guard resolved.startAccessingSecurityScopedResource() else { return }
        heldAccess = resolved
    }

    static func releaseHeldAccess() {
        accessLock.lock()
        defer { accessLock.unlock() }
        heldAccess?.stopAccessingSecurityScopedResource()
        heldAccess = nil
    }

    private static func resolvedBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        if stale {
            saveAccessBookmark(for: resolved)
        }
        return resolved
    }

    /// Sandboxed apps see their container as home. Messages lives in the real user home.
    static func realHomeDirectory() -> URL {
        if let record = getpwuid(getuid()), let path = record.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        let fallback = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
        return URL(fileURLWithPath: fallback, isDirectory: true)
    }

    static func messagesDirectoryURL() -> URL {
        realHomeDirectory().appendingPathComponent("Library/Messages", isDirectory: true)
    }

    static func saveAccessBookmark(for url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        guard let data = try? url.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) else { return }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    private static func openDatabase() -> OpenedDatabase {
        holdAccess()
        if let database = databaseURLFromBookmark() {
            let opened = openSQLite(database)
            if opened != nil {
                return OpenedDatabase(db: opened, status: "", scopedURL: nil)
            }
        }

        let direct = messagesDirectoryURL().appendingPathComponent("chat.db")
        if let opened = openSQLite(direct) {
            return OpenedDatabase(db: opened, status: "", scopedURL: nil)
        }

        // A sandboxed app often cannot even see chat.db, so a missing-file check
        // looks the same as Messages never having been set up.
        return OpenedDatabase(
            db: nil,
            status: "DagoDesk cannot open Messages history yet. Click Choose Messages History and select the Messages folder, or grant Full Disk Access, then click Refresh.",
            scopedURL: nil
        )
    }

    private static func databaseURLFromBookmark() -> URL? {
        guard let resolved = resolvedBookmark() else { return nil }
        if resolved.lastPathComponent == "chat.db" {
            return resolved
        }
        if resolved.lastPathComponent == "Messages" || resolved.hasDirectoryPath {
            return resolved.appendingPathComponent("chat.db")
        }
        return resolved.deletingLastPathComponent().appendingPathComponent("chat.db")
    }

    private static func openSQLite(_ url: URL) -> OpaquePointer? {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        let opened = sqlite3_open_v2(url.path, &db, flags, nil)
        guard opened == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        // Touch the schema so a sandbox denial fails here instead of looking like an empty inbox.
        var statement: OpaquePointer?
        let probe = sqlite3_prepare_v2(db, "SELECT ROWID FROM chat LIMIT 1", -1, &statement, nil)
        if let statement { sqlite3_finalize(statement) }
        guard probe == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        return db
    }

    private static func loadChats(_ db: OpaquePointer) throws -> [MessageChat] {
        let sql = """
        SELECT c.ROWID, c.guid, c.chat_identifier, IFNULL(c.display_name, ''), IFNULL(c.service_name, ''),
               m.text, m.attributedBody, m.date, m.is_from_me, IFNULL(m.ROWID, 0)
        FROM chat c
        LEFT JOIN message m ON m.ROWID = (
            SELECT cmj.message_id
            FROM chat_message_join cmj
            JOIN message latest ON latest.ROWID = cmj.message_id
            WHERE cmj.chat_id = c.ROWID
            ORDER BY latest.date DESC
            LIMIT 1
        )
        ORDER BY IFNULL(m.date, 0) DESC
        LIMIT 100
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw MessagesLibraryError.query
        }
        defer { sqlite3_finalize(statement) }
        let columns = AttachmentColumns(db)

        var chats: [MessageChat] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = sqlite3_column_int64(statement, 0)
            let guid = stringColumn(statement, 1)
            let handle = stringColumn(statement, 2)
            let display = stringColumn(statement, 3)
            let service = stringColumn(statement, 4)
            var preview = messageText(
                text: optionalStringColumn(statement, 5),
                attributed: dataColumn(statement, 6),
                hasAttachment: false
            )
            if preview.isEmpty {
                preview = attachmentLabel(attachmentRows(db, messageID: sqlite3_column_int64(statement, 9), columns: columns))
            }
            let date = appleDate(sqlite3_column_int64(statement, 7))
            let title = display.isEmpty ? (handle.isEmpty ? "Conversation" : handle) : display
            chats.append(
                MessageChat(
                    id: id,
                    guid: guid,
                    handle: handle,
                    title: title,
                    preview: preview,
                    date: date,
                    service: service
                )
            )
        }
        return chats
    }

    private static func loadBubbles(_ db: OpaquePointer, chatID: Int64) throws -> [MessageBubble] {
        let hasAssociated = columnExists(db, table: "message", column: "associated_message_type")
        let associatedFilter = hasAssociated ? "AND IFNULL(m.associated_message_type, 0) = 0" : ""
        let columns = AttachmentColumns(db)
        let joinFilter = columns.exists
            ? "OR EXISTS (SELECT 1 FROM message_attachment_join maj WHERE maj.message_id = m.ROWID)"
            : ""
        let bundleColumn = columnExists(db, table: "message", column: "balloon_bundle_id") ? "IFNULL(m.balloon_bundle_id, '')" : "''"
        let payloadColumn = columnExists(db, table: "message", column: "payload_data") ? "m.payload_data" : "NULL"
        let sql = """
        SELECT m.ROWID, m.text, m.attributedBody, m.date, m.is_from_me,
               (IFNULL(m.cache_has_attachments, 0) != 0 \(joinFilter)), IFNULL(h.id, ''),
               \(bundleColumn), \(payloadColumn)
        FROM chat_message_join cmj
        JOIN message m ON m.ROWID = cmj.message_id
        LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE cmj.chat_id = ?
        \(associatedFilter)
        ORDER BY m.date DESC
        LIMIT 150
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw MessagesLibraryError.query
        }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, chatID)

        var bubbles: [MessageBubble] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let hasAttachment = sqlite3_column_int(statement, 5) != 0
            let messageID = sqlite3_column_int64(statement, 0)
            let rows = hasAttachment ? attachmentRows(db, messageID: messageID, columns: columns) : []
            var text = messageText(
                text: optionalStringColumn(statement, 1),
                attributed: dataColumn(statement, 2),
                hasAttachment: false
            )
            let images = imageAttachments(rows)
            let date = appleDate(sqlite3_column_int64(statement, 3))
            let calendar = calendarAttachments(rows)
            var events = calendar.events
            let files = fileAttachments(rows).filter { !calendar.paths.contains($0.url.path) }
            if events.isEmpty {
                let found = MessagesCalendarEventCache.shared.message(
                    id: messageID,
                    text: text,
                    payload: dataColumn(statement, 8),
                    bundleID: stringColumn(statement, 7),
                    date: date
                )
                events = found.events
                if found.replacesText { text = "" }
            }
            if text.isEmpty, images.isEmpty, files.isEmpty, events.isEmpty {
                text = attachmentLabel(rows)
            }
            bubbles.append(
                MessageBubble(
                    id: messageID,
                    text: text,
                    date: date,
                    isFromMe: sqlite3_column_int(statement, 4) != 0,
                    sender: stringColumn(statement, 6),
                    images: images,
                    files: files,
                    events: events
                )
            )
        }
        return bubbles.reversed()
    }

    private struct AttachmentColumns {
        var exists: Bool
        var uti: String
        var transferName: String
        var visible: String

        init(_ db: OpaquePointer) {
            exists = MessagesLibrary.columnExists(db, table: "message_attachment_join", column: "attachment_id")
            func column(_ name: String, _ fallback: String) -> String {
                MessagesLibrary.columnExists(db, table: "attachment", column: name)
                    ? "IFNULL(a.\(name), \(fallback))"
                    : fallback
            }
            uti = column("uti", "''")
            transferName = column("transfer_name", "''")
            visible = "AND \(column("hide_attachment", "0")) = 0"
        }
    }

    private struct AttachmentRow {
        var filename: String
        var mime: String
        var uti: String
        var transferName: String

        var name: String {
            transferName.isEmpty ? (filename as NSString).lastPathComponent : transferName
        }

        var isImage: Bool {
            if mime.hasPrefix("image/") { return true }
            if let type = UTType(uti), !uti.isEmpty, type.conforms(to: .image) { return true }
            return [filename, transferName].contains { path in
                MessagesImageCodec.isImageExtension((path as NSString).pathExtension)
            }
        }

        var isCalendar: Bool {
            MessagesCalendarEvents.isCalendarAttachment(filename: filename, name: transferName, mime: mime, uti: uti)
        }

        var isUnknownType: Bool {
            mime.isEmpty && (uti.isEmpty || uti == "public.data" || uti == "public.item")
        }
    }

    private static func attachmentRows(_ db: OpaquePointer, messageID: Int64, columns: AttachmentColumns) -> [AttachmentRow] {
        guard columns.exists, messageID != 0 else { return [] }
        let sql = """
        SELECT IFNULL(a.filename, ''), IFNULL(a.mime_type, ''), \(columns.uti), \(columns.transferName)
        FROM message_attachment_join maj
        JOIN attachment a ON a.ROWID = maj.attachment_id
        WHERE maj.message_id = ? \(columns.visible)
        ORDER BY a.ROWID
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, messageID)
        var rows: [AttachmentRow] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let row = AttachmentRow(
                filename: stringColumn(statement, 0),
                mime: stringColumn(statement, 1).lowercased(),
                uti: stringColumn(statement, 2),
                transferName: stringColumn(statement, 3)
            )
            if row.name.lowercased().hasSuffix(".pluginpayloadattachment") { continue }
            rows.append(row)
        }
        return rows
    }

    private static func attachmentLabel(_ rows: [AttachmentRow]) -> String {
        guard !rows.isEmpty else { return "" }
        let photos = rows.filter(\.isImage).count
        if photos == rows.count { return photos == 1 ? "Photo" : "\(photos) Photos" }
        if rows.allSatisfy(\.isCalendar) { return rows.count == 1 ? "Calendar Event" : "\(rows.count) Calendar Events" }
        return rows.count == 1 ? "Attachment" : "\(rows.count) Attachments"
    }

    /// Messages stores paths as ~/Library/Messages/Attachments/..., relative to the real home folder.
    private static func attachmentURL(_ filename: String) -> URL? {
        let raw = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let messages = messagesDirectoryURL().path
        var candidates: [String] = []
        if raw.hasPrefix("~/") {
            candidates.append(realHomeDirectory().path + String(raw.dropFirst(1)))
        } else if raw.hasPrefix("file://"), let url = URL(string: raw) {
            candidates.append(url.path)
        } else if raw.hasPrefix("/") {
            candidates.append(raw)
        } else {
            candidates.append(messages + "/" + raw)
        }
        if let range = raw.range(of: "Library/Messages/") {
            candidates.append(messages + "/" + String(raw[range.upperBound...]))
        }
        guard let found = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return nil }
        return URL(fileURLWithPath: found)
    }

    /// Image files attached to one Messages row, stacked down the thread.
    private static func imageAttachments(_ rows: [AttachmentRow]) -> [PlacedImageItem] {
        var images: [PlacedImageItem] = []
        var top = 0.0
        for row in rows where row.isImage || row.isUnknownType {
            guard let url = attachmentURL(row.filename),
                  var item = MessagesThreadImages.shared.item(for: url, name: row.name, requireImageType: !row.isImage)
            else { continue }
            item.y = top
            top += item.height + 20
            images.append(item)
        }
        return images
    }

    /// Calendar events attached to one Messages row, and the files they came from.
    private static func calendarAttachments(_ rows: [AttachmentRow]) -> (events: [MessageCalendarEvent], paths: Set<String>) {
        var events: [MessageCalendarEvent] = []
        var paths = Set<String>()
        for row in rows where !row.isImage {
            let declared = row.isCalendar
            guard declared || row.isUnknownType || row.mime.hasPrefix("text/") || row.mime == "application/octet-stream",
                  let url = attachmentURL(row.filename), !paths.contains(url.path),
                  let event = MessagesCalendarEventCache.shared.file(url, name: row.name, declared: declared)
            else { continue }
            events.append(event)
            paths.insert(url.path)
        }
        return (events, paths)
    }

    /// Files other than pictures attached to one Messages row.
    private static func fileAttachments(_ rows: [AttachmentRow]) -> [MessageFile] {
        var files: [MessageFile] = []
        for row in rows where !row.isImage {
            guard let url = attachmentURL(row.filename) else { continue }
            if row.isUnknownType,
               MessagesThreadImages.shared.item(for: url, name: row.name, requireImageType: true) != nil {
                continue
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            let file = MessageFile(url: url, name: row.name.isEmpty ? url.lastPathComponent : row.name)
            if !files.contains(file) { files.append(file) }
        }
        return files
    }

    private static func columnExists(_ db: OpaquePointer, table: String, column: String) -> Bool {
        let sql = "PRAGMA table_info(\(table))"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return false
        }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            if stringColumn(statement, 1) == column { return true }
        }
        return false
    }

    /// Removes the placeholder characters Messages puts where an attachment sits.
    private static func visibleText(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\u{FFFD}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func messageText(text: String?, attributed: Data?, hasAttachment: Bool) -> String {
        if let text {
            let trimmed = visibleText(text)
            if !trimmed.isEmpty { return trimmed }
            if text.contains("\u{FFFC}") { return hasAttachment ? "Attachment" : "" }
        }
        if let attributed, let decoded = textFromAttributedBody(attributed) {
            let trimmed = visibleText(decoded)
            if !trimmed.isEmpty { return trimmed }
        }
        return hasAttachment ? "Attachment" : ""
    }

    /// Pulls the plain string out of Messages’ attributedBody archive.
    private static func textFromAttributedBody(_ data: Data) -> String? {
        let marker = Data("NSString".utf8)
        guard let markerRange = data.range(of: marker) else { return readableFallback(data) }
        var index = markerRange.upperBound
        // Typed streams mark the string with '+' before the length and bytes.
        while index < data.count, data[index] != 0x2B {
            index += 1
        }
        guard index < data.count else { return readableFallback(data) }
        index += 1
        guard index < data.count else { return nil }
        var length = Int(data[index])
        index += 1
        if length == 0x81, index + 1 < data.count {
            length = Int(data[index]) | (Int(data[index + 1]) << 8)
            index += 2
        }
        guard length > 0, index + length <= data.count else { return readableFallback(data) }
        let slice = data.subdata(in: index..<(index + length))
        let decoded = String(data: slice, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let decoded, !decoded.isEmpty { return decoded }
        return readableFallback(data)
    }

    private static func readableFallback(_ data: Data) -> String? {
        guard let raw = String(data: data, encoding: .utf8) else { return nil }
        let cleaned = raw
            .components(separatedBy: CharacterSet.controlCharacters)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : String(cleaned.suffix(240))
    }

    private static func appleDate(_ value: Int64) -> Date {
        guard value != 0 else { return .distantPast }
        let seconds: Double
        if value > 1_000_000_000_000 || value < -1_000_000_000_000 {
            seconds = Double(value) / 1_000_000_000
        } else {
            seconds = Double(value)
        }
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    private static func stringColumn(_ statement: OpaquePointer, _ index: Int32) -> String {
        optionalStringColumn(statement, index) ?? ""
    }

    private static func optionalStringColumn(_ statement: OpaquePointer, _ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: pointer)
    }

    private static func dataColumn(_ statement: OpaquePointer, _ index: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(statement, index) else { return nil }
        let count = Int(sqlite3_column_bytes(statement, index))
        guard count > 0 else { return nil }
        return Data(bytes: bytes, count: count)
    }

    private static func appleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runAppleScript(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return "Messages could not be reached."
        }
        script.executeAndReturnError(&error)
        guard let error else { return nil }
        let message = (error[NSAppleScript.errorMessage] as? String) ?? "Messages refused the reply."
        if message.localizedCaseInsensitiveContains("not allowed")
            || message.localizedCaseInsensitiveContains("permission") {
            return "Allow DagoDesk to control Messages in System Settings → Privacy & Security → Automation, then send again."
        }
        return message
    }
}

private enum MessagesLibraryError: Error {
    case query
}
