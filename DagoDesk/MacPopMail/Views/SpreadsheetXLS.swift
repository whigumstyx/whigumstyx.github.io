import Foundation

private struct XLSBytes {
    var bytes: [UInt8] = []
    mutating func u8(_ v: Int) { bytes.append(UInt8(truncatingIfNeeded: v)) }
    mutating func u16(_ v: Int) { u8(v); u8(v >> 8) }
    mutating func u32(_ v: Int) { u16(v); u16(v >> 16) }
    mutating func f64(_ v: Double) {
        let bits = v.bitPattern
        for i in 0..<8 { bytes.append(UInt8(truncatingIfNeeded: bits >> (8 * UInt64(i)))) }
    }
    mutating func add(_ other: [UInt8]) { bytes.append(contentsOf: other) }
    mutating func zeros(_ n: Int) { bytes.append(contentsOf: repeatElement(0, count: n)) }
    mutating func string(_ text: String, short: Bool = false) {
        let units = Array(text.utf16)
        let wide = units.contains { $0 > 255 }
        if short { u8(units.count) } else { u16(units.count) }
        u8(wide ? 1 : 0)
        for u in units { if wide { u16(Int(u)) } else { u8(Int(u)) } }
    }
}

private struct XLSStream {
    var bytes: [UInt8] = []
    mutating func record(_ id: Int, _ body: [UInt8] = []) {
        var head = XLSBytes()
        head.u16(id)
        head.u16(body.count)
        bytes.append(contentsOf: head.bytes)
        bytes.append(contentsOf: body)
    }
    mutating func record(_ id: Int, _ build: (inout XLSBytes) -> Void) {
        var body = XLSBytes()
        build(&body)
        record(id, body.bytes)
    }
}

/// Excel 97-2003 (BIFF8) workbooks.
enum SheetXLS {
    static let signature: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    private static let copyName = "DagoDesk"

    private static func bof(_ type: Int) -> [UInt8] {
        var b = XLSBytes()
        b.u16(0x0600); b.u16(type); b.u16(0x0DBB); b.u16(0x07CC); b.u32(0x00000041); b.u32(0x00000006)
        return b.bytes
    }

    static func write(_ pages: [SheetExportPage], native: Data?) -> Data? {
        guard !pages.isEmpty else { return nil }
        var styles: [SpreadsheetCellStyle] = [SpreadsheetCellStyle()]
        var palette: [String] = []
        func color(_ hex: String) -> Int? {
            guard let clean = SheetExport.cleanHex(hex) else { return nil }
            if let i = palette.firstIndex(of: clean) { return 8 + i }
            guard palette.count < 56 else { return nil }
            palette.append(clean)
            return 7 + palette.count
        }
        var strings: [String] = []
        var stringIndex: [String: Int] = [:]
        var stringTotal = 0
        func shared(_ text: String) -> Int {
            stringTotal += 1
            let clipped = String(decoding: Array(text.utf16.prefix(32767)), as: UTF16.self)
            if let i = stringIndex[clipped] { return i }
            strings.append(clipped)
            stringIndex[clipped] = strings.count - 1
            return strings.count - 1
        }
        var lookup: [String: Int] = [:]
        func xf(_ style: SpreadsheetCellStyle) -> Int {
            let key = "\(style.bold)\(style.italic)\(style.underline)\(style.strike)\(style.superscript)\(style.subscripted)|\(style.alignmentRaw)|\(style.fontName)|\(style.fontSize)|\(style.textColorHex)|\(style.fillColorHex)|\(style.bordered)\(style.wrap)|\(style.numberFormat)|\(style.decimals)"
            if let i = lookup[key] { return 15 + i }
            if style == styles[0] { lookup[key] = 0; return 15 }
            styles.append(style)
            lookup[key] = styles.count - 1
            return 15 + styles.count - 1
        }

        var sheets: [[UInt8]] = []
        for (pageIndex, page) in pages.enumerated() {
            var s = XLSStream()
            s.record(0x0809, bof(0x0010))
            s.record(0x000D) { $0.u16(1) }
            s.record(0x005F) { $0.u16(1) }
            for (id, band) in [(0x0014, page.bands.header), (0x0015, page.bands.footer)] {
                let text = String(decoding: Array(SheetExport.excelBand(band).utf16.prefix(255)), as: UTF16.self)
                if text.isEmpty { s.record(id) } else { s.record(id) { $0.string(text) } }
            }
            s.record(0x00A1) { b in
                b.u16(1); b.u16(100); b.u16(1); b.u16(1); b.u16(1); b.u16(0); b.u16(300); b.u16(300); b.f64(0.3); b.f64(0.3); b.u16(1)
            }
            s.record(0x0055) { $0.u16(12) }
            for c in Set(page.columnWidths.keys).union(page.hiddenColumns).filter({ $0 >= 0 && $0 < 256 }).sorted() {
                let width = Int(max(1, min(255, (page.columnWidths[c] ?? 88) / 7)) * 256)
                s.record(0x007D) { b in
                    b.u16(c); b.u16(c); b.u16(width); b.u16(15); b.u16(page.hiddenColumns.contains(c) ? 3 : 2); b.u16(0)
                }
            }
            let cells = page.cells.filter { $0.row >= 0 && $0.row < 65536 && $0.column >= 0 && $0.column < 256 }
            let lastRow = (cells.map(\.row).max() ?? -1) + 1
            let lastColumn = (cells.map(\.column).max() ?? -1) + 1
            s.record(0x0200) { b in b.u32(0); b.u32(lastRow); b.u16(0); b.u16(lastColumn); b.u16(0) }
            let byRow = Dictionary(grouping: cells, by: \.row)
            let rows = Set(byRow.keys).union(page.rowHeights.keys).union(page.hiddenRows).filter { $0 >= 0 && $0 < 65536 }.sorted()
            for r in rows {
                let line = (byRow[r] ?? []).sorted { $0.column < $1.column }
                let height = page.rowHeights[r]
                var flags = 0x000F0100
                if height != nil { flags |= 0x40 }
                if page.hiddenRows.contains(r) { flags |= 0x20 }
                s.record(0x0208) { b in
                    b.u16(r); b.u16(line.first?.column ?? 0); b.u16((line.last?.column ?? -1) + 1)
                    b.u16(min(8190, Int((height ?? 24) * 20))); b.u16(0); b.u16(0); b.u32(flags)
                }
                for cell in line {
                    let format = xf(cell.style)
                    func head(_ b: inout XLSBytes) { b.u16(r); b.u16(cell.column); b.u16(format) }
                    if let formula = cell.formula, let tokens = XLSFormula.encode(formula) {
                        let number = cell.number
                        s.record(0x0006) { b in
                            head(&b)
                            if let number { b.f64(number) } else { b.add([0, 0, 0, 0, 0, 0, 0xFF, 0xFF]) }
                            b.u16(0x0001); b.u32(0); b.u16(tokens.count); b.add(tokens)
                        }
                        if number == nil {
                            let text = String(decoding: Array(cell.value.utf16.prefix(4000)), as: UTF16.self)
                            s.record(0x0207) { $0.string(text) }
                        }
                    } else if let number = cell.number {
                        s.record(0x0203) { b in head(&b); b.f64(number) }
                    } else if !cell.raw.isEmpty {
                        let index = shared(cell.value)
                        s.record(0x00FD) { b in head(&b); b.u32(index) }
                    } else if format != 15 {
                        s.record(0x0201) { b in head(&b) }
                    }
                }
            }
            s.record(0x023E) { b in
                b.u16(pageIndex == 0 ? 0x06B6 : 0x00B6); b.u16(0); b.u16(0); b.u32(0x40); b.u16(0); b.u16(0); b.u16(0); b.u16(0)
            }
            s.record(0x000A)
            sheets.append(s.bytes)
        }

        var g = XLSStream()
        g.record(0x0809, bof(0x0005))
        g.record(0x0042) { $0.u16(1200) }
        g.record(0x003D) { b in
            b.u16(0); b.u16(0); b.u16(0x4000); b.u16(0x2000); b.u16(0x0038); b.u16(0); b.u16(0); b.u16(1); b.u16(0x0258)
        }
        g.record(0x0022) { $0.u16(0) }
        func font(_ style: SpreadsheetCellStyle) {
            let fill = color(style.textColorHex) ?? 0x7FFF
            g.record(0x0031) { b in
                b.u16(Int(max(1, min(409, style.fontSize)) * 20))
                b.u16((style.italic ? 0x02 : 0) | (style.strike ? 0x08 : 0))
                b.u16(fill); b.u16(style.bold ? 700 : 400)
                b.u16(style.superscript ? 1 : (style.subscripted ? 2 : 0))
                b.u8(style.underline ? 1 : 0); b.u8(0); b.u8(0); b.u8(0)
                b.string(String(SheetExport.fontName(style).prefix(31)), short: true)
            }
        }
        for _ in 0..<4 { font(SpreadsheetCellStyle()) }
        for style in styles { font(style) }
        var formats: [Int: Int] = [:]
        var nextFormat = 164
        for (i, style) in styles.enumerated() {
            if let format = SheetExport.numberFormat(style) {
                let id = nextFormat
                formats[i] = id
                nextFormat += 1
                g.record(0x041E) { b in b.u16(id); b.string(format) }
            }
        }
        for _ in 0..<15 {
            g.record(0x00E0) { b in
                b.u16(0); b.u16(0); b.u16(0xFFF5); b.u8(0x20); b.u8(0); b.u8(0); b.u8(0xF4); b.zeros(10); b.u16(0x20C0)
            }
        }
        for (i, style) in styles.enumerated() {
            let fill = color(style.fillColorHex)
            let horizontal = style.alignmentRaw == "center" ? 2 : (style.alignmentRaw == "trailing" ? 3 : 0)
            g.record(0x00E0) { b in
                b.u16(i + 5); b.u16(formats[i] ?? 0); b.u16(0x0001)
                b.u8(horizontal | (style.wrap ? 0x08 : 0) | 0x10); b.u8(0); b.u8(0); b.u8(0xFC)
                if style.bordered {
                    b.u16(0x1111); b.u16(0x40 | (0x40 << 7))
                } else {
                    b.u16(0); b.u16(0)
                }
                var third = style.bordered ? (0x40 | (0x40 << 7)) : 0
                if fill != nil { third |= 1 << 26 }
                b.u32(third)
                b.u16((fill ?? 0x40) | (0x41 << 7))
            }
        }
        g.record(0x0293) { b in b.u16(0x8000); b.u8(0); b.u8(0xFF) }
        if !palette.isEmpty {
            g.record(0x0092) { b in
                b.u16(56)
                for i in 0..<56 {
                    if i < palette.count {
                        let v = Int(palette[i], radix: 16) ?? 0
                        b.u8(v >> 16); b.u8(v >> 8); b.u8(v); b.u8(0)
                    } else {
                        b.add(defaultPalette[i])
                    }
                }
            }
        }
        g.record(0x0160) { $0.u16(0) }
        var offsets: [Int] = []
        for page in pages {
            offsets.append(g.bytes.count + 4)
            g.record(0x0085) { b in b.u32(0); b.u8(0); b.u8(0); b.string(String(page.name.prefix(31)), short: true) }
        }
        writeSST(&g, strings: strings, total: stringTotal)
        g.record(0x000A)
        var workbook = g.bytes
        for (i, sheet) in sheets.enumerated() {
            let position = workbook.count
            for k in 0..<4 { workbook[offsets[i] + k] = UInt8(truncatingIfNeeded: position >> (8 * k)) }
            workbook.append(contentsOf: sheet)
        }
        var streams: [(String, [UInt8])] = [("Workbook", workbook)]
        if let native {
            let copy = SheetEmbeddedCopy(fingerprint: OfficeXML.hash(Data(workbook)), workbook: native)
            let xml = [UInt8](copy.xml())
            var b = XLSBytes()
            b.u32(workbook.count); b.u32(xml.count); b.add(xml)
            streams.append((copyName, b.bytes))
        }
        return Data(compound(streams))
    }

    private static let defaultPalette: [[UInt8]] = {
        let hex = "000000 FFFFFF FF0000 00FF00 0000FF FFFF00 FF00FF 00FFFF 800000 008000 000080 808000 800080 008080 C0C0C0 808080 9999FF 993366 FFFFCC CCFFFF 660066 FF8080 0066CC CCCCFF 000080 FF00FF FFFF00 00FFFF 800080 800000 008080 0000FF 00CCFF CCFFFF CCFFCC FFFF99 99CCFF FF99CC CC99FF FFCC99 3366FF 33CCCC 99CC00 FFCC00 FF9900 FF6600 666699 969696 003366 339966 003300 333300 993300 993366 333399 333333"
        return hex.split(separator: " ").map { h in
            let v = Int(h, radix: 16) ?? 0
            return [UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255), 0]
        }
    }()

    private static func writeSST(_ g: inout XLSStream, strings: [String], total: Int) {
        let limit = 8224
        var body = XLSBytes()
        body.u32(total); body.u32(strings.count)
        var id = 0x00FC
        func flush() {
            g.record(id, body.bytes)
            id = 0x003C
            body = XLSBytes()
        }
        for text in strings {
            let units = Array(text.utf16)
            let wide = units.contains { $0 > 255 }
            let size = wide ? 2 : 1
            if body.bytes.count + 3 + size > limit { flush() }
            body.u16(units.count)
            body.u8(wide ? 1 : 0)
            for u in units {
                if body.bytes.count + size > limit {
                    flush()
                    body.u8(wide ? 1 : 0)
                }
                if wide { body.u16(Int(u)) } else { body.u8(Int(u)) }
            }
        }
        g.record(id, body.bytes)
    }

    // MARK: Compound file

    private static func compound(_ input: [(String, [UInt8])]) -> [UInt8] {
        let streams = input.map { name, data -> (String, [UInt8]) in
            data.count >= 4096 ? (name, data) : (name, data + [UInt8](repeating: 0, count: 4096 - data.count))
        }
        let counts = streams.map { ($0.1.count + 511) / 512 }
        let used = 1 + counts.reduce(0, +)
        var fats = 1
        while fats * 128 < used + fats { fats += 1 }
        let end = 0xFFFFFFFE
        let free = 0xFFFFFFFF
        var fat = [Int](repeating: 0xFFFFFFFD, count: fats)
        fat.append(end)
        var starts: [Int] = []
        for count in counts {
            let start = fat.count
            starts.append(start)
            for i in 0..<count { fat.append(i == count - 1 ? end : start + i + 1) }
        }
        fat.append(contentsOf: repeatElement(free, count: fats * 128 - fat.count))

        var out = XLSBytes()
        out.add(signature); out.zeros(16)
        out.u16(0x003E); out.u16(3); out.u16(0xFFFE); out.u16(9); out.u16(6); out.zeros(6)
        out.u32(0); out.u32(fats); out.u32(fats); out.u32(0); out.u32(4096)
        out.u32(end); out.u32(0); out.u32(end); out.u32(0)
        for i in 0..<109 { out.u32(i < fats ? i : free) }
        for v in fat { out.u32(v) }

        func entry(_ name: String, type: Int, left: Int = 0xFFFFFFFF, right: Int = 0xFFFFFFFF, child: Int = 0xFFFFFFFF, start: Int, size: Int) {
            var e = XLSBytes()
            let units = Array(name.utf16)
            for u in units { e.u16(Int(u)) }
            e.zeros(64 - units.count * 2)
            e.u16(name.isEmpty ? 0 : units.count * 2 + 2); e.u8(type); e.u8(1)
            e.u32(left); e.u32(right); e.u32(child)
            e.zeros(36); e.u32(start); e.u32(size); e.u32(0)
            out.add(e.bytes)
        }
        entry("Root Entry", type: 5, child: 1, start: end, size: 0)
        entry(streams[0].0, type: 2, right: streams.count > 1 ? 2 : free, start: starts[0], size: streams[0].1.count)
        if streams.count > 1 { entry(streams[1].0, type: 2, start: starts[1], size: streams[1].1.count) }
        for _ in (streams.count + 1)..<4 { entry("", type: 0, start: 0, size: 0) }
        for (_, data) in streams {
            out.add(data)
            out.zeros((512 - data.count % 512) % 512)
        }
        return out.bytes
    }

    private struct Reader {
        let b: [UInt8]
        func u8(_ i: Int) -> Int { i >= 0 && i < b.count ? Int(b[i]) : 0 }
        func u16(_ i: Int) -> Int { u8(i) | (u8(i + 1) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
        func f64(_ i: Int) -> Double {
            var bits: UInt64 = 0
            for k in 0..<8 { bits |= UInt64(u8(i + k)) << (8 * UInt64(k)) }
            return Double(bitPattern: bits)
        }
        func slice(_ i: Int, _ n: Int) -> [UInt8] {
            guard i >= 0, n > 0, i < b.count else { return [] }
            return Array(b[i..<min(b.count, i + n)])
        }
    }

    private static func streams(in data: Data) -> [String: [UInt8]]? {
        let r = Reader(b: [UInt8](data))
        guard r.b.count >= 512, Array(r.b[0..<8]) == signature else { return nil }
        let shift = r.u16(30)
        guard shift == 9 || shift == 12 else { return nil }
        let size = 1 << shift
        let perSector = size / 4
        func offset(_ sector: Int) -> Int { (sector + 1) * size }
        var fatSectors: [Int] = []
        for i in 0..<109 { let s = r.u32(76 + i * 4); if s < 0xFFFFFFFA { fatSectors.append(s) } }
        var difat = r.u32(68)
        var guardCount = 0
        while difat < 0xFFFFFFFA, guardCount < 10000 {
            guardCount += 1
            for i in 0..<(perSector - 1) { let s = r.u32(offset(difat) + i * 4); if s < 0xFFFFFFFA { fatSectors.append(s) } }
            difat = r.u32(offset(difat) + size - 4)
        }
        var fat: [Int] = []
        for s in fatSectors { for i in 0..<perSector { fat.append(r.u32(offset(s) + i * 4)) } }
        func chain(_ start: Int) -> [UInt8] {
            var out: [UInt8] = []
            var s = start
            var steps = 0
            while s < fat.count, steps <= fat.count {
                out.append(contentsOf: r.slice(offset(s), size))
                s = fat[s]
                steps += 1
            }
            return out
        }
        let dir = Reader(b: chain(r.u32(48)))
        let miniShift = r.u16(32)
        let miniSize = miniShift > 0 && miniShift < 12 ? 1 << miniShift : 64
        let cutoff = r.u32(56)
        let miniFatReader = Reader(b: chain(r.u32(60)))
        let mini = Reader(b: Array(chain(dir.u32(116)).prefix(dir.u32(120))))
        var result: [String: [UInt8]] = [:]
        var i = 128
        while i + 128 <= dir.b.count {
            defer { i += 128 }
            guard dir.u8(i + 66) == 2 else { continue }
            let length = max(0, min(64, dir.u16(i + 64)) / 2 - 1)
            let name = String(decoding: (0..<length).map { UInt16(dir.u16(i + $0 * 2)) }, as: UTF16.self)
            let start = dir.u32(i + 116)
            let length2 = dir.u32(i + 120)
            if length2 < cutoff {
                var out: [UInt8] = []
                var s = start
                while s < 0xFFFFFFFA, out.count < length2, s * 4 < miniFatReader.b.count {
                    out.append(contentsOf: mini.slice(s * miniSize, miniSize))
                    s = miniFatReader.u32(s * 4)
                }
                result[name] = Array(out.prefix(length2))
            } else {
                result[name] = Array(chain(start).prefix(length2))
            }
        }
        return result
    }

    static func embeddedCopy(in data: Data) -> Data? {
        guard let all = streams(in: data), let book = all["Workbook"], let raw = all[copyName] else { return nil }
        let r = Reader(b: raw)
        let bookLength = r.u32(0)
        let xmlLength = r.u32(4)
        guard bookLength <= book.count, xmlLength > 0, xmlLength + 8 <= raw.count,
              let copy = SheetEmbeddedCopy(xml: Data(r.slice(8, xmlLength))),
              copy.fingerprint == OfficeXML.hash(Data(book.prefix(bookLength))) else { return nil }
        return copy.workbook
    }

    private static func text(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value.rounded() == value, abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }

    private static func rk(_ v: Int) -> Double {
        var n: Double
        if v & 2 != 0 {
            n = Double(Int32(bitPattern: UInt32(truncatingIfNeeded: v)) >> 2)
        } else {
            n = Double(bitPattern: UInt64(UInt32(truncatingIfNeeded: v & ~3)) << 32)
        }
        if v & 1 != 0 { n /= 100 }
        return n
    }

    private static func chars(_ r: Reader, _ start: Int, _ count: Int, wide: Bool) -> String {
        var units: [UInt16] = []
        for k in 0..<count {
            let at = start + k * (wide ? 2 : 1)
            guard at < r.b.count else { break }
            units.append(UInt16(wide ? r.u16(at) : r.u8(at)))
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func unicode(_ r: Reader, _ at: Int, short: Bool = false) -> String {
        let count = short ? r.u8(at) : r.u16(at)
        let flagAt = at + (short ? 1 : 2)
        let flags = r.u8(flagAt)
        var p = flagAt + 1
        if flags & 8 != 0 { p += 2 }
        if flags & 4 != 0 { p += 4 }
        return chars(r, p, count, wide: flags & 1 != 0)
    }

    private static func readSST(_ parts: [[UInt8]]) -> [String] {
        var part = 0
        var pos = 8
        let unique = Reader(b: parts[0]).u32(4)
        var out: [String] = []
        func normalize() -> Bool {
            while part < parts.count, pos >= parts[part].count { pos -= parts[part].count; part += 1 }
            return part < parts.count
        }
        func byte() -> Int {
            guard normalize() else { return 0 }
            defer { pos += 1 }
            return Int(parts[part][pos])
        }
        func word() -> Int { let lo = byte(); return lo | (byte() << 8) }
        while out.count < unique, normalize() {
            let count = word()
            let flags = byte()
            var wide = flags & 1 != 0
            let runs = flags & 8 != 0 ? word() : 0
            var ext = 0
            if flags & 4 != 0 { let lo = word(); ext = lo | (word() << 16) }
            var units: [UInt16] = []
            while units.count < count {
                if pos >= parts[part].count {
                    part += 1
                    pos = 0
                    guard part < parts.count else { break }
                    wide = byte() & 1 != 0
                }
                units.append(UInt16(wide ? word() : byte()))
            }
            pos += runs * 4 + ext
            out.append(String(decoding: units, as: UTF16.self))
        }
        return out
    }

    static func sheets(from data: Data) -> [(name: String, rows: [[String]])]? {
        guard let all = streams(in: data), let book = all["Workbook"] ?? all["Book"] else { return nil }
        let r = Reader(b: book)
        func records(from start: Int, _ visit: (Int, Reader, Int) -> Bool) {
            var p = start
            while p + 4 <= book.count {
                let id = r.u16(p)
                let length = r.u16(p + 2)
                let body = Reader(b: r.slice(p + 4, length))
                if !visit(id, body, p + 4 + length) || id == 0x000A { return }
                p += 4 + length
            }
        }
        var bounds: [(String, Int)] = []
        var strings: [String] = []
        var encrypted = false
        records(from: 0) { id, body, next in
            switch id {
            case 0x002F: encrypted = true; return false
            case 0x0085:
                if body.u8(5) == 0 { bounds.append((unicode(body, 6, short: true), body.u32(0))) }
            case 0x00FC:
                var parts = [body.b]
                var p = next
                while p + 4 <= book.count, r.u16(p) == 0x003C {
                    let length = r.u16(p + 2)
                    parts.append(r.slice(p + 4, length))
                    p += 4 + length
                }
                strings = readSST(parts)
            default: break
            }
            return true
        }
        guard !encrypted, !bounds.isEmpty else { return nil }
        var sheets: [(name: String, rows: [[String]])] = []
        for (name, start) in bounds {
            var grid: [Int: [Int: String]] = [:]
            var pending: (Int, Int)?
            func put(_ row: Int, _ column: Int, _ value: String) {
                guard !value.isEmpty else { return }
                grid[row, default: [:]][column] = value
            }
            records(from: start) { id, b, _ in
                let row = b.u16(0)
                let column = b.u16(2)
                switch id {
                case 0x00FD:
                    let i = b.u32(6)
                    if i < strings.count { put(row, column, strings[i]) }
                case 0x0203: put(row, column, text(b.f64(6)))
                case 0x027E: put(row, column, text(rk(b.u32(6))))
                case 0x00BD:
                    let n = (b.b.count - 6) / 6
                    for k in 0..<max(0, n) { put(row, column + k, text(rk(b.u32(6 + k * 6)))) }
                case 0x0204: put(row, column, unicode(b, 6))
                case 0x0205: put(row, column, b.u8(7) == 0 ? (b.u8(6) != 0 ? "TRUE" : "FALSE") : "#ERR")
                case 0x0006:
                    pending = nil
                    let tokenCount = b.u16(20)
                    if let formula = XLSFormula.decode(b.slice(22, tokenCount)) {
                        put(row, column, formula)
                    } else if b.u16(12) == 0xFFFF {
                        switch b.u8(6) {
                        case 0: pending = (row, column)
                        case 1: put(row, column, b.u8(8) != 0 ? "TRUE" : "FALSE")
                        case 2: put(row, column, "#ERR")
                        default: break
                        }
                    } else {
                        put(row, column, text(b.f64(6)))
                    }
                case 0x0207:
                    if let (pr, pc) = pending { put(pr, pc, unicode(b, 0)) }
                    pending = nil
                default: break
                }
                return true
            }
            var rows: [[String]] = []
            if let last = grid.keys.max() {
                for i in 0...last {
                    let line = grid[i] ?? [:]
                    let width = (line.keys.max() ?? -1) + 1
                    rows.append((0..<width).map { line[$0] ?? "" })
                }
            }
            sheets.append((name, rows))
        }
        return sheets
    }
}

/// Turns the formulas DagoDigits understands into BIFF8 tokens.
private struct XLSFormula {
    private static let functions: [String: Int] = [
        "COUNT": 0, "SUM": 4, "AVERAGE": 5, "MIN": 6, "MAX": 7, "STDEV": 12, "VAR": 46,
        "COUNTA": 169, "PRODUCT": 183, "STDEVP": 193, "VARP": 194,
    ]
    private var chars: [Character]
    private var i = 0
    private var out = XLSBytes()

    static func encode(_ formula: String) -> [UInt8]? {
        var parser = XLSFormula(chars: Array(formula.filter { !$0.isWhitespace }))
        guard parser.expression(), parser.i == parser.chars.count, parser.out.bytes.count < 1800 else { return nil }
        return parser.out.bytes
    }

    /// Rebuilds a formula DagoDigits can evaluate from BIFF8 tokens.
    static func decode(_ tokens: [UInt8]) -> String? {
        var reader = XLSFormulaDecoder(tokens: tokens)
        guard let text = reader.expression(), reader.index == tokens.count, !text.isEmpty else { return nil }
        return text.hasPrefix("=") ? text : "=" + text
    }

    private var peek: Character? { i < chars.count ? chars[i] : nil }

    private mutating func expression() -> Bool {
        guard term() else { return false }
        while let c = peek, c == "+" || c == "-" {
            i += 1
            guard term() else { return false }
            out.u8(c == "+" ? 0x03 : 0x04)
        }
        return true
    }

    private mutating func term() -> Bool {
        guard power() else { return false }
        while let c = peek, c == "*" || c == "/" {
            i += 1
            guard power() else { return false }
            out.u8(c == "*" ? 0x05 : 0x06)
        }
        return true
    }

    private mutating func power() -> Bool {
        guard unary() else { return false }
        while peek == "^" {
            i += 1
            guard unary() else { return false }
            out.u8(0x07)
        }
        return true
    }

    private mutating func unary() -> Bool {
        if peek == "-" {
            i += 1
            guard unary() else { return false }
            out.u8(0x13)
            return true
        }
        if peek == "+" { i += 1; return unary() }
        return atom()
    }

    private mutating func word() -> String {
        let start = i
        while let c = peek, c.isLetter || c.isNumber || c == "." || c == "$" { i += 1 }
        return String(chars[start..<i])
    }

    private func cell(_ raw: String) -> (row: Int, column: Int)? {
        guard let c = SpreadsheetSession.parseAddress(raw.replacingOccurrences(of: "$", with: "").uppercased()),
              c.row >= 0, c.row < 65536, c.column >= 0, c.column < 256 else { return nil }
        return c
    }

    private mutating func atom() -> Bool {
        guard let c = peek else { return false }
        if c == "(" {
            i += 1
            guard expression(), peek == ")" else { return false }
            i += 1
            out.u8(0x15)
            return true
        }
        let token = word()
        guard !token.isEmpty else { return false }
        if peek == "(" {
            guard let id = Self.functions[token.uppercased()] else { return false }
            i += 1
            var count = 0
            while peek != ")" {
                let mark = i
                let first = word()
                if peek == ":" {
                    i += 1
                    guard let a = cell(first), let b = cell(word()) else { return false }
                    out.u8(0x25)
                    out.u16(min(a.row, b.row)); out.u16(max(a.row, b.row))
                    out.u16(min(a.column, b.column) | 0xC000); out.u16(max(a.column, b.column) | 0xC000)
                } else {
                    i = mark
                    guard expression() else { return false }
                }
                count += 1
                if peek == "," { i += 1 } else if peek != ")" { return false }
            }
            i += 1
            guard count > 0, count < 30 else { return false }
            out.u8(0x42); out.u8(count); out.u16(id)
            return true
        }
        if let n = Double(token), n.isFinite {
            if n >= 0, n <= 65535, n.rounded() == n { out.u8(0x1E); out.u16(Int(n)) } else { out.u8(0x1F); out.f64(n) }
            return true
        }
        guard let ref = cell(token) else { return false }
        out.u8(0x44); out.u16(ref.row); out.u16(ref.column | 0xC000)
        return true
    }
}

/// Reads the BIFF8 formula tokens DagoDigits writes, plus the same operators Excel stores.
private struct XLSFormulaDecoder {
    private static let functions: [Int: String] = [
        0: "COUNT", 4: "SUM", 5: "AVERAGE", 6: "MIN", 7: "MAX", 12: "STDEV", 46: "VAR",
        169: "COUNTA", 183: "PRODUCT", 193: "STDEVP", 194: "VARP",
    ]
    let tokens: [UInt8]
    var index = 0
    var stack: [String] = []

    mutating func expression() -> String? {
        while index < tokens.count {
            let token = Int(tokens[index])
            index += 1
            switch token {
            case 0x03: guard applyBinary("+") else { return nil }
            case 0x04: guard applyBinary("-") else { return nil }
            case 0x05: guard applyBinary("*") else { return nil }
            case 0x06: guard applyBinary("/") else { return nil }
            case 0x07: guard applyBinary("^") else { return nil }
            case 0x13:
                guard let value = stack.popLast() else { return nil }
                stack.append("-" + value)
            case 0x12:
                break
            case 0x15:
                guard let value = stack.popLast() else { return nil }
                stack.append("(" + value + ")")
            case 0x1E:
                guard index + 1 < tokens.count else { return nil }
                let value = Int(tokens[index]) | Int(tokens[index + 1]) << 8
                index += 2
                stack.append(String(value))
            case 0x1F:
                guard index + 7 < tokens.count else { return nil }
                var bits: UInt64 = 0
                for k in 0..<8 { bits |= UInt64(tokens[index + k]) << (8 * UInt64(k)) }
                index += 8
                stack.append(Self.number(Double(bitPattern: bits)))
            case 0x24, 0x44, 0x64:
                guard let ref = readRef() else { return nil }
                stack.append(ref)
            case 0x25, 0x45, 0x65:
                guard let area = readArea() else { return nil }
                stack.append(area)
            case 0x21, 0x41, 0x61:
                guard index + 1 < tokens.count else { return nil }
                let id = Int(tokens[index]) | Int(tokens[index + 1]) << 8
                index += 2
                guard applyFunction(id, count: nil) else { return nil }
            case 0x22, 0x42, 0x62:
                guard index + 2 < tokens.count else { return nil }
                let count = Int(tokens[index])
                let id = Int(tokens[index + 1]) | Int(tokens[index + 2]) << 8
                index += 3
                guard applyFunction(id, count: count) else { return nil }
            case 0x19:
                // Skip attribute tokens Excel inserts around some formulas.
                guard index < tokens.count else { return nil }
                let attr = Int(tokens[index])
                index += 1
                if attr & 0x04 != 0 { index += 2 }
                else if attr & 0x10 != 0 { index += 2 }
                else { index += 2 }
            default:
                return nil
            }
        }
        return stack.count == 1 ? stack[0] : nil
    }

    private mutating func applyBinary(_ op: String) -> Bool {
        guard let rhs = stack.popLast(), let lhs = stack.popLast() else { return false }
        stack.append(lhs + op + rhs)
        return true
    }

    private mutating func applyFunction(_ id: Int, count: Int?) -> Bool {
        guard let name = Self.functions[id] else { return false }
        let argc: Int
        if let count {
            argc = count
        } else {
            argc = Self.fixedArity(id)
        }
        guard argc > 0, stack.count >= argc else { return false }
        let args = stack.suffix(argc)
        stack.removeLast(argc)
        stack.append(name + "(" + args.joined(separator: ",") + ")")
        return true
    }

    private mutating func readRef() -> String? {
        guard index + 3 < tokens.count else { return nil }
        let row = Int(tokens[index]) | Int(tokens[index + 1]) << 8
        let column = Int(tokens[index + 2]) | Int(tokens[index + 3]) << 8
        index += 4
        return Self.address(row: row, column: column & 0x3FFF)
    }

    private mutating func readArea() -> String? {
        guard index + 7 < tokens.count else { return nil }
        let row1 = Int(tokens[index]) | Int(tokens[index + 1]) << 8
        let row2 = Int(tokens[index + 2]) | Int(tokens[index + 3]) << 8
        let col1 = Int(tokens[index + 4]) | Int(tokens[index + 5]) << 8
        let col2 = Int(tokens[index + 6]) | Int(tokens[index + 7]) << 8
        index += 8
        guard let start = Self.address(row: row1, column: col1 & 0x3FFF),
              let end = Self.address(row: row2, column: col2 & 0x3FFF) else { return nil }
        return start + ":" + end
    }

    private static func fixedArity(_ id: Int) -> Int {
        switch id {
        case 0, 4, 5, 6, 7, 12, 46, 169, 183, 193, 194: return 1
        default: return 1
        }
    }

    private static func address(row: Int, column: Int) -> String? {
        guard row >= 0, column >= 0 else { return nil }
        return SpreadsheetSession.address(row: row, column: column)
    }

    private static func number(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }
}
