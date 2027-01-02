import AppKit
import SwiftUI

enum WordNumberStyle: String, Codable, CaseIterable, Identifiable {
    case decimal, upperRoman, lowerRoman, upperLetter, lowerLetter, bullet

    var id: String { rawValue }

    var title: String {
        switch self {
        case .decimal: return "1, 2, 3"
        case .upperRoman: return "I, II, III"
        case .lowerRoman: return "i, ii, iii"
        case .upperLetter: return "A, B, C"
        case .lowerLetter: return "a, b, c"
        case .bullet: return "•"
        }
    }

    func label(_ number: Int) -> String {
        let n = max(1, number)
        switch self {
        case .decimal: return String(n)
        case .upperRoman: return WordNoteKind.roman(n).uppercased()
        case .lowerRoman: return WordNoteKind.roman(n)
        case .upperLetter: return Self.letters(n).uppercased()
        case .lowerLetter: return Self.letters(n)
        case .bullet: return "•"
        }
    }

    static func letters(_ number: Int) -> String {
        var n = max(1, number)
        var out = ""
        while n > 0 {
            n -= 1
            out = String(UnicodeScalar(UInt8(97 + n % 26))) + out
            n /= 26
        }
        return out
    }

    static func letterValue(_ text: String) -> Int? {
        guard !text.isEmpty, text.count <= 2 else { return nil }
        var value = 0
        for scalar in text.lowercased().unicodeScalars {
            guard scalar.value >= 97, scalar.value <= 122 else { return nil }
            value = value * 26 + Int(scalar.value - 96)
        }
        return value
    }

    static func romanValue(_ text: String) -> Int? {
        let lower = text.lowercased()
        guard !lower.isEmpty, lower.count <= 12 else { return nil }
        let table: [Character: Int] = ["i": 1, "v": 5, "x": 10, "l": 50, "c": 100, "d": 500, "m": 1000]
        var total = 0
        var previous = 0
        for c in lower.reversed() {
            guard let v = table[c] else { return nil }
            if v < previous { total -= v } else { total += v; previous = v }
        }
        guard total > 0, total < 4000, WordNoteKind.roman(total) == lower else { return nil }
        return total
    }
}

enum WordNumberSuffix: String, Codable, CaseIterable, Identifiable {
    case period, paren, parens, plain
    var id: String { rawValue }

    var title: String {
        switch self {
        case .period: return "1."
        case .paren: return "1)"
        case .parens: return "(1)"
        case .plain: return "1"
        }
    }

    func wrap(_ label: String) -> String {
        switch self {
        case .period: return label + "."
        case .paren: return label + ")"
        case .parens: return "(" + label + ")"
        case .plain: return label
        }
    }
}

struct WordOutlineLevel: Codable, Equatable {
    var style: WordNumberStyle
    var suffix: WordNumberSuffix = .period
    /// Shows the parent numbers in front, as in 1.1 or I.a.
    var includeParents = false
}

/// A multilevel list definition.
struct WordOutline: Codable, Equatable {
    static let levelCount = 6

    var id = WordMark.newID()
    var levels: [WordOutlineLevel]
    var isBullet = false

    static func simple(bullet: Bool) -> WordOutline {
        if bullet {
            return WordOutline(levels: Array(repeating: WordOutlineLevel(style: .bullet), count: levelCount), isBullet: true)
        }
        return WordOutline(levels: Array(repeating: WordOutlineLevel(style: .decimal), count: levelCount))
    }

    func level(_ index: Int) -> WordOutlineLevel {
        guard !levels.isEmpty else { return WordOutlineLevel(style: .decimal) }
        return levels[max(0, index) % levels.count]
    }

    func marker(level index: Int, counters: [Int]) -> String {
        let own = level(index)
        if own.style == .bullet {
            let bullets = ["•", "◦", "▪"]
            return bullets[max(0, index) % bullets.count]
        }
        func part(_ i: Int) -> String {
            let value = i < counters.count ? max(1, counters[i]) : 1
            let style = level(i).style
            return (style == .bullet ? WordNumberStyle.decimal : style).label(value)
        }
        let body = own.includeParents && index > 0 ? (0...index).map(part).joined(separator: ".") : part(index)
        return own.suffix.wrap(body)
    }

    struct Preset: Identifiable {
        var id: String { title }
        var title: String
        var levels: [WordOutlineLevel]
    }

    static let presets: [Preset] = {
        func make(_ styles: [WordNumberStyle], _ suffixes: [WordNumberSuffix] = [.period], parents: Bool = false) -> [WordOutlineLevel] {
            (0..<levelCount).map { i in
                WordOutlineLevel(style: styles[i % styles.count], suffix: suffixes[i % suffixes.count], includeParents: parents && i > 0)
            }
        }
        return [
            Preset(title: "1.  a.  i.", levels: make([.decimal, .lowerLetter, .lowerRoman])),
            Preset(title: "I.  A.  1.  a.  (1)  (a)", levels: make([.upperRoman, .upperLetter, .decimal, .lowerLetter, .decimal, .lowerLetter],
                                                                 [.period, .period, .period, .period, .parens, .parens])),
            Preset(title: "1.  1.1  1.1.1", levels: make([.decimal], [.period, .plain, .plain, .plain, .plain, .plain], parents: true)),
            Preset(title: "I.  I.A  I.A.1", levels: make([.upperRoman, .upperLetter, .decimal, .lowerLetter, .lowerRoman, .decimal],
                                                        [.period, .plain, .plain, .plain, .plain, .plain], parents: true)),
            Preset(title: "1.  1.  1.", levels: make([.decimal])),
            Preset(title: "A.  1.  a.", levels: make([.upperLetter, .decimal, .lowerLetter])),
            Preset(title: "a)  i)  1)", levels: make([.lowerLetter, .lowerRoman, .decimal], [.paren])),
            Preset(title: "I.  II.  III.", levels: make([.upperRoman])),
            Preset(title: "i.  ii.  iii.", levels: make([.lowerRoman])),
            Preset(title: "A.  B.  C.", levels: make([.upperLetter])),
            Preset(title: "a.  b.  c.", levels: make([.lowerLetter]))
        ]
    }()
}

/// The list identity stored on a managed list marker.
struct WordListMark: Equatable {
    var id: String
    var level: Int

    var encoded: String { "\(id)|\(level)" }

    init(id: String, level: Int) {
        self.id = id
        self.level = level
    }

    init?(_ encoded: String?) {
        guard let encoded, let bar = encoded.lastIndex(of: "|"), let level = Int(encoded[encoded.index(after: bar)...]) else { return nil }
        id = String(encoded[..<bar])
        self.level = min(max(level, 0), WordOutline.levelCount - 1)
    }
}

/// A list marker typed at the start of a line.
struct WordTypedMarker: Equatable {
    var indent: String
    var style: WordNumberStyle
    var value: Int
    var suffix: WordNumberSuffix
    var separator: String
    /// Parent numbers of a compound marker such as 1.2.
    var parents: String = ""
    var length: Int

    func next() -> String {
        indent + parents + (style == .bullet ? "•" : suffix.wrap(style.label(value + 1))) + separator
    }

    static func parse(_ line: String, previous: WordTypedMarker? = nil) -> WordTypedMarker? {
        let ns = line as NSString
        var i = 0
        while i < ns.length, ns.character(at: i) == 32 || ns.character(at: i) == 9 { i += 1 }
        let indent = ns.substring(to: i)
        guard i < ns.length else { return nil }
        func separator(from index: Int) -> (String, Int)? {
            var j = index
            while j < ns.length, ns.character(at: j) == 32 || ns.character(at: j) == 9 || ns.character(at: j) == 0xA0 { j += 1 }
            guard j > index else { return nil }
            return (ns.substring(with: NSRange(location: index, length: j - index)), j)
        }

        let first = ns.character(at: i)
        if first == 0x2022 || first == 0x25E6 || first == 0x25AA {
            guard let (sep, end) = separator(from: i + 1) else { return nil }
            return WordTypedMarker(indent: indent, style: .bullet, value: 1, suffix: .plain, separator: sep, length: end)
        }

        var opened = false
        if first == 40 { opened = true; i += 1 }
        let tokenStart = i
        while i < ns.length, i - tokenStart < 24 {
            let c = ns.character(at: i)
            let isDigit = c >= 48 && c <= 57
            let isLetter = (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
            if isDigit || isLetter { i += 1; continue }
            if c == 46, i + 1 < ns.length, ns.character(at: i + 1) >= 48, ns.character(at: i + 1) <= 57,
               i > tokenStart, ns.character(at: tokenStart) >= 48, ns.character(at: tokenStart) <= 57 {
                i += 1
                continue
            }
            break
        }
        guard i > tokenStart else { return nil }
        let token = ns.substring(with: NSRange(location: tokenStart, length: i - tokenStart))
        let close: unichar = i < ns.length ? ns.character(at: i) : 0
        let suffix: WordNumberSuffix
        if opened {
            guard close == 41 else { return nil }
            suffix = .parens
            i += 1
        } else if close == 46 {
            suffix = .period
            i += 1
        } else if close == 41 {
            suffix = .paren
            i += 1
        } else if token.contains(".") {
            suffix = .plain
        } else {
            return nil
        }
        let sep: String
        let end: Int
        if let found = separator(from: i) {
            (sep, end) = found
        } else if i == ns.length || ns.character(at: i) == 10 {
            // An empty numbered line may have lost its trailing space.
            sep = " "
            end = i
        } else {
            return nil
        }
        if token.contains(".") {
            let parts = token.split(separator: ".")
            guard parts.count >= 2, parts.allSatisfy({ $0.count <= 3 && $0.allSatisfy(\.isNumber) }),
                  let last = Int(parts[parts.count - 1]) else { return nil }
            if suffix == .plain, previous == nil || previous?.parents.isEmpty == true { return nil }
            let parents = parts.dropLast().joined(separator: ".") + "."
            return WordTypedMarker(indent: indent, style: .decimal, value: last, suffix: suffix, separator: sep, parents: parents, length: end)
        }

        if token.allSatisfy({ $0.isASCII && $0.isNumber }) {
            guard token.count <= 3 || (token.count == 4 && previous?.style == .decimal), let value = Int(token) else { return nil }
            return WordTypedMarker(indent: indent, style: .decimal, value: value, suffix: suffix, separator: sep, length: end)
        }
        guard token.allSatisfy({ $0.isLetter }) else { return nil }
        let upper = token == token.uppercased()
        guard upper || token == token.lowercased() else { return nil }
        let roman = WordNumberStyle.romanValue(token)
        let letter = token.count == 1 ? WordNumberStyle.letterValue(token) : nil
        let romanStyle: WordNumberStyle = upper ? .upperRoman : .lowerRoman
        let letterStyle: WordNumberStyle = upper ? .upperLetter : .lowerLetter

        let style: WordNumberStyle
        let value: Int
        if let previous, previous.style == letterStyle, let letter, letter == previous.value + 1 {
            style = letterStyle; value = letter
        } else if let previous, previous.style == romanStyle, let roman, roman == previous.value + 1 {
            style = romanStyle; value = roman
        } else if let previous, previous.style == letterStyle, let pair = WordNumberStyle.letterValue(token), token.count == 2, pair == previous.value + 1 {
            style = letterStyle; value = pair
        } else if let roman, letter == nil || roman == 1 {
            style = romanStyle; value = roman
        } else if let letter {
            style = letterStyle; value = letter
        } else {
            return nil
        }
        return WordTypedMarker(indent: indent, style: style, value: value, suffix: suffix, separator: sep, length: end)
    }
}

/// One paragraph of a list.
struct WordListLine {
    var paragraph: NSRange
    var content: NSRange
    var markerLength: Int
    var mark: WordListMark?
    var typed: WordTypedMarker?

    var body: NSRange { NSRange(location: content.location + markerLength, length: max(0, content.length - markerLength)) }
}

enum WordListLayout {
    static let step: CGFloat = 28

    static func content(of paragraph: NSRange, in ns: NSString) -> NSRange {
        var range = paragraph
        while range.length > 0 {
            let c = ns.character(at: NSMaxRange(range) - 1)
            if c == 10 || c == 13 || c == 0x2029 || c == 12 { range.length -= 1 } else { break }
        }
        return range
    }

    static func paragraphs(in range: NSRange, of ns: NSString) -> [NSRange] {
        let whole = ns.paragraphRange(for: range)
        guard whole.length > 0 else { return [whole] }
        var result: [NSRange] = []
        var location = whole.location
        while location < NSMaxRange(whole) {
            let p = ns.paragraphRange(for: NSRange(location: location, length: 0))
            guard p.length > 0 else { break }
            result.append(p)
            location = NSMaxRange(p)
        }
        return result
    }

    static func mark(at paragraph: NSRange, in text: NSAttributedString) -> (WordListMark, Int)? {
        guard paragraph.length > 0, let mark = WordListMark(WordMark.value(WordMark.list, at: paragraph.location, in: text)) else { return nil }
        var effective = NSRange()
        _ = text.attribute(WordMark.list, at: paragraph.location, longestEffectiveRange: &effective, in: paragraph)
        let ns = text.string as NSString
        let content = content(of: paragraph, in: ns)
        var length = min(effective.length, content.length)
        // The marker ends at its tab.
        let tab = ns.range(of: "\t", options: .literal, range: NSRange(location: paragraph.location, length: min(content.length, 40)))
        if tab.location != NSNotFound, tab.location <= paragraph.location + length {
            length = NSMaxRange(tab) - paragraph.location
        }
        guard length > 0 else { return nil }
        return (mark, length)
    }

    static func typed(at paragraph: NSRange, in text: NSAttributedString, depth: Int = 0) -> WordTypedMarker? {
        let ns = text.string as NSString
        let content = content(of: paragraph, in: ns)
        let line = ns.substring(with: NSRange(location: content.location, length: min(content.length, 60)))
        var previous: WordTypedMarker?
        if depth < 40, paragraph.location > 0 {
            let before = ns.paragraphRange(for: NSRange(location: paragraph.location - 1, length: 0))
            let beforeContent = self.content(of: before, in: ns)
            let beforeLine = ns.substring(with: NSRange(location: beforeContent.location, length: min(beforeContent.length, 60)))
            if WordTypedMarker.parse(beforeLine) != nil || beforeLine.first?.isNumber == true {
                previous = typed(at: before, in: text, depth: depth + 1)
            }
        }
        return WordTypedMarker.parse(line, previous: previous)
    }

    static func line(at paragraph: NSRange, in text: NSAttributedString) -> WordListLine? {
        let ns = text.string as NSString
        let content = content(of: paragraph, in: ns)
        if let (mark, length) = mark(at: paragraph, in: text) {
            return WordListLine(paragraph: paragraph, content: content, markerLength: length, mark: mark)
        }
        if let typed = typed(at: paragraph, in: text), typed.length <= content.length {
            return WordListLine(paragraph: paragraph, content: content, markerLength: typed.length, typed: typed)
        }
        return nil
    }

    static func style(from existing: NSParagraphStyle?, level: Int, markerWidth: CGFloat) -> NSParagraphStyle {
        let style = (existing?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        let left = CGFloat(level) * step
        let hang = max(24, ceil((markerWidth + 8) / 6) * 6)
        style.firstLineHeadIndent = left
        style.headIndent = left + hang
        style.tabStops = [NSTextTab(textAlignment: .left, location: left + hang)]
        style.defaultTabInterval = step
        return style
    }

    static func plain(from existing: NSParagraphStyle?) -> NSParagraphStyle {
        let style = (existing?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        style.firstLineHeadIndent = 0
        style.headIndent = 0
        style.tabStops = NSParagraphStyle.default.tabStops
        style.defaultTabInterval = NSParagraphStyle.default.defaultTabInterval
        return style
    }

    /// Puts back the hanging indent and tab stop that some file formats lose.
    static func restoringStyles(in text: NSAttributedString) -> NSAttributedString {
        let spans = WordMark.spans(WordMark.list, in: text)
        guard !spans.isEmpty else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        let ns = text.string as NSString
        for span in spans {
            let paragraph = ns.paragraphRange(for: NSRange(location: span.range.location, length: 0))
            guard paragraph.location == span.range.location, let (mark, length) = mark(at: paragraph, in: text) else { continue }
            let marker = ns.substring(with: NSRange(location: paragraph.location, length: length)).replacingOccurrences(of: "\t", with: "")
            let font = (text.attribute(.font, at: paragraph.location, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: 14)
            let width = (marker as NSString).size(withAttributes: [.font: font]).width
            let existing = text.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
            result.addAttribute(.paragraphStyle, value: style(from: existing, level: mark.level, markerWidth: width), range: paragraph)
        }
        return result
    }

    static func isListStyle(_ style: NSParagraphStyle?) -> Bool {
        guard let style, style.defaultTabInterval == step, style.tabStops.count == 1 else { return false }
        return style.headIndent > style.firstLineHeadIndent && abs(style.tabStops[0].location - style.headIndent) < 0.5
    }

    static func inTable(_ paragraph: NSRange, _ text: NSAttributedString) -> Bool {
        guard paragraph.length > 0, let style = text.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle else { return false }
        return !style.textBlocks.isEmpty
    }
}

extension WordProcessorSession {
    func outline(_ id: String) -> WordOutline {
        extras.outlines[id] ?? WordOutline.simple(bullet: false)
    }

    func listLineAtCaret() -> WordListLine? {
        guard let textView, let storage = textView.textStorage else { return nil }
        let ns = storage.string as NSString
        let selection = textView.selectedRange()
        guard selection.location <= ns.length else { return nil }
        let paragraph = ns.paragraphRange(for: NSRange(location: selection.location, length: 0))
        guard paragraph.length > 0, !WordListLayout.inTable(paragraph, storage) else { return nil }
        return WordListLayout.line(at: paragraph, in: storage)
    }

    var currentOutline: WordOutline? {
        guard let mark = listLineAtCaret()?.mark else { return nil }
        let found = outline(mark.id)
        return found.isBullet ? nil : found
    }

    private func listAttributes(_ storage: NSTextStorage, at index: Int) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any]
        if index < storage.length {
            attributes = storage.attributes(at: index, effectiveRange: nil)
        } else {
            attributes = textView?.typingAttributes ?? [:]
        }
        attributes = WordMark.strip(attributes)
        attributes.removeValue(forKey: .attachment)
        attributes.removeValue(forKey: .superscript)
        if attributes[.font] == nil { attributes[.font] = NSFont.systemFont(ofSize: 14) }
        if attributes[.foregroundColor] == nil { attributes[.foregroundColor] = NSColor.black }
        return attributes
    }

    private func markerText(_ marker: String, mark: WordListMark, base: [NSAttributedString.Key: Any]) -> (NSAttributedString, NSParagraphStyle) {
        let font = (base[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 14)
        let width = (marker as NSString).size(withAttributes: [.font: font]).width
        let style = WordListLayout.style(from: base[.paragraphStyle] as? NSParagraphStyle, level: mark.level, markerWidth: width)
        var attributes = base
        attributes[.paragraphStyle] = style
        attributes[WordMark.list] = mark.encoded
        return (NSAttributedString(string: marker + "\t", attributes: attributes), style)
    }

    /// Turns the selected paragraphs into a managed list, or restyles the list they are in.
    func applyList(_ definition: WordOutline, onlyListLines: Bool = false) {
        guard let textView, let storage = textView.textStorage else { return }
        var definition = definition
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let selected = WordListLayout.paragraphs(in: selection, of: ns)
        let paragraphs = selected.filter {
            !WordListLayout.inTable($0, storage) && (!onlyListLines || WordListLayout.line(at: $0, in: storage) != nil)
        }
        guard !paragraphs.isEmpty else { return }

        let existing = paragraphs.compactMap { WordListLayout.mark(at: $0, in: storage)?.0 }
        if let first = existing.first, outline(first.id).isBullet == definition.isBullet {
            definition.id = first.id
        } else if let start = paragraphs.first?.location, start > 0 {
            // Join a list of the same kind just above.
            let before = ns.paragraphRange(for: NSRange(location: start - 1, length: 0))
            if let above = WordListLayout.mark(at: before, in: storage)?.0, let other = extras.outlines[above.id],
               other.isBullet == definition.isBullet, other.levels == definition.levels {
                definition.id = other.id
            }
        }
        extras.outlines[definition.id] = definition

        var caret = selection.location
        let before = storage.length
        groupEdits(definition.isBullet ? "Bulleted List" : "Numbered List") {
            for paragraph in paragraphs.reversed() {
                let line = WordListLayout.line(at: paragraph, in: storage)
                let level = line?.mark?.level ?? 0
                let replaced = NSRange(location: paragraph.location, length: line?.markerLength ?? 0)
                let base = listAttributes(storage, at: paragraph.length > 0 ? min(NSMaxRange(replaced), NSMaxRange(paragraph) - 1) : paragraph.location)
                let (marker, style) = markerText(definition.marker(level: level, counters: []), mark: WordListMark(id: definition.id, level: level), base: base)
                edit(replaced, with: marker, name: "List", select: false)
                let delta = marker.length - replaced.length
                let updated = NSRange(location: paragraph.location, length: paragraph.length + delta)
                mark(updated, name: "List") { $0.addAttribute(.paragraphStyle, value: style, range: updated) }
                caret = paragraph.location + marker.length
                if paragraph == paragraphs.last, selection.length == 0 {
                    caret = max(paragraph.location + marker.length, selection.location + delta)
                }
            }
            renumberLists()
        }
        if selection.length == 0 {
            let ns = storage.string as NSString
            let probe = min(caret, ns.length)
            let paragraph = ns.paragraphRange(for: NSRange(location: min(probe, max(0, ns.length - 1)), length: 0))
            var target = probe
            if let (_, length) = WordListLayout.mark(at: paragraph, in: storage) {
                target = max(probe, paragraph.location + length)
            }
            placeCaret(target)
        } else if onlyListLines, let first = selected.first, let last = selected.last {
            let end = min(storage.length, NSMaxRange(last) + storage.length - before)
            textView.setSelectedRange(NSRange(location: first.location, length: max(0, end - first.location)))
        } else {
            let start = paragraphs[0].location
            let ns = storage.string as NSString
            var end = start
            for _ in paragraphs where end < ns.length {
                end = NSMaxRange(ns.paragraphRange(for: NSRange(location: end, length: 0)))
            }
            textView.setSelectedRange(NSRange(location: start, length: end - start))
        }
        focusEditor()
    }

    private func placeCaret(_ location: Int) {
        guard let textView, let storage = textView.textStorage else { return }
        let at = min(max(0, location), storage.length)
        textView.setSelectedRange(NSRange(location: at, length: 0))
        if at > 0 {
            var typing = WordMark.strip(storage.attributes(at: at - 1, effectiveRange: nil))
            typing.removeValue(forKey: .attachment)
            textView.typingAttributes = typing
        }
    }

    func removeList() {
        guard let textView, let storage = textView.textStorage else { return }
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let lines = WordListLayout.paragraphs(in: selection, of: ns).compactMap { WordListLayout.line(at: $0, in: storage) }
        guard let first = lines.first else { return }
        groupEdits("Remove List") {
            for line in lines.reversed() { stripMarker(line) }
            renumberLists()
        }
        let at = max(first.paragraph.location, selection.location - first.markerLength)
        textView.setSelectedRange(NSRange(location: min(at, storage.length), length: 0))
        var typing = WordMark.strip(textView.typingAttributes)
        typing[.paragraphStyle] = WordListLayout.plain(from: typing[.paragraphStyle] as? NSParagraphStyle)
        textView.typingAttributes = typing
        focusEditor()
    }

    private func stripMarker(_ line: WordListLine) {
        guard let storage = textView?.textStorage else { return }
        let existing = storage.attribute(.paragraphStyle, at: line.paragraph.location, effectiveRange: nil) as? NSParagraphStyle
        edit(NSRange(location: line.paragraph.location, length: line.markerLength), with: NSAttributedString(), name: "Remove List", select: false)
        let rest = NSRange(location: line.paragraph.location, length: line.paragraph.length - line.markerLength)
        if rest.length > 0 {
            mark(rest, name: "Remove List") { $0.addAttribute(.paragraphStyle, value: WordListLayout.plain(from: existing), range: rest) }
        }
    }

    func toggleManagedList(ordered: Bool) {
        if let line = listLineAtCaret() {
            let isBullet = line.mark.map { outline($0.id).isBullet } ?? (line.typed?.style == .bullet)
            if isBullet == !ordered {
                removeList()
                return
            }
        }
        applyList(WordOutline.simple(bullet: !ordered))
    }

    /// Drops the hanging indent left behind when a list marker was deleted.
    func clearOrphanedListStyle(at location: Int) {
        guard let textView, let storage = textView.textStorage else { return }
        let undo = textView.undoManager
        if undo?.isUndoing == true || undo?.isRedoing == true { return }
        let ns = storage.string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: min(max(0, location), ns.length), length: 0))
        guard WordListLayout.mark(at: paragraph, in: storage) == nil else { return }
        var typing = textView.typingAttributes
        if paragraph.length > 0, let style = storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle,
           WordListLayout.isListStyle(style) {
            let name = undo?.undoActionName ?? ""
            mark(paragraph, name: name.isEmpty ? "Typing" : name) {
                $0.addAttribute(.paragraphStyle, value: WordListLayout.plain(from: style), range: paragraph)
            }
        }
        if let style = typing[.paragraphStyle] as? NSParagraphStyle, WordListLayout.isListStyle(style) {
            typing[.paragraphStyle] = WordListLayout.plain(from: style)
        }
        textView.typingAttributes = typing
    }

    func scheduleListUpdate() {
        guard let textView, !extras.bypassTracking, !extras.listUpdateScheduled, !textView.hasMarkedText() else { return }
        let undo = textView.undoManager
        if undo?.isUndoing == true || undo?.isRedoing == true { return }
        guard !extras.outlines.isEmpty else { return }
        if (undo?.groupingLevel ?? 0) > 0 {
            renumberLists()
            return
        }
        extras.listUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.extras.listUpdateScheduled = false
            guard let view = self.textView, !view.hasMarkedText() else { return }
            self.renumberLists()
        }
    }

    /// Keeps every managed list numbered in order.
    func renumberLists() {
        guard let textView, let storage = textView.textStorage, storage.length > 0 else { return }
        let undo = textView.undoManager
        if undo?.isUndoing == true || undo?.isRedoing == true { return }
        let spans = WordMark.spans(WordMark.list, in: storage)
        guard !spans.isEmpty else { return }
        let ns = storage.string as NSString

        var counters: [String: [Int]] = [:]
        var changes: [(NSRange, NSAttributedString, NSParagraphStyle, NSRange)] = []
        var stray: [NSRange] = []
        var seen = Set<Int>()
        var lastID: String?
        var lastEnd = -1

        for span in spans {
            let paragraph = ns.paragraphRange(for: NSRange(location: span.range.location, length: 0))
            guard let (mark, length) = WordListLayout.mark(at: paragraph, in: storage) else {
                stray.append(span.range)
                continue
            }
            if span.range.location >= paragraph.location + length {
                stray.append(span.range)
                continue
            }
            guard seen.insert(paragraph.location).inserted else { continue }
            if lastID != mark.id || lastEnd != paragraph.location { counters[mark.id] = nil }
            lastID = mark.id
            lastEnd = NSMaxRange(paragraph)
            let definition = outline(mark.id)
            var count = counters[mark.id] ?? Array(repeating: 0, count: WordOutline.levelCount)
            count[mark.level] += 1
            if mark.level + 1 < count.count {
                for deeper in (mark.level + 1)..<count.count { count[deeper] = 0 }
            }
            counters[mark.id] = count
            let wanted = definition.marker(level: mark.level, counters: count)
            let range = NSRange(location: paragraph.location, length: length)
            let current = ns.substring(with: range)
            let base = listAttributes(storage, at: paragraph.location)
            let (replacement, style) = markerText(wanted, mark: mark, base: base)
            let existing = storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle
            if current != wanted + "\t" || existing?.headIndent != style.headIndent || existing?.firstLineHeadIndent != style.firstLineHeadIndent {
                changes.append((range, replacement, style, paragraph))
            }
        }
        guard !changes.isEmpty || !stray.isEmpty else { return }

        var selection = textView.selectedRange()
        let typing = textView.typingAttributes
        let was = extras.bypassTracking
        extras.bypassTracking = true
        defer { extras.bypassTracking = was }
        for range in stray {
            mark(range, name: "Update List") { $0.removeAttribute(WordMark.list, range: range) }
        }
        for (range, replacement, style, paragraph) in changes.reversed() {
            let delta = replacement.length - range.length
            if (storage.string as NSString).substring(with: range) != replacement.string {
                edit(range, with: replacement, name: "Update List", select: false)
                if selection.location >= NSMaxRange(range) {
                    selection.location += delta
                } else if selection.location > range.location {
                    selection.location = range.location + replacement.length
                }
            }
            let updated = NSRange(location: paragraph.location, length: paragraph.length + delta)
            mark(updated, name: "Update List") { $0.addAttribute(.paragraphStyle, value: style, range: updated) }
        }
        let location = min(max(0, selection.location), storage.length)
        textView.setSelectedRange(NSRange(location: location, length: min(selection.length, storage.length - location)))
        textView.typingAttributes = typing
    }

    /// Moves list items one level in or out. Returns false when the selection is not a list.
    @discardableResult
    func changeListLevel(_ delta: Int) -> Bool {
        guard let textView, let storage = textView.textStorage else { return false }
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let paragraphs = WordListLayout.paragraphs(in: selection, of: ns)
        let lines = paragraphs.compactMap { WordListLayout.inTable($0, storage) ? nil : WordListLayout.line(at: $0, in: storage) }
        guard !lines.isEmpty else { return false }

        if lines.allSatisfy({ $0.mark == nil }) {
            // A typed list becomes a managed outline in the same numbering style.
            guard let typed = lines[0].typed else { return false }
            var definition = WordOutline.simple(bullet: typed.style == .bullet)
            if typed.style != .bullet {
                definition.levels = Array(repeating: WordOutlineLevel(style: typed.style, suffix: typed.suffix == .plain ? .period : typed.suffix),
                                          count: WordOutline.levelCount)
            }
            groupEdits("List Level") {
                applyList(definition, onlyListLines: true)
                if delta > 0 { shiftLevels(1) }
            }
            return true
        }
        if delta > 0, let typed = lines.lazy.compactMap(\.typed).first, let first = paragraphs.first, let last = paragraphs.last {
            // Typed items selected alongside managed ones become managed too, so they move with them.
            var definition = WordOutline.simple(bullet: typed.style == .bullet)
            if typed.style != .bullet {
                definition.levels = Array(repeating: WordOutlineLevel(style: typed.style, suffix: typed.suffix == .plain ? .period : typed.suffix),
                                          count: WordOutline.levelCount)
            }
            extras.outlines[definition.id] = definition
            let before = storage.length
            groupEdits("List Level") {
                for line in lines.reversed() where line.mark == nil {
                    let replaced = NSRange(location: line.paragraph.location, length: line.markerLength)
                    let base = listAttributes(storage, at: min(NSMaxRange(replaced), NSMaxRange(line.paragraph) - 1))
                    let (marker, style) = markerText(definition.marker(level: 0, counters: []), mark: WordListMark(id: definition.id, level: 0), base: base)
                    edit(replaced, with: marker, name: "List Level", select: false)
                    let updated = NSRange(location: line.paragraph.location, length: line.paragraph.length + marker.length - replaced.length)
                    mark(updated, name: "List Level") { $0.addAttribute(.paragraphStyle, value: style, range: updated) }
                }
                let end = min(storage.length, NSMaxRange(last) + storage.length - before)
                textView.setSelectedRange(NSRange(location: first.location, length: max(0, end - first.location)))
                shiftLevels(delta)
            }
            return true
        }
        let movable = lines.contains { line in
            guard let level = line.mark?.level else { return false }
            return min(max(level + delta, 0), WordOutline.levelCount - 1) != level
        }
        guard movable else { return true }
        groupEdits("List Level") { shiftLevels(delta) }
        return true
    }

    private func shiftLevels(_ delta: Int) {
        guard let textView, let storage = textView.textStorage else { return }
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let lines = WordListLayout.paragraphs(in: selection, of: ns).compactMap { WordListLayout.line(at: $0, in: storage) }
        var anchor = selection
        for line in lines.reversed() {
            guard var mark = line.mark else { continue }
            mark.level = min(max(mark.level + delta, 0), WordOutline.levelCount - 1)
            let range = NSRange(location: line.paragraph.location, length: line.markerLength)
            let encoded = mark.encoded
            self.mark(range, name: "List Level") { $0.addAttribute(WordMark.list, value: encoded, range: range) }
        }
        let before = storage.length
        renumberLists()
        if lines.count == 1, selection.length == 0 {
            anchor.location += storage.length - before
            placeCaret(anchor.location)
        }
    }

    /// Handles Return, Tab, and Shift-Tab on list lines.
    func handleListCommand(_ selector: Selector, in view: NSTextView) -> Bool {
        guard view === textView, !view.hasMarkedText(), let storage = view.textStorage else { return false }
        let selection = view.selectedRange()
        if selector == #selector(NSResponder.insertTab(_:)) || selector == #selector(NSResponder.insertBacktab(_:)) {
            guard let line = listLineAtCaret() else { return false }
            let delta = selector == #selector(NSResponder.insertTab(_:)) ? 1 : -1
            if line.mark == nil {
                // Typed lists take Tab at the start of the item or across a selection.
                let atStart = selection.location <= line.body.location
                guard selection.length > 0 || atStart || delta < 0 else { return false }
            }
            return changeListLevel(delta)
        }
        guard selector == #selector(NSResponder.insertNewline(_:)), selection.length == 0,
              let line = listLineAtCaret(), selection.location >= line.body.location,
              selection.location <= NSMaxRange(line.content) else { return false }
        let ns = storage.string as NSString
        let body = ns.substring(with: line.body)
        if body.trimmingCharacters(in: .whitespaces).isEmpty {
            groupEdits("End List") {
                stripMarker(line)
                renumberLists()
            }
            view.setSelectedRange(NSRange(location: min(line.paragraph.location, storage.length), length: 0))
            var typing = WordMark.strip(view.typingAttributes)
            typing[.paragraphStyle] = WordListLayout.plain(from: typing[.paragraphStyle] as? NSParagraphStyle)
            view.typingAttributes = typing
            return true
        }

        var base = WordMark.strip(view.typingAttributes)
        base.removeValue(forKey: .attachment)
        if base[.font] == nil { base[.font] = NSFont.systemFont(ofSize: 14) }
        let paragraphStyle = storage.attribute(.paragraphStyle, at: line.paragraph.location, effectiveRange: nil) as? NSParagraphStyle
        if let paragraphStyle { base[.paragraphStyle] = paragraphStyle }
        var breakAttributes = base
        if selection.location > 0 {
            breakAttributes = storage.attributes(at: selection.location - 1, effectiveRange: nil)
            breakAttributes.removeValue(forKey: WordMark.list)
            breakAttributes.removeValue(forKey: WordMark.field)
            breakAttributes.removeValue(forKey: WordMark.noteRef)
            breakAttributes.removeValue(forKey: WordMark.change)
            breakAttributes.removeValue(forKey: .link)
            breakAttributes.removeValue(forKey: .attachment)
            if let paragraphStyle { breakAttributes[.paragraphStyle] = paragraphStyle }
        }
        let insertion = NSMutableAttributedString(string: "\n", attributes: breakAttributes)
        if let mark = line.mark {
            let (marker, _) = markerText(outline(mark.id).marker(level: mark.level, counters: []), mark: mark, base: base)
            insertion.append(marker)
        } else if let typed = line.typed {
            insertion.append(NSAttributedString(string: typed.next(), attributes: base))
        }
        var caret = selection.location + insertion.length
        groupEdits("New List Item") {
            edit(selection, with: insertion, name: "New List Item", select: false)
            if line.mark != nil {
                let before = storage.length
                view.setSelectedRange(NSRange(location: caret, length: 0))
                renumberLists()
                if storage.length != before || view.selectedRange().location != caret {
                    caret = view.selectedRange().location
                }
            }
        }
        view.setSelectedRange(NSRange(location: min(caret, storage.length), length: 0))
        view.typingAttributes = base
        view.scrollRangeToVisible(view.selectedRange())
        return true
    }
}

/// Picks a preset or a numbering style for each level of an outline.
struct WordOutlineDialog: View {
    let session: WordProcessorSession
    @State private var levels: [WordOutlineLevel]
    private let existing: Bool

    init(session: WordProcessorSession) {
        self.session = session
        let current = session.currentOutline
        existing = current != nil
        let source = current ?? session.extras.lastOutline ?? WordOutline(levels: WordOutline.presets[0].levels)
        _levels = State(initialValue: (0..<WordOutline.levelCount).map { source.level($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Multilevel List").font(.headline)
            HStack(alignment: .top, spacing: 16) {
                presets
                VStack(alignment: .leading, spacing: 10) {
                    levelRows
                    preview
                }
            }
            Text("Tab or Increase indent moves an item down a level. Shift-Tab or Decrease indent moves it up.")
                .font(.caption)
                .foregroundStyle(.secondary)
            buttons
        }
        .padding(20)
        .frame(width: 640)
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Presets").font(.subheadline.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(WordOutline.presets) { preset in
                        Button {
                            levels = preset.levels
                        } label: {
                            Text(preset.title)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                                .padding(.horizontal, 6)
                                .background(RoundedRectangle(cornerRadius: 4).fill(levels == preset.levels ? Color.accentColor.opacity(0.25) : Color.clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(width: 170, height: 330)
        }
    }

    private var levelRows: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            GridRow {
                Text("Level")
                Text("Style")
                Text("Ending")
                Text("Parents")
            }
            .font(.caption.weight(.semibold))
            ForEach(0..<WordOutline.levelCount, id: \.self) { index in
                WordOutlineLevelRow(index: index, level: $levels[index])
            }
        }
    }

    private var preview: some View {
        let outline = WordOutline(levels: levels)
        let counters = Array(repeating: 1, count: WordOutline.levelCount)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<WordOutline.levelCount, id: \.self) { index in
                Text("\(outline.marker(level: index, counters: counters))  Level \(index + 1)")
                    .font(.system(size: 12))
                    .padding(.leading, CGFloat(index) * 16)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
    }

    private var buttons: some View {
        HStack {
            if existing {
                Button("Remove List") {
                    session.removeList()
                    session.finishDialog()
                }
            }
            Spacer()
            Button("Cancel") { session.finishDialog() }
                .keyboardShortcut(.cancelAction)
            Button("Apply") {
                guard session.extras.dialog != nil else { return }
                let outline = WordOutline(levels: levels)
                session.extras.lastOutline = outline
                session.applyList(outline)
                session.finishDialog()
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}

private struct WordOutlineLevelRow: View {
    var index: Int
    @Binding var level: WordOutlineLevel

    var body: some View {
        GridRow {
            Text("\(index + 1)")
            Picker("Level \(index + 1) style", selection: $level.style) {
                ForEach(WordNumberStyle.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 110)
            Picker("Level \(index + 1) ending", selection: $level.suffix) {
                ForEach(WordNumberSuffix.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 70)
            Toggle("Include parent numbers", isOn: $level.includeParents)
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(index == 0)
                .help("Show the parent numbers in front, as in 1.1 or I.A")
        }
    }
}
