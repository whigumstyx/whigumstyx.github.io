import AppKit
import Foundation
import UniformTypeIdentifiers

/// Reads Safari, Chrome, Firefox, and Edge bookmark exports, plus a Safari Bookmarks.plist.
enum BrowserFavoritesImport {
    struct Bookmark: Equatable {
        var title: String
        var urlString: String
    }

    enum ReadFailure: Error {
        case unreadable
    }

    /// File picker, then import. Cancel leaves favorites unchanged.
    @MainActor
    static func chooseAndImport() {
        guard let url = chooseFile() else { return }
        importFile(at: url)
    }

    @MainActor
    static func importFile(at url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let bookmarks = try readBookmarks(from: url)
            let result = BrowserFavoritesStore.shared.importBookmarks(bookmarks)
            NotificationCenter.default.post(name: .dagoDeskShowBrowserFavorites, object: nil)
            presentStatus(added: result.added, skipped: result.skipped)
        } catch {
            presentUnreadable()
        }
    }

    static func readBookmarks(from url: URL) throws -> [Bookmark] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ReadFailure.unreadable
        }
        guard !data.isEmpty else { throw ReadFailure.unreadable }

        if looksLikePropertyList(data, url: url) {
            return try bookmarksFromPropertyList(data)
        }
        guard let html = decodeText(data) else { throw ReadFailure.unreadable }
        return bookmarksFromHTML(html)
    }

    private static func chooseFile() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Import"
        panel.title = "Import Favorites"
        panel.message = "Choose an HTML bookmarks file from Safari, Chrome, Firefox, or Edge, or a Safari Bookmarks.plist."
        var types: [UTType] = [.html, .propertyList]
        if let htm = UTType(filenameExtension: "htm") {
            types.append(htm)
        }
        if let plist = UTType(filenameExtension: "plist") {
            types.append(plist)
        }
        panel.allowedContentTypes = types
        panel.allowsOtherFileTypes = true
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private static func looksLikePropertyList(_ data: Data, url: URL) -> Bool {
        if url.pathExtension.lowercased() == "plist" { return true }
        if data.starts(with: [0x62, 0x70, 0x6C, 0x69, 0x73, 0x74]) { return true } // bplist
        guard let prefix = String(data: data.prefix(256), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        else { return false }
        return prefix.hasPrefix("<?xml") && prefix.contains("<plist")
            || prefix.hasPrefix("<plist")
    }

    private static func bookmarksFromPropertyList(_ data: Data) throws -> [Bookmark] {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw ReadFailure.unreadable
        }
        var bookmarks: [Bookmark] = []
        collectPropertyListBookmarks(object, into: &bookmarks)
        return bookmarks
    }

    private static func collectPropertyListBookmarks(_ node: Any, into bookmarks: inout [Bookmark]) {
        if let array = node as? [Any] {
            for child in array {
                collectPropertyListBookmarks(child, into: &bookmarks)
            }
            return
        }
        guard let dict = node as? [String: Any] else { return }

        let type = (dict["WebBookmarkType"] as? String) ?? ""
        if type == "WebBookmarkTypeProxy" {
            return
        }
        let folderTitle = (dict["Title"] as? String) ?? ""
        if folderTitle == "History" {
            return
        }

        if type == "WebBookmarkTypeLeaf" || dict["URLString"] is String {
            let url = (dict["URLString"] as? String) ?? ""
            let title = propertyListTitle(dict)
            bookmarks.append(Bookmark(title: title, urlString: url))
            return
        }

        if let children = dict["Children"] {
            collectPropertyListBookmarks(children, into: &bookmarks)
        }
    }

    private static func propertyListTitle(_ dict: [String: Any]) -> String {
        if let uri = dict["URIDictionary"] as? [String: Any],
           let title = uri["title"] as? String {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let title = dict["Title"] as? String {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func decodeText(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16) { return utf16 }
        if let latin1 = String(data: data, encoding: .isoLatin1) { return latin1 }
        return String(data: data, encoding: .windowsCP1252)
    }

    static func bookmarksFromHTML(_ html: String) -> [Bookmark] {
        let nsHTML = html as NSString
        let full = NSRange(location: 0, length: nsHTML.length)
        guard let linkPattern = try? NSRegularExpression(
            pattern: #"<a\b([^>]*)>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ),
        let hrefPattern = try? NSRegularExpression(
            pattern: #"href\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#,
            options: [.caseInsensitive]
        ) else {
            return []
        }

        var bookmarks: [Bookmark] = []
        linkPattern.enumerateMatches(in: html, options: [], range: full) { match, _, _ in
            guard let match, match.numberOfRanges >= 3 else { return }
            let attributes = nsHTML.substring(with: match.range(at: 1))
            let inner = nsHTML.substring(with: match.range(at: 2))
            let attrNS = attributes as NSString
            let attrRange = NSRange(location: 0, length: attrNS.length)
            guard let hrefMatch = hrefPattern.firstMatch(in: attributes, options: [], range: attrRange) else {
                return
            }
            let href: String
            if hrefMatch.range(at: 1).location != NSNotFound {
                href = attrNS.substring(with: hrefMatch.range(at: 1))
            } else if hrefMatch.range(at: 2).location != NSNotFound {
                href = attrNS.substring(with: hrefMatch.range(at: 2))
            } else if hrefMatch.range(at: 3).location != NSNotFound {
                href = attrNS.substring(with: hrefMatch.range(at: 3))
            } else {
                return
            }
            bookmarks.append(
                Bookmark(
                    title: cleanedTitle(inner),
                    urlString: decodeHTMLEntities(href).trimmingCharacters(in: .whitespacesAndNewlines)
                )
            )
        }
        return bookmarks
    }

    private static func cleanedTitle(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(
            of: #"<[^>]+>"#,
            with: "",
            options: .regularExpression
        )
        let decoded = decodeHTMLEntities(stripped)
        return decoded
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeHTMLEntities(_ raw: String) -> String {
        var result = ""
        var index = raw.startIndex
        while index < raw.endIndex {
            if raw[index] == "&",
               let semi = raw[index...].firstIndex(of: ";"),
               semi > raw.index(after: index) {
                let entity = String(raw[raw.index(after: index)..<semi])
                if let decoded = decodeEntity(entity) {
                    result.append(decoded)
                    index = raw.index(after: semi)
                    continue
                }
            }
            result.append(raw[index])
            index = raw.index(after: index)
        }
        return result
    }

    private static func decodeEntity(_ entity: String) -> Character? {
        switch entity.lowercased() {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos", "#39": return "'"
        case "nbsp": return " "
        default:
            break
        }
        if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
            let hex = entity.dropFirst(2)
            if let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) {
                return Character(scalar)
            }
        } else if entity.hasPrefix("#") {
            let digits = entity.dropFirst()
            if let value = UInt32(digits), let scalar = Unicode.Scalar(value) {
                return Character(scalar)
            }
        }
        return nil
    }

    @MainActor
    private static func presentStatus(added: Int, skipped: Int) {
        let addedNoun = added == 1 ? "favorite" : "favorites"
        let alert = NSAlert()
        alert.messageText = "Import Favorites"
        alert.informativeText = "Added \(added) \(addedNoun). Skipped \(skipped)."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    @MainActor
    private static func presentUnreadable() {
        let alert = NSAlert()
        alert.messageText = "Could not read the bookmarks file."
        alert.informativeText = "Favorites were left unchanged."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
