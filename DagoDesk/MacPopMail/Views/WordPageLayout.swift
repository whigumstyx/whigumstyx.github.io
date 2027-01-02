import AppKit
import SwiftUI

/// Header and footer text of a DagoDocs document.
struct WordPageBands: Codable, Equatable {
    var header: Data?
    var footer: Data?

    var isEmpty: Bool { header == nil && footer == nil }

    static let tokens: [(title: String, token: String)] = [
        ("Page Number", "{page}"), ("Page Count", "{pages}"), ("Date", "{date}"), ("Title", "{title}"), ("File Name", "{file}")
    ]

    static func encode(_ text: NSAttributedString) -> Data? {
        guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:])
    }

    static func decode(_ data: Data?) -> NSAttributedString {
        guard let data, let text = NSAttributedString(rtf: data, documentAttributes: nil) else { return NSAttributedString() }
        return text
    }

    static func plain(_ text: String, alignment: NSTextAlignment = .left) -> Data? {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        return encode(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black, .paragraphStyle: style
        ]))
    }

    static func filled(_ text: NSAttributedString, page: Int, pages: Int, title: String, file: String) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        let values = [
            ("{pages}", String(pages)), ("{page}", String(page)),
            ("{date}", DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none)),
            ("{title}", title), ("{file}", file)
        ]
        for (token, value) in values {
            var search = (result.string as NSString).range(of: token)
            while search.location != NSNotFound {
                result.replaceCharacters(in: search, with: value)
                let next = search.location + (value as NSString).length
                let ns = result.string as NSString
                guard next <= ns.length else { break }
                search = ns.range(of: token, options: .literal, range: NSRange(location: next, length: ns.length - next))
            }
        }
        return result
    }
}

/// Where each page and its margins sit in the editor.
struct WordPageGeometry {
    static let gap: CGFloat = 14
    static let maxWidth: CGFloat = 760
    static let bandHeight: CGFloat = 64
    static let paperRatio: CGFloat = 11 / 8.5
    static let maxPaperHeight: CGFloat = 980

    /// First page. Later pages use the same size, stacked below.
    var page: CGRect
    var marginX: CGFloat
    var pageCount: Int
    var marginY: CGFloat { Self.bandHeight }

    init(bounds: CGRect, pageCount: Int = 1) {
        let width = max(120, min(Self.maxWidth, bounds.width - Self.gap * 2))
        let x = max(0, (bounds.width - width) / 2)
        page = CGRect(x: x, y: Self.gap, width: width, height: Self.paperHeight(pageWidth: width))
        marginX = min(60, max(16, width * 0.09))
        self.pageCount = max(1, pageCount)
    }

    var inset: NSSize { NSSize(width: page.minX + marginX, height: page.minY + marginY) }

    var content: CGRect { content(on: 0) }

    var contentHeight: CGFloat { max(20, page.height - marginY * 2) }

    /// Distance from one page's content top to the next, in text-container coordinates.
    var pageStride: CGFloat { contentHeight + marginY * 2 + Self.gap }

    var headerArea: CGRect { headerArea(on: 0) }
    var footerArea: CGRect { footerArea(on: 0) }

    func pageFrame(_ index: Int) -> CGRect {
        var frame = page
        frame.origin.y = page.minY + CGFloat(max(0, index)) * (page.height + Self.gap)
        return frame
    }

    func content(on index: Int) -> CGRect {
        let frame = pageFrame(index)
        return CGRect(x: frame.minX + marginX, y: frame.minY + marginY, width: max(40, frame.width - marginX * 2), height: contentHeight)
    }

    func headerArea(on index: Int) -> CGRect {
        let frame = pageFrame(index)
        return CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: marginY)
    }

    func footerArea(on index: Int) -> CGRect {
        let frame = pageFrame(index)
        return CGRect(x: frame.minX, y: frame.maxY - marginY, width: frame.width, height: marginY)
    }

    func band(_ footer: Bool, page index: Int = 0) -> CGRect {
        let area = footer ? footerArea(on: index) : headerArea(on: index)
        let body = content(on: index)
        return CGRect(x: body.minX, y: area.minY + 14, width: body.width, height: marginY - 26)
    }

    /// Page whose paper, including the gap after it, contains this view y.
    func pageIndex(containingViewY y: CGFloat) -> Int {
        let stride = page.height + Self.gap
        guard stride > 1 else { return 0 }
        return max(0, Int(floor((y - page.minY) / stride)))
    }

    func pageIndex(containingContainerY y: CGFloat) -> Int {
        guard pageStride > 1 else { return 0 }
        return max(0, Int(floor(max(0, y) / pageStride)))
    }

    static func paperHeight(pageWidth: CGFloat) -> CGFloat {
        min(pageWidth * paperRatio, maxPaperHeight)
    }

    static func pageWidth(forViewWidth width: CGFloat) -> CGFloat {
        max(120, min(maxWidth, width - gap * 2))
    }

    static func documentHeight(pageCount: Int, viewWidth: CGFloat) -> CGFloat {
        let count = max(1, pageCount)
        let paper = paperHeight(pageWidth: pageWidth(forViewWidth: viewWidth))
        return gap + CGFloat(count) * paper + CGFloat(count - 1) * gap + gap
    }

    static func minimumHeight(width: CGFloat) -> CGFloat {
        documentHeight(pageCount: 1, viewWidth: width)
    }
}

/// Draws the page, its margins, and the header and footer, and edits those areas in place.
@MainActor
final class WordPageChrome: NSObject, NSTextViewDelegate {
    weak var session: WordProcessorSession?
    weak var body: NSTextView?
    private(set) var editor: NSTextView?
    private var editorScroll: NSScrollView?
    private var editorBar: NSView?
    private(set) var editingFooter = false
    private var origin = WordPageBands()
    /// The band as the editor encodes it before any change.
    private var unchanged: Data?
    var minimumHeight: CGFloat = 0
    var pageCount = 1
    var editingPage = 0
    private let undo = UndoManager()
    private var hover: Bool?
    private var hoverPage = 0

    var geometry: WordPageGeometry { WordPageGeometry(bounds: body?.bounds ?? .zero, pageCount: pageCount) }

    func layout() {
        guard let body else { return }
        let inset = geometry.inset
        if abs(body.textContainerInset.width - inset.width) > 0.5 || abs(body.textContainerInset.height - inset.height) > 0.5 {
            body.textContainerInset = inset
        }
        placeEditor()
    }

    func draw(in dirty: NSRect) {
        guard body != nil, let session else { return }
        let g = geometry
        NSColor(white: 0.88, alpha: 1).setFill()
        dirty.fill()
        let bands = session.extras.bands
        let pages = max(1, g.pageCount)
        for index in 0..<pages {
            let frame = g.pageFrame(index)
            guard frame.insetBy(dx: -10, dy: -10).intersects(dirty) else { continue }
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
            NSColor.white.setFill()
            frame.fill()
            NSGraphicsContext.restoreGraphicsState()
            drawCorners(g.content(on: index))
            for footer in [false, true] {
                let rect = g.band(footer, page: index)
                guard rect.insetBy(dx: -10, dy: -20).intersects(dirty) else { continue }
                if editor != nil, editingFooter == footer, editingPage == index {
                    let outline = NSBezierPath(rect: rect.insetBy(dx: -4, dy: -3))
                    outline.setLineDash([4, 3], count: 2, phase: 0)
                    NSColor.controlAccentColor.setStroke()
                    outline.lineWidth = 1
                    outline.stroke()
                    continue
                }
                let data = footer ? bands.footer : bands.header
                if data != nil {
                    let text = WordPageBands.filled(WordPageBands.decode(data), page: index + 1, pages: pages,
                                                    title: session.documentTitle, file: session.fileName)
                    text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
                } else if hover == footer, hoverPage == index {
                    let hint = NSAttributedString(string: footer ? "Double-click to add a footer" : "Double-click to add a header",
                                                  attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(white: 0.6, alpha: 1)])
                    hint.draw(at: CGPoint(x: rect.minX, y: rect.midY - 7))
                }
            }
        }
    }

    private func drawCorners(_ r: CGRect) {
        let path = NSBezierPath()
        let l: CGFloat = 12
        for (x, y, dx, dy) in [(r.minX, r.minY, -1.0, -1.0), (r.maxX, r.minY, 1.0, -1.0), (r.minX, r.maxY, -1.0, 1.0), (r.maxX, r.maxY, 1.0, 1.0)] {
            path.move(to: CGPoint(x: x + CGFloat(dx) * l, y: y))
            path.line(to: CGPoint(x: x, y: y))
            path.line(to: CGPoint(x: x, y: y + CGFloat(dy) * l))
        }
        NSColor(white: 0.72, alpha: 1).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }

    /// Header or footer hit, with the page that was clicked.
    func bandHit(at point: CGPoint) -> (footer: Bool, page: Int)? {
        let g = geometry
        for index in 0..<max(1, g.pageCount) {
            if g.headerArea(on: index).contains(point) { return (false, index) }
            if g.footerArea(on: index).contains(point) { return (true, index) }
        }
        return nil
    }

    /// True for the footer area, false for the header area.
    func area(at point: CGPoint) -> Bool? {
        bandHit(at: point)?.footer
    }

    func updateHover(_ point: CGPoint?) {
        let hit = point.flatMap(bandHit(at:))
        let next = hit?.footer
        let nextPage = hit?.page ?? 0
        guard next != hover || nextPage != hoverPage else { return }
        hover = next
        hoverPage = nextPage
        body?.needsDisplay = true
    }

    func beginEditing(footer: Bool) {
        guard let body, let session else { return }
        if editor != nil {
            if editingFooter == footer { return }
            endEditing()
        }
        session.commitDrawingEdit()
        session.deselectDrawing()
        editingFooter = footer
        origin = session.extras.bands
        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        scroll.borderType = .noBorder
        guard let text = scroll.documentView as? NSTextView else { return }
        text.appearance = NSAppearance(named: .aqua)
        text.isRichText = true
        text.allowsUndo = true
        text.backgroundColor = .white
        text.insertionPointColor = .black
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        let style = NSMutableParagraphStyle()
        style.alignment = footer ? .center : .left
        let defaults: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black, .paragraphStyle: style]
        let saved = WordPageBands.decode(footer ? origin.footer : origin.header)
        text.textStorage?.setAttributedString(saved)
        unchanged = WordPageBands.encode(text.attributedString())
        text.typingAttributes = saved.length > 0 ? saved.attributes(at: saved.length - 1, effectiveRange: nil) : defaults
        text.setAccessibilityLabel(footer ? "Footer" : "Header")
        text.delegate = self
        body.addSubview(scroll)
        editorScroll = scroll
        editor = text

        let bar = NSHostingView(rootView: WordBandBar(footer: footer, chrome: self))
        body.addSubview(bar)
        editorBar = bar
        placeEditor()
        body.window?.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: saved.length, length: 0))
        body.scrollToVisible(footer ? geometry.footerArea(on: editingPage) : geometry.headerArea(on: editingPage))
        body.needsDisplay = true
        session.extras.editingBand = footer ? "footer" : "header"
        session.refreshFormatState()
    }

    private func placeEditor() {
        guard let editorScroll else { return }
        let g = geometry
        let page = min(max(0, editingPage), max(0, g.pageCount - 1))
        let rect = g.band(editingFooter, page: page)
        editorScroll.frame = rect
        if let editorBar {
            let size = editorBar.fittingSize
            let body = g.content(on: page)
            let frame = g.pageFrame(page)
            let y = editingFooter ? body.maxY - size.height - 4 : body.minY + 4
            editorBar.frame = CGRect(x: max(frame.minX + 4, body.maxX - size.width), y: y, width: size.width, height: size.height)
        }
    }

    func insertToken(_ token: String) {
        guard let editor else { return }
        editor.window?.makeFirstResponder(editor)
        editor.insertText(token, replacementRange: editor.selectedRange())
    }

    func clearBand() {
        guard let editor else { return }
        editor.string = ""
        store()
        endEditing()
    }

    func store() {
        guard let editor, let session else { return }
        var data = WordPageBands.encode(editor.attributedString())
        if data == unchanged { data = editingFooter ? origin.footer : origin.header }
        var bands = session.extras.bands
        if editingFooter { bands.footer = data } else { bands.header = data }
        if bands != session.extras.bands {
            session.extras.bands = bands
            session.isDirty = true
        }
    }

    func endEditing(refocus: Bool = true) {
        guard let editor, let editorScroll else { return }
        store()
        editor.delegate = nil
        undo.removeAllActions()
        self.editor = nil
        self.editorScroll = nil
        let wasFocused = editor.window?.firstResponder === editor
        editorScroll.removeFromSuperview()
        editorBar?.removeFromSuperview()
        editorBar = nil
        guard let session else { return }
        session.extras.editingBand = nil
        if origin != session.extras.bands {
            session.recordBands(from: origin, name: editingFooter ? "Edit Footer" : "Edit Header")
        }
        body?.needsDisplay = true
        if refocus || wasFocused, let body { body.window?.makeFirstResponder(body) }
        session.refreshFormatState()
    }

    func discard() {
        guard let editor else { return }
        editor.delegate = nil
        undo.removeAllActions()
        editorScroll?.removeFromSuperview()
        editorBar?.removeFromSuperview()
        self.editor = nil
        editorScroll = nil
        editorBar = nil
        session?.extras.editingBand = nil
    }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    func textDidChange(_ notification: Notification) {
        store()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        session?.refreshFormatState()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        endEditing()
        return true
    }
}

private struct WordBandBar: View {
    var footer: Bool
    weak var chrome: WordPageChrome?

    var body: some View {
        HStack(spacing: 6) {
            Text(footer ? "Footer" : "Header")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Menu("Insert") {
                ForEach(WordPageBands.tokens, id: \.token) { item in
                    Button(item.title) { chrome?.insertToken(item.token) }
                }
            }
            .fixedSize()
            Button("Remove") { chrome?.clearBand() }
            Button("Done") { chrome?.endEditing() }
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.95)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.6)))
        .environment(\.colorScheme, .light)
        .fixedSize()
    }
}

extension WordProcessorSession {
    var pageChrome: WordPageChrome? { extras.pageChrome }

    /// The text the formatting toolbar acts on: the open header or footer, or the document.
    var formatView: NSTextView? { extras.pageChrome?.editor ?? textView }

    func editBand(footer: Bool) {
        extras.preview = nil
        extras.pageChrome?.beginEditing(footer: footer)
    }

    func finishBandEdit() {
        extras.pageChrome?.endEditing(refocus: false)
    }

    func recordBands(from before: WordPageBands, name: String) {
        let after = extras.bands
        guard before != after else { return }
        textView?.undoManager?.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.restoreBands(before, name: name) }
        }
        textView?.undoManager?.setActionName(name)
        isDirty = true
    }

    private func restoreBands(_ bands: WordPageBands, name: String) {
        extras.pageChrome?.discard()
        let current = extras.bands
        textView?.undoManager?.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.restoreBands(current, name: name) }
        }
        extras.bands = bands
        isDirty = true
        textView?.needsDisplay = true
    }
}

/// Formatting at the caret, shown by the toolbar's toggle buttons.
struct WordFormatState: Equatable {
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var script = 0
    var alignment: NSTextAlignment = .natural
    var list: String?
    var outline = false
}

extension WordProcessorSession {
    func refreshFormatState() {
        guard let view = formatView else { return }
        let selection = view.selectedRange()
        var attributes = view.typingAttributes
        if selection.length > 0, let storage = view.textStorage, selection.location < storage.length {
            attributes = storage.attributes(at: selection.location, effectiveRange: nil)
        }
        var next = WordFormatState()
        if let font = attributes[.font] as? NSFont {
            let traits = NSFontManager.shared.traits(of: font)
            next.bold = traits.contains(.boldFontMask)
            next.italic = traits.contains(.italicFontMask)
        }
        next.underline = ((attributes[.underlineStyle] as? Int) ?? 0) != 0
        next.strike = ((attributes[.strikethroughStyle] as? Int) ?? 0) != 0
        next.script = (attributes[.superscript] as? Int) ?? 0
        let style = attributes[.paragraphStyle] as? NSParagraphStyle
        next.alignment = style?.alignment ?? .natural
        if view === textView, let line = listLineAtCaret() {
            if let mark = line.mark {
                next.outline = !outline(mark.id).isBullet
                next.list = next.outline ? "numbers" : "bullets"
            } else if let typed = line.typed {
                next.list = typed.style == .bullet ? "bullets" : "numbers"
            }
        }
        if next != formatState { formatState = next }
    }
}

/// Formatting toggles that stay highlighted while their formatting is on.
struct WordFormatToggle: View {
    var id: String
    @ObservedObject var session: WordProcessorSession

    var body: some View {
        let state = session.formatState
        switch id {
        case "bold": WordIconButton(image: "bold", help: "Bold", active: state.bold) { session.toggleTrait(.boldFontMask) }
        case "italic": WordIconButton(image: "italic", help: "Italic", active: state.italic) { session.toggleTrait(.italicFontMask) }
        case "underline": WordIconButton(image: "underline", help: "Underline", active: state.underline) { session.toggleUnderline() }
        case "strike": WordIconButton(image: "strikethrough", help: "Strikethrough", active: state.strike) { session.toggleStrike() }
        case "superscript": WordIconButton(image: "textformat.superscript", help: "Superscript", active: state.script > 0) { session.toggleSuperscript() }
        case "subscript": WordIconButton(image: "textformat.subscript", help: "Subscript", active: state.script < 0) { session.toggleSubscript() }
        case "alignLeft": align("text.alignleft", "Align left", .left)
        case "alignCenter": align("text.aligncenter", "Align center", .center)
        case "alignRight": align("text.alignright", "Align right", .right)
        case "justify": align("text.justify", "Justify", .justified)
        case "bullets": WordIconButton(image: "list.bullet", help: "Bulleted list", active: state.list == "bullets") { session.toggleList(ordered: false) }
        case "numbers": WordIconButton(image: "list.number", help: "Numbered list", active: state.list == "numbers") { session.toggleList(ordered: true) }
        case "outline": WordIconButton(image: "list.bullet.indent", help: "Multilevel list", active: state.outline) { session.present(.outline) }
        default: EmptyView()
        }
    }

    private func align(_ image: String, _ help: String, _ alignment: NSTextAlignment) -> some View {
        let on = session.formatState.alignment == alignment
        return WordIconButton(image: image, help: help, active: on) {
            session.align(on ? .natural : alignment)
        }
    }
}
