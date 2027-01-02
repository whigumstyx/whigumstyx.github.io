import AppKit
import PDFKit

/// Colors used to show fields, comments, and tracked changes.
enum WordDecorations {
    static let insert = NSColor(srgbRed: 0.80, green: 0.10, blue: 0.10, alpha: 1)
    static let delete = NSColor(srgbRed: 0.80, green: 0.10, blue: 0.10, alpha: 1)
    static let field = NSColor(white: 0.85, alpha: 1)
    static let comment = NSColor(srgbRed: 1.0, green: 0.88, blue: 0.35, alpha: 1)
    static let resolved = NSColor(white: 0.82, alpha: 1)
    static let bookmark = NSColor(srgbRed: 0.75, green: 0.82, blue: 1.0, alpha: 0.6)

    static let keys: [NSAttributedString.Key] = [.foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle]

    static func applied(to storage: NSAttributedString, showChanges: Bool, comments: [String: WordComment], printing: Bool)
        -> [(NSRange, [NSAttributedString.Key: Any])] {
        var result: [(NSRange, [NSAttributedString.Key: Any])] = []
        if !printing {
            for span in WordMark.spans(WordMark.field, in: storage) {
                result.append((span.range, [.backgroundColor: field]))
            }
            for span in WordMark.spans(WordMark.bookmark, in: storage) {
                result.append((span.range, [.backgroundColor: bookmark]))
            }
        }
        for span in WordMark.spans(WordMark.comment, in: storage) {
            guard let comment = comments[span.value] else { continue }
            if printing && comment.resolved { continue }
            result.append((span.range, [.backgroundColor: comment.resolved ? resolved : self.comment]))
        }
        if showChanges {
            for span in WordMark.spans(WordMark.change, in: storage) {
                if span.value == WordMark.changeInsert {
                    result.append((span.range, [.foregroundColor: insert, .underlineStyle: NSUnderlineStyle.single.rawValue]))
                } else {
                    result.append((span.range, [.foregroundColor: delete, .strikethroughStyle: NSUnderlineStyle.single.rawValue]))
                }
            }
        }
        return result
    }
}

/// Hides deleted text while tracked changes are hidden.
final class WordLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var hidesDeletions = false {
        didSet {
            guard hidesDeletions != oldValue else { return }
            relayout()
        }
    }

    /// Body height of one on-screen page. Zero leaves layout continuous.
    var pageContentHeight: CGFloat = 0
    /// Content top of one page to the content top of the next, including the gap and bands.
    var pageStride: CGFloat = 0

    override init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    func relayout() {
        guard let storage = textStorage, storage.length > 0 else { return }
        let full = NSRange(location: 0, length: storage.length)
        invalidateGlyphs(forCharacterRange: full, changeInLength: 0, actualCharacterRange: nil)
        invalidateLayout(forCharacterRange: full, actualCharacterRange: nil)
    }

    private var decorations: [(NSRange, [NSAttributedString.Key: Any])] = []

    func setDecorations(_ next: [(NSRange, [NSAttributedString.Key: Any])]) {
        guard let storage = textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        if full.length > 0, !(decorations.isEmpty && next.isEmpty) {
            for key in [NSAttributedString.Key.foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle] {
                removeTemporaryAttribute(key, forCharacterRange: full)
            }
            for (range, attributes) in next where NSMaxRange(range) <= full.length {
                addTemporaryAttributes(attributes, forCharacterRange: range)
            }
        }
        decorations = next
    }

    private func isHidden(_ index: Int) -> Bool {
        guard hidesDeletions, let storage = textStorage, index >= 0, index < storage.length else { return false }
        return (storage.attribute(WordMark.change, at: index, effectiveRange: nil) as? String) == WordMark.changeDelete
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard hidesDeletions else { return 0 }
        var hidden = false
        for i in 0..<glyphRange.length where isHidden(charIndexes[i]) {
            hidden = true
            break
        }
        guard hidden else { return 0 }
        var modified = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        for i in 0..<glyphRange.length where isHidden(charIndexes[i]) {
            modified[i] = .null
        }
        modified.withUnsafeBufferPointer { buffer in
            layoutManager.setGlyphs(glyphs, properties: buffer.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        if isHidden(charIndex) { return .zeroAdvancement }
        return action
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard pageContentHeight > 1, pageStride > pageContentHeight else { return false }
        var rect = lineFragmentRect.pointee
        let originalY = rect.minY
        let followsBreak = startsAfterPageBreak(glyphRange)
        var page = pageIndex(for: rect.minY)
        var top = CGFloat(page) * pageStride
        var bottom = top + pageContentHeight

        if followsBreak, rect.minY < top + pageStride - 0.5 {
            page += 1
            top = CGFloat(page) * pageStride
            bottom = top + pageContentHeight
            rect.origin.y = top
        } else if rect.minY >= bottom - 0.5 {
            page += 1
            top = CGFloat(page) * pageStride
            bottom = top + pageContentHeight
            rect.origin.y = top
        }

        if rect.maxY > bottom + 0.5 {
            let tallerThanPage = rect.height > pageContentHeight + 0.5
            let atPageTop = rect.minY <= top + 0.5
            if !(tallerThanPage && atPageTop) {
                page += 1
                top = CGFloat(page) * pageStride
                rect.origin.y = top
            }
        }

        guard abs(rect.minY - originalY) > 0.4 else { return false }
        let dy = rect.minY - originalY
        lineFragmentRect.pointee = rect
        var used = lineFragmentUsedRect.pointee
        used.origin.y += dy
        lineFragmentUsedRect.pointee = used
        return true
    }

    private func pageIndex(for y: CGFloat) -> Int {
        guard pageStride > 1 else { return 0 }
        return max(0, Int(floor(max(0, y) / pageStride)))
    }

    private func startsAfterPageBreak(_ glyphRange: NSRange) -> Bool {
        guard glyphRange.location > 0, let storage = textStorage else { return false }
        let start = characterIndexForGlyph(at: glyphRange.location)
        guard start > 0, start <= storage.length else { return false }
        return (storage.string as NSString).character(at: start - 1) == 12
    }
}

/// The paginated form of a Word document used for Print, Print Preview, and PDF export.
final class WordPagination {
    static let pageSize = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 54
    static var content: CGRect {
        CGRect(x: margin, y: margin, width: pageSize.width - margin * 2, height: pageSize.height - margin * 2)
    }

    struct Page {
        var layout: NSLayoutManager
        var glyphs: NSRange
        var footnotes: NSAttributedString?
        var images: [(NSImage, CGRect)] = []
        var drawings: [(WordDrawing, CGRect)] = []
    }

    /// Maps a position in the print text back to the editor text.
    private struct Segment {
        var source: Int
        var target: Int
        var length: Int
    }

    private(set) var pages: [Page] = []
    private var storages: [NSTextStorage] = []
    private var pageStarts: [Int] = []

    static let pageBreak = "\u{0C}"
    var bands = WordPageBands()
    var title = ""
    var fileName = ""

    init(text: NSAttributedString,
         drawings: [WordDrawing],
         images: [PlacedImageItem],
         comments: [String: WordComment],
         showChanges: Bool,
         editor: NSTextView?) {
        let body = prepare(text, comments: comments, showChanges: showChanges)
        paginate(body.text, segments: body.segments, footnotes: body.footnotes)
        placeObjects(drawings: drawings, images: images, editor: editor)
    }

    func pageNumber(for index: Int) -> Int {
        var number = 1
        for (i, start) in pageStarts.enumerated() where start <= index { number = i + 1 }
        return number
    }

    private func prepare(_ original: NSAttributedString, comments: [String: WordComment], showChanges: Bool)
        -> (text: NSMutableAttributedString, segments: [Segment], footnotes: [String: NSAttributedString]) {
        let source = NSMutableAttributedString(attributedString: original)
        let full = NSRange(location: 0, length: source.length)
        if full.length > 0 {
            var fixes: [(NSRange, [NSAttributedString.Key: Any])] = []
            source.enumerateAttributes(in: full) { attributes, range, _ in
                var fix: [NSAttributedString.Key: Any] = [:]
                if attributes[.font] == nil { fix[.font] = NSFont.systemFont(ofSize: 14) }
                let color = attributes[.foregroundColor] as? NSColor
                if color == nil || color == NSColor.textColor || color == NSColor.labelColor || color == NSColor.controlTextColor {
                    fix[.foregroundColor] = NSColor.black
                }
                if attributes[.link] != nil {
                    fix[.foregroundColor] = NSColor.blue
                    fix[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                if !fix.isEmpty { fixes.append((range, fix)) }
            }
            for (range, fix) in fixes { source.addAttributes(fix, range: range) }
        }
        for (range, attributes) in WordDecorations.applied(to: source, showChanges: showChanges, comments: comments, printing: true) {
            source.addAttributes(attributes, range: range)
        }

        var footnotes: [String: NSAttributedString] = [:]
        var removed: [NSRange] = []
        let refs = Set(WordMark.spans(WordMark.noteRef, in: source).map(\.value))
        for span in WordMark.spans(WordMark.noteBody, in: source) where !WordNoteKind.isEndnote(span.value) && refs.contains(span.value) {
            let note = NSMutableAttributedString(attributedString: source.attributedSubstring(from: span.range))
            if note.length > 0, !note.string.hasSuffix("\n") {
                note.append(NSAttributedString(string: "\n", attributes: WordMark.strip(note.attributes(at: note.length - 1, effectiveRange: nil))))
            }
            footnotes[span.value] = note
            removed.append(span.range)
        }
        for span in WordMark.spans(WordMark.noteRule, in: source) where span.value == "f" {
            removed.append(span.range)
        }
        if !showChanges {
            for span in WordMark.spans(WordMark.change, in: source) where span.value == WordMark.changeDelete {
                removed.append(span.range)
            }
        }

        let body = NSMutableAttributedString()
        var segments: [Segment] = []
        var cursor = 0
        for range in removed.sorted(by: { $0.location < $1.location }) {
            if range.location > cursor {
                let keep = NSRange(location: cursor, length: range.location - cursor)
                segments.append(Segment(source: keep.location, target: body.length, length: keep.length))
                body.append(source.attributedSubstring(from: keep))
            }
            cursor = max(cursor, NSMaxRange(range))
        }
        if cursor < source.length {
            let keep = NSRange(location: cursor, length: source.length - cursor)
            segments.append(Segment(source: keep.location, target: body.length, length: keep.length))
            body.append(source.attributedSubstring(from: keep))
        }

        let listed = WordMark.spans(WordMark.comment, in: original).compactMap { comments[$0.value] }.filter { !$0.resolved }
        if !listed.isEmpty {
            let heading: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 12), .foregroundColor: NSColor.black]
            let normal: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.black]
            body.append(NSAttributedString(string: "\n\nComments\n", attributes: heading))
            for (index, comment) in listed.enumerated() {
                body.append(NSAttributedString(string: "\(index + 1). \(comment.author): \(comment.text)\n", attributes: normal))
            }
        }
        return (body, segments, footnotes)
    }

    private func sourceIndex(_ target: Int, _ segments: [Segment]) -> Int {
        var found = 0
        for segment in segments {
            if target < segment.target { break }
            found = segment.source + min(target - segment.target, segment.length)
            if target < segment.target + segment.length { return found }
        }
        return found
    }

    private func paginate(_ body: NSAttributedString, segments: [Segment], footnotes: [String: NSAttributedString]) {
        let ns = body.string as NSString
        var sections: [NSRange] = []
        var start = 0
        while true {
            let search = NSRange(location: start, length: ns.length - start)
            let found = ns.range(of: Self.pageBreak, options: .literal, range: search)
            if found.location == NSNotFound {
                sections.append(search)
                break
            }
            sections.append(NSRange(location: start, length: found.location - start))
            start = found.location + 1
        }

        let area = Self.content
        for section in sections {
            let storage = NSTextStorage(attributedString: body.attributedSubstring(from: section))
            let layout = NSLayoutManager()
            layout.backgroundLayoutEnabled = false
            storage.addLayoutManager(layout)
            storages.append(storage)
            var consumed = 0
            repeat {
                let container = NSTextContainer(size: area.size)
                container.lineFragmentPadding = 0
                layout.addTextContainer(container)
                var glyphs = layout.glyphRange(for: container)
                var chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                var notes: NSAttributedString?

                if !footnotes.isEmpty, chars.length > 0 {
                    for _ in 0..<3 {
                        let pageText = storage.attributedSubstring(from: chars)
                        let ids = WordMark.spans(WordMark.noteRef, in: pageText).map(\.value).filter { footnotes[$0] != nil }
                        guard !ids.isEmpty else { notes = nil; break }
                        let combined = NSMutableAttributedString()
                        for id in ids {
                            if let note = footnotes[id] { combined.append(note) }
                        }
                        notes = combined
                        let height = min(area.height * 0.6, Self.height(of: combined, width: area.width))
                        let wanted = area.height - height - 16
                        if abs(container.size.height - wanted) < 1 { break }
                        container.size = CGSize(width: area.width, height: max(80, wanted))
                        glyphs = layout.glyphRange(for: container)
                        chars = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
                    }
                }

                pageStarts.append(pages.isEmpty ? 0 : sourceIndex(section.location + chars.location, segments))
                pages.append(Page(layout: layout, glyphs: glyphs, footnotes: notes))
                let end = NSMaxRange(chars)
                if end <= consumed || pages.count > 2000 { break }
                consumed = end
            } while consumed < storage.length
        }
    }

    static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                               options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
    }

    private func placeObjects(drawings: [WordDrawing], images: [PlacedImageItem], editor: NSTextView?) {
        guard !(drawings.isEmpty && images.isEmpty), !pages.isEmpty else { return }
        let area = Self.content
        let inset = editor?.textContainerOrigin ?? CGPoint(x: 18, y: 16)
        let editorWidth = max(100, (editor?.bounds.width ?? area.width) - inset.x * 2)
        let scale = min(1, area.width / editorWidth)

        func place(_ rect: CGRect) -> (Int, CGRect) {
            var index = 0
            var offset: CGFloat = 0
            if let editor {
                let geometry = WordPageGeometry(bounds: editor.bounds, pageCount: 1)
                let screenPage = geometry.pageIndex(containingViewY: rect.minY)
                let content = geometry.content(on: screenPage)
                let localY = max(0, rect.minY - content.minY)
                let scaleY = geometry.contentHeight > 1 ? area.height / geometry.contentHeight : scale
                index = screenPage
                offset = localY * scaleY
                if offset > area.height, rect.height <= geometry.contentHeight {
                    index += Int(offset / area.height)
                    offset = offset.truncatingRemainder(dividingBy: area.height)
                }
            } else {
                let y = max(0, rect.minY - inset.y)
                let scaled = y * scale
                index = Int(scaled / area.height)
                offset = scaled.truncatingRemainder(dividingBy: area.height)
            }
            var placed = CGRect(x: area.minX + max(0, rect.minX - inset.x) * scale, y: area.minY + offset,
                                width: rect.width * scale, height: rect.height * scale)
            if placed.maxX > Self.pageSize.width - 12 { placed.origin.x = max(12, Self.pageSize.width - 12 - placed.width) }
            if placed.maxY > Self.pageSize.height - 12 { placed.origin.y = max(12, Self.pageSize.height - 12 - placed.height) }
            return (max(0, min(index, 2000)), placed)
        }

        func ensure(_ index: Int) {
            while pages.count <= index, let last = pages.last {
                pages.append(Page(layout: last.layout, glyphs: NSRange(location: 0, length: 0), footnotes: nil))
                pageStarts.append(Int.max)
            }
        }

        for image in images {
            guard let rendered = image.renderedImage() else { continue }
            let (index, rect) = place(image.frame)
            ensure(index)
            pages[index].images.append((rendered, rect))
        }
        for drawing in drawings {
            let (index, rect) = place(drawing.frame)
            ensure(index)
            var scaled = drawing
            scaled.textSize *= scale
            pages[index].drawings.append((scaled, rect))
        }
    }

    func pdfData() -> Data {
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: Self.pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { return Data() }
        let area = Self.content
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            let header = WordPageBands.decode(bands.header)
            let footer = WordPageBands.decode(bands.footer)
            for (number, page) in pages.enumerated() {
                context.beginPDFPage(nil)
                context.saveGState()
                context.translateBy(x: 0, y: Self.pageSize.height)
                context.scaleBy(x: 1, y: -1)
                let previous = NSGraphicsContext.current
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                NSColor.white.setFill()
                CGRect(origin: .zero, size: Self.pageSize).fill()
                for (band, top) in [(header, CGFloat(16)), (footer, area.maxY + 12)] where band.length > 0 {
                    let text = WordPageBands.filled(band, page: number + 1, pages: pages.count, title: title, file: fileName)
                    text.draw(with: CGRect(x: area.minX, y: top, width: area.width, height: 32),
                              options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
                }
                if page.glyphs.length > 0 {
                    page.layout.drawBackground(forGlyphRange: page.glyphs, at: area.origin)
                    page.layout.drawGlyphs(forGlyphRange: page.glyphs, at: area.origin)
                }
                if let notes = page.footnotes {
                    let height = min(area.height * 0.6, Self.height(of: notes, width: area.width))
                    let top = area.maxY - height
                    let rule = NSBezierPath()
                    rule.lineWidth = 0.7
                    rule.move(to: CGPoint(x: area.minX, y: top - 6))
                    rule.line(to: CGPoint(x: area.minX + 140, y: top - 6))
                    NSColor.black.setStroke()
                    rule.stroke()
                    notes.draw(with: CGRect(x: area.minX, y: top, width: area.width, height: height),
                               options: [.usesLineFragmentOrigin, .usesFontLeading])
                }
                for (image, rect) in page.images {
                    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                }
                for (drawing, rect) in page.drawings {
                    WordDrawingRenderer.draw(drawing, in: rect)
                }
                NSGraphicsContext.current = previous
                context.restoreGState()
                addLinks(page, context: context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return data as Data
    }

    private func addLinks(_ page: Page, context: CGContext) {
        guard page.glyphs.length > 0, let storage = page.layout.textStorage,
              let container = page.layout.textContainer(forGlyphAt: page.glyphs.location, effectiveRange: nil) else { return }
        let chars = page.layout.characterRange(forGlyphRange: page.glyphs, actualGlyphRange: nil)
        let area = Self.content
        storage.enumerateAttribute(.link, in: chars) { value, range, _ in
            guard let string = WordExtrasStore.linkString(value), let url = URL(string: string) else { return }
            let glyphs = page.layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            page.layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let top = area.minY + rect.minY
                let pdfRect = CGRect(x: area.minX + rect.minX, y: Self.pageSize.height - top - rect.height, width: rect.width, height: rect.height)
                context.setURL(url as CFURL, for: pdfRect)
            }
        }
    }
}
