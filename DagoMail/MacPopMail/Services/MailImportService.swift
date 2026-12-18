import AppKit
import Foundation
import UniformTypeIdentifiers

/// Import mail from other apps: `.eml`, Apple Mail `.emlx`, and `.mbox` (including Export Mailbox packages).
enum MailImportService {
    struct Result: Sendable {
        var imported: Int
        var skipped: Int
        var failed: Int
        var destinationName: String

        var summary: String {
            var parts: [String] = []
            if imported > 0 {
                parts.append("Imported \(imported) message\(imported == 1 ? "" : "s")")
            }
            if skipped > 0 {
                parts.append("\(skipped) already present")
            }
            if failed > 0 {
                parts.append("\(failed) failed")
            }
            if parts.isEmpty {
                return "No messages found to import."
            }
            return parts.joined(separator: ", ") + " → \(destinationName)."
        }
    }

    /// Shows an open panel for Apple Mail / Thunderbird / generic exports, then imports into `folder`.
    @MainActor
    static func presentOpenPanel(destination: MailFolder = .inbox) -> [URL]? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.message = "Choose Apple Mail exports (.eml, .emlx, .mbox) or folders of exported mail."
        panel.allowedContentTypes = allowedTypes
        panel.treatsFilePackagesAsDirectories = true
        let response = panel.runModal()
        guard response == .OK else { return nil }
        return panel.urls
    }

    static func importURLs(
        _ urls: [URL],
        into folder: MailFolder,
        destinationName: String,
        knownUIDLs: Set<String>
    ) -> (messages: [MailMessage], result: Result) {
        var collected: [MailMessage] = []
        var skipped = 0
        var failed = 0
        var seen = knownUIDLs

        let files = expandImportableFiles(from: urls)
        for file in files {
            let didAccess = file.startAccessingSecurityScopedResource()
            defer {
                if didAccess { file.stopAccessingSecurityScopedResource() }
            }
            do {
                let rawMessages = try loadRawMessages(from: file)
                for raw in rawMessages {
                    let uidl = importUIDL(for: raw, fileURL: file)
                    if seen.contains(uidl) {
                        skipped += 1
                        continue
                    }
                    var message = RFC822Parser.parse(raw, folder: folder, uidl: uidl)
                    message.isRead = true
                    collected.append(message)
                    seen.insert(uidl)
                }
            } catch {
                failed += 1
            }
        }

        return (
            collected,
            Result(
                imported: collected.count,
                skipped: skipped,
                failed: failed,
                destinationName: destinationName
            )
        )
    }

    // MARK: - File discovery

    private static var allowedTypes: [UTType] {
        var types: [UTType] = [.message, .data, .item, .folder, .package]
        if let eml = UTType(filenameExtension: "eml") { types.append(eml) }
        if let emlx = UTType(filenameExtension: "emlx") { types.append(emlx) }
        if let mbox = UTType(filenameExtension: "mbox") { types.append(mbox) }
        return types
    }

    private static func expandImportableFiles(from urls: [URL]) -> [URL] {
        var results: [URL] = []
        var visited = Set<String>()

        func walk(_ url: URL) {
            let path = url.resolvingSymlinksInPath().path
            guard !visited.contains(path) else { return }
            visited.insert(path)

            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return }

            if isDir.boolValue {
                // Apple Mail Export Mailbox → Folder.mbox (package or directory).
                if url.pathExtension.lowercased() == "mbox" {
                    if let mboxFile = findMboxPayload(in: url) {
                        results.append(mboxFile)
                    }
                }
                if let kids = try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for child in kids { walk(child) }
                }
                return
            }

            let ext = url.pathExtension.lowercased()
            if ["eml", "emlx", "mbox"].contains(ext) {
                results.append(url)
            }
        }

        for url in urls { walk(url) }
        return results.sorted { $0.path.localizedCaseInsensitiveCompare($1.path) == .orderedAscending }
    }

    /// Inside a `.mbox` package, find the raw mbox data file.
    private static func findMboxPayload(in package: URL) -> URL? {
        let name = package.deletingPathExtension().lastPathComponent
        let candidates = [
            package.appendingPathComponent("mbox"),
            package.appendingPathComponent(name),
            package.appendingPathComponent("Messages").appendingPathComponent("mbox")
        ]
        for candidate in candidates where FileManager.default.isReadableFile(atPath: candidate.path) {
            return candidate
        }
        // Some exports are a single file that still ends in .mbox but is not a directory.
        if FileManager.default.isReadableFile(atPath: package.path),
           !((try? package.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false) {
            return package
        }
        return nil
    }

    // MARK: - Loaders

    private static func loadRawMessages(from url: URL) throws -> [String] {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "eml":
            return [try loadEML(url)]
        case "emlx":
            return [try loadEMLX(url)]
        case "mbox":
            return try loadMBOX(url)
        default:
            // Treat as RFC822 if it looks like headers.
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("\n\n") || text.contains("\r\n\r\n") {
                return [text]
            }
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private static func loadEML(_ url: URL) throws -> String {
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            return utf8
        }
        // Apple Mail / legacy saves are often Latin-1 / Windows-1252.
        let data = try Data(contentsOf: url)
        return String(decoding: data, as: UTF8.self)
    }

    /// Apple Mail `.emlx`: first line is byte length of the RFC822 message, then the message bytes, then a plist.
    private static func loadEMLX(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        guard let asString = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let lines = asString.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = lines.first else { throw CocoaError(.fileReadCorruptFile) }
        let lengthLine = first.trimmingCharacters(in: .whitespacesAndNewlines)
        if let byteCount = Int(lengthLine), byteCount > 0, data.count > lengthLine.utf8.count + 1 {
            // Prefer exact byte slice after the length line + newline.
            let prefix = Array(data)
            var offset = 0
            while offset < prefix.count, prefix[offset] != 0x0A { offset += 1 }
            offset += 1 // skip \n
            let end = min(prefix.count, offset + byteCount)
            if end > offset {
                let slice = Data(prefix[offset..<end])
                return String(decoding: slice, as: UTF8.self)
            }
        }
        // Fallback: drop length line and strip trailing plist if present.
        if lines.count > 1 {
            var body = String(lines[1])
            if let plist = body.range(of: "<?xml"), plist.lowerBound > body.startIndex {
                body = String(body[..<plist.lowerBound])
            } else if let plist = body.range(of: "<!DOCTYPE plist"), plist.lowerBound > body.startIndex {
                body = String(body[..<plist.lowerBound])
            }
            return body
        }
        return asString
    }

    private static func loadMBOX(_ url: URL) throws -> [String] {
        let text: String
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            text = utf8
        } else {
            let data = try Data(contentsOf: url)
            text = String(decoding: data, as: UTF8.self)
        }
        return splitMBOX(text)
    }

    /// Split classic mbox (From_ separators). Unescape `>From ` at line starts inside bodies.
    static func splitMBOX(_ text: String) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        var messages: [String] = []
        var current: [String] = []
        var started = false

        func flush() {
            guard started else { return }
            let joined = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                messages.append(joined)
            }
            current = []
        }

        for line in lines {
            let asString = String(line)
            if asString.hasPrefix("From ") {
                flush()
                started = true
                // Skip the mbox From_ envelope line itself.
                continue
            }
            if started {
                if asString.hasPrefix(">From ") {
                    current.append(String(asString.dropFirst())) // unescape
                } else {
                    current.append(asString)
                }
            }
        }
        flush()
        return messages
    }

    // MARK: - Identity

    private static func importUIDL(for raw: String, fileURL: URL) -> String {
        if let messageID = extractHeader(named: "message-id", from: raw) {
            let cleaned = messageID
                .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                return "import:\(cleaned.lowercased())"
            }
        }
        let digest = stableHash(raw)
        return "import:file:\(fileURL.lastPathComponent.lowercased()):\(digest)"
    }

    private static func extractHeader(named name: String, from raw: String) -> String? {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let headerBlock = normalized.split(separator: "\n\n", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init) ?? normalized
        let unfolded = headerBlock.replacingOccurrences(of: "\n[ \t]+", with: " ", options: .regularExpression)
        let needle = name.lowercased() + ":"
        for line in unfolded.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix(needle) {
                return String(trimmed.dropFirst(needle.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 5381
        for byte in text.utf8.prefix(8_000) {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return String(hash, radix: 16)
    }
}
