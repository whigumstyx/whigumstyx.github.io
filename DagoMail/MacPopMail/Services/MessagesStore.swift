import AppKit
import Foundation
import SQLite3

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
    @Published var draft = ""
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
            if let selected, !result.chats.contains(where: { $0.id == selected }) {
                self.selectedChatID = nil
                self.bubbles = []
            }
        }
    }

    func selectChat(_ id: Int64?) {
        selectedChatID = id
        draft = ""
        refresh()
    }

    func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let chat = selectedChat, !isSending else { return }
        isSending = true
        status = nil
        // AppleScript to Messages has to run on the main thread.
        let error = MessagesLibrary.send(text, chat: chat)
        isSending = false
        if let error {
            status = error
        } else {
            draft = ""
            refresh()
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
}

private enum MessagesLibrary {
    struct LoadResult: Sendable {
        var chats: [MessageChat]
        var bubbles: [MessageBubble]
        var status: String?
        var needsPrivacyAccess: Bool
    }

    static func load(selectedChatID: Int64?) -> LoadResult {
        guard let dbURL = databaseURL() else {
            return LoadResult(
                chats: [],
                bubbles: [],
                status: "Messages history was not found. Open Messages on this Mac and sign in with your Apple ID.",
                needsPrivacyAccess: false
            )
        }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        let opened = sqlite3_open_v2(dbURL.path, &db, flags, nil)
        guard opened == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return LoadResult(
                chats: [],
                bubbles: [],
                status: "DagoMail cannot read Messages yet. Grant Full Disk Access to DagoMail, then click Refresh.",
                needsPrivacyAccess: true
            )
        }
        defer { sqlite3_close(db) }

        do {
            let chats = try loadChats(db)
            let bubbles: [MessageBubble]
            if let selectedChatID {
                bubbles = try loadBubbles(db, chatID: selectedChatID)
            } else {
                bubbles = []
            }
            let status = chats.isEmpty ? "No conversations are in Messages on this Mac yet." : nil
            return LoadResult(chats: chats, bubbles: bubbles, status: status, needsPrivacyAccess: false)
        } catch {
            return LoadResult(
                chats: [],
                bubbles: [],
                status: "Messages history could not be read. Grant Full Disk Access to DagoMail, then click Refresh.",
                needsPrivacyAccess: true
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
            return "Messages could not send that reply. Allow DagoMail to control Messages in System Settings → Privacy & Security → Automation."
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

    private static func databaseURL() -> URL? {
        let home = NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
        let url = URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Messages/chat.db")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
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
            bubbles.append(
                MessageBubble(
                    id: sqlite3_column_int64(statement, 0),
                    text: text,
                    date: appleDate(sqlite3_column_int64(statement, 3)),
                    isFromMe: sqlite3_column_int(statement, 4) != 0,
                    sender: stringColumn(statement, 6)
                )
            )
        }
        return bubbles.reversed()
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
            return "Allow DagoMail to control Messages in System Settings → Privacy & Security → Automation, then send again."
        }
        return message
    }
}

private enum MessagesLibraryError: Error {
    case query
}
