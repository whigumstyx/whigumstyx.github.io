import AppKit
import Combine
import CoreGraphics
import CryptoKit
import Foundation

/// Custom attributes that mark fields, notes, comments, and tracked changes in Word text.
enum WordMark {
    static let field = NSAttributedString.Key("DagoWord.field")
    static let bookmark = NSAttributedString.Key("DagoWord.bookmark")
    static let heading = NSAttributedString.Key("DagoWord.heading")
    static let anchor = NSAttributedString.Key("DagoWord.anchor")
    static let noteRef = NSAttributedString.Key("DagoWord.noteRef")
    static let noteBody = NSAttributedString.Key("DagoWord.noteBody")
    static let noteNumber = NSAttributedString.Key("DagoWord.noteNumber")
    static let noteRule = NSAttributedString.Key("DagoWord.noteRule")
    static let comment = NSAttributedString.Key("DagoWord.comment")
    static let change = NSAttributedString.Key("DagoWord.change")
    static let list = NSAttributedString.Key("DagoWord.list")

    static let all: [NSAttributedString.Key] = [
        field, bookmark, heading, anchor, noteRef, noteBody, noteNumber, noteRule, comment, change, list
    ]

    /// Marks that stay on text typed inside them.
    static let extending: [NSAttributedString.Key] = [bookmark, heading, anchor, noteBody, comment]

    static let changeInsert = "insert"
    static let changeDelete = "delete"

    struct Span {
        var value: String
        var range: NSRange
    }

    /// Contiguous runs of one mark, joined where the value is the same.
    static func spans(_ key: NSAttributedString.Key, in text: NSAttributedString) -> [Span] {
        guard text.length > 0 else { return [] }
        var result: [Span] = []
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let value = value as? String, range.length > 0 else { return }
            if let last = result.last, last.value == value, NSMaxRange(last.range) == range.location {
                result[result.count - 1].range.length += range.length
            } else {
                result.append(Span(value: value, range: range))
            }
        }
        return result
    }

    static func range(_ key: NSAttributedString.Key, _ value: String, in text: NSAttributedString) -> NSRange? {
        let matches = spans(key, in: text).filter { $0.value == value }
        guard let first = matches.first, let last = matches.last else { return nil }
        return NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
    }

    static func value(_ key: NSAttributedString.Key, at index: Int, in text: NSAttributedString) -> String? {
        guard index >= 0, index < text.length else { return nil }
        return text.attribute(key, at: index, effectiveRange: nil) as? String
    }

    static func span(_ key: NSAttributedString.Key, at index: Int, in text: NSAttributedString) -> Span? {
        spans(key, in: text).first { NSLocationInRange(index, $0.range) }
    }

    static func newID() -> String { UUID().uuidString }

    static func strip(_ attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var cleaned = attributes
        for key in all { cleaned.removeValue(forKey: key) }
        cleaned.removeValue(forKey: .link)
        cleaned.removeValue(forKey: .toolTip)
        return cleaned
    }
}

/// A field stored in the document text.
struct WordField: Equatable {
    var id: String
    var kind: String
    var targetType: String = ""
    var targetID: String = ""
    var mode: String = ""

    init(kind: String, targetType: String = "", targetID: String = "", mode: String = "") {
        id = WordMark.newID()
        self.kind = kind
        self.targetType = targetType
        self.targetID = targetID
        self.mode = mode
    }

    init?(encoded: String) {
        let parts = encoded.components(separatedBy: "|")
        guard parts.count >= 5 else { return nil }
        id = parts[0]
        kind = parts[1]
        targetType = parts[2]
        targetID = parts[3].removingPercentEncoding ?? parts[3]
        mode = parts[4]
    }

    var encoded: String {
        let target = targetID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? targetID
        return [id, kind, targetType, target, mode].joined(separator: "|")
    }

    static let choices: [(kind: String, title: String)] = [
        ("date", "Date"),
        ("longDate", "Long Date"),
        ("time", "Time"),
        ("page", "Page Number"),
        ("pages", "Page Count"),
        ("pageOf", "Page Number of Page Count"),
        ("title", "Title"),
        ("author", "Author"),
        ("fileName", "File Name"),
        ("words", "Word Count"),
        ("characters", "Character Count")
    ]
}

struct WordComment: Identifiable, Codable, Equatable {
    var id: String
    var author: String
    var date: Date
    var text: String
    var resolved: Bool = false
}

struct WordColor: Codable, Equatable, Hashable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1

    init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.sRGB) ?? .black
        red = Double(rgb.redComponent)
        green = Double(rgb.greenComponent)
        blue = Double(rgb.blueComponent)
        alpha = Double(rgb.alphaComponent)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    static let black = WordColor(0, 0, 0)
    static let white = WordColor(1, 1, 1)
    static let blue = WordColor(0.12, 0.36, 0.68)
    static let lightBlue = WordColor(0.44, 0.66, 0.90)
    static let clear = WordColor(0, 0, 0, 0)

    static let palette: [(String, WordColor)] = [
        ("Black", .black),
        ("Gray", WordColor(0.5, 0.5, 0.5)),
        ("White", .white),
        ("Red", WordColor(0.85, 0.15, 0.15)),
        ("Orange", WordColor(0.95, 0.55, 0.1)),
        ("Yellow", WordColor(0.98, 0.85, 0.2)),
        ("Green", WordColor(0.2, 0.62, 0.3)),
        ("Light Blue", .lightBlue),
        ("Blue", .blue),
        ("Purple", WordColor(0.5, 0.3, 0.7))
    ]
}

enum WordDrawingKind: String, Codable, CaseIterable, Identifiable {
    case textBox, line, arrow
    case rectangle, roundedRectangle, ellipse, triangle, rightTriangle
    case diamond, pentagon, hexagon, octagon, star, rightArrow, parallelogram
    case freehand, chart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .textBox: return "Text Box"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .rectangle: return "Rectangle"
        case .roundedRectangle: return "Rounded Rectangle"
        case .ellipse: return "Ellipse"
        case .triangle: return "Triangle"
        case .rightTriangle: return "Right Triangle"
        case .diamond: return "Diamond"
        case .pentagon: return "Pentagon"
        case .hexagon: return "Hexagon"
        case .octagon: return "Octagon"
        case .star: return "Star"
        case .rightArrow: return "Right Arrow"
        case .parallelogram: return "Parallelogram"
        case .freehand: return "Freehand Line"
        case .chart: return "Chart"
        }
    }

    static let basicShapes: [WordDrawingKind] = [
        .rectangle, .roundedRectangle, .ellipse, .triangle, .rightTriangle, .diamond,
        .pentagon, .hexagon, .octagon, .star, .rightArrow, .parallelogram
    ]

    var isLine: Bool { self == .line || self == .arrow }
    var isShape: Bool { Self.basicShapes.contains(self) }
    var holdsText: Bool { self == .textBox || isShape }

    var defaultSize: CGSize {
        switch self {
        case .textBox: return CGSize(width: 220, height: 90)
        case .line, .arrow: return CGSize(width: 200, height: 0)
        case .chart: return CGSize(width: 340, height: 240)
        default: return CGSize(width: 140, height: 100)
        }
    }
}

struct WordChartRow: Identifiable, Codable, Equatable {
    var id = UUID()
    var label: String
    var value: Double
}

enum WordChartType: String, Codable, CaseIterable, Identifiable {
    case column, bar, line, area, pie
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct WordChartData: Codable, Equatable {
    var title = "Chart"
    var type: WordChartType = .column
    var rows: [WordChartRow] = [
        WordChartRow(label: "Q1", value: 12),
        WordChartRow(label: "Q2", value: 18),
        WordChartRow(label: "Q3", value: 9),
        WordChartRow(label: "Q4", value: 22)
    ]
}

/// A movable object on the Word page, placed in the editor's text coordinates.
struct WordDrawing: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: WordDrawingKind
    var frame: CGRect
    var stroke = WordColor.blue
    var fill = WordColor.lightBlue
    var lineWidth: CGFloat = 1.5
    /// Line ends and freehand points, as fractions of the frame.
    var points: [CGPoint] = []
    var text = ""
    var textSize: CGFloat = 13
    var chart: WordChartData?

    init(kind: WordDrawingKind, frame: CGRect) {
        self.kind = kind
        self.frame = frame
        switch kind {
        case .textBox:
            stroke = .black
            fill = .white
            lineWidth = 1
        case .line, .arrow:
            points = [CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)]
            fill = .clear
            lineWidth = 2
        case .freehand:
            fill = .clear
            lineWidth = 2
        case .chart:
            stroke = WordColor(0.75, 0.75, 0.75)
            fill = .white
            lineWidth = 1
            chart = WordChartData()
        default:
            break
        }
    }

    /// The area the object covers, with room for a flat line.
    var hitFrame: CGRect {
        var rect = frame
        if rect.width < 12 { rect = rect.insetBy(dx: (rect.width - 12) / 2, dy: 0) }
        if rect.height < 12 { rect = rect.insetBy(dx: 0, dy: (rect.height - 12) / 2) }
        return rect
    }

    func absolute(_ unit: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + unit.x * frame.width, y: frame.minY + unit.y * frame.height)
    }

    mutating func setLine(from start: CGPoint, to end: CGPoint) {
        frame = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        func unit(_ p: CGPoint) -> CGPoint {
            CGPoint(
                x: frame.width > 0 ? (p.x - frame.minX) / frame.width : 0,
                y: frame.height > 0 ? (p.y - frame.minY) / frame.height : 0
            )
        }
        points = [unit(start), unit(end)]
    }

    static func freehand(_ path: [CGPoint]) -> WordDrawing? {
        guard let first = path.first, path.count > 1 else { return nil }
        var minX = first.x, minY = first.y, maxX = first.x, maxY = first.y
        for p in path {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let frame = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        var drawing = WordDrawing(kind: .freehand, frame: frame)
        drawing.points = path.map { CGPoint(x: ($0.x - minX) / frame.width, y: ($0.y - minY) / frame.height) }
        return drawing
    }
}

enum WordDialog: Identifiable, Equatable {
    case hyperlink
    case note(endnote: Bool)
    case bookmark
    case crossReference
    case comment(id: String?)
    case chart(id: UUID?)
    case title
    case symbol
    case table
    case manageChanges
    case outline

    var id: String {
        switch self {
        case .hyperlink: return "hyperlink"
        case .note(let endnote): return endnote ? "endnote" : "footnote"
        case .bookmark: return "bookmark"
        case .crossReference: return "xref"
        case .comment(let id): return "comment" + (id ?? "")
        case .chart(let id): return "chart" + (id?.uuidString ?? "")
        case .title: return "title"
        case .symbol: return "symbol"
        case .table: return "table"
        case .manageChanges: return "changes"
        case .outline: return "outline"
        }
    }
}

/// Footnote or endnote identity stored on its marks.
enum WordNoteKind {
    static func make(endnote: Bool) -> String { (endnote ? "e:" : "f:") + WordMark.newID() }
    static func isEndnote(_ id: String) -> Bool { id.hasPrefix("e:") }

    static func label(_ number: Int, endnote: Bool) -> String {
        endnote ? roman(number) : String(number)
    }

    static func roman(_ number: Int) -> String {
        let table: [(Int, String)] = [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"),
                                       (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")]
        var rest = max(1, number)
        var out = ""
        for (value, symbol) in table {
            while rest >= value {
                out += symbol
                rest -= value
            }
        }
        return out
    }
}

/// Drawings, comments, and tool state for one Word document.
@MainActor
final class WordExtras: ObservableObject {
    @Published var drawings: [WordDrawing] = []
    @Published var selectedDrawingID: UUID?
    @Published var editingDrawingID: UUID?
    @Published var placing: WordDrawingKind? {
        didSet { if placing == nil, heldDrawBar != nil { heldDrawBar = nil } }
    }
    @Published var comments: [String: WordComment] = [:]
    @Published var showComments = true
    @Published var recordChanges = false
    @Published var showChanges = true
    @Published var showFormattingMarks = false
    @Published var showDrawBar = false
    /// Holds the draw bar's visibility while an object is being dragged, so the page stays put.
    @Published var heldDrawBar: Bool?
    @Published var formatPainter = false
    @Published var dialog: WordDialog?
    @Published var preview: Data?
    @Published var title = ""
    @Published var changeCount = 0
    @Published var defaultStroke = WordColor.blue
    @Published var defaultFill = WordColor.lightBlue
    @Published var defaultLineWidth: CGFloat = 1.5

    @Published var bands = WordPageBands()
    @Published var editingBand: String?
    var outlines: [String: WordOutline] = [:]
    var lastOutline: WordOutline?
    var pageCount = 1
    var listUpdateScheduled = false
    var pendingListRemoval: Int?
    weak var pageChrome: WordPageChrome?

    weak var canvas: WordDrawingCanvas?
    var editOrigin: [WordDrawing]?
    var copiedFormat: [NSAttributedString.Key: Any] = [:]
    var copiedFormatOrigin = NSRange(location: 0, length: 0)
    var bypassTracking = false
    var pendingInsertion: NSRange?
    var pendingInside: [NSAttributedString.Key: String] = [:]
    var pendingTypingRange: NSRange?
    var pendingBody = false
    var clipboardDrawing: WordDrawing?
    var clipboardChangeCount = -1
    var pendingPaste: NSAttributedString?
    var maintenanceScheduled = false

    func reset() {
        pageChrome?.discard()
        bands = WordPageBands()
        editingBand = nil
        outlines = [:]
        pageCount = 1
        drawings = []
        selectedDrawingID = nil
        editingDrawingID = nil
        placing = nil
        heldDrawBar = nil
        comments = [:]
        showComments = true
        recordChanges = false
        showChanges = true
        formatPainter = false
        dialog = nil
        preview = nil
        title = ""
        changeCount = 0
        pendingInsertion = nil
        pendingTypingRange = nil
        pendingListRemoval = nil
        pendingInside = [:]
    }

    var drawBarVisible: Bool {
        heldDrawBar ?? (showDrawBar || selectedDrawingID != nil)
    }

    var selectedDrawing: WordDrawing? {
        guard let selectedDrawingID else { return nil }
        return drawings.first { $0.id == selectedDrawingID }
    }

    func hasContent(in text: NSAttributedString) -> Bool {
        if !drawings.isEmpty || !title.isEmpty { return true }
        return [WordMark.field, WordMark.comment, WordMark.bookmark, WordMark.noteRef, .link].contains {
            !WordMark.spans($0, in: text).isEmpty
        } || text.string.contains("\u{0C}")
    }
}

/// Saves and restores what RTF and the other formats cannot hold on their own.
enum WordExtrasStore {
    struct Span: Codable {
        var key: String
        var value: String
        var location: Int
        var length: Int
        var text: String
    }

    struct Record: Codable {
        var version = 1
        var fingerprint = ""
        var drawings: [WordDrawing] = []
        var comments: [WordComment] = []
        var spans: [Span] = []
        var recordChanges = false
        var showChanges = true
        var title = ""
        var images: [PlacedImageItem]?
        var bands: WordPageBands?
        var outlines: [WordOutline]?
        /// The formatted text of a document saved as Markdown or HTML.
        var richText: Data?

        var isEmpty: Bool {
            drawings.isEmpty && spans.isEmpty && !recordChanges && title.isEmpty && (images ?? []).isEmpty
                && (bands?.isEmpty ?? true) && (outlines ?? []).isEmpty && richText == nil
        }
    }

    private static let rtfTag = "{\\*\\dagodeskword "
    private static let pageBreakKey = "DagoWord.pageBreak"

    static func spans(in text: NSAttributedString) -> [Span] {
        let ns = text.string as NSString
        var result: [Span] = []
        for key in WordMark.all {
            for span in WordMark.spans(key, in: text) {
                result.append(Span(
                    key: key.rawValue, value: span.value,
                    location: span.range.location, length: span.range.length,
                    text: ns.substring(with: span.range)
                ))
            }
        }
        let full = NSRange(location: 0, length: text.length)
        if full.length > 0 {
            text.enumerateAttribute(.link, in: full) { value, range, _ in
                guard let url = linkString(value) else { return }
                result.append(Span(key: NSAttributedString.Key.link.rawValue, value: url,
                                   location: range.location, length: range.length, text: ns.substring(with: range)))
            }
            text.enumerateAttribute(.superscript, in: full) { value, range, _ in
                guard let number = value as? Int, number != 0 else { return }
                result.append(Span(key: NSAttributedString.Key.superscript.rawValue, value: String(number),
                                   location: range.location, length: range.length, text: ns.substring(with: range)))
            }
        }
        for index in 0..<max(0, ns.length - 1) where ns.character(at: index) == 12 {
            let follow = NSRange(location: index + 1, length: min(24, ns.length - index - 1))
            result.append(Span(key: pageBreakKey, value: "", location: follow.location, length: follow.length,
                               text: ns.substring(with: follow)))
        }
        return result
    }

    static func linkString(_ value: Any?) -> String? {
        if let url = value as? URL { return url.absoluteString }
        if let string = value as? String { return string }
        return nil
    }

    static func restore(_ spans: [Span], into text: NSMutableAttributedString) {
        let ns = text.string as NSString
        let length = ns.length
        // Characters ignoring whitespace, used when a format rewrote line breaks.
        var map: [Int] = []
        for index in 0..<length where !isSpace(ns.character(at: index)) {
            map.append(index)
        }
        let condensed: [unichar] = map.map { ns.character(at: $0) }

        var known = Set(WordMark.all.map(\.rawValue))
        known.insert(NSAttributedString.Key.link.rawValue)
        known.insert(NSAttributedString.Key.superscript.rawValue)

        for span in spans where known.contains(span.key) {
            guard let range = locate(span, in: ns, condensed: condensed, map: map) else { continue }
            let key = NSAttributedString.Key(span.key)
            let value: Any
            if key == .link {
                guard let url = URL(string: span.value) else { continue }
                value = url
                text.addAttribute(.toolTip, value: "\(span.value)  (Command-click to open)", range: range)
            } else if key == .superscript {
                value = Int(span.value) ?? 0
            } else {
                value = span.value
            }
            text.addAttribute(key, value: value, range: range)
        }
        // Page breaks that a format dropped come back in front of the text that followed them.
        guard !ns.contains("\u{0C}") else { return }
        let breaks = spans.filter { $0.key == pageBreakKey }
        var locations: [Int] = []
        for span in breaks {
            if let range = locate(span, in: ns, condensed: condensed, map: map) {
                locations.append(range.location)
            }
        }
        for location in Set(locations).sorted(by: >) {
            let attributes = text.attributes(at: location, effectiveRange: nil)
            text.insert(NSAttributedString(string: "\u{0C}", attributes: WordMark.strip(attributes)), at: location)
        }
    }

    private static func isSpace(_ c: unichar) -> Bool {
        c == 9 || c == 10 || c == 12 || c == 13 || c == 32 || c == 0xA0 || c == 0x2028 || c == 0x2029
    }

    static func locate(_ span: Span, in ns: NSString, condensed: [unichar], map: [Int]) -> NSRange? {
        let length = ns.length
        let wanted = span.text as NSString
        guard wanted.length > 0, length > 0 else { return nil }
        if span.location >= 0, span.location + wanted.length <= length,
           ns.substring(with: NSRange(location: span.location, length: wanted.length)) == span.text {
            return NSRange(location: span.location, length: wanted.length)
        }
        if let near = nearest(span.text, to: span.location, in: ns) { return near }

        let trimmed = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != span.text, var near = nearest(trimmed, to: span.location, in: ns) {
            if span.text.hasSuffix("\n"), NSMaxRange(near) < length, ns.character(at: NSMaxRange(near)) == 10 {
                near.length += 1
            }
            return near
        }

        let needle = (0..<wanted.length).map { wanted.character(at: $0) }.filter { !isSpace($0) }
        guard !needle.isEmpty, needle.count <= condensed.count else { return nil }
        var best: Int?
        var bestDistance = Int.max
        var i = 0
        let limit = condensed.count - needle.count
        while i <= limit {
            if condensed[i] == needle[0] {
                var j = 1
                while j < needle.count && condensed[i + j] == needle[j] { j += 1 }
                if j == needle.count {
                    let distance = abs(map[i] - span.location)
                    if distance < bestDistance {
                        bestDistance = distance
                        best = i
                    }
                }
            }
            i += 1
        }
        guard let best else { return nil }
        let start = map[best]
        var end = map[best + needle.count - 1] + 1
        if span.text.hasSuffix("\n"), end < length, ns.character(at: end) == 10 { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    private static func nearest(_ needle: String, to location: Int, in ns: NSString) -> NSRange? {
        var best: NSRange?
        var search = NSRange(location: 0, length: ns.length)
        var tries = 0
        while search.length > 0, tries < 2000 {
            let found = ns.range(of: needle, options: [.literal], range: search)
            if found.location == NSNotFound { break }
            tries += 1
            if let current = best, abs(found.location - location) >= abs(current.location - location) { break }
            best = found
            let next = found.location + 1
            search = NSRange(location: next, length: ns.length - next)
        }
        return best
    }

    private static func sidecar(for file: URL) -> URL {
        file.appendingPathExtension("dagword")
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func fallback(for file: URL) -> URL {
        let folder = DagoDeskStorage.applicationSupportRoot().appendingPathComponent("WordExtras", isDirectory: true)
        let key = hash(Data(file.resolvingSymlinksInPath().standardizedFileURL.path.utf8))
        return folder.appendingPathComponent(key + ".json")
    }

    /// Puts the record inside RTF data so it travels with the file.
    static func embed(_ record: Record, inRTF data: Data) -> Data {
        guard !record.isEmpty, let json = try? JSONEncoder().encode(record) else { return data }
        var bytes = [UInt8](data)
        guard let close = bytes.lastIndex(of: UInt8(ascii: "}")) else { return data }
        let hex = json.map { String(format: "%02x", $0) }.joined()
        let group = Array((rtfTag + hex + "}").utf8)
        bytes.insert(contentsOf: group, at: close)
        return Data(bytes)
    }

    /// Removes an embedded record before Cocoa reads the RTF.
    static func extractRTF(_ data: Data) -> (data: Data, record: Record?) {
        let tag = Data(rtfTag.utf8)
        guard let start = data.range(of: tag, options: .backwards) else { return (data, nil) }
        let rest = data[start.upperBound...]
        guard let end = rest.firstIndex(of: UInt8(ascii: "}")) else { return (data, nil) }
        let hex = Array(rest[..<end])
        var decoded = Data(capacity: hex.count / 2)
        var i = 0
        func nibble(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: return b - 48
            case 97...102: return b - 87
            default: return nil
            }
        }
        while i + 1 < hex.count {
            guard let hi = nibble(hex[i]), let lo = nibble(hex[i + 1]) else { return (data, nil) }
            decoded.append(hi << 4 | lo)
            i += 2
        }
        var stripped = Data(data[..<start.lowerBound])
        stripped.append(data[data.index(after: end)...])
        return (stripped, try? JSONDecoder().decode(Record.self, from: decoded))
    }

    static func embeddedRecord(at file: URL) -> (data: Data, record: Record)? {
        guard file.pathExtension.lowercased() == "rtf",
              let raw = try? Data(contentsOf: file, options: [.mappedIfSafe]) else { return nil }
        let result = extractRTF(raw)
        guard let record = result.record else { return nil }
        return (result.data, record)
    }

    private static func accessing(_ file: URL, _ work: () -> Void) {
        let folder = file.deletingLastPathComponent()
        let started = folder.startAccessingSecurityScopedResource()
        work()
        if started { folder.stopAccessingSecurityScopedResource() }
    }

    /// RTF already keeps links, superscripts, and page breaks.
    static func trimmedForRTF(_ record: Record) -> Record {
        var copy = record
        let native: Set<String> = [pageBreakKey, NSAttributedString.Key.link.rawValue, NSAttributedString.Key.superscript.rawValue]
        copy.spans.removeAll { native.contains($0.key) }
        return copy
    }

    static func save(_ record: Record, contents: Data, for file: URL) {
        let side = sidecar(for: file)
        let backup = fallback(for: file)
        if record.isEmpty {
            accessing(file) { try? FileManager.default.removeItem(at: side) }
            try? FileManager.default.removeItem(at: backup)
            return
        }
        var stamped = record
        stamped.fingerprint = hash(contents)
        if file.pathExtension.lowercased() == "rtf" { return }
        guard let json = try? JSONEncoder().encode(stamped) else { return }
        try? FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? json.write(to: backup, options: .atomic)
        if file.pathExtension.lowercased() != "rtf" {
            accessing(file) { try? json.write(to: side, options: .atomic) }
        }
    }

    static func load(for file: URL) -> Record? {
        let packaged = file.appendingPathComponent("TXT.rtf")
        guard let contents = (try? Data(contentsOf: file, options: [.mappedIfSafe]))
            ?? (try? Data(contentsOf: packaged, options: [.mappedIfSafe])) else { return nil }
        let fingerprint = hash(contents)
        var sideData: Data?
        accessing(file) { sideData = try? Data(contentsOf: sidecar(for: file)) }
        for candidate in [sideData, try? Data(contentsOf: fallback(for: file))] {
            guard let candidate, let record = try? JSONDecoder().decode(Record.self, from: candidate) else { continue }
            if record.fingerprint == fingerprint { return record }
        }
        return nil
    }
}
