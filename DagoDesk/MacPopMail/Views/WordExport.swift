import AppKit
import Foundation

/// Writes DagoDocs documents in formats Cocoa does not write on its own, and adds headers and footers.
enum WordExport {
    struct Run {
        var text: String
        var font: NSFont
        var bold: Bool
        var italic: Bool
        var underline: Bool
        var strike: Bool
        var script: Int
        var color: NSColor?
        var highlight: NSColor?
        var link: String?
    }

    struct Paragraph {
        var runs: [Run]
        var style: NSParagraphStyle?
        var heading: Int
        var range: NSRange
        var text: String { runs.map(\.text).joined() }
    }

    static func paragraphs(_ source: NSAttributedString) -> [Paragraph] {
        let ns = source.string as NSString
        var result: [Paragraph] = []
        var location = 0
        while location < ns.length {
            let range = ns.paragraphRange(for: NSRange(location: location, length: 0))
            guard range.length > 0 else { break }
            location = NSMaxRange(range)
            let content = WordListLayout.content(of: range, in: ns)
            let style = source.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            var runs: [Run] = []
            if content.length > 0 {
                source.enumerateAttributes(in: content) { attributes, sub, _ in
                    let font = (attributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 14)
                    let traits = NSFontManager.shared.traits(of: font)
                    var color = attributes[.foregroundColor] as? NSColor
                    if let c = color, c == NSColor.textColor || c == NSColor.labelColor || OfficeXML.hex(c) == "000000" { color = nil }
                    var highlight = attributes[.backgroundColor] as? NSColor
                    if let h = highlight, (h.usingColorSpace(.sRGB)?.alphaComponent ?? 0) < 0.05 { highlight = nil }
                    runs.append(Run(
                        text: ns.substring(with: sub).replacingOccurrences(of: "\u{FFFC}", with: ""),
                        font: font,
                        bold: traits.contains(.boldFontMask),
                        italic: traits.contains(.italicFontMask),
                        underline: ((attributes[.underlineStyle] as? Int) ?? 0) != 0,
                        strike: ((attributes[.strikethroughStyle] as? Int) ?? 0) != 0,
                        script: (attributes[.superscript] as? Int) ?? 0,
                        color: color,
                        highlight: highlight,
                        link: WordExtrasStore.linkString(attributes[.link])
                    ))
                }
            }
            var heading = 0
            if content.length > 0 {
                switch WordMark.value(WordMark.heading, at: content.location, in: source) {
                case "Title": heading = 1
                case "Heading 1": heading = 1
                case "Heading 2": heading = 2
                case "Heading 3": heading = 3
                default:
                    if let first = runs.first, first.bold, content.length < 160 {
                        if first.font.pointSize >= 22 { heading = 1 } else if first.font.pointSize >= 18 { heading = 2 } else if first.font.pointSize >= 16 { heading = 3 }
                    }
                }
            }
            result.append(Paragraph(runs: runs, style: style, heading: heading, range: range))
        }
        return result
    }

    // MARK: Markdown

    static func markdown(_ source: NSAttributedString) -> String {
        var lines: [String] = []
        var previousWasList = false
        for paragraph in paragraphs(source) {
            var body = ""
            for run in paragraph.runs {
                body += markdownRun(run, heading: paragraph.heading > 0)
            }
            let plain = paragraph.text
            var isList = false
            if let (mark, length) = WordListLayout.mark(at: paragraph.range, in: source) {
                let marker = (plain as NSString).substring(to: min(length, (plain as NSString).length)).trimmingCharacters(in: .whitespaces)
                let rest = stripLeading(paragraph, length: length)
                let bullet = ["•", "◦", "▪"].contains(marker)
                let prefix = bullet ? "-" : marker
                body = String(repeating: "    ", count: mark.level) + prefix + " " + rest
                isList = true
            } else if let typed = WordListLayout.typed(at: paragraph.range, in: source) {
                if typed.style == .bullet {
                    body = "- " + stripLeading(paragraph, length: typed.length)
                } else {
                    let marker = (plain as NSString).substring(to: typed.length).trimmingCharacters(in: .whitespaces)
                    body = marker + " " + stripLeading(paragraph, length: typed.length)
                }
                isList = true
            } else if paragraph.heading > 0, !body.isEmpty {
                body = String(repeating: "#", count: paragraph.heading) + " " + body
            }
            if !lines.isEmpty, !(isList && previousWasList) { lines.append("") }
            if !body.isEmpty { lines.append(body) }
            previousWasList = isList
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func stripLeading(_ paragraph: Paragraph, length: Int) -> String {
        var remaining = length
        var out = ""
        for var run in paragraph.runs {
            let ns = run.text as NSString
            if remaining > 0 {
                let cut = min(remaining, ns.length)
                run.text = ns.substring(from: cut)
                remaining -= cut
            }
            if !run.text.isEmpty { out += markdownRun(run, heading: false) }
        }
        return out
    }

    private static func markdownRun(_ run: Run, heading: Bool) -> String {
        let text = run.text.replacingOccurrences(of: "\u{2028}", with: "  \n")
        let core = text.trimmingCharacters(in: .whitespaces)
        guard !core.isEmpty else { return text }
        let lead = String(text.prefix(while: { $0 == " " || $0 == "\t" }))
        let trail = String(text.reversed().prefix(while: { $0 == " " || $0 == "\t" }).reversed())
        var out = core
        if run.script > 0 { out = "<sup>\(out)</sup>" } else if run.script < 0 { out = "<sub>\(out)</sub>" }
        if run.underline, run.link == nil { out = "<u>\(out)</u>" }
        if run.strike { out = "~~\(out)~~" }
        if run.italic { out = "*\(out)*" }
        if run.bold, !heading { out = "**\(out)**" }
        if let link = run.link { out = "[\(out)](\(link))" }
        return lead + out + trail
    }

    /// Reads common Markdown into formatted text.
    static func readMarkdown(_ markdown: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        var buffer: [String] = []
        var inCode = false

        func flush() {
            guard !buffer.isEmpty else { return }
            appendMarkdownBlock(buffer.joined(separator: " "), size: 14, bold: false, heading: nil, to: result)
            buffer = []
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flush()
                inCode.toggle()
                continue
            }
            if inCode {
                result.append(NSAttributedString(string: line + "\n", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: NSColor.black
                ]))
                continue
            }
            if trimmed.isEmpty { flush(); continue }
            let hashes = trimmed.prefix(while: { $0 == "#" }).count
            if hashes > 0, hashes <= 6, trimmed.dropFirst(hashes).hasPrefix(" ") {
                flush()
                let size: CGFloat = [22, 18, 16, 15, 14, 14][hashes - 1]
                appendMarkdownBlock(String(trimmed.dropFirst(hashes + 1)), size: size, bold: true,
                                    heading: hashes <= 3 ? "Heading \(hashes)" : nil, to: result)
                continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flush()
                let depth = line.prefix(while: { $0 == " " }).count / 2
                appendMarkdownBlock(String(repeating: "    ", count: depth) + "• " + trimmed.dropFirst(2), size: 14, bold: false, heading: nil, to: result)
                continue
            }
            if WordTypedMarker.parse(trimmed) != nil {
                flush()
                appendMarkdownBlock(trimmed, size: 14, bold: false, heading: nil, to: result)
                continue
            }
            buffer.append(trimmed)
        }
        flush()
        if result.string.hasSuffix("\n") { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
        return result
    }

    private static func appendMarkdownBlock(_ text: String, size: CGFloat, bold: Bool, heading: String?, to result: NSMutableAttributedString) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        let base = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        var attributes: [NSAttributedString.Key: Any] = [.font: base, .foregroundColor: NSColor.black, .paragraphStyle: style]
        if let heading { attributes[WordMark.heading] = heading }
        let block = NSMutableAttributedString()
        inlineMarkdown(text, attributes: attributes, into: block)
        var end = attributes
        end.removeValue(forKey: WordMark.heading)
        block.append(NSAttributedString(string: "\n", attributes: end))
        result.append(block)
    }

    private static let inlinePattern = try? NSRegularExpression(pattern:
        #"\[([^\]]+)\]\(([^)\s]+)\)|\*\*(.+?)\*\*|__(.+?)__|~~(.+?)~~|\*([^*\s][^*]*?)\*|<u>(.+?)</u>|<sup>(.+?)</sup>|<sub>(.+?)</sub>|`([^`]+)`"#)

    private static func inlineMarkdown(_ text: String, attributes: [NSAttributedString.Key: Any], into out: NSMutableAttributedString) {
        guard let pattern = inlinePattern else {
            out.append(NSAttributedString(string: text, attributes: attributes))
            return
        }
        let ns = text as NSString
        var cursor = 0
        let font = (attributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 14)
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > cursor {
                out.append(NSAttributedString(string: ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)), attributes: attributes))
            }
            cursor = NSMaxRange(match.range)
            func group(_ i: Int) -> String? {
                let r = match.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            var inner = attributes
            if let label = group(1), let target = group(2) {
                if let url = URL(string: target) { inner[.link] = url }
                inlineMarkdown(label, attributes: inner, into: out)
            } else if let s = group(3) ?? group(4) {
                inner[.font] = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
                inlineMarkdown(s, attributes: inner, into: out)
            } else if let s = group(5) {
                inner[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                inlineMarkdown(s, attributes: inner, into: out)
            } else if let s = group(6) {
                inner[.font] = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                inlineMarkdown(s, attributes: inner, into: out)
            } else if let s = group(7) {
                inner[.underlineStyle] = NSUnderlineStyle.single.rawValue
                inlineMarkdown(s, attributes: inner, into: out)
            } else if let s = group(8) {
                inner[.superscript] = 1
                inlineMarkdown(s, attributes: inner, into: out)
            } else if let s = group(9) {
                inner[.superscript] = -1
                inlineMarkdown(s, attributes: inner, into: out)
            } else if let s = group(10) {
                inner[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
                out.append(NSAttributedString(string: s, attributes: inner))
            }
        }
        if cursor < ns.length {
            out.append(NSAttributedString(string: ns.substring(from: cursor), attributes: attributes))
        }
    }

    // MARK: HTML and EPUB

    static func htmlBody(_ source: NSAttributedString) -> String {
        var out = ""
        let all = paragraphs(source)
        var index = 0
        while index < all.count {
            let paragraph = all[index]
            if let block = paragraph.style?.textBlocks.first as? NSTextTableBlock {
                let table = block.table
                out += "<table style=\"border-collapse:collapse;width:100%\">"
                var row = -1
                while index < all.count, let cell = all[index].style?.textBlocks.first as? NSTextTableBlock, cell.table === table {
                    if cell.startingRow != row {
                        if row >= 0 { out += "</tr>" }
                        out += "<tr>"
                        row = cell.startingRow
                    }
                    out += "<td style=\"border:1px solid #999;padding:4px\">" + htmlRuns(all[index].runs) + "</td>"
                    index += 1
                }
                out += "</tr></table>\n"
                continue
            }
            let tag = paragraph.heading > 0 ? "h\(paragraph.heading)" : "p"
            var css = "margin:0 0 0.4em 0;white-space:pre-wrap"
            if let style = paragraph.style {
                switch style.alignment {
                case .center: css += ";text-align:center"
                case .right: css += ";text-align:right"
                case .justified: css += ";text-align:justify"
                default: break
                }
                if style.headIndent > 0 { css += ";margin-left:\(Int(style.headIndent))pt" }
                let first = style.firstLineHeadIndent - style.headIndent
                if first != 0 { css += ";text-indent:\(Int(first))pt" }
                if style.lineHeightMultiple > 1 { css += ";line-height:\(style.lineHeightMultiple * 1.2)" }
            }
            let inner = htmlRuns(paragraph.runs)
            out += "<\(tag) style=\"\(css)\">\(inner.isEmpty ? "&#160;" : inner)</\(tag)>\n"
            if (source.string as NSString).substring(with: paragraph.range).hasSuffix("\u{0C}") {
                out += "<div style=\"page-break-after:always\"></div>\n"
            }
            index += 1
        }
        return out
    }

    private static func htmlRuns(_ runs: [Run]) -> String {
        var out = ""
        for run in runs where !run.text.isEmpty {
            var css = "font-size:\(run.font.pointSize)pt"
            if let family = run.font.familyName, !family.hasPrefix(".") { css += ";font-family:'\(family.replacingOccurrences(of: "'", with: ""))'" }
            if run.bold { css += ";font-weight:bold" }
            if run.italic { css += ";font-style:italic" }
            var lines: [String] = []
            if run.underline { lines.append("underline") }
            if run.strike { lines.append("line-through") }
            if !lines.isEmpty { css += ";text-decoration:" + lines.joined(separator: " ") }
            if let color = run.color { css += ";color:#" + OfficeXML.hex(color) }
            if let highlight = run.highlight { css += ";background-color:#" + OfficeXML.hex(highlight) }
            if run.script > 0 { css += ";vertical-align:super;font-size:\(run.font.pointSize * 0.75)pt" }
            if run.script < 0 { css += ";vertical-align:sub;font-size:\(run.font.pointSize * 0.75)pt" }
            let text = OfficeXML.escape(run.text).replacingOccurrences(of: "\u{2028}", with: "<br/>")
            var span = "<span style=\"\(OfficeXML.escape(css))\">\(text)</span>"
            if let link = run.link { span = "<a href=\"\(OfficeXML.escape(link))\">\(span)</a>" }
            out += span
        }
        return out
    }

    static func png(_ item: PlacedImageItem) -> Data? {
        guard let image = item.renderedImage(), let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func html(_ source: NSAttributedString, title: String, bands: WordPageBands, images: [PlacedImageItem], file: String = "") -> Data {
        func band(_ data: Data?) -> String {
            htmlBody(WordPageBands.filled(WordPageBands.decode(data), page: 1, pages: 1, title: title, file: file.isEmpty ? title : file))
        }
        var body = ""
        if bands.header != nil {
            body += "<header style=\"border-bottom:1px solid #ccc;margin-bottom:1em\">" + band(bands.header) + "</header>\n"
        }
        body += "<main>\n" + htmlBody(source)
        for item in images {
            guard let data = png(item) else { continue }
            body += "<p><img alt=\"\" width=\"\(Int(item.width))\" src=\"data:image/png;base64,\(data.base64EncodedString())\"/></p>\n"
        }
        body += "</main>\n"
        if bands.footer != nil {
            body += "<footer style=\"border-top:1px solid #ccc;margin-top:1em\">" + band(bands.footer) + "</footer>\n"
        }
        let page = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"/><title>\(OfficeXML.escape(title))</title>
        <style>body{font-family:-apple-system,Helvetica,Arial,sans-serif;max-width:7in;margin:2em auto;padding:0 1em;color:#000;background:#fff}</style>
        </head><body>
        \(body)</body></html>
        """
        return Data(page.utf8)
    }

    static func epub(_ source: NSAttributedString, title: String, author: String, images: [PlacedImageItem]) -> Data? {
        let id = "urn:uuid:" + UUID().uuidString.lowercased()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let modified = formatter.string(from: Date())
        var files: [(String, Data)] = [("mimetype", Data("application/epub+zip".utf8))]
        files.append(("META-INF/container.xml", Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """.utf8)))

        var body = htmlBody(source)
        var manifest = ""
        for (i, item) in images.enumerated() {
            guard let data = png(item) else { continue }
            let name = "image\(i + 1).png"
            files.append(("OEBPS/" + name, data))
            manifest += "<item id=\"img\(i + 1)\" href=\"\(name)\" media-type=\"image/png\"/>\n"
            body += "<p><img alt=\"\" src=\"\(name)\" style=\"max-width:100%\"/></p>\n"
        }
        let safeTitle = OfficeXML.escape(title)
        let chapter = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en">
        <head><meta charset="utf-8"/><title>\(safeTitle)</title></head>
        <body>\(body)</body></html>
        """
        let nav = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" lang="en">
        <head><meta charset="utf-8"/><title>\(safeTitle)</title></head>
        <body><nav epub:type="toc"><h1>Contents</h1><ol><li><a href="chapter1.xhtml">\(safeTitle)</a></li></ol></nav></body></html>
        """
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:identifier id="bookid">\(id)</dc:identifier>
        <dc:title>\(safeTitle)</dc:title>
        <dc:creator>\(OfficeXML.escape(author))</dc:creator>
        <dc:language>en</dc:language>
        <meta property="dcterms:modified">\(modified)</meta>
        </metadata>
        <manifest>
        <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="chapter1" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
        \(manifest)</manifest>
        <spine><itemref idref="chapter1"/></spine>
        </package>
        """
        files.append(("OEBPS/content.opf", Data(opf.utf8)))
        files.append(("OEBPS/nav.xhtml", Data(nav.utf8)))
        files.append(("OEBPS/chapter1.xhtml", Data(chapter.utf8)))
        return OfficeSpreadsheetXLSX.package(files)
    }

    // MARK: Headers and footers in office formats

    private static func splitTokens(_ text: String) -> [(String, Bool)] {
        var parts: [(String, Bool)] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            var best: (Range<Substring.Index>, String)?
            for token in ["{page}", "{pages}"] {
                if let r = rest.range(of: token), best == nil || r.lowerBound < best!.0.lowerBound { best = (r, token) }
            }
            guard let (range, token) = best else { parts.append((String(rest), false)); break }
            if range.lowerBound > rest.startIndex { parts.append((String(rest[..<range.lowerBound]), false)) }
            parts.append((token, true))
            rest = rest[range.upperBound...]
        }
        return parts
    }

    private static func docxParagraphs(_ text: NSAttributedString) -> String {
        var out = ""
        for paragraph in paragraphs(text) {
            var ppr = ""
            switch paragraph.style?.alignment {
            case .center?: ppr = "<w:pPr><w:jc w:val=\"center\"/></w:pPr>"
            case .right?: ppr = "<w:pPr><w:jc w:val=\"right\"/></w:pPr>"
            case .justified?: ppr = "<w:pPr><w:jc w:val=\"both\"/></w:pPr>"
            default: break
            }
            out += "<w:p>\(ppr)"
            for run in paragraph.runs {
                var rpr = ""
                if let family = run.font.familyName, !family.hasPrefix(".") {
                    let f = OfficeXML.escape(family)
                    rpr += "<w:rFonts w:ascii=\"\(f)\" w:hAnsi=\"\(f)\"/>"
                }
                if run.bold { rpr += "<w:b/>" }
                if run.italic { rpr += "<w:i/>" }
                if run.strike { rpr += "<w:strike/>" }
                if let color = run.color { rpr += "<w:color w:val=\"\(OfficeXML.hex(color))\"/>" }
                rpr += "<w:sz w:val=\"\(Int(run.font.pointSize * 2))\"/>"
                if run.underline { rpr += "<w:u w:val=\"single\"/>" }
                let props = "<w:rPr>\(rpr)</w:rPr>"
                for (piece, isToken) in splitTokens(run.text) {
                    if isToken {
                        let field = piece == "{page}" ? "PAGE" : "NUMPAGES"
                        out += "<w:fldSimple w:instr=\" \(field) \"><w:r>\(props)<w:t>1</w:t></w:r></w:fldSimple>"
                    } else {
                        let chunks = piece.components(separatedBy: "\t")
                        for (i, chunk) in chunks.enumerated() {
                            if i > 0 { out += "<w:r>\(props)<w:tab/></w:r>" }
                            if !chunk.isEmpty { out += "<w:r>\(props)<w:t xml:space=\"preserve\">\(OfficeXML.escape(chunk))</w:t></w:r>" }
                        }
                    }
                }
            }
            out += "</w:p>"
        }
        return out
    }

    private static func rewrite(_ data: Data, _ change: (inout [(String, Data)]) -> Bool) -> Data {
        let entries = OfficeSpreadsheetXLSX.packageEntries(in: data)
        guard !entries.isEmpty else { return data }
        var files = entries.map { ($0.name, $0.data) }
        guard change(&files) else { return data }
        return OfficeSpreadsheetXLSX.package(files) ?? data
    }

    private static func text(_ files: [(String, Data)], _ name: String) -> String? {
        files.first { $0.0 == name }.flatMap { String(data: $0.1, encoding: .utf8) }
    }

    private static func put(_ files: inout [(String, Data)], _ name: String, _ xml: String) {
        if let i = files.firstIndex(where: { $0.0 == name }) { files[i].1 = Data(xml.utf8) } else { files.append((name, Data(xml.utf8))) }
    }

    /// Cocoa writes hanging indents as a negative first line, which Word readers ignore.
    static func fixingHangingIndents(inDocx data: Data) -> Data {
        rewrite(data) { files in
            guard let document = text(files, "word/document.xml"), document.contains("w:first-line=\"-") else { return false }
            put(&files, "word/document.xml", document.replacingOccurrences(of: "w:first-line=\"-", with: "w:hanging=\""))
            return true
        }
    }

    static func addingBands(_ bands: WordPageBands, toDocx data: Data) -> Data {
        guard !bands.isEmpty else { return data }
        return rewrite(data) { files in
            guard var document = text(files, "word/document.xml"),
                  var types = text(files, "[Content_Types].xml"),
                  document.contains("xmlns:w=") else { return false }
            var rels = text(files, "word/_rels/document.xml.rels")
                ?? "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"></Relationships>"
            if !document.contains("xmlns:r=") {
                guard let r = document.range(of: "<w:document") else { return false }
                document.replaceSubrange(r, with: "<w:document xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"")
            }
            var references = ""
            for (kind, tag, payload) in [("header", "hdr", bands.header), ("footer", "ftr", bands.footer)] {
                guard let payload else { continue }
                let name = "dago\(kind)1.xml"
                let id = "rIdDago\(kind)"
                let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:\(tag) xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">\(docxParagraphs(WordPageBands.decode(payload)))</w:\(tag)>"
                put(&files, "word/" + name, xml)
                rels = rels.replacingOccurrences(of: "</Relationships>", with: "<Relationship Id=\"\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(kind)\" Target=\"\(name)\"/></Relationships>")
                types = types.replacingOccurrences(of: "</Types>", with: "<Override PartName=\"/word/\(name)\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.\(kind)+xml\"/></Types>")
                references += "<w:\(kind)Reference w:type=\"default\" r:id=\"\(id)\"/>"
            }
            if let sect = document.range(of: "<w:sectPr", options: .backwards),
               let close = document.range(of: ">", range: sect.upperBound..<document.endIndex) {
                let open = String(document[sect.lowerBound..<close.upperBound])
                if open.hasSuffix("/>") {
                    document.replaceSubrange(sect.lowerBound..<close.upperBound, with: String(open.dropLast(2)) + ">" + references + "</w:sectPr>")
                } else {
                    document.insert(contentsOf: references, at: close.upperBound)
                }
            } else if let end = document.range(of: "</w:body>", options: .backwards) {
                document.insert(contentsOf: "<w:sectPr>\(references)</w:sectPr>", at: end.lowerBound)
            } else {
                return false
            }
            put(&files, "word/document.xml", document)
            put(&files, "word/_rels/document.xml.rels", rels)
            put(&files, "[Content_Types].xml", types)
            return true
        }
    }

    private static func odfParagraphs(_ text: NSAttributedString, styles: inout [String]) -> String {
        var out = ""
        for paragraph in paragraphs(text) {
            var style = "DagoBandLeft"
            switch paragraph.style?.alignment {
            case .center?: style = "DagoBandCenter"
            case .right?: style = "DagoBandRight"
            default: break
            }
            out += "<text:p text:style-name=\"\(style)\">"
            for run in paragraph.runs where !run.text.isEmpty {
                var props = " fo:font-size=\"\(run.font.pointSize)pt\""
                if run.bold { props += " fo:font-weight=\"bold\"" }
                if run.italic { props += " fo:font-style=\"italic\"" }
                if run.underline { props += " style:text-underline-style=\"solid\" style:text-underline-width=\"auto\" style:text-underline-color=\"font-color\"" }
                if run.strike { props += " style:text-line-through-style=\"solid\"" }
                if let color = run.color { props += " fo:color=\"#\(OfficeXML.hex(color))\"" }
                let name = "DagoBandRun\(styles.count + 1)"
                styles.append("<style:style style:name=\"\(name)\" style:family=\"text\"><style:text-properties\(props)/></style:style>")
                out += "<text:span text:style-name=\"\(name)\">"
                for (piece, isToken) in splitTokens(run.text) {
                    if isToken {
                        out += piece == "{page}" ? "<text:page-number text:select-page=\"current\">1</text:page-number>" : "<text:page-count>1</text:page-count>"
                    } else {
                        out += OfficeXML.escape(piece).replacingOccurrences(of: "\t", with: "<text:tab/>")
                    }
                }
                out += "</text:span>"
            }
            out += "</text:p>"
        }
        return out
    }

    static func addingBands(_ bands: WordPageBands, toODT data: Data) -> Data {
        guard !bands.isEmpty else { return data }
        return rewrite(data) { files in
            var header = ""
            var runStyles: [String] = []
            if let h = bands.header { header += "<style:header>\(odfParagraphs(WordPageBands.decode(h), styles: &runStyles))</style:header>" }
            if let f = bands.footer { header += "<style:footer>\(odfParagraphs(WordPageBands.decode(f), styles: &runStyles))</style:footer>" }
            let bandStyles = [("DagoBandLeft", "start"), ("DagoBandCenter", "center"), ("DagoBandRight", "end")].map {
                "<style:style style:name=\"\($0.0)\" style:family=\"paragraph\"><style:paragraph-properties fo:text-align=\"\($0.1)\"/><style:text-properties fo:font-size=\"11pt\"/></style:style>"
            }.joined() + runStyles.joined()
            let layout = "<style:page-layout style:name=\"DagoPage\"><style:page-layout-properties fo:page-width=\"8.5in\" fo:page-height=\"11in\" fo:margin-top=\"0.5in\" fo:margin-bottom=\"0.5in\" fo:margin-left=\"0.75in\" fo:margin-right=\"0.75in\"/><style:header-style><style:header-footer-properties fo:min-height=\"0.3in\" fo:margin-bottom=\"0.1in\"/></style:header-style><style:footer-style><style:header-footer-properties fo:min-height=\"0.3in\" fo:margin-top=\"0.1in\"/></style:footer-style></style:page-layout>"
            let master = "<office:master-styles><style:master-page style:name=\"Standard\" style:page-layout-name=\"DagoPage\">\(header)</style:master-page></office:master-styles>"

            if var styles = text(files, "styles.xml"), styles.contains("xmlns:style="), styles.contains("xmlns:fo="), styles.contains("xmlns:text=") {
                if let start = styles.range(of: "<office:master-styles"), let end = styles.range(of: "</office:master-styles>", range: start.upperBound..<styles.endIndex) {
                    styles.removeSubrange(start.lowerBound..<end.upperBound)
                } else if let empty = styles.range(of: "<office:master-styles/>") {
                    styles.removeSubrange(empty)
                }
                if let auto = styles.range(of: "</office:automatic-styles>") {
                    styles.insert(contentsOf: bandStyles + layout, at: auto.lowerBound)
                } else if let empty = styles.range(of: "<office:automatic-styles/>") {
                    styles.replaceSubrange(empty, with: "<office:automatic-styles>\(bandStyles)\(layout)</office:automatic-styles>")
                } else if let end = styles.range(of: "</office:document-styles>") {
                    styles.insert(contentsOf: "<office:automatic-styles>\(bandStyles)\(layout)</office:automatic-styles>", at: end.lowerBound)
                }
                guard let end = styles.range(of: "</office:document-styles>") else { return false }
                styles.insert(contentsOf: master, at: end.lowerBound)
                put(&files, "styles.xml", styles)
            } else {
                let styles = """
                <?xml version="1.0" encoding="UTF-8"?>
                <office:document-styles xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" office:version="1.2">
                <office:automatic-styles>\(bandStyles)\(layout)</office:automatic-styles>\(master)</office:document-styles>
                """
                put(&files, "styles.xml", styles)
                if var manifest = text(files, "META-INF/manifest.xml"), !manifest.contains("\"styles.xml\"") {
                    manifest = manifest.replacingOccurrences(of: "</manifest:manifest>", with: "<manifest:file-entry manifest:media-type=\"text/xml\" manifest:full-path=\"styles.xml\"/></manifest:manifest>")
                    put(&files, "META-INF/manifest.xml", manifest)
                }
            }
            if let i = files.firstIndex(where: { $0.0 == "mimetype" }), i != 0 {
                let entry = files.remove(at: i)
                files.insert(entry, at: 0)
            }
            return true
        }
    }

    private static func rtfEscape(_ text: String) -> String {
        var out = ""
        for unit in text.utf16 {
            switch unit {
            case 92: out += "\\\\"
            case 123: out += "\\{"
            case 125: out += "\\}"
            case 9: out += "\\tab "
            case 10: out += "\\par "
            case 0..<32: break
            case 32..<128: out.unicodeScalars.append(UnicodeScalar(UInt8(unit)))
            default: out += "\\u\(Int16(bitPattern: unit))?"
            }
        }
        return out
    }

    private static func rtfParagraphs(_ text: NSAttributedString) -> String {
        var out = ""
        for paragraph in paragraphs(text) {
            var align = "\\ql"
            switch paragraph.style?.alignment {
            case .center?: align = "\\qc"
            case .right?: align = "\\qr"
            case .justified?: align = "\\qj"
            default: break
            }
            out += "\\pard\(align)"
            for run in paragraph.runs {
                var fmt = "\\fs\(Int(run.font.pointSize * 2))"
                if run.bold { fmt += "\\b" }
                if run.italic { fmt += "\\i" }
                if run.underline { fmt += "\\ul" }
                if run.strike { fmt += "\\strike" }
                var body = ""
                for (piece, isToken) in splitTokens(run.text) {
                    if isToken {
                        body += "{\\field{\\*\\fldinst \(piece == "{page}" ? "PAGE" : "NUMPAGES")}{\\fldrslt 1}}"
                    } else {
                        body += rtfEscape(piece)
                    }
                }
                out += "{\(fmt) \(body)}"
            }
            out += "\\par"
        }
        return out
    }

    static let rtfBandStart = "{\\header\\pard"
    static let rtfFooterStart = "{\\footer\\pard"

    /// Adds standard RTF header and footer groups before the document body.
    static func addingBands(_ bands: WordPageBands, toRTF data: Data) -> Data {
        guard !bands.isEmpty else { return data }
        var groups = ""
        if let h = bands.header { groups += "{\\header" + rtfParagraphs(WordPageBands.decode(h)) + "}" }
        if let f = bands.footer { groups += "{\\footer" + rtfParagraphs(WordPageBands.decode(f)) + "}" }
        guard let body = data.range(of: Data("\\pard".utf8)) else { return data }
        var out = Data(data[..<body.lowerBound])
        out.append(Data(groups.utf8))
        out.append(data[body.lowerBound...])
        return out
    }

    /// Removes the header and footer groups DagoDocs wrote, so Cocoa reads only the body.
    static func removingBands(fromRTF data: Data) -> Data {
        var bytes = [UInt8](data)
        for tag in [rtfBandStart, rtfFooterStart] {
            let needle = Array(tag.utf8)
            guard let start = find(needle, in: bytes) else { continue }
            var depth = 0
            var i = start
            var end: Int?
            while i < bytes.count {
                let b = bytes[i]
                if b == 92 { i += 2; continue }
                if b == 123 { depth += 1 }
                if b == 125 {
                    depth -= 1
                    if depth == 0 { end = i; break }
                }
                i += 1
            }
            if let end { bytes.removeSubrange(start...end) }
        }
        return Data(bytes)
    }

    private static func find(_ needle: [UInt8], in hay: [UInt8]) -> Int? {
        guard hay.count >= needle.count else { return nil }
        let limit = min(hay.count - needle.count, 2_000_000)
        var i = 0
        while i <= limit {
            if hay[i] == needle[0] {
                var j = 1
                while j < needle.count && hay[i + j] == needle[j] { j += 1 }
                if j == needle.count { return i }
            }
            i += 1
        }
        return nil
    }

    /// Reads headers and footers from documents written elsewhere.
    static func readBands(at url: URL) -> WordPageBands {
        let ext = url.pathExtension.lowercased()
        var bands = WordPageBands()
        guard ["docx", "odt"].contains(ext), let data = try? Data(contentsOf: url) else { return bands }
        let entries = OfficeSpreadsheetXLSX.packageEntries(in: data)
        if ext == "docx" {
            for entry in entries where entry.name.hasPrefix("word/") && entry.name.hasSuffix(".xml") {
                let part = entry.name.hasPrefix("word/dago") ? "word/" + entry.name.dropFirst(9) : entry.name
                guard part.hasPrefix("word/header") || part.hasPrefix("word/footer"),
                      let xml = String(data: entry.data, encoding: .utf8) else { continue }
                let text = xml.components(separatedBy: "</w:p>").map { part -> String in
                    var line = ""
                    var search = part.startIndex
                    while let open = part.range(of: "<w:t", range: search..<part.endIndex) {
                        let next = open.upperBound < part.endIndex ? part[open.upperBound] : " "
                        guard next == ">" || next == " ", let gt = part.range(of: ">", range: open.upperBound..<part.endIndex),
                              let close = part.range(of: "</w:t>", range: gt.upperBound..<part.endIndex) else { search = open.upperBound; continue }
                        line += OfficeXML.unescape(String(part[gt.upperBound..<close.lowerBound]))
                        search = close.upperBound
                    }
                    return line
                }.filter { !$0.isEmpty }.joined(separator: "\n")
                let align: NSTextAlignment = xml.contains("w:val=\"center\"") ? .center : (xml.contains("w:val=\"right\"") ? .right : .left)
                if part.hasPrefix("word/header"), bands.header == nil { bands.header = WordPageBands.plain(text, alignment: align) }
                if part.hasPrefix("word/footer"), bands.footer == nil { bands.footer = WordPageBands.plain(text, alignment: align) }
            }
        } else if let styles = entries.first(where: { $0.name == "styles.xml" }).flatMap({ String(data: $0.data, encoding: .utf8) }) {
            func section(_ tag: String) -> Data? {
                guard let open = styles.range(of: "<style:\(tag)>"), let close = styles.range(of: "</style:\(tag)>", range: open.upperBound..<styles.endIndex) else { return nil }
                let inner = String(styles[open.upperBound..<close.lowerBound])
                    .replacingOccurrences(of: "</text:p>", with: "\n")
                    .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                return WordPageBands.plain(OfficeXML.unescape(inner).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            bands.header = section("header")
            bands.footer = section("footer")
        }
        return bands
    }
}
