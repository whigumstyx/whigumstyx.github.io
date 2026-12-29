import AppKit
import PDFKit
import SwiftUI

struct WordReferenceTarget: Identifiable, Equatable {
    var type: String
    var key: String
    var label: String
    var range: NSRange
    var id: String { type + "|" + key }
}

extension WordProcessorSession {
    static let author: String = {
        let name = NSFullUserName()
        return name.isEmpty ? NSUserName() : name
    }()

    var documentText: NSAttributedString {
        textView?.textStorage ?? stashedText ?? NSAttributedString(string: "")
    }

    var documentTitle: String {
        if !extras.title.isEmpty { return extras.title }
        let stem = (fileName as NSString).deletingPathExtension
        return stem.isEmpty ? "Untitled" : stem
    }

    // MARK: Editing helpers

    func focusEditor() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    func present(_ dialog: WordDialog) {
        finishBandEdit()
        commitDrawingEdit()
        extras.preview = nil
        extras.dialog = dialog
    }

    func finishDialog() {
        extras.dialog = nil
        DispatchQueue.main.async { [weak self] in self?.focusEditor() }
    }

    private var typingBase: [NSAttributedString.Key: Any] {
        var attributes = WordMark.strip(textView?.typingAttributes ?? [:])
        if attributes[.font] == nil { attributes[.font] = NSFont.systemFont(ofSize: 14) }
        if attributes[.foregroundColor] == nil { attributes[.foregroundColor] = NSColor.black }
        let storage = textView?.textStorage
        if let storage, let selection = textView?.selectedRange() {
            for key in WordMark.extending {
                if let a = WordMark.value(key, at: selection.location - 1, in: storage),
                   a == WordMark.value(key, at: NSMaxRange(selection), in: storage) {
                    attributes[key] = a
                }
            }
        }
        attributes.removeValue(forKey: .superscript)
        return attributes
    }

    /// An undoable text replacement that change recording does not intercept.
    @discardableResult
    func edit(_ range: NSRange, with replacement: NSAttributedString?, name: String, select: Bool = true) -> Bool {
        guard let textView, let storage = textView.textStorage, let replacement,
              NSMaxRange(range) <= storage.length else { return false }
        let was = extras.bypassTracking
        extras.bypassTracking = true
        defer { extras.bypassTracking = was }
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: range, replacementString: replacement.string) else { return false }
        let content = NSMutableAttributedString(attributedString: replacement)
        if extras.recordChanges, !was, content.length > 0,
           content.attribute(WordMark.noteBody, at: 0, effectiveRange: nil) == nil,
           content.attribute(WordMark.noteRule, at: 0, effectiveRange: nil) == nil {
            content.addAttribute(WordMark.change, value: WordMark.changeInsert, range: NSRange(location: 0, length: content.length))
        }
        storage.replaceCharacters(in: range, with: content)
        textView.didChangeText()
        textView.undoManager?.setActionName(name)
        if select {
            textView.setSelectedRange(NSRange(location: range.location + content.length, length: 0))
            sanitizeTypingAttributes()
        }
        isDirty = true
        return true
    }

    /// Keeps fields, note markers, and links from carrying into the text typed next.
    func sanitizeTypingAttributes() {
        guard let textView, let storage = textView.textStorage else { return }
        var typing = textView.typingAttributes
        var changed = false
        for key in WordMark.all where !WordMark.extending.contains(key) && typing[key] != nil {
            if key == WordMark.noteRef || key == WordMark.noteNumber { typing.removeValue(forKey: .superscript) }
            typing.removeValue(forKey: key)
            changed = true
        }
        let selection = textView.selectedRange()
        if WordMark.value(WordMark.noteRef, at: selection.location - 1, in: storage) != nil, typing[.superscript] != nil {
            typing.removeValue(forKey: .superscript)
            changed = true
        }
        if let link = WordExtrasStore.linkString(typing[.link]) {
            let before = selection.location > 0 && selection.location <= storage.length
                ? WordExtrasStore.linkString(storage.attribute(.link, at: selection.location - 1, effectiveRange: nil)) : nil
            let end = NSMaxRange(selection)
            let after = end < storage.length ? WordExtrasStore.linkString(storage.attribute(.link, at: end, effectiveRange: nil)) : nil
            if before != link || after != link {
                typing.removeValue(forKey: .link)
                typing.removeValue(forKey: .toolTip)
                changed = true
            }
        }
        if changed { textView.typingAttributes = typing }
    }

    /// An undoable attribute change.
    func mark(_ range: NSRange, name: String, _ change: (NSTextStorage) -> Void) {
        guard let textView, let storage = textView.textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return }
        let was = extras.bypassTracking
        extras.bypassTracking = true
        defer { extras.bypassTracking = was }
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing()
        change(storage)
        storage.endEditing()
        textView.didChangeText()
        textView.undoManager?.setActionName(name)
        if let layout = textView.layoutManager as? WordLayoutManager, layout.hidesDeletions { layout.relayout() }
        isDirty = true
        refreshDecorations()
    }

    func groupEdits(_ name: String, _ work: () -> Void) { grouped(name, work) }

    private func grouped(_ name: String, _ work: () -> Void) {
        let undo = textView?.undoManager
        textView?.breakUndoCoalescing()
        undo?.beginUndoGrouping()
        work()
        undo?.setActionName(name)
        undo?.endUndoGrouping()
    }

    func insertPlain(_ string: String, name: String = "Insert") {
        guard let textView else { return }
        edit(textView.selectedRange(), with: NSAttributedString(string: string, attributes: typingBase), name: name)
        focusEditor()
    }

    // MARK: Standard commands

    func checkSpellingNow() {
        guard let textView else { return }
        focusEditor()
        let checker = NSSpellChecker.shared
        textView.checkSpelling(nil)
        checker.spellingPanel.orderFront(nil)
        textView.window?.makeFirstResponder(textView)
    }

    func toggleFormattingMarks() {
        extras.showFormattingMarks.toggle()
        textView?.needsDisplay = true
    }

    func insertPageBreak() {
        guard let textView else { return }
        edit(textView.selectedRange(), with: NSAttributedString(string: WordPagination.pageBreak, attributes: typingBase), name: "Page Break")
        report("Page break inserted.")
    }

    // MARK: Clone

    private static let formatKeys: [NSAttributedString.Key] = [
        .font, .foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle, .superscript, .baselineOffset, .kern, .paragraphStyle
    ]

    func toggleClone() {
        guard let textView, let storage = textView.textStorage else { return }
        if extras.formatPainter {
            extras.formatPainter = false
            report("Clone cancelled.")
            return
        }
        let range = textView.selectedRange()
        var source = textView.typingAttributes
        if storage.length > 0 {
            if range.length > 0 {
                source = storage.attributes(at: range.location, effectiveRange: nil)
            } else if range.location > 0, source[.font] == nil {
                source = storage.attributes(at: range.location - 1, effectiveRange: nil)
            }
        }
        var copied: [NSAttributedString.Key: Any] = [:]
        for key in Self.formatKeys {
            if let value = source[key] { copied[key] = value }
        }
        if let style = copied[.paragraphStyle] as? NSParagraphStyle, !style.textBlocks.isEmpty {
            copied.removeValue(forKey: .paragraphStyle)
        }
        extras.copiedFormat = copied
        extras.copiedFormatOrigin = range
        extras.formatPainter = true
        focusEditor()
        report("Clone: select the text to format.")
    }

    func applyCloneIfReady(clicked: Bool = false) {
        guard extras.formatPainter, let textView, let storage = textView.textStorage, storage.length > 0 else { return }
        var range = textView.selectedRange()
        if range == extras.copiedFormatOrigin { return }
        if range.length == 0 {
            guard clicked else { return }
            let probe = min(range.location, storage.length - 1)
            let word = textView.selectionRange(forProposedRange: NSRange(location: probe, length: 0), granularity: .selectByWord)
            let sample = (storage.string as NSString).substring(with: word).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sample.isEmpty else { return }
            range = word
        }
        let format = extras.copiedFormat
        extras.formatPainter = false
        grouped("Clone Formatting") { paintClone(format, on: range, storage: storage) }
        report("Formatting cloned.")
    }

    private func paintClone(_ format: [NSAttributedString.Key: Any], on range: NSRange, storage: NSTextStorage) {
        mark(range, name: "Clone Formatting") { storage in
            for key in Self.formatKeys where key != .paragraphStyle {
                if let value = format[key] {
                    storage.addAttribute(key, value: value, range: range)
                } else {
                    storage.removeAttribute(key, range: range)
                }
            }
        }
        if let style = format[.paragraphStyle] as? NSParagraphStyle {
            let ns = storage.string as NSString
            let paragraphs = ns.paragraphRange(for: range)
            mark(paragraphs, name: "Clone Formatting") { storage in
                var runs: [NSRange] = []
                storage.enumerateAttribute(.paragraphStyle, in: paragraphs) { value, subrange, _ in
                    if let existing = value as? NSParagraphStyle, !existing.textBlocks.isEmpty { return }
                    runs.append(subrange)
                }
                for run in runs { storage.addAttribute(.paragraphStyle, value: style, range: run) }
            }
        }
    }

    // MARK: Headings

    func styleHeading(_ name: String) {
        guard let textView, let storage = textView.textStorage else { return }
        let ns = storage.string as NSString
        let selection = textView.selectedRange()
        var range = ns.paragraphRange(for: selection)
        // Leave the last line break alone so the next paragraph starts as body text.
        if name != "Body", range.length > 1, ns.character(at: NSMaxRange(range) - 1) == 10,
           WordMark.value(WordMark.heading, at: NSMaxRange(range) - 1, in: storage) == nil {
            range.length -= 1
        }
        let size: CGFloat
        switch name {
        case "Title": size = 28
        case "Heading 1": size = 22
        case "Heading 2": size = 18
        case "Heading 3": size = 16
        default: size = 14
        }
        let base = (range.length > 0 ? storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont : nil)
            ?? (textView.typingAttributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: size)
        let manager = NSFontManager.shared
        var font = manager.convert(base, toSize: size)
        font = name == "Body" ? manager.convert(font, toNotHaveTrait: .boldFontMask) : manager.convert(font, toHaveTrait: .boldFontMask)
        fontSize = size
        if range.length > 0 {
            mark(range, name: "Paragraph Style") { storage in
                storage.addAttribute(.font, value: font, range: range)
                if name == "Body" {
                    storage.removeAttribute(WordMark.heading, range: range)
                } else {
                    storage.addAttribute(WordMark.heading, value: name, range: range)
                }
            }
        }
        textView.typingAttributes[.font] = font
        if name == "Body" {
            textView.typingAttributes.removeValue(forKey: WordMark.heading)
        } else {
            textView.typingAttributes[WordMark.heading] = name
        }
    }

    func headings() -> [(range: NSRange, title: String)] {
        let text = documentText
        let ns = text.string as NSString
        var result: [(NSRange, String)] = []
        var location = 0
        while location < ns.length {
            let paragraph = ns.paragraphRange(for: NSRange(location: location, length: 0))
            defer { location = NSMaxRange(paragraph) }
            guard paragraph.length > 0 else { break }
            let title = ns.substring(with: paragraph).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let probe = ns.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: [], range: paragraph)
            let at = probe.location == NSNotFound ? paragraph.location : probe.location
            var isHeading = WordMark.value(WordMark.heading, at: at, in: text) != nil
            if !isHeading, let font = text.attribute(.font, at: at, effectiveRange: nil) as? NSFont,
               WordMark.value(WordMark.noteBody, at: at, in: text) == nil,
               font.pointSize >= 16, NSFontManager.shared.traits(of: font).contains(.boldFontMask), title.count < 160 {
                isHeading = true
            }
            guard isHeading else { continue }
            var trimmed = paragraph
            while trimmed.length > 0, let scalar = UnicodeScalar(ns.character(at: NSMaxRange(trimmed) - 1)),
                  CharacterSet.newlines.contains(scalar) || scalar == "\u{0C}" {
                trimmed.length -= 1
            }
            if trimmed.length > 0 { result.append((trimmed, title)) }
        }
        return result
    }

    // MARK: Fields

    func insertField(_ kind: String) {
        if let chrome = extras.pageChrome, chrome.editor != nil {
            let token = ["page": "{page}", "pages": "{pages}", "pageOf": "Page {page} of {pages}", "date": "{date}", "title": "{title}", "fileName": "{file}"][kind]
            chrome.insertToken(token ?? fieldValue(WordField(kind: kind), at: 0, pagination: nil))
            return
        }
        let field = WordField(kind: kind)
        insertField(field)
    }

    private func insertField(_ field: WordField) {
        guard let textView else { return }
        let range = textView.selectedRange()
        let value = fieldValue(field, at: range.location, pagination: nil)
        var attributes = typingBase
        attributes[WordMark.field] = field.encoded
        edit(range, with: NSAttributedString(string: value.isEmpty ? " " : value, attributes: attributes), name: "Insert Field")
        focusEditor()
    }

    func setDocumentTitle(_ title: String) {
        extras.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        isDirty = true
        updateFields()
    }

    func fieldValue(_ field: WordField, at index: Int, pagination: WordPagination?) -> String {
        let ns = documentText.string as NSString
        switch field.kind {
        case "date": return DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)
        case "longDate": return DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .none)
        case "time": return DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        case "page": return String((pagination ?? makePagination()).pageNumber(for: index))
        case "pages": return String((pagination ?? makePagination()).pages.count)
        case "pageOf":
            let layout = pagination ?? makePagination()
            return "Page \(layout.pageNumber(for: index)) of \(layout.pages.count)"
        case "title": return documentTitle
        case "author": return Self.author
        case "fileName": return fileName
        case "words":
            var count = 0
            ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords, .substringNotRequired]) { _, _, _, _ in count += 1 }
            return String(count)
        case "characters": return String(documentText.string.filter { !$0.isNewline }.count)
        case "xref":
            guard let target = targetRange(field) else { return "Error: Reference source not found" }
            switch field.mode {
            case "page": return String((pagination ?? makePagination()).pageNumber(for: target.location))
            case "above": return target.location <= index ? "above" : "below"
            case "number": return ns.substring(with: target)
            default:
                if field.targetType == "note", let body = WordMark.range(WordMark.noteBody, field.targetID, in: documentText) {
                    return noteText(body)
                }
                return ns.substring(with: target).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        default: return ""
        }
    }

    func updateFields(silent: Bool = false) {
        guard let textView, let storage = textView.textStorage else { return }
        let spans = WordMark.spans(WordMark.field, in: storage)
        guard !spans.isEmpty else {
            if !silent { report("There are no fields to update.") }
            return
        }
        let pagination = makePagination()
        var updates: [(WordMark.Span, String)] = []
        for span in spans {
            guard let field = WordField(encoded: span.value) else { continue }
            let value = fieldValue(field, at: span.range.location, pagination: pagination)
            if (storage.string as NSString).substring(with: span.range) != value {
                updates.append((span, value.isEmpty ? " " : value))
            }
        }
        if !updates.isEmpty {
            let selection = textView.selectedRange()
            grouped("Update Fields") {
                extras.bypassTracking = true
                defer { extras.bypassTracking = false }
                for (span, value) in updates.reversed() {
                    let attributes = storage.attributes(at: span.range.location, effectiveRange: nil)
                    edit(span.range, with: NSAttributedString(string: value, attributes: attributes), name: "Update Fields", select: false)
                }
            }
            let location = min(selection.location, storage.length)
            textView.setSelectedRange(NSRange(location: location, length: min(selection.length, storage.length - location)))
        }
        if !silent { report("Fields updated.") }
    }

    // MARK: Hyperlinks

    func currentLink() -> (range: NSRange, url: String, text: String)? {
        guard let textView, let storage = textView.textStorage, storage.length > 0 else { return nil }
        let selection = textView.selectedRange()
        let ns = storage.string as NSString
        let probe = selection.location < storage.length ? selection.location : selection.location - 1
        var effective = NSRange()
        if let value = storage.attribute(.link, at: probe, longestEffectiveRange: &effective, in: NSRange(location: 0, length: storage.length)),
           let url = WordExtrasStore.linkString(value) {
            return (effective, url, ns.substring(with: effective))
        }
        return (selection, "", ns.substring(with: selection))
    }

    func applyHyperlink(url raw: String, text rawText: String) {
        guard let textView else { return }
        let current: (range: NSRange, url: String, text: String) = currentLink() ?? (textView.selectedRange(), "", "")
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return }
        var normalized = address
        let lower = address.lowercased()
        let hasScheme = ["http://", "https://", "mailto:", "tel:", "file://", "ftp://"].contains { lower.hasPrefix($0) }
        if !hasScheme {
            normalized = address.contains("@") && !address.contains("/") ? "mailto:" + address : "https://" + address
        }
        guard let url = URL(string: normalized) ?? normalized.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:)) else {
            report("That address is not valid.", error: true)
            return
        }
        let label = rawText.isEmpty ? address : rawText
        let tip = "\(url.absoluteString)  (Command-click to open)"
        if current.range.length > 0, label == current.text {
            mark(current.range, name: "Hyperlink") { storage in
                storage.addAttributes([.link: url, .toolTip: tip], range: current.range)
            }
            textView.setSelectedRange(NSRange(location: NSMaxRange(current.range), length: 0))
        } else {
            var attributes = typingBase
            attributes[.link] = url
            attributes[.toolTip] = tip
            edit(current.range, with: NSAttributedString(string: label, attributes: attributes), name: "Hyperlink")
        }
        textView.typingAttributes = WordMark.strip(textView.typingAttributes)
    }

    func removeHyperlink() {
        guard let current = currentLink(), !current.url.isEmpty else { return }
        mark(current.range, name: "Remove Hyperlink") { storage in
            storage.removeAttribute(.link, range: current.range)
            storage.removeAttribute(.toolTip, range: current.range)
        }
    }

    /// Follows a link or cross-reference under a point. Returns true when it handled the click.
    func followLink(at index: Int, external: Bool) -> Bool {
        guard let storage = textView?.textStorage else { return false }
        if let encoded = WordMark.value(WordMark.field, at: index, in: storage),
           let field = WordField(encoded: encoded), field.kind == "xref", let target = targetRange(field) {
            guard external else { return false }
            go(to: target)
            return true
        }
        if external, let id = WordMark.value(WordMark.noteRef, at: index, in: storage),
           let body = WordMark.range(WordMark.noteBody, id, in: storage) {
            go(to: NSRange(location: max(body.location, NSMaxRange(body) - 1), length: 0))
            return true
        }
        if external, let id = WordMark.value(WordMark.noteBody, at: index, in: storage),
           let ref = WordMark.range(WordMark.noteRef, id, in: storage) {
            go(to: ref)
            return true
        }
        guard external, index >= 0, index < storage.length,
              let string = WordExtrasStore.linkString(storage.attribute(.link, at: index, effectiveRange: nil)),
              let url = URL(string: string) else { return false }
        _ = DagoDeskLinkOpening.open(url)
        return true
    }

    func go(to range: NSRange) {
        guard let textView else { return }
        focusEditor()
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        if range.length > 0 { textView.showFindIndicator(for: range) }
    }

    // MARK: Bookmarks and cross-references

    func anchorRange() -> NSRange? {
        guard let textView, let storage = textView.textStorage, storage.length > 0 else { return nil }
        let selection = textView.selectedRange()
        if selection.length > 0 { return selection }
        let ns = storage.string as NSString
        var probe = min(selection.location, storage.length - 1)
        if selection.location > 0, let scalar = UnicodeScalar(ns.character(at: probe)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
            probe = selection.location - 1
        }
        let word = textView.selectionRange(forProposedRange: NSRange(location: probe, length: 0), granularity: .selectByWord)
        return word.length > 0 ? word : NSRange(location: probe, length: 1)
    }

    func bookmarks() -> [WordMark.Span] {
        WordMark.spans(WordMark.bookmark, in: documentText)
    }

    func addBookmark(_ raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let textView, let storage = textView.textStorage else { return }
        removeBookmark(name)
        if var range = anchorRange() {
            range = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
            mark(range, name: "Bookmark") { $0.addAttribute(WordMark.bookmark, value: name, range: range) }
        } else {
            var attributes = typingBase
            attributes[WordMark.bookmark] = name
            edit(NSRange(location: 0, length: 0), with: NSAttributedString(string: name, attributes: attributes), name: "Bookmark")
        }
        report("Bookmark \(name) added.")
    }

    func removeBookmark(_ name: String) {
        guard let storage = textView?.textStorage, let range = WordMark.range(WordMark.bookmark, name, in: storage) else { return }
        mark(range, name: "Delete Bookmark") { $0.removeAttribute(WordMark.bookmark, range: range) }
    }

    func referenceTargets(_ type: String) -> [WordReferenceTarget] {
        let text = documentText
        let ns = text.string as NSString
        switch type {
        case "bookmark":
            return bookmarks().map { WordReferenceTarget(type: type, key: $0.value, label: $0.value, range: $0.range) }
        case "heading":
            return headings().enumerated().map { index, heading in
                let key = WordMark.value(WordMark.anchor, at: heading.range.location, in: text) ?? "new:\(index):\(heading.range.location)"
                return WordReferenceTarget(type: type, key: key, label: heading.title, range: heading.range)
            }
        default:
            let endnote = type == "endnote"
            return WordMark.spans(WordMark.noteRef, in: text).filter { WordNoteKind.isEndnote($0.value) == endnote }.map { span in
                let body = WordMark.range(WordMark.noteBody, span.value, in: text).map(noteText) ?? ""
                return WordReferenceTarget(type: "note", key: span.value, label: "\(ns.substring(with: span.range))  \(body)", range: span.range)
            }
        }
    }

    private func targetRange(_ field: WordField) -> NSRange? {
        let text = documentText
        switch field.targetType {
        case "bookmark": return WordMark.range(WordMark.bookmark, field.targetID, in: text)
        case "heading":
            guard let range = WordMark.range(WordMark.anchor, field.targetID, in: text) else { return nil }
            let ns = text.string as NSString
            var paragraph = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
            while paragraph.length > 1, let scalar = UnicodeScalar(ns.character(at: NSMaxRange(paragraph) - 1)),
                  CharacterSet.newlines.contains(scalar) {
                paragraph.length -= 1
            }
            return paragraph
        default: return WordMark.range(WordMark.noteRef, field.targetID, in: text)
        }
    }

    func insertCrossReference(_ target: WordReferenceTarget, mode: String) {
        grouped("Cross-reference") {
            var key = target.key
            if target.type == "heading", key.hasPrefix("new:") {
                key = WordMark.newID()
                let id = key
                mark(target.range, name: "Cross-reference") { $0.addAttribute(WordMark.anchor, value: id, range: target.range) }
            }
            insertField(WordField(kind: "xref", targetType: target.type, targetID: key, mode: mode))
        }
    }

    // MARK: Footnotes and endnotes

    private func noteText(_ body: NSRange) -> String {
        let text = documentText
        var range = body
        if let number = WordMark.span(WordMark.noteNumber, at: body.location, in: text) {
            range = NSRange(location: NSMaxRange(number.range), length: NSMaxRange(body) - NSMaxRange(number.range))
        }
        return (text.string as NSString).substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var noteAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.black]
    }

    private func notesStart(in text: NSAttributedString) -> Int {
        WordMark.spans(WordMark.noteRule, in: text).first?.range.location ?? text.length
    }

    func insertNote(_ raw: String, endnote: Bool) {
        let body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, let textView, let storage = textView.textStorage else { return }
        var at = textView.selectedRange().location + textView.selectedRange().length
        let start = notesStart(in: storage)
        if at > start { at = max(0, start - 1) }
        let id = WordNoteKind.make(endnote: endnote)
        let rule = endnote ? "e" : "f"

        grouped(endnote ? "Insert Endnote" : "Insert Footnote") {
            defer { renumberNotes() }
            var refAttributes = typingBase
            refAttributes[.superscript] = 1
            refAttributes[WordMark.noteRef] = id
            edit(NSRange(location: at, length: 0), with: NSAttributedString(string: "0", attributes: refAttributes), name: "Insert Note")

            extras.bypassTracking = true
            defer { extras.bypassTracking = false }

            let ids = WordMark.spans(WordMark.noteRef, in: storage).map(\.value)
            let following = ids.drop(while: { $0 != id }).dropFirst().first { WordNoteKind.isEndnote($0) == endnote }

            var own = noteAttributes
            own[WordMark.noteBody] = id
            var numberAttributes = own
            numberAttributes[WordMark.noteNumber] = id
            numberAttributes[.font] = NSFont.boldSystemFont(ofSize: 10)
            let note = NSMutableAttributedString(string: "0", attributes: numberAttributes)
            note.append(NSAttributedString(string: " " + body.replacingOccurrences(of: "\n", with: " ") + "\n", attributes: own))

            if let following, let existing = WordMark.range(WordMark.noteBody, following, in: storage) {
                edit(NSRange(location: existing.location, length: 0), with: note, name: "Insert Note", select: false)
                return
            }
            let sameKind = WordMark.spans(WordMark.noteBody, in: storage).filter { WordNoteKind.isEndnote($0.value) == endnote }
            if let last = sameKind.last {
                edit(NSRange(location: NSMaxRange(last.range), length: 0), with: note, name: "Insert Note", select: false)
                return
            }
            var ruleAttributes = noteAttributes
            ruleAttributes[WordMark.noteRule] = rule
            ruleAttributes[.foregroundColor] = NSColor.gray
            let section = NSMutableAttributedString(string: (endnote ? "Endnotes" : "──────────────") + "\n", attributes: ruleAttributes)
            section.append(note)

            if let existingRule = WordMark.range(WordMark.noteRule, rule, in: storage) {
                edit(NSRange(location: NSMaxRange(existingRule), length: 0), with: note, name: "Insert Note", select: false)
                return
            }
            if !endnote, let endRule = WordMark.range(WordMark.noteRule, "e", in: storage) {
                edit(NSRange(location: endRule.location, length: 0), with: section, name: "Insert Note", select: false)
                return
            }
            if storage.length > 0, !storage.string.hasSuffix("\n") {
                var previous = WordMark.strip(storage.attributes(at: storage.length - 1, effectiveRange: nil))
                if WordMark.value(WordMark.noteRef, at: storage.length - 1, in: storage) != nil {
                    previous.removeValue(forKey: .superscript)
                }
                section.insert(NSAttributedString(string: "\n", attributes: previous), at: 0)
            }
            edit(NSRange(location: storage.length, length: 0), with: section, name: "Insert Note", select: false)
        }
        if let ref = WordMark.range(WordMark.noteRef, id, in: storage) {
            textView.setSelectedRange(NSRange(location: NSMaxRange(ref), length: 0))
        }
        var typing = WordMark.strip(textView.typingAttributes)
        typing.removeValue(forKey: .superscript)
        textView.typingAttributes = typing
        report(endnote ? "Endnote inserted." : "Footnote inserted.")
    }

    /// Keeps note numbers in order and drops notes whose mark was deleted.
    func renumberNotes() {
        guard let textView, let storage = textView.textStorage else { return }
        let undo = textView.undoManager
        if undo?.isUndoing == true || undo?.isRedoing == true { return }
        let refs = WordMark.spans(WordMark.noteRef, in: storage)
        let bodies = WordMark.spans(WordMark.noteBody, in: storage)
        guard !refs.isEmpty || !bodies.isEmpty || !WordMark.spans(WordMark.noteRule, in: storage).isEmpty else { return }

        var labels: [String: String] = [:]
        var order: [String] = []
        var foot = 0, end = 0
        let bodyIDs = Set(bodies.map(\.value))
        for ref in refs where labels[ref.value] == nil && bodyIDs.contains(ref.value) {
            let endnote = WordNoteKind.isEndnote(ref.value)
            if endnote { end += 1 } else { foot += 1 }
            labels[ref.value] = WordNoteKind.label(endnote ? end : foot, endnote: endnote)
            order.append(ref.value)
        }

        let ns = storage.string as NSString
        var changes: [(NSRange, NSAttributedString)] = []
        var seen = Set<String>()
        for ref in refs {
            guard let label = labels[ref.value], !seen.contains(ref.value) else {
                changes.append((ref.range, NSAttributedString()))
                continue
            }
            seen.insert(ref.value)
            if ns.substring(with: ref.range) != label {
                changes.append((ref.range, NSAttributedString(string: label, attributes: storage.attributes(at: ref.range.location, effectiveRange: nil))))
            }
        }
        for body in bodies where labels[body.value] == nil {
            changes.append((body.range, NSAttributedString()))
        }
        for number in WordMark.spans(WordMark.noteNumber, in: storage) {
            if let label = labels[number.value], ns.substring(with: number.range) != label {
                changes.append((number.range, NSAttributedString(string: label, attributes: storage.attributes(at: number.range.location, effectiveRange: nil))))
            }
        }
        for rule in WordMark.spans(WordMark.noteRule, in: storage) {
            let endnote = rule.value == "e"
            if !order.contains(where: { WordNoteKind.isEndnote($0) == endnote }) {
                changes.append((rule.range, NSAttributedString()))
            }
        }
        guard !changes.isEmpty else { return }

        var selection = textView.selectedRange()
        var typing = textView.typingAttributes
        let stale = [WordMark.noteBody, WordMark.noteNumber, WordMark.noteRef].contains { key in
            (typing[key] as? String).map { labels[$0] == nil } ?? false
        } || (typing[WordMark.noteRule] as? String).map { rule in
            !order.contains { WordNoteKind.isEndnote($0) == (rule == "e") }
        } ?? false
        if stale {
            let at = min(selection.location, storage.length) - 1
            let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black]
            let inNotes = WordMark.value(WordMark.noteRule, at: at, in: storage) != nil || WordMark.value(WordMark.noteBody, at: at, in: storage) != nil
            typing = at >= 0 && !inNotes ? WordMark.strip(storage.attributes(at: at, effectiveRange: nil)) : base
            typing.removeValue(forKey: .superscript)
            typing.removeValue(forKey: .attachment)
        }
        extras.bypassTracking = true
        defer { extras.bypassTracking = false }
        for (range, replacement) in changes.sorted(by: { $0.0.location > $1.0.location }) {
            guard edit(range, with: replacement, name: "Update Notes", select: false) else { continue }
            let delta = replacement.length - range.length
            if selection.location >= NSMaxRange(range) {
                selection.location += delta
            } else if selection.location > range.location {
                selection.location = range.location + replacement.length
            }
        }
        let location = min(max(0, selection.location), storage.length)
        textView.setSelectedRange(NSRange(location: location, length: min(selection.length, storage.length - location)))
        textView.typingAttributes = typing
    }

    // MARK: Comments

    var liveComments: [WordComment] {
        var seen = Set<String>()
        return WordMark.spans(WordMark.comment, in: documentText).compactMap { span in
            guard seen.insert(span.value).inserted else { return nil }
            return extras.comments[span.value]
        }
    }

    func saveComment(id: String?, text raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let textView else { return }
        if let id, var comment = extras.comments[id] {
            comment.text = text
            extras.comments[id] = comment
            isDirty = true
        } else {
            let commentID = WordMark.newID()
            extras.comments[commentID] = WordComment(id: commentID, author: Self.author, date: Date(), text: text)
            if let range = anchorRange() {
                mark(range, name: "Comment") { $0.addAttribute(WordMark.comment, value: commentID, range: range) }
            } else {
                var attributes = typingBase
                attributes[WordMark.comment] = commentID
                edit(textView.selectedRange(), with: NSAttributedString(string: " ", attributes: attributes), name: "Comment")
            }
        }
        extras.showComments = true
        refreshDecorations()
    }

    func deleteComment(_ id: String) {
        guard let storage = textView?.textStorage, let range = WordMark.range(WordMark.comment, id, in: storage) else { return }
        mark(range, name: "Delete Comment") { storage in
            let matches = WordMark.spans(WordMark.comment, in: storage).filter { $0.value == id }
            for span in matches { storage.removeAttribute(WordMark.comment, range: span.range) }
        }
        objectWillChange.send()
    }

    func toggleResolved(_ id: String) {
        extras.comments[id]?.resolved.toggle()
        isDirty = true
        refreshDecorations()
    }

    func showComment(_ id: String) {
        if let range = WordMark.range(WordMark.comment, id, in: documentText) { go(to: range) }
    }

    // MARK: Change tracking

    func setRecordChanges(_ on: Bool) {
        extras.recordChanges = on
        if on { setShowChanges(true) }
        textView?.breakUndoCoalescing()
        isDirty = true
        report(on ? "Recording changes." : "Stopped recording changes.")
    }

    func setShowChanges(_ on: Bool) {
        extras.showChanges = on
        (textView?.layoutManager as? WordLayoutManager)?.hidesDeletions = !on
        refreshDecorations()
    }

    func trackedChanges() -> [WordMark.Span] {
        WordMark.spans(WordMark.change, in: documentText)
    }

    private func changesAtSelection() -> [WordMark.Span] {
        guard let textView else { return [] }
        let selection = textView.selectedRange()
        let all = trackedChanges()
        if selection.length > 0 {
            return all.filter { NSIntersectionRange($0.range, selection).length > 0 }
        }
        if let hit = all.first(where: { NSLocationInRange(selection.location, $0.range) }) { return [hit] }
        if let hit = all.first(where: { NSMaxRange($0.range) == selection.location }) { return [hit] }
        return []
    }

    func resolveChanges(accept: Bool, all: Bool, only: [WordMark.Span]? = nil) {
        let changes = only ?? (all ? trackedChanges() : changesAtSelection())
        guard !changes.isEmpty else {
            report(all ? "There are no tracked changes." : "Put the cursor in a tracked change first.", error: !all)
            return
        }
        let name = accept ? "Accept Changes" : "Reject Changes"
        grouped(name) {
            extras.bypassTracking = true
            defer { extras.bypassTracking = false }
            for span in changes.sorted(by: { $0.range.location > $1.range.location }) {
                let isInsert = span.value == WordMark.changeInsert
                if isInsert == accept {
                    mark(span.range, name: name) { $0.removeAttribute(WordMark.change, range: span.range) }
                } else {
                    edit(span.range, with: NSAttributedString(), name: name, select: false)
                }
            }
        }
        if let textView, let storage = textView.textStorage {
            let location = min(changes.map(\.range.location).min() ?? 0, storage.length)
            textView.setSelectedRange(NSRange(location: location, length: 0))
        }
        refreshDecorations()
    }

    func moveToChange(forward: Bool) {
        guard let textView else { return }
        let changes = trackedChanges()
        guard !changes.isEmpty else {
            report("There are no tracked changes.")
            return
        }
        let selection = textView.selectedRange()
        let target: WordMark.Span
        if forward {
            target = changes.first { $0.range.location > selection.location } ?? changes[0]
        } else {
            target = changes.last { $0.range.location < selection.location } ?? changes[changes.count - 1]
        }
        go(to: target.range)
    }

    func describe(_ span: WordMark.Span) -> String {
        let text = (documentText.string as NSString).substring(with: span.range).replacingOccurrences(of: "\n", with: " ")
        return (span.value == WordMark.changeInsert ? "Inserted: " : "Deleted: ") + text
    }

    /// Called before the editor changes text. Returns false when change recording took over.
    func willChange(_ view: NSTextView, range: NSRange, replacement: String?) -> Bool {
        guard let replacement, let storage = view.textStorage else { return true }
        if view.undoManager?.isUndoing == true || view.undoManager?.isRedoing == true { return true }
        extras.pendingTypingRange = nil
        extras.pendingInsertion = nil
        extras.pendingBody = false
        extras.pendingListRemoval = nil
        if extras.bypassTracking { return true }
        if range.length > 0, !extras.outlines.isEmpty, !extras.recordChanges, NSMaxRange(range) <= storage.length {
            let ns = storage.string as NSString
            let paragraph = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
            let start = paragraph.location == range.location ? range.location : NSMaxRange(paragraph)
            if start < NSMaxRange(range), WordMark.value(WordMark.list, at: start, in: storage) != nil {
                extras.pendingListRemoval = range.location
            }
        }

        var inside: [NSAttributedString.Key: String] = [:]
        for key in WordMark.extending {
            let before = WordMark.value(key, at: range.location - 1, in: storage)
            let after = WordMark.value(key, at: NSMaxRange(range), in: storage)
            if let before, before == after { inside[key] = before }
            if range.length > 0, let first = WordMark.value(key, at: range.location, in: storage),
               first == WordMark.value(key, at: NSMaxRange(range) - 1, in: storage), key == WordMark.noteBody || key == WordMark.heading {
                inside[key] = first
            }
            if key == WordMark.heading, inside[key] == nil {
                let ns = storage.string as NSString
                let startsParagraph = range.location == 0 || ns.character(at: range.location - 1) == 10
                let endsParagraph = NSMaxRange(range) >= ns.length || ns.character(at: NSMaxRange(range)) == 10
                if startsParagraph, let after {
                    inside[key] = after
                } else if endsParagraph, !startsParagraph, let before {
                    inside[key] = before
                } else if startsParagraph, endsParagraph, let typed = view.typingAttributes[WordMark.heading] as? String, before == nil {
                    inside[key] = typed
                }
            }
            if key == WordMark.noteBody, inside[key] == nil, let before, after != before, range.location > 0,
               (storage.string as NSString).character(at: range.location - 1) != 10 {
                inside[key] = before
            }
        }
        let characters = storage.string as NSString
        let atHeadingEnd = range.location > 0
            && WordMark.value(WordMark.heading, at: range.location - 1, in: storage) != nil
            && characters.character(at: range.location - 1) != 10
            && (NSMaxRange(range) >= characters.length || characters.character(at: NSMaxRange(range)) == 10)
        if replacement == "\n", atHeadingEnd, !extras.recordChanges || range.length == 0 {
            inside.removeValue(forKey: WordMark.anchor)
            extras.pendingBody = true
        }
        if replacement.contains("\n") { inside.removeValue(forKey: WordMark.heading) }

        let inserted = (replacement as NSString).length
        if !extras.recordChanges {
            let nearby = [range.location - 1, range.location, NSMaxRange(range)].filter { $0 >= 0 && $0 < storage.length }
            let touched = nearby.contains { index in
                let attributes = storage.attributes(at: index, effectiveRange: nil)
                return attributes[.link] != nil || WordMark.all.contains { attributes[$0] != nil }
            } || view.typingAttributes[.link] != nil || WordMark.all.contains { view.typingAttributes[$0] != nil }
            guard touched else { return true }
        }
        let recording = extras.recordChanges && !view.hasMarkedText()

        if recording, range.length > 0 {
            return trackReplacement(view, range: range, replacement: replacement, inside: inside)
        }

        let newRange = NSRange(location: range.location, length: inserted)
        if extras.recordChanges, inserted > 0 { extras.pendingInsertion = newRange }
        if inserted > 0 {
            extras.pendingTypingRange = newRange
            extras.pendingInside = inside
        }
        return true
    }

    private func trackReplacement(_ view: NSTextView, range: NSRange, replacement: String, inside: [NSAttributedString.Key: String]) -> Bool {
        guard let storage = view.textStorage else { return true }
        let original = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let kept = NSMutableAttributedString()
        original.enumerateAttribute(WordMark.change, in: NSRange(location: 0, length: original.length)) { value, sub, _ in
            if (value as? String) == WordMark.changeInsert { return }
            let piece = NSMutableAttributedString(attributedString: original.attributedSubstring(from: sub))
            piece.addAttribute(WordMark.change, value: WordMark.changeDelete, range: NSRange(location: 0, length: piece.length))
            kept.append(piece)
        }
        let caretBefore = view.selectedRange()
        let deletingBackward = replacement.isEmpty && caretBefore.length == 0 && NSMaxRange(range) == caretBefore.location
        let deletingForward = replacement.isEmpty && caretBefore.length == 0 && range.location == caretBefore.location

        // Step over text that is already marked deleted.
        if replacement.isEmpty, kept.length == range.length,
           WordMark.spans(WordMark.change, in: original).first.map({ $0.value == WordMark.changeDelete && $0.range.length == range.length }) == true,
           caretBefore.length == 0 {
            var next = range
            let ns = storage.string as NSString
            if deletingBackward {
                while next.location > 0, WordMark.value(WordMark.change, at: next.location - 1, in: storage) == WordMark.changeDelete {
                    next.location -= 1
                }
                guard next.location > 0 else { return false }
                let previous = ns.rangeOfComposedCharacterSequence(at: next.location - 1)
                return finishSkipping(view, range: previous, caret: NSMaxRange(previous))
            } else if deletingForward {
                var index = NSMaxRange(range)
                while index < storage.length, WordMark.value(WordMark.change, at: index, in: storage) == WordMark.changeDelete { index += 1 }
                guard index < storage.length else { return false }
                return finishSkipping(view, range: ns.rangeOfComposedCharacterSequence(at: index), caret: index)
            }
        }

        let result = NSMutableAttributedString(attributedString: kept)
        if !replacement.isEmpty {
            sanitizeTypingAttributes()
            var attributes = WordMark.strip(view.typingAttributes)
            if attributes[.font] == nil { attributes = WordMark.strip(storage.attributes(at: range.location, effectiveRange: nil)) }
            for (key, value) in inside { attributes[key] = value }
            attributes[WordMark.change] = WordMark.changeInsert
            let addition = extras.pendingPaste.flatMap { $0.string == replacement ? NSMutableAttributedString(attributedString: $0) : nil }
                ?? NSMutableAttributedString(string: replacement, attributes: attributes)
            addition.addAttribute(WordMark.change, value: WordMark.changeInsert, range: NSRange(location: 0, length: addition.length))
            result.append(addition)
        }
        let typing = WordMark.strip(view.typingAttributes)
        let wasBypassing = extras.bypassTracking
        extras.bypassTracking = true
        defer { extras.bypassTracking = wasBypassing }
        view.breakUndoCoalescing()
        guard view.shouldChangeText(in: range, replacementString: result.string) else { return false }
        storage.replaceCharacters(in: range, with: result)
        view.didChangeText()
        let caret: Int
        if deletingBackward { caret = range.location }
        else { caret = range.location + result.length }
        view.setSelectedRange(NSRange(location: caret, length: 0))
        view.typingAttributes = typing
        extras.bypassTracking = wasBypassing
        scheduleMaintenance()
        return false
    }

    private func finishSkipping(_ view: NSTextView, range: NSRange, caret: Int) -> Bool {
        view.setSelectedRange(NSRange(location: caret, length: 0))
        return trackReplacement(view, range: range, replacement: "", inside: [:])
    }

    func didChange() {
        guard let textView, let storage = textView.textStorage else { return }
        if let range = extras.pendingTypingRange {
            extras.pendingTypingRange = nil
            let inserted = extras.pendingInsertion
            extras.pendingInsertion = nil
            if NSMaxRange(range) <= storage.length, range.length > 0 {
                storage.beginEditing()
                for key in WordMark.all where key != WordMark.change {
                    if let value = extras.pendingInside[key] {
                        storage.addAttribute(key, value: value, range: range)
                    } else {
                        storage.removeAttribute(key, range: range)
                    }
                }
                let previousRef = WordMark.value(WordMark.noteRef, at: range.location - 1, in: storage)
                if previousRef != nil, extras.pendingPaste == nil {
                    storage.removeAttribute(.superscript, range: range)
                }
                if extras.pendingPaste == nil {
                    if storage.attribute(.link, at: range.location, effectiveRange: nil) != nil {
                        let before = range.location > 0 ? WordExtrasStore.linkString(storage.attribute(.link, at: range.location - 1, effectiveRange: nil)) : nil
                        let after = NSMaxRange(range) < storage.length ? WordExtrasStore.linkString(storage.attribute(.link, at: NSMaxRange(range), effectiveRange: nil)) : nil
                        if before == nil || before != after {
                            storage.removeAttribute(.link, range: range)
                            storage.removeAttribute(.toolTip, range: range)
                        }
                    }
                }
                if let inserted {
                    storage.addAttribute(WordMark.change, value: WordMark.changeInsert, range: inserted)
                } else if !extras.recordChanges {
                    storage.removeAttribute(WordMark.change, range: range)
                }
                storage.endEditing()
            }
            extras.pendingInside = [:]
            if extras.pendingBody, NSMaxRange(range) <= storage.length, range.length > 0 {
                extras.pendingBody = false
                let manager = NSFontManager.shared
                let base = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: 14)
                let body = manager.convert(manager.convert(base, toSize: 14), toNotHaveTrait: .boldFontMask)
                storage.beginEditing()
                storage.removeAttribute(WordMark.heading, range: range)
                storage.addAttribute(.font, value: body, range: range)
                storage.endEditing()
                var typing = textView.typingAttributes
                typing.removeValue(forKey: WordMark.heading)
                typing.removeValue(forKey: WordMark.anchor)
                typing[.font] = body
                textView.typingAttributes = typing
            }
            sanitizeTypingAttributes()
        }
        if let at = extras.pendingListRemoval {
            extras.pendingListRemoval = nil
            clearOrphanedListStyle(at: at)
        }
        refreshDecorations()
        scheduleMaintenance()
        scheduleListUpdate()
    }

    private func scheduleMaintenance() {
        let undo = textView?.undoManager
        if undo?.isUndoing == true || undo?.isRedoing == true { return }
        guard !extras.bypassTracking, !extras.maintenanceScheduled else { return }
        // Update notes inside the same undo group as the edit that changed them.
        if let textView, !textView.hasMarkedText(), (undo?.groupingLevel ?? 0) > 0, notesNeedUpdate() {
            renumberNotes()
            refreshDecorations()
            return
        }
        extras.maintenanceScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.extras.maintenanceScheduled = false
            self.renumberNotes()
            self.refreshDecorations()
        }
    }

    private func notesNeedUpdate() -> Bool {
        guard let storage = textView?.textStorage else { return false }
        let refs = WordMark.spans(WordMark.noteRef, in: storage).map(\.value)
        let bodies = WordMark.spans(WordMark.noteBody, in: storage).map(\.value)
        return Set(refs) != Set(bodies) || refs.count != Set(refs).count || (refs.isEmpty && !WordMark.spans(WordMark.noteRule, in: storage).isEmpty)
    }

    func refreshDecorations() {
        guard let textView, let storage = textView.textStorage else { return }
        if let layout = textView.layoutManager as? WordLayoutManager {
            layout.hidesDeletions = !extras.showChanges
            layout.setDecorations(WordDecorations.applied(to: storage, showChanges: extras.showChanges, comments: extras.comments, printing: false))
        }
        let count = WordMark.spans(WordMark.change, in: storage).count
        if extras.changeCount != count { extras.changeCount = count }
        textView.needsDisplay = true
        refreshFormatState()
    }

    // MARK: Drawings

    func beginDrawing(_ kind: WordDrawingKind) {
        finishBandEdit()
        commitDrawingEdit()
        let barShown = extras.drawBarVisible
        defer { if barShown, extras.placing != nil { extras.heldDrawBar = true } else { extras.heldDrawBar = nil } }
        extras.preview = nil
        selectedImageID = nil
        extras.selectedDrawingID = nil
        if extras.placing == kind {
            extras.placing = nil
            report(nil)
        } else {
            extras.placing = kind
            report("Drag on the page to draw a \(kind.title.lowercased()), or click to place one.")
        }
        extras.canvas?.sync()
    }

    private func styled(_ drawing: WordDrawing) -> WordDrawing {
        var drawing = drawing
        switch drawing.kind {
        case .textBox, .chart:
            break
        default:
            drawing.stroke = extras.defaultStroke
            drawing.lineWidth = drawing.kind.isShape ? extras.defaultLineWidth : max(extras.defaultLineWidth, 2)
            if drawing.kind.isShape { drawing.fill = extras.defaultFill }
        }
        return drawing
    }

    func makeDrawing(_ kind: WordDrawingKind, at point: CGPoint) -> WordDrawing {
        let size = kind.defaultSize
        var origin = point
        if let bounds = textView?.bounds, bounds.width > 0 {
            origin.x = max(0, min(origin.x, bounds.width - size.width - 8))
        }
        let drawing = styled(WordDrawing(kind: kind, frame: CGRect(origin: origin, size: size)))
        return drawing
    }

    func makeDrawing(_ kind: WordDrawingKind, from start: CGPoint, to end: CGPoint, path: [CGPoint], constrain: Bool) -> WordDrawing? {
        if kind == .freehand {
            return WordDrawing.freehand(path).map(styled)
        }
        var end = CGPoint(x: max(0, end.x), y: max(0, end.y))
        if kind.isLine {
            if constrain {
                if abs(end.x - start.x) > abs(end.y - start.y) { end.y = start.y } else { end.x = start.x }
            }
            var drawing = styled(WordDrawing(kind: kind, frame: .zero))
            drawing.setLine(from: start, to: end)
            return drawing
        }
        var width = abs(end.x - start.x), height = abs(end.y - start.y)
        if constrain {
            let side = max(width, height)
            width = side
            height = side
        }
        let origin = CGPoint(x: end.x < start.x ? start.x - width : start.x, y: end.y < start.y ? start.y - height : start.y)
        return styled(WordDrawing(kind: kind, frame: CGRect(origin: origin, size: CGSize(width: width, height: height))))
    }

    func recordDrawings(from before: [WordDrawing], name: String) {
        guard before != extras.drawings else { return }
        let after = extras.drawings
        textView?.undoManager?.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.restoreDrawings(before, redo: after, name: name) }
        }
        textView?.undoManager?.setActionName(name)
        isDirty = true
        objectWillChange.send()
        extras.canvas?.sync()
    }

    private func restoreDrawings(_ drawings: [WordDrawing], redo: [WordDrawing], name: String) {
        textView?.undoManager?.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.restoreDrawings(redo, redo: drawings, name: name) }
        }
        extras.editingDrawingID = nil
        extras.editOrigin = nil
        extras.drawings = drawings
        if extras.selectedDrawing == nil { extras.selectedDrawingID = nil }
        isDirty = true
        objectWillChange.send()
        extras.canvas?.sync()
    }

    func changeDrawings(_ name: String, _ change: (inout [WordDrawing]) -> Void) {
        let before = extras.drawings
        var next = before
        change(&next)
        extras.drawings = next
        recordDrawings(from: before, name: name)
    }

    func addDrawing(_ drawing: WordDrawing) {
        changeDrawings("Insert \(drawing.kind.title)") { $0.append(drawing) }
        selectedImageID = nil
        extras.selectedDrawingID = drawing.id
        fitCanvas()
        extras.canvas?.sync()
        report("\(drawing.kind.title) inserted.")
    }

    /// Keeps enough scroll room for objects placed below the text.
    func fitCanvas() {
        guard let textView else { return }
        let bottom = extras.drawings.map(\.frame.maxY).max() ?? 0
        let visible = textView.enclosingScrollView?.contentSize.height ?? 0
        let page = WordPageGeometry.minimumHeight(width: textView.bounds.width)
        let wanted = max(visible, page, bottom > 0 ? bottom + WordPageGeometry.bandHeight + 24 : 0)
        let chrome = extras.pageChrome
        let floorChanged = chrome.map { abs($0.minimumHeight - wanted) > 0.5 } ?? false
        chrome?.minimumHeight = wanted
        if floorChanged || abs(textView.minSize.height - wanted) > 0.5 || textView.frame.height < wanted - 0.5 {
            textView.minSize = NSSize(width: textView.minSize.width, height: wanted)
            textView.sizeToFit()
        }
    }

    func deleteSelectedDrawing() {
        guard let id = extras.selectedDrawingID else { return }
        commitDrawingEdit()
        extras.selectedDrawingID = nil
        changeDrawings("Delete Object") { $0.removeAll { $0.id == id } }
        fitCanvas()
    }

    func deselectDrawing() {
        commitDrawingEdit()
        guard extras.selectedDrawingID != nil else { return }
        extras.selectedDrawingID = nil
        if extras.placing == nil, extras.heldDrawBar != nil { extras.heldDrawBar = nil }
        extras.canvas?.sync()
    }

    func duplicateDrawing() {
        guard var drawing = extras.selectedDrawing else { return }
        drawing.id = UUID()
        drawing.frame.origin.x += 16
        drawing.frame.origin.y += 16
        addDrawing(drawing)
    }

    func arrangeDrawing(front: Bool) {
        guard let id = extras.selectedDrawingID else { return }
        changeDrawings(front ? "Bring to Front" : "Send to Back") { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            let item = list.remove(at: index)
            if front { list.append(item) } else { list.insert(item, at: 0) }
        }
    }

    func nudgeDrawing(dx: CGFloat, dy: CGFloat) {
        modifySelectedDrawing("Move Object") {
            $0.frame.origin.x = max(0, $0.frame.origin.x + dx)
            $0.frame.origin.y = max(0, $0.frame.origin.y + dy)
        }
    }

    func modifySelectedDrawing(_ name: String, _ change: (inout WordDrawing) -> Void) {
        guard let id = extras.selectedDrawingID else { return }
        changeDrawings(name) { list in
            if let index = list.firstIndex(where: { $0.id == id }) { change(&list[index]) }
        }
    }

    func setDrawingStroke(_ color: WordColor) {
        if color.alpha > 0 || extras.selectedDrawing == nil { extras.defaultStroke = color.alpha > 0 ? color : WordColor.black }
        modifySelectedDrawing("Line Color") {
            $0.stroke = color
            if $0.lineWidth == 0 { $0.lineWidth = 1 }
        }
    }

    func setDrawingFill(_ color: WordColor) {
        if extras.selectedDrawing == nil || extras.selectedDrawing?.kind.isShape == true { extras.defaultFill = color }
        modifySelectedDrawing("Fill Color") { $0.fill = color }
    }

    func setDrawingLineWidth(_ width: CGFloat) {
        extras.defaultLineWidth = width
        modifySelectedDrawing("Line Width") { $0.lineWidth = width }
    }

    func liveEditDrawingText(_ id: UUID, _ text: String) {
        guard let index = extras.drawings.firstIndex(where: { $0.id == id }) else { return }
        if extras.editOrigin == nil { extras.editOrigin = extras.drawings }
        extras.drawings[index].text = text
        isDirty = true
    }

    func commitDrawingEdit() {
        guard extras.editingDrawingID != nil || extras.editOrigin != nil else { return }
        extras.editingDrawingID = nil
        extras.canvas?.endEditing()
        if let origin = extras.editOrigin {
            extras.editOrigin = nil
            recordDrawings(from: origin, name: "Edit Text")
        }
        extras.canvas?.sync()
    }

    func saveChart(id: UUID?, data: WordChartData) {
        if let id {
            changeDrawings("Edit Chart") { list in
                if let index = list.firstIndex(where: { $0.id == id }) { list[index].chart = data }
            }
            return
        }
        let visible = textView?.visibleRect ?? .zero
        let offset = CGFloat(extras.drawings.count % 6) * 16
        let inset = textView?.textContainerInset ?? .zero
        var drawing = makeDrawing(.chart, at: CGPoint(x: inset.width + 40 + offset, y: max(visible.minY, inset.height) + 40 + offset))
        drawing.chart = data
        addDrawing(drawing)
    }

    // MARK: Output

    func makePagination() -> WordPagination {
        let pagination = WordPagination(text: documentText, drawings: extras.drawings, images: placedImages,
                                        comments: extras.comments, showChanges: extras.showChanges, editor: textView)
        pagination.bands = extras.bands
        pagination.title = documentTitle
        pagination.fileName = fileName
        extras.pageCount = max(1, pagination.pages.count)
        return pagination
    }

    func pdfDocumentData() -> Data {
        finishBandEdit()
        updateFields(silent: true)
        return makePagination().pdfData()
    }

    func togglePreview() {
        if extras.preview != nil {
            extras.preview = nil
            DispatchQueue.main.async { [weak self] in self?.focusEditor() }
            return
        }
        commitDrawingEdit()
        extras.placing = nil
        textView?.window?.makeFirstResponder(nil)
        extras.preview = pdfDocumentData()
    }

    func printPages() {
        commitDrawingEdit()
        guard let document = PDFDocument(data: extras.preview ?? pdfDocumentData()) else {
            report("Could not print this document.", error: true)
            return
        }
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        info.paperSize = WordPagination.pageSize
        info.orientation = .portrait
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        guard let operation = document.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: true) else {
            report("Could not print this document.", error: true)
            return
        }
        operation.jobTitle = documentTitle
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.run()
    }

    // MARK: Persistence

    func extrasRecord() -> WordExtrasStore.Record {
        var record = WordExtrasStore.Record()
        record.drawings = extras.drawings
        record.comments = liveComments
        record.spans = WordExtrasStore.spans(in: documentText)
        record.recordChanges = extras.recordChanges
        record.showChanges = extras.showChanges
        record.title = extras.title
        if !extras.bands.isEmpty { record.bands = extras.bands }
        let used = Set(WordMark.spans(WordMark.list, in: documentText).compactMap { WordListMark($0.value)?.id })
        let outlines = used.sorted().compactMap { extras.outlines[$0] }
        if !outlines.isEmpty { record.outlines = outlines }
        if !placedImages.isEmpty {
            record.images = placedImages.map { item in
                var copy = item
                if let rep = NSBitmapImageRep(data: item.imageData),
                   let png = rep.representation(using: .png, properties: [:]), png.count < item.imageData.count {
                    copy.imageData = png
                }
                return copy
            }
        }
        return record
    }

    func restoreExtras(_ record: WordExtrasStore.Record?, into text: NSAttributedString) -> NSAttributedString {
        extras.reset()
        extras.canvas?.endEditing()
        guard let record else {
            fitCanvas()
            return text
        }
        let restored = NSMutableAttributedString(attributedString: text)
        WordExtrasStore.restore(record.spans, into: restored)
        for span in WordMark.spans(WordMark.noteRef, in: restored) {
            restored.addAttribute(.superscript, value: 1, range: span.range)
        }
        extras.drawings = record.drawings
        extras.comments = Dictionary(record.comments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        extras.recordChanges = record.recordChanges
        extras.showChanges = record.showChanges
        extras.title = record.title
        extras.bands = record.bands ?? WordPageBands()
        extras.outlines = Dictionary((record.outlines ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        fitCanvas()
        return restored
    }
}
