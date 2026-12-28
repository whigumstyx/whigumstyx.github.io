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
}

struct MessagesAttachment: Identifiable, Hashable {
    var id: UUID
    var url: URL
    var name: String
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

    private var refreshTask: Task<Void, Never>?

    var selectedChat: MessageChat? {
        guard let selectedChatID else { return nil }
        return chats.first { $0.id == selectedChatID }
    }

    func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            let selected = self.selectedChatID
            let result = await Task.detached(priority: .utility) {
                MessagesLibrary.load(selectedChatID: selected)
            }.value
            guard !Task.isCancelled else { return }
            self.chats = result.chats
            self.bubbles = result.bubbles
            self.status = result.status
            self.needsPrivacyAccess = result.needsPrivacyAccess
            self.needsMessagesFolderAccess = result.needsMessagesFolderAccess
            if let selected, !result.chats.contains(where: { $0.id == selected }) {
                self.selectedChatID = nil
                self.bubbles = []
            }
        }
    }

    func selectChat(_ id: Int64?) {
        selectedChatID = id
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
        for url in urls {
            let file = url.standardizedFileURL
            guard file.isFileURL else { continue }
            if attachments.contains(where: { $0.url == file }) { continue }
            attachments.append(
                MessagesAttachment(id: UUID(), url: file, name: file.lastPathComponent)
            )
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
    }

    func replaceBubbleImages(bubbleID: Int64, images: [PlacedImageItem]) {
        guard let bubbleIndex = bubbles.firstIndex(where: { $0.id == bubbleID }) else { return }
        bubbles[bubbleIndex].images = images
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
        refresh()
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

    private struct OpenedDatabase {
        var db: OpaquePointer?
        var status: String
        var scopedURL: URL?

        func stopAccess() {
            scopedURL?.stopAccessingSecurityScopedResource()
        }
    }

    private static let bookmarkKey = "dagomail.messages.historyBookmark"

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
        if let bookmarked = databaseURLFromBookmark() {
            let opened = openSQLite(bookmarked.url)
            if opened != nil {
                return OpenedDatabase(db: opened, status: "", scopedURL: bookmarked.scopedRoot)
            }
            bookmarked.scopedRoot?.stopAccessingSecurityScopedResource()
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

    private static func databaseURLFromBookmark() -> (url: URL, scopedRoot: URL?)? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let resolved = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        let accessed = resolved.startAccessingSecurityScopedResource()
        let database: URL
        if resolved.lastPathComponent == "chat.db" {
            database = resolved
        } else if resolved.lastPathComponent == "Messages" || resolved.hasDirectoryPath {
            database = resolved.appendingPathComponent("chat.db")
        } else {
            database = resolved.deletingLastPathComponent().appendingPathComponent("chat.db")
        }
        if stale {
            saveAccessBookmark(for: resolved)
        }
        return (database, accessed ? resolved : nil)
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
               m.text, m.attributedBody, m.date, m.is_from_me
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

        var chats: [MessageChat] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = sqlite3_column_int64(statement, 0)
            let guid = stringColumn(statement, 1)
            let handle = stringColumn(statement, 2)
            let display = stringColumn(statement, 3)
            let service = stringColumn(statement, 4)
            let preview = messageText(
                text: optionalStringColumn(statement, 5),
                attributed: dataColumn(statement, 6),
                hasAttachment: false
            )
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
        let sql = """
        SELECT m.ROWID, m.text, m.attributedBody, m.date, m.is_from_me,
               IFNULL(m.cache_has_attachments, 0), IFNULL(h.id, '')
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
            let text = messageText(
                text: optionalStringColumn(statement, 1),
                attributed: dataColumn(statement, 2),
                hasAttachment: hasAttachment
            )
            let messageID = sqlite3_column_int64(statement, 0)
            bubbles.append(
                MessageBubble(
                    id: messageID,
                    text: text == "Attachment" ? "" : text,
                    date: appleDate(sqlite3_column_int64(statement, 3)),
                    isFromMe: sqlite3_column_int(statement, 4) != 0,
                    sender: stringColumn(statement, 6),
                    images: hasAttachment ? imageAttachments(db, messageID: messageID) : []
                )
            )
        }
        return bubbles.reversed()
    }

    /// Image files attached to one Messages row.
    private static func imageAttachments(_ db: OpaquePointer, messageID: Int64) -> [PlacedImageItem] {
        let sql = """
        SELECT a.filename, IFNULL(a.mime_type, '')
        FROM message_attachment_join maj
        JOIN attachment a ON a.ROWID = maj.attachment_id
        WHERE maj.message_id = ?
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, messageID)
        var images: [PlacedImageItem] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let filename = stringColumn(statement, 0)
            let mime = stringColumn(statement, 1).lowercased()
            let path = (filename as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path)
            guard mime.hasPrefix("image/") || PlacedImageItem.isImageFile(url) else { continue }
            guard let item = PlacedImageItem.load(url: url, at: CGPoint(x: 0, y: CGFloat(images.count) * 8)) else { continue }
            var sized = item
            sized.width = min(item.width, 180)
            sized.height = item.height * (sized.width / max(item.width, 1))
            images.append(sized)
        }
        return images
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

    private static func messageText(text: String?, attributed: Data?, hasAttachment: Bool) -> String {
        if let text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let attributed, let decoded = textFromAttributedBody(attributed), !decoded.isEmpty {
            return decoded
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
