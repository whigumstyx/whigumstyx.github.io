import Foundation

/// Copies the pages of one website and the files they use into a single folder.
/// Links between the copied pages point at the local copies.
final class WebsiteMirror: @unchecked Sendable {
    static let pageLimit = 100
    private static let assetLimit = 800
    private static let fileByteLimit = 15 * 1024 * 1024
    private static let totalByteLimit = 250 * 1024 * 1024
    private static let batchSize = 4

    struct Result {
        var folder: URL
        var pageCount: Int
        var reachedLimit: Bool
        var stopped: Bool
    }

    private struct Page {
        var url: URL
        var fileName: String
        var html: String
    }

    private struct StyleSheet {
        var url: URL
        var fileName: String
        var css: String
    }

    private struct Download {
        var requested: URL
        var final: URL
        var data: Data
        var mimeType: String
        var encodingName: String?
    }

    private let session: URLSession
    private let folder: URL
    private let progress: @Sendable (String) -> Void
    private let lock = NSLock()
    private var stopRequested = false

    private var siteHost = ""
    private var pages: [Page] = []
    private var pageFiles: [String: String] = [:]
    private var seenPages: Set<String> = []
    private var pageQueue: [URL] = []

    private var assetFiles: [String: String] = [:]
    private var seenAssets: Set<String> = []
    private var assetQueue: [URL] = []
    private var styleSheets: [StyleSheet] = []
    private var assetCount = 0
    private var totalBytes = 0
    private var reachedLimit = false

    init(cookies: [HTTPCookie], progress: @escaping @Sendable (String) -> Void) throws {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"
        ]
        for cookie in cookies {
            config.httpCookieStorage?.setCookie(cookie)
        }
        session = URLSession(configuration: config)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DagoDesk-site-\(UUID().uuidString)", isDirectory: true)
        self.progress = progress
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func stop() {
        lock.lock()
        stopRequested = true
        lock.unlock()
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopRequested
    }

    func run(from start: URL) async throws -> Result {
        defer { session.invalidateAndCancel() }
        do {
            try await crawl(from: start)
            progress("Writing saved pages…")
            try writeFiles()
            return Result(folder: folder, pageCount: pages.count, reachedLimit: reachedLimit, stopped: isStopped)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    // MARK: - Crawling

    private func crawl(from start: URL) async throws {
        progress("Saving website… page 1")
        guard let first = await download(start), Self.isHTML(first) else {
            throw NSError(
                domain: "WebsiteMirror",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The website could not be downloaded."]
            )
        }
        siteHost = Self.siteKey(first.final)
        seenPages.insert(Self.key(start))
        seenPages.insert(Self.key(first.final))
        addPage(first, fileName: "index.html")

        while !pageQueue.isEmpty, !isStopped {
            let room = Self.pageLimit - pages.count
            guard room > 0, totalBytes < Self.totalByteLimit else {
                reachedLimit = true
                break
            }
            let batch = Array(pageQueue.prefix(min(Self.batchSize, room)))
            pageQueue.removeFirst(batch.count)
            for item in await downloadAll(batch) where Self.isHTML(item) {
                guard Self.siteKey(item.final) == siteHost else { continue }
                let finalKey = Self.key(item.final)
                if let existing = pageFiles[finalKey] {
                    pageFiles[Self.key(item.requested)] = existing
                    continue
                }
                seenPages.insert(finalKey)
                addPage(item, fileName: String(format: "page-%03d.html", pages.count + 1))
            }
            progress("Saving website… \(pages.count) pages")
        }

        while !assetQueue.isEmpty, !isStopped {
            guard assetCount < Self.assetLimit, totalBytes < Self.totalByteLimit else {
                reachedLimit = true
                break
            }
            let batch = Array(assetQueue.prefix(Self.batchSize))
            assetQueue.removeFirst(batch.count)
            for item in await downloadAll(batch) {
                addAsset(item)
            }
            progress("Saving website… \(pages.count) pages, \(assetCount) files")
        }
    }

    private func addPage(_ item: Download, fileName: String) {
        let html = Self.decode(item)
        pages.append(Page(url: item.final, fileName: fileName, html: html))
        pageFiles[Self.key(item.requested)] = fileName
        pageFiles[Self.key(item.final)] = fileName
        totalBytes += item.data.count

        _ = Self.rewriteHTML(html, base: item.final) { url, kind in
            switch kind {
            case .page:
                self.enqueuePage(url)
            case .asset:
                self.enqueueAsset(url)
            }
            return nil
        }
    }

    private func enqueuePage(_ url: URL) {
        guard Self.siteKey(url) == siteHost, Self.looksLikePage(url) else { return }
        let key = Self.key(url)
        guard !seenPages.contains(key) else { return }
        guard seenPages.count < Self.pageLimit * 4 else {
            reachedLimit = true
            return
        }
        seenPages.insert(key)
        pageQueue.append(Self.withoutFragment(url))
    }

    private func enqueueAsset(_ url: URL) {
        let key = Self.key(url)
        guard !seenAssets.contains(key) else { return }
        guard seenAssets.count < Self.assetLimit * 2 else {
            reachedLimit = true
            return
        }
        seenAssets.insert(key)
        assetQueue.append(Self.withoutFragment(url))
    }

    private func addAsset(_ item: Download) {
        let mime = item.mimeType.lowercased()
        // A missing file served as an HTML error page is left on the original site.
        if mime == "text/html" { return }
        assetCount += 1
        totalBytes += item.data.count
        let ext = Self.fileExtension(for: item)
        let fileName = String(format: "file-%04d", assetCount) + "." + ext
        if ext == "css" {
            let css = Self.decode(item)
            styleSheets.append(StyleSheet(url: item.final, fileName: fileName, css: css))
            _ = Self.rewriteCSS(css, base: item.final) { url, _ in
                self.enqueueAsset(url)
                return nil
            }
        } else {
            do {
                try item.data.write(to: folder.appendingPathComponent(fileName))
            } catch {
                return
            }
        }
        assetFiles[Self.key(item.requested)] = fileName
        assetFiles[Self.key(item.final)] = fileName
    }

    private func writeFiles() throws {
        let resolve: Resolver = { url, kind in
            let key = Self.key(url)
            switch kind {
            case .page:
                guard let file = self.pageFiles[key] else { return nil }
                if let fragment = url.fragment, !fragment.isEmpty {
                    return file + "#" + fragment
                }
                return file
            case .asset:
                guard let file = self.assetFiles[key] else { return nil }
                if let fragment = url.fragment, !fragment.isEmpty {
                    return file + "#" + fragment
                }
                return file
            }
        }
        for page in pages {
            let html = Self.rewriteHTML(page.html, base: page.url, resolve: resolve)
            try Data(html.utf8).write(to: folder.appendingPathComponent(page.fileName))
        }
        for sheet in styleSheets {
            let css = Self.rewriteCSS(sheet.css, base: sheet.url, resolve: resolve)
            try Data(css.utf8).write(to: folder.appendingPathComponent(sheet.fileName))
        }
    }

    // MARK: - Downloading

    private func downloadAll(_ urls: [URL]) async -> [Download] {
        await withTaskGroup(of: (Int, Download?).self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask { (index, await self.download(url)) }
            }
            var results: [(Int, Download)] = []
            for await (index, item) in group {
                if let item { results.append((index, item)) }
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private func download(_ url: URL) async -> Download? {
        guard let (tempURL, response) = try? await session.download(from: url) else { return nil }
        defer { try? FileManager.default.removeItem(at: tempURL) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let size = (try? tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Self.fileByteLimit, let data = try? Data(contentsOf: tempURL) else { return nil }
        return Download(
            requested: url,
            final: http.url ?? url,
            data: data,
            mimeType: http.mimeType ?? "",
            encodingName: http.textEncodingName
        )
    }

    // MARK: - URLs

    private static func siteKey(_ url: URL) -> String {
        var host = url.host?.lowercased() ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    private static func withoutFragment(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url }
        parts.fragment = nil
        return parts.url ?? url
    }

    private static func key(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return url.absoluteString }
        parts.fragment = nil
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) {
            parts.port = nil
        }
        return parts.string ?? url.absoluteString
    }

    private static func looksLikePage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        let pageExtensions: Set<String> = ["", "html", "htm", "xhtml", "shtml", "php", "asp", "aspx", "jsp", "cgi", "cfm"]
        guard pageExtensions.contains(ext) else { return false }
        let path = url.path.lowercased()
        let skipped = ["logout", "log-out", "signout", "sign-out", "logoff"]
        return !skipped.contains { path.contains($0) }
    }

    private static func isHTML(_ item: Download) -> Bool {
        let mime = item.mimeType.lowercased()
        return mime == "text/html" || mime == "application/xhtml+xml"
    }

    private static func decode(_ item: Download) -> String {
        if let name = item.encodingName {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId {
                let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let text = String(data: item.data, encoding: encoding) { return text }
            }
        }
        return String(data: item.data, encoding: .utf8)
            ?? String(data: item.data, encoding: .isoLatin1)
            ?? ""
    }

    private static func fileExtension(for item: Download) -> String {
        let known: [String: String] = [
            "text/css": "css",
            "application/javascript": "js",
            "text/javascript": "js",
            "application/x-javascript": "js",
            "image/png": "png",
            "image/jpeg": "jpg",
            "image/gif": "gif",
            "image/webp": "webp",
            "image/avif": "avif",
            "image/svg+xml": "svg",
            "image/x-icon": "ico",
            "image/vnd.microsoft.icon": "ico",
            "font/woff": "woff",
            "font/woff2": "woff2",
            "font/ttf": "ttf",
            "font/otf": "otf",
            "video/mp4": "mp4",
            "video/webm": "webm",
            "audio/mpeg": "mp3"
        ]
        if let ext = known[item.mimeType.lowercased()] { return ext }
        let ext = item.final.pathExtension.lowercased()
        let safe = ext.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
        if safe, !ext.isEmpty, ext.count <= 5, ext != "html", ext != "htm" { return ext }
        return "bin"
    }

    // MARK: - Rewriting

    private enum Kind {
        case page
        case asset
    }

    private typealias Resolver = (URL, Kind) -> String?

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Patterns are fixed literals.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    private static let tagPattern = regex(
        #"<!--.*?-->|<(script|style)\b((?:[^>"']|"[^"]*"|'[^']*')*)>(.*?)</\1\s*>|<([a-z][a-z0-9-]*)\b((?:[^>"']|"[^"]*"|'[^']*')*)>"#
    )
    private static let attributePattern = regex(
        #"([^\s=/>"']+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#
    )
    private static let cssURLPattern = regex(#"url\(\s*(?:"([^"]*)"|'([^']*)'|([^)\s"']+))\s*\)"#)
    private static let cssImportPattern = regex(#"@import\s+(?:"([^"]*)"|'([^']*)')"#)

    private static func replace(
        _ pattern: NSRegularExpression,
        in text: String,
        _ transform: (NSTextCheckingResult, NSString) -> String?
    ) -> String {
        let source = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        var output = ""
        output.reserveCapacity(source.length)
        var cursor = 0
        for match in matches {
            guard let replacement = transform(match, source) else { continue }
            output += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += replacement
            cursor = match.range.location + match.range.length
        }
        output += source.substring(from: cursor)
        return output
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, _ source: NSString) -> String? {
        let range = match.range(at: index)
        return range.location == NSNotFound ? nil : source.substring(with: range)
    }

    private static func unescape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func absoluteURL(_ reference: String, base: URL) -> URL? {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        let lower = trimmed.lowercased()
        for prefix in ["data:", "javascript:", "mailto:", "tel:", "blob:", "about:", "file:"] where lower.hasPrefix(prefix) {
            return nil
        }
        guard let url = URL(string: trimmed, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private static func target(_ reference: String, base: URL, kind: Kind, resolve: Resolver) -> String? {
        guard let url = absoluteURL(reference, base: base) else { return nil }
        return resolve(url, kind) ?? url.absoluteString
    }

    private static func attributes(of text: String) -> [String: String] {
        let source = text as NSString
        var result: [String: String] = [:]
        for match in attributePattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            guard let name = group(match, 1, source)?.lowercased() else { continue }
            let value = group(match, 2, source) ?? group(match, 3, source) ?? group(match, 4, source) ?? ""
            if result[name] == nil { result[name] = unescape(value) }
        }
        return result
    }

    private static func rewriteHTML(_ html: String, base pageURL: URL, resolve: Resolver) -> String {
        var base = pageURL
        let source = html as NSString
        let matches = tagPattern.matches(in: html, range: NSRange(location: 0, length: source.length))
        for match in matches where group(match, 4, source)?.lowercased() == "base" {
            if let href = attributes(of: group(match, 5, source) ?? "")["href"],
               let url = absoluteURL(href, base: pageURL) {
                base = url
                break
            }
        }

        return replace(tagPattern, in: html) { match, source in
            if let block = group(match, 1, source)?.lowercased() {
                let attrs = rewriteAttributes(group(match, 2, source) ?? "", tag: block, base: base, resolve: resolve)
                var body = group(match, 3, source) ?? ""
                if block == "style" {
                    body = rewriteCSS(body, base: base, resolve: resolve)
                }
                return "<\(block)\(attrs)>\(body)</\(block)>"
            }
            guard let tag = group(match, 4, source)?.lowercased() else { return nil }
            let raw = group(match, 5, source) ?? ""
            if tag == "base" { return "" }
            if tag == "meta" {
                let values = attributes(of: raw)
                if values["http-equiv"]?.lowercased() == "content-security-policy" { return "" }
                if values["charset"] != nil { return "<meta charset=\"utf-8\">" }
                return nil
            }
            guard raw.contains("=") else { return nil }
            let rewritten = rewriteAttributes(raw, tag: tag, base: base, resolve: resolve)
            return rewritten == raw ? nil : "<\(group(match, 4, source) ?? tag)\(rewritten)>"
        }
    }

    private static func rewriteAttributes(_ text: String, tag: String, base: URL, resolve: Resolver) -> String {
        let values = attributes(of: text)
        let rel = values["rel"]?.lowercased() ?? ""
        let linkIsAsset = tag == "link" && ["stylesheet", "icon", "preload", "modulepreload"].contains { rel.contains($0) }
        let inputIsImage = tag == "input" && values["type"]?.lowercased() == "image"

        return replace(attributePattern, in: text) { match, source in
            guard let original = group(match, 1, source) else { return nil }
            let name = original.lowercased()
            let value = unescape(group(match, 2, source) ?? group(match, 3, source) ?? group(match, 4, source) ?? "")

            func set(_ newValue: String) -> String { "\(original)=\"\(escape(newValue))\"" }

            switch name {
            case "integrity", "crossorigin":
                return (tag == "link" || tag == "script") ? "" : nil
            case "style":
                guard value.range(of: "url(", options: .caseInsensitive) != nil else { return nil }
                return set(rewriteCSS(value, base: base, resolve: resolve))
            case "href":
                if tag == "a" || tag == "area" {
                    return target(value, base: base, kind: .page, resolve: resolve).map(set)
                }
                if tag == "link" {
                    if linkIsAsset {
                        return target(value, base: base, kind: .asset, resolve: resolve).map(set)
                    }
                    return absoluteURL(value, base: base).map { set($0.absoluteString) }
                }
                return nil
            case "src":
                switch tag {
                case "img", "script", "source", "video", "audio", "track":
                    return target(value, base: base, kind: .asset, resolve: resolve).map(set)
                case "input" where inputIsImage:
                    return target(value, base: base, kind: .asset, resolve: resolve).map(set)
                case "iframe", "embed":
                    return absoluteURL(value, base: base).map { set($0.absoluteString) }
                default:
                    return nil
                }
            case "poster" where tag == "video":
                return target(value, base: base, kind: .asset, resolve: resolve).map(set)
            case "srcset", "imagesrcset":
                guard !value.lowercased().contains("data:") else { return nil }
                let candidates = value.split(separator: ",").map { candidate -> String in
                    let parts = candidate.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                    guard let first = parts.first else { return String(candidate) }
                    let replaced = target(first, base: base, kind: .asset, resolve: resolve) ?? first
                    return ([replaced] + parts.dropFirst()).joined(separator: " ")
                }
                return set(candidates.joined(separator: ", "))
            case "action" where tag == "form":
                return absoluteURL(value, base: base).map { set($0.absoluteString) }
            default:
                return nil
            }
        }
    }

    private static func rewriteCSS(_ css: String, base: URL, resolve: Resolver) -> String {
        let withURLs = replace(cssURLPattern, in: css) { match, source in
            let value = group(match, 1, source) ?? group(match, 2, source) ?? group(match, 3, source) ?? ""
            guard let replaced = target(value, base: base, kind: .asset, resolve: resolve) else { return nil }
            return "url(\"\(replaced)\")"
        }
        return replace(cssImportPattern, in: withURLs) { match, source in
            let value = group(match, 1, source) ?? group(match, 2, source) ?? ""
            guard let replaced = target(value, base: base, kind: .asset, resolve: resolve) else { return nil }
            return "@import \"\(replaced)\""
        }
    }
}
