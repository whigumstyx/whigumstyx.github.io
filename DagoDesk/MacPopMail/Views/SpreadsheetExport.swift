import AppKit
import Foundation

struct SheetExportCell {
    var row: Int
    var column: Int
    var raw: String
    var value: String
    var display: String
    var style: SpreadsheetCellStyle
    var link: String?

    var formula: String? { raw.hasPrefix("=") && raw.count > 1 && value != "#ERR" ? String(raw.dropFirst()).trimmingCharacters(in: .whitespaces) : nil }
    var number: Double? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .letters) == nil, let n = Double(trimmed), n.isFinite else { return nil }
        return n
    }
}

struct SheetExportPage {
    var name: String
    var rows: Int
    var columns: Int
    var cells: [SheetExportCell]
    var columnWidths: [Int: Double]
    var rowHeights: [Int: Double]
    var bands: SheetPageBands
    var hiddenRows: Set<Int>
    var hiddenColumns: Set<Int>
}

/// The workbook's own data, kept inside other formats so DagoDigits reopens it unchanged.
struct SheetEmbeddedCopy: Codable {
    var fingerprint: String
    var workbook: Data

    static let path = "dagodesk/workbook.xml"

    func xml() -> Data {
        Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><dagodesk fingerprint=\"\(fingerprint)\">\(workbook.base64EncodedString())</dagodesk>".utf8)
    }

    init(fingerprint: String, workbook: Data) {
        self.fingerprint = fingerprint
        self.workbook = workbook
    }

    init?(xml: Data) {
        guard let text = String(data: xml, encoding: .utf8),
              let start = text.range(of: "fingerprint=\""), let quote = text.range(of: "\">", range: start.upperBound..<text.endIndex),
              let end = text.range(of: "</dagodesk>", range: quote.upperBound..<text.endIndex),
              let data = Data(base64Encoded: String(text[quote.upperBound..<end.lowerBound])) else { return nil }
        fingerprint = String(text[start.upperBound..<quote.lowerBound])
        workbook = data
    }

    static func fingerprint(of files: [(String, Data)]) -> String {
        var joined = Data()
        for (name, data) in files.sorted(by: { $0.0 < $1.0 }) where name != path {
            joined.append(Data(name.utf8))
            joined.append(data)
        }
        return OfficeXML.hash(joined)
    }

    static func find(inPackage data: Data) -> Data? {
        let files = OfficeSpreadsheetXLSX.packageEntries(in: data).map { ($0.name, $0.data) }
        guard let entry = files.first(where: { $0.0 == path }), let copy = SheetEmbeddedCopy(xml: entry.1),
              copy.fingerprint == fingerprint(of: files) else { return nil }
        return copy.workbook
    }
}

enum SheetExport {
    static func cleanHex(_ hex: String) -> String? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
        return cleaned.count == 6 && Int(cleaned, radix: 16) != nil ? cleaned : nil
    }

    static func fontName(_ style: SpreadsheetCellStyle) -> String {
        style.fontName.isEmpty || style.fontName.hasPrefix("System") ? "Helvetica" : style.fontName
    }

    static func numberFormat(_ style: SpreadsheetCellStyle) -> String? {
        let decimals = max(0, min(style.decimals, 10))
        let tail = decimals > 0 ? "." + String(repeating: "0", count: decimals) : ""
        switch style.numberFormat {
        case "currency": return "\"$\"#,##0" + tail
        case "percent": return "0" + tail + "%"
        case "number": return "#,##0" + tail
        default: return nil
        }
    }

    private struct StyleTable {
        var styles: [SpreadsheetCellStyle] = [SpreadsheetCellStyle()]
        mutating func index(_ style: SpreadsheetCellStyle) -> Int {
            if let i = styles.firstIndex(of: style) { return i }
            styles.append(style)
            return styles.count - 1
        }
    }

    static func excelBand(_ text: SheetPageText) -> String {
        func part(_ code: String, _ value: String) -> String {
            guard !value.isEmpty else { return "" }
            let filled = value.replacingOccurrences(of: "&", with: "&&")
                .replacingOccurrences(of: "{pages}", with: "&N")
                .replacingOccurrences(of: "{page}", with: "&P")
                .replacingOccurrences(of: "{date}", with: "&D")
                .replacingOccurrences(of: "{time}", with: "&T")
                .replacingOccurrences(of: "{title}", with: "&F")
                .replacingOccurrences(of: "{sheet}", with: "&A")
            return code + filled
        }
        return part("&L", text.left) + part("&C", text.center) + part("&R", text.right)
    }

    // MARK: XLSX

    static func xlsx(_ pages: [SheetExportPage], native: Data?) -> Data? {
        guard !pages.isEmpty else { return nil }
        var table = StyleTable()
        var files: [(String, Data)] = []
        var overrides = ""
        var sheetList = ""
        var rels = ""
        for (i, page) in pages.enumerated() {
            let n = i + 1
            let path = "xl/worksheets/sheet\(n).xml"
            overrides += "<Override PartName=\"/\(path)\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            sheetList += "<sheet name=\"\(OfficeXML.escape(page.name))\" sheetId=\"\(n)\" r:id=\"rId\(n)\"/>"
            rels += "<Relationship Id=\"rId\(n)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(n).xml\"/>"
            var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">"
            let columns = Set(page.columnWidths.keys).union(page.hiddenColumns).filter { $0 >= 0 && $0 < 16384 }.sorted()
            if !columns.isEmpty {
                xml += "<cols>"
                for c in columns {
                    let width = max(1, (page.columnWidths[c] ?? 88) / 7)
                    xml += "<col min=\"\(c + 1)\" max=\"\(c + 1)\" width=\"\(String(format: "%.2f", width))\" customWidth=\"1\"\(page.hiddenColumns.contains(c) ? " hidden=\"1\"" : "")/>"
                }
                xml += "</cols>"
            }
            xml += "<sheetData>"
            let byRow = Dictionary(grouping: page.cells, by: \.row)
            let rows = Set(byRow.keys).union(page.rowHeights.keys).union(page.hiddenRows).filter { $0 >= 0 }.sorted()
            for r in rows {
                var attrs = "r=\"\(r + 1)\""
                if let h = page.rowHeights[r] { attrs += " ht=\"\(String(format: "%.1f", h))\" customHeight=\"1\"" }
                if page.hiddenRows.contains(r) { attrs += " hidden=\"1\"" }
                xml += "<row \(attrs)>"
                for cell in (byRow[r] ?? []).sorted(by: { $0.column < $1.column }) {
                    let address = SpreadsheetSession.address(row: cell.row, column: cell.column)
                    let s = table.index(cell.style)
                    let head = "<c r=\"\(address)\"" + (s > 0 ? " s=\"\(s)\"" : "")
                    if let formula = cell.formula {
                        let f = "<f>\(OfficeXML.escape(formula))</f>"
                        if let number = cell.number {
                            xml += "\(head)>\(f)<v>\(number)</v></c>"
                        } else {
                            xml += "\(head) t=\"str\">\(f)<v>\(OfficeXML.escape(cell.value))</v></c>"
                        }
                    } else if let number = cell.number {
                        xml += "\(head)><v>\(number)</v></c>"
                    } else if !cell.raw.isEmpty {
                        xml += "\(head) t=\"inlineStr\"><is><t xml:space=\"preserve\">\(OfficeXML.escape(cell.value))</t></is></c>"
                    } else if s > 0 {
                        xml += "\(head)></c>"
                    }
                }
                xml += "</row>"
            }
            xml += "</sheetData>"
            xml += "<pageMargins left=\"0.5\" right=\"0.5\" top=\"0.75\" bottom=\"0.75\" header=\"0.3\" footer=\"0.3\"/>"
            xml += "<pageSetup orientation=\"landscape\"/>"
            if !page.bands.isEmpty {
                xml += "<headerFooter>"
                if !page.bands.header.isEmpty { xml += "<oddHeader>\(OfficeXML.escape(excelBand(page.bands.header)))</oddHeader>" }
                if !page.bands.footer.isEmpty { xml += "<oddFooter>\(OfficeXML.escape(excelBand(page.bands.footer)))</oddFooter>" }
                xml += "</headerFooter>"
            }
            xml += "</worksheet>"
            files.append((path, Data(xml.utf8)))
        }
        let stylesID = "rId\(pages.count + 1)"
        rels += "<Relationship Id=\"\(stylesID)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        let types = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>\(overrides)</Types>"
        files.insert(("[Content_Types].xml", Data(types.utf8)), at: 0)
        files.append(("_rels/.rels", Data("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>".utf8)))
        files.append(("xl/workbook.xml", Data("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>\(sheetList)</sheets><calcPr fullCalcOnLoad=\"1\"/></workbook>".utf8)))
        files.append(("xl/_rels/workbook.xml.rels", Data("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(rels)</Relationships>".utf8)))
        files.append(("xl/styles.xml", Data(xlsxStyles(table.styles).utf8)))
        if let native {
            files.append((SheetEmbeddedCopy.path, SheetEmbeddedCopy(fingerprint: SheetEmbeddedCopy.fingerprint(of: files), workbook: native).xml()))
        }
        return OfficeSpreadsheetXLSX.package(files)
    }

    private static func xlsxStyles(_ styles: [SpreadsheetCellStyle]) -> String {
        var fonts = ""
        var fills = "<fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>"
        var borders = "<border><left/><right/><top/><bottom/><diagonal/></border>"
        borders += "<border><left style=\"thin\"><color auto=\"1\"/></left><right style=\"thin\"><color auto=\"1\"/></right><top style=\"thin\"><color auto=\"1\"/></top><bottom style=\"thin\"><color auto=\"1\"/></bottom><diagonal/></border>"
        var formats = ""
        var formatCount = 0
        var xfs = ""
        var fillCount = 2
        for (i, style) in styles.enumerated() {
            var font = ""
            if style.bold { font += "<b/>" }
            if style.italic { font += "<i/>" }
            if style.strike { font += "<strike/>" }
            if style.underline { font += "<u/>" }
            if style.superscript { font += "<vertAlign val=\"superscript\"/>" } else if style.subscripted { font += "<vertAlign val=\"subscript\"/>" }
            font += "<sz val=\"\(style.fontSize)\"/>"
            if let color = cleanHex(style.textColorHex) { font += "<color rgb=\"FF\(color)\"/>" }
            font += "<name val=\"\(OfficeXML.escape(fontName(style)))\"/>"
            fonts += "<font>\(font)</font>"
            var fillID = 0
            if let fill = cleanHex(style.fillColorHex) {
                fills += "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF\(fill)\"/><bgColor indexed=\"64\"/></patternFill></fill>"
                fillID = fillCount
                fillCount += 1
            }
            var numID = 0
            if let format = numberFormat(style) {
                numID = 164 + formatCount
                formats += "<numFmt numFmtId=\"\(numID)\" formatCode=\"\(OfficeXML.escape(format))\"/>"
                formatCount += 1
            }
            let horizontal = style.alignmentRaw == "center" ? "center" : (style.alignmentRaw == "trailing" ? "right" : "general")
            xfs += "<xf numFmtId=\"\(numID)\" fontId=\"\(i)\" fillId=\"\(fillID)\" borderId=\"\(style.bordered ? 1 : 0)\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment horizontal=\"\(horizontal)\" vertical=\"center\"\(style.wrap ? " wrapText=\"1\"" : "")/></xf>"
        }
        let nums = formatCount > 0 ? "<numFmts count=\"\(formatCount)\">\(formats)</numFmts>" : ""
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">\(nums)<fonts count=\"\(styles.count)\">\(fonts)</fonts><fills count=\"\(fillCount)\">\(fills)</fills><borders count=\"2\">\(borders)</borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"\(styles.count)\">\(xfs)</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
    }

    // MARK: ODS

    private static let odfNamespaces = "xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:style=\"urn:oasis:names:tc:opendocument:xmlns:style:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:fo=\"urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0\" xmlns:number=\"urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0\" xmlns:of=\"urn:oasis:names:tc:opendocument:xmlns:of:1.2\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" office:version=\"1.2\""

    private static func odfText(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line in
            "<text:p>\(OfficeXML.escape(line).replacingOccurrences(of: "\t", with: "<text:tab/>"))</text:p>"
        }.joined()
    }

    private static func odfFormula(_ formula: String) -> String? {
        let pattern = try? NSRegularExpression(pattern: #"\$?([A-Za-z]{1,3})\$?([0-9]+)(?::\$?([A-Za-z]{1,3})\$?([0-9]+))?"#)
        guard let pattern, !formula.contains("\"") else { return nil }
        let ns = formula as NSString
        var out = ""
        var cursor = 0
        for m in pattern.matches(in: formula, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)).replacingOccurrences(of: ",", with: ";")
            let a = ns.substring(with: m.range(at: 1)).uppercased() + ns.substring(with: m.range(at: 2))
            if m.range(at: 3).location != NSNotFound {
                let b = ns.substring(with: m.range(at: 3)).uppercased() + ns.substring(with: m.range(at: 4))
                out += "[.\(a):.\(b)]"
            } else {
                out += "[.\(a)]"
            }
            cursor = NSMaxRange(m.range)
        }
        out += ns.substring(from: cursor).replacingOccurrences(of: ",", with: ";")
        return "of:=" + out
    }

    private static func odfBand(_ text: String) -> String {
        var out = OfficeXML.escape(text)
        let map = [("{pages}", "<text:page-count>1</text:page-count>"), ("{page}", "<text:page-number>1</text:page-number>"),
                   ("{date}", "<text:date/>"), ("{time}", "<text:time/>"), ("{title}", "<text:file-name/>"), ("{sheet}", "<text:sheet-name/>")]
        for (token, xml) in map { out = out.replacingOccurrences(of: token, with: xml) }
        return out
    }

    static func ods(_ pages: [SheetExportPage], native: Data?) -> Data? {
        guard !pages.isEmpty else { return nil }
        var table = StyleTable()
        var auto = ""
        var body = ""
        var masters = ""
        for (i, page) in pages.enumerated() {
            auto += "<style:style style:name=\"ta\(i)\" style:family=\"table\" style:master-page-name=\"Page\(i)\"><style:table-properties style:writing-mode=\"lr-tb\"/></style:style>"
            var bands = ""
            for (tag, band) in [("header", page.bands.header), ("footer", page.bands.footer)] where !band.isEmpty {
                bands += "<style:\(tag)>"
                for (region, value) in [("left", band.left), ("center", band.center), ("right", band.right)] where !value.isEmpty {
                    bands += "<style:region-\(region)><text:p>\(odfBand(value))</text:p></style:region-\(region)>"
                }
                bands += "</style:\(tag)>"
            }
            masters += "<style:master-page style:name=\"Page\(i)\" style:page-layout-name=\"Mpm1\">\(bands)</style:master-page>"

            body += "<table:table table:name=\"\(OfficeXML.escape(page.name))\" table:style-name=\"ta\(i)\">"
            let columnCount = max(page.columns, (page.columnWidths.keys.max() ?? -1) + 1)
            for c in 0..<columnCount {
                let width = page.columnWidths[c] ?? 88
                auto += "<style:style style:name=\"co\(i)_\(c)\" style:family=\"table-column\"><style:table-column-properties style:column-width=\"\(String(format: "%.1f", width))pt\"/></style:style>"
                body += "<table:table-column table:style-name=\"co\(i)_\(c)\"\(page.hiddenColumns.contains(c) ? " table:visibility=\"collapse\"" : "")></table:table-column>"
            }
            let byRow = Dictionary(grouping: page.cells, by: \.row)
            let rowCount = max(page.rows, (page.rowHeights.keys.max() ?? -1) + 1)
            for r in 0..<rowCount {
                var attrs = ""
                if let h = page.rowHeights[r] {
                    auto += "<style:style style:name=\"ro\(i)_\(r)\" style:family=\"table-row\"><style:table-row-properties style:row-height=\"\(String(format: "%.1f", h))pt\" style:use-optimal-row-height=\"false\"/></style:style>"
                    attrs += " table:style-name=\"ro\(i)_\(r)\""
                }
                if page.hiddenRows.contains(r) { attrs += " table:visibility=\"collapse\"" }
                body += "<table:table-row\(attrs)>"
                let cells = Dictionary((byRow[r] ?? []).map { ($0.column, $0) }, uniquingKeysWith: { a, _ in a })
                let last = cells.keys.max() ?? 0
                for c in 0...last {
                    guard let cell = cells[c] else {
                        body += "<table:table-cell></table:table-cell>"
                        continue
                    }
                    let s = table.index(cell.style)
                    var head = "<table:table-cell table:style-name=\"ce\(s)\""
                    if let formula = cell.formula, let odf = odfFormula(formula) { head += " table:formula=\"\(OfficeXML.escape(odf))\"" }
                    if cell.raw.isEmpty {
                        body += head + "></table:table-cell>"
                    } else if let number = cell.number {
                        let type = cell.style.numberFormat == "percent" ? "percentage" : "float"
                        body += head + " office:value-type=\"\(type)\" office:value=\"\(number)\">" + odfText(cell.display) + "</table:table-cell>"
                    } else {
                        body += head + " office:value-type=\"string\">" + odfText(cell.value) + "</table:table-cell>"
                    }
                }
                body += "</table:table-row>"
            }
            body += "</table:table>"
        }
        for (i, style) in table.styles.enumerated() {
            var data = ""
            if style.numberFormat != "general" {
                let decimals = max(0, min(style.decimals, 10))
                let number = "<number:number number:decimal-places=\"\(decimals)\" number:min-integer-digits=\"1\" number:grouping=\"true\"/>"
                switch style.numberFormat {
                case "currency": auto += "<number:currency-style style:name=\"N\(i)\"><number:currency-symbol>$</number:currency-symbol>\(number)</number:currency-style>"
                case "percent": auto += "<number:percentage-style style:name=\"N\(i)\">\(number)<number:text>%</number:text></number:percentage-style>"
                default: auto += "<number:number-style style:name=\"N\(i)\">\(number)</number:number-style>"
                }
                data = " style:data-style-name=\"N\(i)\""
            }
            var cellProps = "style:vertical-align=\"middle\""
            if let fill = cleanHex(style.fillColorHex) { cellProps += " fo:background-color=\"#\(fill)\"" }
            if style.bordered { cellProps += " fo:border=\"0.75pt solid #000000\"" }
            if style.wrap { cellProps += " fo:wrap-option=\"wrap\"" }
            var textProps = "fo:font-family=\"\(OfficeXML.escape(fontName(style)))\" fo:font-size=\"\(style.fontSize)pt\""
            if style.bold { textProps += " fo:font-weight=\"bold\"" }
            if style.italic { textProps += " fo:font-style=\"italic\"" }
            if style.underline { textProps += " style:text-underline-style=\"solid\" style:text-underline-width=\"auto\" style:text-underline-color=\"font-color\"" }
            if style.strike { textProps += " style:text-line-through-style=\"solid\"" }
            if style.superscript { textProps += " style:text-position=\"super 58%\"" } else if style.subscripted { textProps += " style:text-position=\"sub 58%\"" }
            if let color = cleanHex(style.textColorHex) { textProps += " fo:color=\"#\(color)\"" }
            var para = ""
            if style.alignmentRaw == "center" { para = "<style:paragraph-properties fo:text-align=\"center\"/>" }
            if style.alignmentRaw == "trailing" { para = "<style:paragraph-properties fo:text-align=\"end\"/>" }
            auto += "<style:style style:name=\"ce\(i)\" style:family=\"table-cell\"\(data)><style:table-cell-properties \(cellProps)/>\(para)<style:text-properties \(textProps)/></style:style>"
        }
        let content = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><office:document-content \(odfNamespaces)><office:automatic-styles>\(auto)</office:automatic-styles><office:body><office:spreadsheet>\(body)</office:spreadsheet></office:body></office:document-content>"
        let styles = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><office:document-styles \(odfNamespaces)><office:automatic-styles><style:page-layout style:name=\"Mpm1\"><style:page-layout-properties fo:page-width=\"11in\" fo:page-height=\"8.5in\" style:print-orientation=\"landscape\" fo:margin-top=\"0.5in\" fo:margin-bottom=\"0.5in\" fo:margin-left=\"0.5in\" fo:margin-right=\"0.5in\"/><style:header-style><style:header-footer-properties fo:min-height=\"0.3in\" fo:margin-bottom=\"0.1in\"/></style:header-style><style:footer-style><style:header-footer-properties fo:min-height=\"0.3in\" fo:margin-top=\"0.1in\"/></style:footer-style></style:page-layout></office:automatic-styles><office:master-styles>\(masters)</office:master-styles></office:document-styles>"
        let mime = "application/vnd.oasis.opendocument.spreadsheet"
        var entries = "<manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"\(mime)\"/><manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"/><manifest:file-entry manifest:full-path=\"styles.xml\" manifest:media-type=\"text/xml\"/>"
        if native != nil { entries += "<manifest:file-entry manifest:full-path=\"\(SheetEmbeddedCopy.path)\" manifest:media-type=\"text/xml\"/>" }
        let manifest = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\" manifest:version=\"1.2\">\(entries)</manifest:manifest>"
        var files: [(String, Data)] = [("mimetype", Data(mime.utf8)), ("content.xml", Data(content.utf8)), ("styles.xml", Data(styles.utf8)), ("META-INF/manifest.xml", Data(manifest.utf8))]
        if let native {
            files.append((SheetEmbeddedCopy.path, SheetEmbeddedCopy(fingerprint: SheetEmbeddedCopy.fingerprint(of: files), workbook: native).xml()))
        }
        return OfficeSpreadsheetXLSX.package(files)
    }

    // MARK: HTML

    static func html(_ pages: [SheetExportPage], title: String) -> Data {
        var body = ""
        let now = Date()
        for page in pages {
            body += "<section><h2>\(OfficeXML.escape(page.name))</h2>"
            func band(_ text: SheetPageText) -> String {
                guard !text.isEmpty else { return "" }
                let f = text.filled(page: 1, pages: 1, title: title, sheet: page.name, now: now)
                return "<div class=\"band\"><span>\(OfficeXML.escape(f.left))</span><span>\(OfficeXML.escape(f.center))</span><span>\(OfficeXML.escape(f.right))</span></div>"
            }
            body += band(page.bands.header)
            let columns = (0..<page.columns).filter { !page.hiddenColumns.contains($0) }
            body += "<table><colgroup>" + columns.map { "<col style=\"width:\(Int(page.columnWidths[$0] ?? 88))px\">" }.joined() + "</colgroup>"
            let byRow = Dictionary(grouping: page.cells, by: \.row)
            for r in 0..<page.rows where !page.hiddenRows.contains(r) {
                let cells = Dictionary((byRow[r] ?? []).map { ($0.column, $0) }, uniquingKeysWith: { a, _ in a })
                body += "<tr style=\"height:\(Int(page.rowHeights[r] ?? 24))px\">"
                for c in columns {
                    guard let cell = cells[c] else { body += "<td></td>"; continue }
                    let s = cell.style
                    var css = "font-family:'\(fontName(s).replacingOccurrences(of: "'", with: ""))',sans-serif;font-size:\(s.fontSize)pt"
                    if s.bold { css += ";font-weight:bold" }
                    if s.italic { css += ";font-style:italic" }
                    let lines = [s.underline ? "underline" : nil, s.strike ? "line-through" : nil].compactMap { $0 }
                    if !lines.isEmpty { css += ";text-decoration:" + lines.joined(separator: " ") }
                    if let color = cleanHex(s.textColorHex) { css += ";color:#\(color)" }
                    if let fill = cleanHex(s.fillColorHex) { css += ";background:#\(fill)" }
                    if s.bordered { css += ";border:1px solid #000" }
                    css += ";text-align:" + (s.alignmentRaw == "center" ? "center" : (s.alignmentRaw == "trailing" ? "right" : "left"))
                    css += s.wrap ? ";white-space:pre-wrap" : ";white-space:nowrap"
                    var text = OfficeXML.escape(cell.display)
                    if s.superscript { text = "<sup>\(text)</sup>" } else if s.subscripted { text = "<sub>\(text)</sub>" }
                    if let link = cell.link, !link.hasPrefix("#") { text = "<a href=\"\(OfficeXML.escape(link))\">\(text)</a>" }
                    body += "<td style=\"\(OfficeXML.escape(css))\">\(text)</td>"
                }
                body += "</tr>"
            }
            body += "</table>" + band(page.bands.footer) + "</section>\n"
        }
        let page = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>\(OfficeXML.escape(title))</title>
        <style>body{font-family:-apple-system,Helvetica,Arial,sans-serif;margin:2em;color:#000;background:#fff}table{border-collapse:collapse;table-layout:fixed}td{border:1px solid #ccc;padding:2px 4px;overflow:hidden}.band{display:flex;justify-content:space-between;margin:8px 0;font-size:10pt}</style>
        </head><body>
        \(body)</body></html>
        """
        return Data(page.utf8)
    }
}

/// Reads OpenDocument spreadsheet cells, including repeated and empty cells.
final class SheetODSReader: NSObject, XMLParserDelegate {
    private var sheets: [(name: String, rows: [[String]])] = []
    private var name = ""
    private var rows: [[String]] = []
    private var row: [String] = []
    private var rowRepeat = 1
    private var cellRepeat = 1
    private var cellValue: String?
    private var cellFormula: String?
    private var paragraphs: [String] = []
    private var paragraph: String?
    private var depth = 0
    private var skip = 0

    static func sheets(from data: Data) -> [(name: String, rows: [[String]])]? {
        let reader = SheetODSReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        _ = parser.parse()
        return reader.sheets.isEmpty ? nil : reader.sheets
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if skip > 0 { skip += 1; return }
        switch element {
        case "table:table":
            depth += 1
            if depth == 1 { name = a["table:name"] ?? "Sheet\(sheets.count + 1)"; rows = [] }
        case "table:table-row" where depth == 1:
            row = []
            rowRepeat = max(1, Int(a["table:number-rows-repeated"] ?? "1") ?? 1)
        case "table:table-cell", "table:covered-table-cell":
            guard depth == 1 else { return }
            cellRepeat = max(1, Int(a["table:number-columns-repeated"] ?? "1") ?? 1)
            paragraphs = []
            cellValue = nil
            cellFormula = OfficeSpreadsheetODS.normalizedODSFormula(a["table:formula"] ?? "")
            if let type = a["office:value-type"], ["float", "percentage", "currency"].contains(type) {
                cellValue = a["office:value"]
            }
        case "office:annotation":
            skip = 1
        case "text:p", "text:h":
            if depth == 1 { paragraph = "" }
        case "text:s":
            paragraph?.append(String(repeating: " ", count: max(0, min(100, Int(a["text:c"] ?? "1") ?? 1))))
        case "text:tab":
            paragraph?.append("\t")
        case "text:line-break":
            paragraph?.append("\n")
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if skip == 0 { paragraph?.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if skip > 0 { skip -= 1; return }
        switch element {
        case "text:p", "text:h":
            if let paragraph { paragraphs.append(paragraph) }
            paragraph = nil
        case "table:table-cell", "table:covered-table-cell":
            guard depth == 1 else { return }
            let text = cellFormula ?? cellValue ?? paragraphs.joined(separator: "\n")
            let count = min(cellRepeat, max(0, 1024 - row.count))
            if count > 0 { row.append(contentsOf: repeatElement(text, count: count)) }
        case "table:table-row" where depth == 1:
            while row.last?.isEmpty == true { row.removeLast() }
            let count = min(rowRepeat, max(0, 20000 - rows.count))
            if count > 0 { rows.append(contentsOf: repeatElement(row, count: count)) }
        case "table:table":
            if depth == 1 {
                while rows.last?.isEmpty == true { rows.removeLast() }
                sheets.append((name, rows))
            }
            depth -= 1
        default: break
        }
    }
}
