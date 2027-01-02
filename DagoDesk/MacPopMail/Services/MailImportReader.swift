import Foundation

/// Finds and reads mailboxes on disk. Runs off the main thread.
enum MailImportReader {
    /// One level of the folder path an imported mailbox lands in.
    struct FolderStep: Hashable, Sendable {
        var name: String
        var source: String
    }

    enum FileKind: Sendable {
        case mbox
        case eml
        case emlx
    }

    struct ImportFile: Sendable {
        var url: URL
        var kind: FileKind
        var size: Int
    }

    struct Mailbox: Sendable {
        var path: [FolderStep]
        var files: [ImportFile]
    }

    struct Discovery: Sendable {
        var mailboxes: [Mailbox] = []
        var problems: [String] = []
    }

    struct ImportedMailbox: Sendable {
        var path: [FolderStep]
        /// Each message's `popUIDL` holds its identity inside the mailbox.
        var messages: [MailMessage]
        var duplicates: Int
    }

    struct Output: Sendable {
        var mailboxes: [ImportedMailbox] = []
        var problems: [String] = []
        var unreadable = 0
        var cancelled = false
    }

    struct Progress: Sendable {
        var mailbox: String
        var messages: Int
        var fraction: Double
    }

    final class Cancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    // MARK: - Reading

    /// `known` maps a mailbox source path to identities already imported from it.
    static func read(
        _ urls: [URL],
        known: [String: Set<String>],
        cancellation: Cancellation,
        progress: @Sendable (Progress) -> Void
    ) -> Output {
        progress(Progress(mailbox: "", messages: 0, fraction: 0))
        let discovery = discover(urls)
        var output = Output(problems: discovery.problems)
        let total = max(1, discovery.mailboxes.reduce(0) { $0 + $1.files.reduce(0) { $0 + $1.size } })
        var done = 0
        var count = 0
        var lastReport = Date.distantPast

        for mailbox in discovery.mailboxes {
            guard let leaf = mailbox.path.last else { continue }
            var seen = known[leaf.source] ?? []
            var messages: [MailMessage] = []
            var duplicates = 0

            func report(_ offset: Int) {
                let now = Date()
                guard now.timeIntervalSince(lastReport) > 0.1 else { return }
                lastReport = now
                progress(Progress(
                    mailbox: leaf.name,
                    messages: count,
                    fraction: min(1, Double(done + offset) / Double(total))
                ))
            }

            func accept(_ raw: RawMessage) {
                let identity = identity(of: raw.data)
                guard seen.insert(identity).inserted else {
                    duplicates += 1
                    return
                }
                var message = RFC822Parser.parseImported(
                    data: raw.data,
                    uidl: identity,
                    fallbackDate: raw.fallbackDate,
                    envelopeFrom: raw.envelopeFrom
                )
                if raw.flagged { message.flagColor = .orange }
                if !raw.attachments.isEmpty {
                    message.attachments.append(contentsOf: raw.attachments)
                    message.remoteHasAttachments = true
                }
                messages.append(message)
                count += 1
            }

            report(0)
            for file in mailbox.files {
                if cancellation.isCancelled {
                    output.cancelled = true
                    return output
                }
                do {
                    let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
                    let modified = (try? file.url.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate
                    switch file.kind {
                    case .mbox:
                        var found = 0
                        forEachMboxMessage(in: data, fallbackDate: modified) { raw, offset in
                            found += 1
                            accept(raw)
                            report(offset)
                            return !cancellation.isCancelled
                        }
                        if found == 0, !data.isEmpty {
                            if looksLikeMessage(data) {
                                accept(RawMessage(data: data, fallbackDate: modified))
                            } else {
                                output.unreadable += 1
                                output.problems.append("“\(leaf.name)” has no messages in mbox format.")
                            }
                        }
                    case .eml:
                        guard !data.isEmpty else { break }
                        accept(RawMessage(data: data, fallbackDate: modified))
                    case .emlx:
                        if let raw = readEMLX(data, url: file.url, fallbackDate: modified) {
                            accept(raw)
                        }
                    }
                } catch {
                    output.unreadable += 1
                    if output.problems.count < 8 {
                        output.problems.append(problem(reading: file.url, error: error))
                    }
                }
                done += file.size
                report(0)
            }
            if !messages.isEmpty || duplicates > 0 {
                output.mailboxes.append(ImportedMailbox(path: mailbox.path, messages: messages, duplicates: duplicates))
            }
        }
        output.cancelled = cancellation.isCancelled
        return output
    }

    struct RawMessage {
        var data: Data
        var fallbackDate: Date?
        var envelopeFrom: String?
        var flagged = false
        var attachments: [MailAttachment] = []
    }

    // MARK: - Discovery

    static func discover(_ urls: [URL]) -> Discovery {
        var walker = Walker()
        for url in urls {
            walker.addSelection(url)
        }
        return walker.discovery
    }

    private struct Walker {
        var discovery = Discovery()
        private var visited = Set<String>()
        private var indexBySource: [String: Int] = [:]

        mutating func addSelection(_ url: URL) {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            guard let isDirectory = values?.isDirectory else {
                discovery.problems.append(problem(reading: url, error: nil))
                return
            }
            if isDirectory {
                if url.pathExtension.lowercased() != "mbox", let enclosing = enclosingMailbox(of: url) {
                    // A Messages or Data folder inside an Apple Mail .mbox folder.
                    let step = folderStep(for: enclosing)
                    var files: [ImportFile] = []
                    collectStoredMessages(in: url, into: &files, depth: 0)
                    add(files, at: [step])
                    return
                }
                walkDirectory(url, ancestors: [], depth: 0, selected: true)
                return
            }
            guard let kind = fileKind(url, selected: true) else {
                discovery.problems.append("“\(url.lastPathComponent)” isn’t a mailbox or email file.")
                return
            }
            let file = importFile(url, kind: kind)
            let parent = url.deletingLastPathComponent()
            switch kind {
            case .mbox:
                add([file], at: [mboxFileStep(url)])
            case .eml, .emlx:
                let owner = enclosingMailbox(of: parent) ?? parent
                add([file], at: [folderStep(for: owner)])
            }
        }

        private mutating func add(_ files: [ImportFile], at path: [FolderStep]) {
            guard let leaf = path.last else { return }
            let fresh = files.filter { visited.insert(sourceKey($0.url)).inserted }
            guard !fresh.isEmpty else { return }
            if let index = indexBySource[leaf.source] {
                discovery.mailboxes[index].files.append(contentsOf: fresh)
            } else {
                indexBySource[leaf.source] = discovery.mailboxes.count
                discovery.mailboxes.append(Mailbox(path: path, files: fresh))
            }
        }

        private mutating func walkDirectory(_ url: URL, ancestors: [FolderStep], depth: Int, selected: Bool) {
            guard depth < 24, visited.insert("dir:" + sourceKey(url)).inserted else { return }
            let children: [Entry]
            do {
                children = try list(url)
            } catch {
                if discovery.problems.count < 8 {
                    discovery.problems.append(problem(reading: url, error: error))
                }
                return
            }

            let name = url.lastPathComponent
            let isPackage = url.pathExtension.lowercased() == "mbox"
            let payload = packagePayload(in: url, children: children, isPackage: isPackage)
            // Apple Mail's account folders are named by UUID; leave that level out of the sidebar.
            let transparent = !isPackage && !selected && UUID(uuidString: name) != nil
            let here = transparent ? ancestors : ancestors + [folderStep(for: url)]

            if isPackage || payload != nil {
                var files: [ImportFile] = []
                if let payload {
                    files.append(importFile(payload, kind: .mbox))
                } else {
                    for child in children {
                        if child.isDirectory {
                            if isStorageFolder(child.url) {
                                collectStoredMessages(in: child.url, into: &files, depth: 0)
                            }
                        } else if let kind = fileKind(child.url, selected: false), kind != .mbox {
                            files.append(importFile(child.url, kind: kind))
                        }
                    }
                }
                add(files, at: here)
                for child in children where child.isDirectory && !isStorageFolder(child.url) {
                    walkDirectory(child.url, ancestors: here, depth: depth + 1, selected: false)
                }
                return
            }

            var loose: [ImportFile] = []
            for child in children where !child.isDirectory {
                guard let kind = fileKind(child.url, selected: false) else { continue }
                let file = importFile(child.url, kind: kind)
                if kind == .mbox {
                    add([file], at: here + [mboxFileStep(child.url)])
                } else {
                    loose.append(file)
                }
            }
            if !loose.isEmpty {
                add(loose, at: here.isEmpty ? [folderStep(for: url)] : here)
            }
            for child in children where child.isDirectory {
                let lower = child.url.lastPathComponent.lowercased()
                if lower == "__macosx" || lower == "attachments" { continue }
                if child.isPackage, child.url.pathExtension.lowercased() != "mbox" { continue }
                walkDirectory(child.url, ancestors: here, depth: depth + 1, selected: false)
            }
        }

        private mutating func collectStoredMessages(in url: URL, into files: inout [ImportFile], depth: Int) {
            guard depth < 16, url.lastPathComponent.lowercased() != "attachments" else { return }
            let children: [Entry]
            do {
                children = try list(url)
            } catch {
                if discovery.problems.count < 8 {
                    discovery.problems.append(problem(reading: url, error: error))
                }
                return
            }
            for child in children {
                if child.isDirectory {
                    if child.url.lastPathComponent.lowercased() == "attachments" { continue }
                    collectStoredMessages(in: child.url, into: &files, depth: depth + 1)
                } else if let kind = fileKind(child.url, selected: false), kind != .mbox {
                    files.append(importFile(child.url, kind: kind))
                }
            }
        }
    }

    private struct Entry {
        var url: URL
        var isDirectory: Bool
        var isPackage: Bool
    }

    private static func list(_ url: URL) throws -> [Entry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
        var entries: [Entry] = []
        for child in contents {
            let values = try? child.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true { continue }
            entries.append(Entry(
                url: child,
                isDirectory: values?.isDirectory ?? false,
                isPackage: values?.isPackage ?? false
            ))
        }
        return entries.sorted {
            $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    private static func packagePayload(in url: URL, children: [Entry], isPackage: Bool) -> URL? {
        let files = children.filter { !$0.isDirectory }
        if let mbox = files.first(where: { $0.url.lastPathComponent.lowercased() == "mbox" }) {
            return mbox.url
        }
        guard isPackage else { return nil }
        let own = url.deletingPathExtension().lastPathComponent.lowercased()
        for file in files {
            let name = file.url.lastPathComponent.lowercased()
            if name == "table_of_contents" || name.hasSuffix(".plist") { continue }
            let ext = file.url.pathExtension.lowercased()
            if ext == "eml" || ext == "emlx" { continue }
            if name == own || ext == "mbox" || startsWithEnvelope(file.url) {
                return file.url
            }
        }
        return nil
    }

    /// Folders Apple Mail uses to store .emlx files inside an .mbox folder.
    private static func isStorageFolder(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        if ["messages", "data", "attachments"].contains(lower) { return true }
        if UUID(uuidString: name) != nil { return true }
        return !name.isEmpty && name.allSatisfy(\.isNumber)
    }

    private static func enclosingMailbox(of url: URL) -> URL? {
        var current = url
        for _ in 0..<16 {
            if current.pathExtension.lowercased() == "mbox" { return current }
            guard isStorageFolder(current) else { return nil }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return nil }
            current = parent
        }
        return nil
    }

    private static func fileKind(_ url: URL, selected: Bool) -> FileKind? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "mbox", "mbx": return .mbox
        case "eml": return .eml
        case "emlx": return .emlx
        default: break
        }
        let name = url.lastPathComponent.lowercased()
        if name == "table_of_contents" { return nil }
        if name == "mbox" { return .mbox }
        // Thunderbird and Unix mailboxes often have no extension.
        if ext.isEmpty || selected {
            if startsWithEnvelope(url) { return .mbox }
        }
        if selected, let head = head(of: url), looksLikeMessage(head) { return .eml }
        return nil
    }

    private static func importFile(_ url: URL, kind: FileKind) -> ImportFile {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ImportFile(url: url, kind: kind, size: max(size, 1))
    }

    private static func sourceKey(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    private static func folderStep(for url: URL) -> FolderStep {
        let ext = url.pathExtension.lowercased()
        var name = ["mbox", "mbx", "sbd"].contains(ext)
            ? url.deletingPathExtension().lastPathComponent
            : url.lastPathComponent
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return FolderStep(name: name.isEmpty || name == "/" ? "Imported Mail" : name, source: sourceKey(url))
    }

    private static func mboxFileStep(_ url: URL) -> FolderStep {
        let parent = url.deletingLastPathComponent()
        if url.lastPathComponent.lowercased() == "mbox" || parent.pathExtension.lowercased() == "mbox" {
            return folderStep(for: parent)
        }
        return folderStep(for: url)
    }

    private static func head(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: 4096)
    }

    private static func startsWithEnvelope(_ url: URL) -> Bool {
        guard let data = head(of: url) else { return false }
        let bytes = [UInt8](data)
        let start = contentStart(bytes)
        guard hasPrefix(bytes, at: start, fromPrefix) else { return false }
        let lineEnd = endOfLine(bytes, from: start)
        guard lineEnd < bytes.count else { return false }
        let next = lineEnd + 1
        return isHeaderLine(bytes, from: next, to: endOfLine(bytes, from: next))
    }

    private static func looksLikeMessage(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(4096))
        let start = contentStart(bytes)
        guard isHeaderLine(bytes, from: start, to: endOfLine(bytes, from: start)) else { return false }
        let headers = headerBlock(Data(bytes[start...]))
        return ["from", "to", "subject", "date", "message-id", "received", "return-path", "mime-version"]
            .contains { headers[$0] != nil }
    }

    private static func problem(reading url: URL, error: Error?) -> String {
        let name = url.lastPathComponent
        if url.path.contains("/Library/Mail") {
            return "macOS blocked access to “\(name)” in Apple Mail’s storage. In Apple Mail, choose Mailbox → Export Mailbox…, then import the exported .mbox."
        }
        if let error = error as NSError?,
           error.code == NSFileReadNoPermissionError || error.code == Int(EPERM) || error.code == Int(EACCES) {
            return "DagoDesk doesn’t have permission to read “\(name)”. Choose it again with Mailbox → Import Messages…."
        }
        if let error {
            return "Couldn’t read “\(name)”: \(error.localizedDescription)"
        }
        return "Couldn’t open “\(name)”."
    }

    // MARK: - mbox

    private static let fromPrefix = Array("From ".utf8)

    /// Calls `body` with each message in an mbox file until `body` returns false.
    static func forEachMboxMessage(
        in data: Data,
        fallbackDate: Date? = nil,
        _ body: (RawMessage, Int) -> Bool
    ) {
        var bytes = [UInt8](data)
        if !bytes.contains(0x0A), bytes.contains(0x0D) {
            bytes = bytes.map { $0 == 0x0D ? 0x0A : $0 }
        }
        var cursor = contentStart(bytes)
        guard hasPrefix(bytes, at: cursor, fromPrefix) else { return }
        var current: [UInt8] = []
        var envelope: String?
        var previousBlank = true

        func flush(_ offset: Int) -> Bool {
            guard let line = envelope else { return true }
            defer { current.removeAll(keepingCapacity: true) }
            var end = current.count
            while end > 0, current[end - 1] == 0x0A || current[end - 1] == 0x0D { end -= 1 }
            guard end > 0 else { return true }
            let (sender, date) = parseEnvelope(line)
            let raw = RawMessage(
                data: Data(current[0..<end]),
                fallbackDate: date ?? fallbackDate,
                envelopeFrom: sender
            )
            return body(raw, offset)
        }

        while cursor < bytes.count {
            let lineEnd = endOfLine(bytes, from: cursor)
            let next = min(lineEnd + 1, bytes.count)
            var contentEnd = lineEnd
            if contentEnd > cursor, bytes[contentEnd - 1] == 0x0D { contentEnd -= 1 }

            if bytes[cursor] == 0x46, hasPrefix(bytes, at: cursor, fromPrefix),
               isSeparator(bytes, start: cursor, end: contentEnd, next: next,
                           first: envelope == nil, previousBlank: previousBlank) {
                if !flush(cursor) { return }
                envelope = String(decoding: bytes[cursor..<contentEnd], as: UTF8.self)
                previousBlank = false
                cursor = next
                continue
            }
            if envelope != nil {
                var start = cursor
                if bytes[cursor] == 0x3E {
                    var probe = cursor
                    while probe < contentEnd, bytes[probe] == 0x3E { probe += 1 }
                    if hasPrefix(bytes, at: probe, fromPrefix) { start += 1 }
                }
                current.append(contentsOf: bytes[start..<contentEnd])
                current.append(0x0A)
            }
            previousBlank = contentEnd == cursor
            cursor = next
        }
        _ = flush(bytes.count)
    }

    private static func isSeparator(
        _ bytes: [UInt8],
        start: Int,
        end: Int,
        next: Int,
        first: Bool,
        previousBlank: Bool
    ) -> Bool {
        if first { return true }
        guard next < bytes.count, isHeaderLine(bytes, from: next, to: endOfLine(bytes, from: next)) else {
            return false
        }
        let line = String(decoding: bytes[start..<end], as: UTF8.self)
        let fields = line.split(separator: " ")
        guard fields.count >= 2 else { return false }
        let hasClock = fields.contains { field in
            field.contains(":") && field.first?.isNumber == true
        }
        if hasClock { return true }
        return previousBlank && (fields[1].contains("@") || fields.count == 2)
    }

    private static func parseEnvelope(_ line: String) -> (String?, Date?) {
        let fields = line.split(separator: " ", maxSplits: 2)
        guard fields.count >= 2 else { return (nil, nil) }
        let sender = String(fields[1])
        let date = fields.count > 2 ? RFC822Parser.mailDate(String(fields[2])) : nil
        return (sender, date)
    }

    // MARK: - emlx

    static func readEMLX(_ data: Data, url: URL, fallbackDate: Date?) -> RawMessage? {
        let bytes = [UInt8](data)
        let lineEnd = endOfLine(bytes, from: 0)
        let lengthText = String(decoding: bytes[0..<lineEnd], as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var message: ArraySlice<UInt8>
        var trailer = Data()
        if let length = Int(lengthText), length >= 0, lineEnd < bytes.count {
            let start = lineEnd + 1
            let end = min(bytes.count, start + length)
            message = bytes[start..<end]
            trailer = Data(bytes[end...])
        } else {
            message = bytes[...]
            if let range = data.range(of: Data("<?xml".utf8), options: .backwards),
               data.range(of: Data("<plist".utf8), in: range.lowerBound..<data.endIndex) != nil {
                let cut = range.lowerBound - data.startIndex
                message = bytes[0..<cut]
                trailer = Data(bytes[cut...])
            }
        }
        guard !message.isEmpty else { return nil }

        var raw = RawMessage(data: Data(message), fallbackDate: fallbackDate)
        if !trailer.isEmpty,
           let plist = try? PropertyListSerialization.propertyList(from: trailer, format: nil) as? [String: Any] {
            if let flags = (plist["flags"] as? NSNumber)?.int64Value {
                if flags & 0x02 != 0 { return nil }
                raw.flagged = flags & 0x10 != 0
            }
            for key in ["date-received", "date-sent"] {
                if let seconds = (plist[key] as? NSNumber)?.doubleValue, seconds > 0 {
                    raw.fallbackDate = Date(timeIntervalSince1970: seconds)
                    break
                }
            }
        }
        if url.lastPathComponent.lowercased().hasSuffix(".partial.emlx") {
            raw.attachments = storedAttachments(for: url)
        }
        return raw
    }

    /// Apple Mail keeps the attachments of `123.partial.emlx` in `Attachments/123/<part>/`.
    private static func storedAttachments(for url: URL) -> [MailAttachment] {
        let id = url.lastPathComponent.split(separator: ".").first.map(String.init) ?? ""
        let folder = url.deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
        guard !id.isEmpty,
              let enumerator = FileManager.default.enumerator(
                  at: folder,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]
              ) else { return [] }
        var attachments: [MailAttachment] = []
        for case let file as URL in enumerator {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let data = try? Data(contentsOf: file), !data.isEmpty else { continue }
            attachments.append(MailAttachment(
                filename: file.lastPathComponent,
                mimeType: mimeType(for: file),
                byteCount: data.count,
                contentBase64: data.base64EncodedString()
            ))
        }
        return attachments
    }

    private static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pdf": return "application/pdf"
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "gif": return "image/gif"
        case "heic": return "image/heic"
        case "txt": return "text/plain"
        case "ics": return "text/calendar"
        case "zip": return "application/zip"
        case "doc": return "application/msword"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "mp3": return "audio/mpeg"
        case "mov": return "video/quicktime"
        case "mp4": return "video/mp4"
        default: return "application/octet-stream"
        }
    }

    // MARK: - Identity

    static func identity(of data: Data) -> String {
        if let raw = headerBlock(data)["message-id"] {
            var id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let open = id.firstIndex(of: "<"), let close = id[open...].firstIndex(of: ">") {
                id = String(id[id.index(after: open)..<close])
            }
            id = MailMessage.normalizeMessageID(id)
            if !id.isEmpty { return "id:" + id }
        }
        var a: UInt64 = 0xcbf2_9ce4_8422_2325
        var b: UInt64 = 0x8422_2325_cbf2_9ce4
        var length = 0
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var end = buffer.count
            while end > 0, buffer[end - 1] == 0x0A || buffer[end - 1] == 0x0D || buffer[end - 1] == 0x20 { end -= 1 }
            for byte in buffer[0..<end] where byte != 0x0D {
                a = (a ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
                b = (b &+ UInt64(byte)) &* 0x9e37_79b9_7f4a_7c15
                b ^= b >> 29
                length += 1
            }
        }
        return "hash:\(String(a, radix: 16))\(String(b, radix: 16))-\(length)"
    }

    private static func headerBlock(_ data: Data) -> [String: String] {
        var bytes: [UInt8] = []
        var previous: UInt8 = 0
        for byte in data.prefix(256 * 1024) {
            if byte == 0x0D { continue }
            if byte == 0x0A, previous == 0x0A { break }
            bytes.append(byte)
            previous = byte
        }
        let text = String(decoding: bytes, as: UTF8.self)
        var headers: [String: String] = [:]
        var key: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = line.first, first == " " || first == "\t" {
                if let key { headers[key, default: ""] += " " + line.trimmingCharacters(in: .whitespaces) }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else {
                key = nil
                continue
            }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if headers[name] != nil {
                key = nil
                continue
            }
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            key = name
        }
        return headers
    }

    // MARK: - Bytes

    private static func contentStart(_ bytes: [UInt8]) -> Int {
        var index = 0
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { index = 3 }
        while index < bytes.count, bytes[index] == 0x0A || bytes[index] == 0x0D { index += 1 }
        return index
    }

    private static func endOfLine(_ bytes: [UInt8], from start: Int) -> Int {
        var index = start
        while index < bytes.count, bytes[index] != 0x0A { index += 1 }
        return index
    }

    private static func hasPrefix(_ bytes: [UInt8], at start: Int, _ prefix: [UInt8]) -> Bool {
        guard start + prefix.count <= bytes.count else { return false }
        for offset in 0..<prefix.count where bytes[start + offset] != prefix[offset] {
            return false
        }
        return true
    }

    private static func isHeaderLine(_ bytes: [UInt8], from start: Int, to end: Int) -> Bool {
        guard start < end else { return false }
        var index = start
        while index < end {
            let byte = bytes[index]
            if byte == 0x3A { return index > start }
            guard byte > 0x20, byte < 0x7F else { return false }
            index += 1
        }
        return false
    }
}
