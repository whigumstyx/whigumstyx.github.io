import AppKit
import PDFKit

/// Text boxes and notes placed on a PDF page.
@MainActor
enum PDFBoxMarks {
    /// Side of a note icon in screen points. PDFKit draws its note icon at about 24 points at any zoom.
    static let noteIconSide: CGFloat = 12
    static let textWidth: CGFloat = 220
    static let textFontSize: CGFloat = 14

    static func kind(of annotation: PDFAnnotation) -> String {
        let type = annotation.type ?? ""
        return type.hasPrefix("/") ? String(type.dropFirst()) : type
    }

    static func isNote(_ annotation: PDFAnnotation) -> Bool { kind(of: annotation) == "Text" }
    static func isText(_ annotation: PDFAnnotation) -> Bool { kind(of: annotation) == "FreeText" }

    /// Hides PDFKit's full-size note icons so the smaller icons can be drawn over the page.
    static func hideNotes(in document: PDFDocument) {
        guard !document.isLocked else { return }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for annotation in page.annotations where isNote(annotation) {
                hide(annotation)
            }
        }
    }

    static func hide(_ annotation: PDFAnnotation) {
        if annotation.shouldDisplay {
            annotation.shouldDisplay = false
            hiddenNotes.add(annotation)
        }
        if let popup = annotation.popup, popup.shouldDisplay {
            popup.shouldDisplay = false
            hiddenPopups.add(popup)
        }
    }

    static func isShown(_ annotation: PDFAnnotation) -> Bool {
        annotation.shouldDisplay || hiddenNotes.contains(annotation)
    }

    /// Shows hidden notes again while `body` reads or writes the PDF.
    static func revealingNotes<T>(in document: PDFDocument, _ body: () -> T) -> T {
        let pages = (0..<max(0, document.pageCount)).compactMap { document.page(at: $0) }
        return revealing(pages, body)
    }

    static func revealingNotes<T>(on page: PDFPage, _ body: () -> T) -> T {
        revealing([page], body)
    }

    private static func revealing<T>(_ pages: [PDFPage], _ body: () -> T) -> T {
        var revealed: [PDFAnnotation] = []
        for page in pages {
            for annotation in page.annotations {
                for item in [annotation, annotation.popup].compactMap({ $0 })
                where !item.shouldDisplay && (hiddenNotes.contains(item) || hiddenPopups.contains(item)) {
                    item.shouldDisplay = true
                    revealed.append(item)
                }
            }
        }
        defer { for item in revealed { item.shouldDisplay = false } }
        return body()
    }

    private static let hiddenNotes = NSHashTable<PDFAnnotation>.weakObjects()
    private static let hiddenPopups = NSHashTable<PDFAnnotation>.weakObjects()

    /// The small icon sits at the note's top-left corner.
    static func iconRect(for annotation: PDFAnnotation) -> CGRect {
        let bounds = annotation.bounds
        return CGRect(x: bounds.minX, y: bounds.maxY - noteIconSide, width: noteIconSide, height: noteIconSide)
    }

    /// The fixed-size icon on screen, hanging from the top-left of `anchor`.
    static func iconFrame(at anchor: CGRect) -> CGRect {
        CGRect(x: anchor.minX, y: anchor.maxY - noteIconSide, width: noteIconSide, height: noteIconSide)
    }

    /// The part of a mark a person sees on the page.
    static func visibleRect(for annotation: PDFAnnotation) -> CGRect {
        isNote(annotation) ? iconRect(for: annotation) : annotation.bounds
    }

    static func move(_ annotation: PDFAnnotation, toVisible rect: CGRect) {
        var bounds = annotation.bounds
        bounds.origin = isNote(annotation)
            ? CGPoint(x: rect.minX, y: rect.maxY - bounds.height)
            : rect.origin
        annotation.bounds = bounds
    }

    /// Moves `rect` so it stays inside `area`.
    static func clamp(_ rect: CGRect, in area: CGRect) -> CGRect {
        var next = rect
        next.origin.x = max(area.minX, min(next.minX, area.maxX - next.width))
        next.origin.y = min(area.maxY - next.height, max(next.minY, area.minY))
        return next
    }

    static func redraw(_ page: PDFPage, in view: PDFView) {
        view.annotationsChanged(on: page)
        view.documentView?.needsDisplay = true
        view.needsDisplay = true
        for case let icons as PDFNoteIconLayer in view.subviews { icons.needsDisplay = true }
    }
}

/// Draws a small note icon for each PDF note on the pages in view.
@MainActor
final class PDFNoteIconLayer: NSView {
    weak var pdfView: PDFView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let pdfView, pdfView.document != nil else { return }
        for page in pdfView.visiblePages {
            for annotation in page.annotations where PDFBoxMarks.isNote(annotation) && PDFBoxMarks.isShown(annotation) {
                let anchor = pdfView.convert(PDFBoxMarks.iconRect(for: annotation), from: page)
                let frame = convert(PDFBoxMarks.iconFrame(at: anchor), from: pdfView)
                drawIcon(in: frame, color: annotation.color)
            }
        }
    }

    private func drawIcon(in rect: CGRect, color: NSColor) {
        let fill = color.usingColorSpace(.sRGB) ?? .systemYellow
        let ink = fill.blended(withFraction: 0.55, of: .black) ?? .black
        let fold = rect.width * 0.34
        let sheet = NSBezierPath()
        sheet.move(to: CGPoint(x: rect.minX, y: rect.minY))
        sheet.line(to: CGPoint(x: rect.maxX, y: rect.minY))
        sheet.line(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
        sheet.line(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
        sheet.line(to: CGPoint(x: rect.minX, y: rect.maxY))
        sheet.close()
        fill.setFill()
        sheet.fill()
        ink.setStroke()
        sheet.lineWidth = rect.width * 0.09
        sheet.stroke()
        let lines = NSBezierPath()
        lines.move(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
        lines.line(to: CGPoint(x: rect.maxX - fold, y: rect.maxY - fold))
        lines.line(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
        for level: CGFloat in [0.25, 0.45] {
            let y = rect.minY + rect.height * level
            lines.move(to: CGPoint(x: rect.minX + rect.width * 0.2, y: y))
            lines.line(to: CGPoint(x: rect.maxX - rect.width * 0.2, y: y))
        }
        lines.lineWidth = rect.width * 0.07
        lines.stroke()
    }
}

/// Holds the open editor and keeps it from drawing outside the PDF area.
final class PDFBoxEditorLayer: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// Reports every change to the text or note being edited in place.
@MainActor
protocol PDFBoxEditorHost: AnyObject {
    func boxEditorTextChanged(_ editor: PDFBoxEditor)
    func boxEditorDragged(_ editor: PDFBoxEditor, by delta: CGPoint)
    func boxEditorDragEnded(_ editor: PDFBoxEditor)
    func boxEditorWantsToFinish(_ editor: PDFBoxEditor)
}

private final class PDFBoxScrollView: NSScrollView {
    var passesScrollThrough = false

    override func magnify(with event: NSEvent) {
        let pdf = superview?.superview?.superview as? PDFView
        guard let target = pdf?.documentView?.enclosingScrollView else {
            super.magnify(with: event)
            return
        }
        target.magnify(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if passesScrollThrough {
            let pdf = superview?.superview?.superview as? PDFView
            let target: NSResponder? = pdf?.documentView?.enclosingScrollView ?? superview?.nextResponder
            target?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

private final class PDFBoxTextView: NSTextView {
    weak var editor: PDFBoxEditor?
    private let ownUndo = UndoManager()

    override var undoManager: UndoManager? { ownUndo }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if event.keyCode == 53 || (isReturn && event.modifierFlags.contains(.command)), !hasMarkedText() {
            if let editor { editor.host?.boxEditorWantsToFinish(editor) }
            return
        }
        super.keyDown(with: event)
    }
}

/// In-place editor for one PDF text box or note. Drag the strip above the text or the border to move it.
@MainActor
final class PDFBoxEditor: NSView, NSTextViewDelegate {
    static let handleHeight: CGFloat = 13
    static let borderWidth: CGFloat = 4

    let annotation: PDFAnnotation
    var page: PDFPage
    let isNote: Bool
    let isNew: Bool
    private(set) var originalText: String
    let originalBounds: CGRect
    let wasDirty: Bool
    var moved = false
    weak var host: PDFBoxEditorHost?

    private let scrollView = PDFBoxScrollView()
    private let textView: PDFBoxTextView
    private let placeholder = NSTextField(labelWithString: "")
    private var dragStart: CGPoint?
    private var closing = false
    private var reportedText = ""

    var text: String { textView.string }
    var textChanged: Bool { Self.comparable(textView.string) != Self.comparable(originalText) }

    private static func comparable(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
    var isEmpty: Bool { textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init(annotation: PDFAnnotation, page: PDFPage, isNew: Bool, wasDirty: Bool) {
        self.annotation = annotation
        self.page = page
        self.isNote = PDFBoxMarks.isNote(annotation)
        self.isNew = isNew
        self.originalText = annotation.contents ?? ""
        self.originalBounds = annotation.bounds
        self.wasDirty = wasDirty
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 200, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        self.textView = PDFBoxTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 24), textContainer: container)
        super.init(frame: .zero)

        appearance = NSAppearance(named: .aqua)
        textView.editor = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = .black
        textView.insertionPointColor = .black
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = isNote ? NSSize(width: 4, height: 4) : NSSize(width: 1, height: 1)
        textView.string = originalText
        originalText = textView.string
        reportedText = originalText
        textView.delegate = self

        scrollView.passesScrollThrough = !isNote
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = isNote
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        addSubview(scrollView)

        placeholder.stringValue = isNote ? "Type a note" : "Type text"
        placeholder.textColor = NSColor(white: 0, alpha: 0.4)
        placeholder.lineBreakMode = .byClipping
        addSubview(placeholder)
        placeholder.isHidden = !originalText.isEmpty
    }

    required init?(coder: NSCoder) { nil }

    var pageFont: NSFont {
        annotation.font ?? NSFont.systemFont(ofSize: PDFBoxMarks.textFontSize)
    }

    /// Outer frame for text that fills `content`.
    static func outerFrame(around content: CGRect) -> CGRect {
        CGRect(
            x: content.minX - borderWidth,
            y: content.minY - borderWidth,
            width: content.width + borderWidth * 2,
            height: content.height + borderWidth * 2 + handleHeight
        )
    }

    private var contentFrame: CGRect {
        let edge = Self.borderWidth
        return CGRect(
            x: edge,
            y: edge,
            width: max(1, bounds.width - edge * 2),
            height: max(1, bounds.height - edge * 2 - Self.handleHeight)
        )
    }

    private var handleFrame: CGRect {
        CGRect(x: 0, y: bounds.height - Self.handleHeight, width: bounds.width, height: Self.handleHeight)
    }

    /// Height the text needs in this editor's view units.
    var neededTextHeight: CGFloat {
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return 0 }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        return ceil(used.height + textView.textContainerInset.height * 2)
    }

    func place(_ frame: CGRect, scale: CGFloat) {
        if self.frame != frame { self.frame = frame }
        let font: NSFont
        if isNote {
            font = NSFont.systemFont(ofSize: 13)
        } else {
            let size = max(1, pageFont.pointSize * scale)
            font = NSFont(descriptor: pageFont.fontDescriptor, size: size) ?? NSFont.systemFont(ofSize: size)
            textView.textContainerInset = NSSize(width: scale, height: scale)
            textView.textContainer?.lineFragmentPadding = 2 * scale
        }
        if textView.font != font {
            textView.font = font
            textView.textColor = isNote ? .black : (annotation.fontColor?.usingColorSpace(.sRGB) ?? .black)
            textView.insertionPointColor = .black
            placeholder.font = font
        }
        layoutContents()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func layoutContents() {
        let content = contentFrame
        scrollView.frame = content
        let inner = scrollView.contentSize
        textView.minSize = NSSize(width: 0, height: inner.height)
        textView.setFrameSize(NSSize(width: max(1, inner.width), height: max(inner.height, textView.frame.height)))
        textView.sizeToFit()
        let inset = textView.textContainerInset
        let padding = textView.textContainer?.lineFragmentPadding ?? 5
        let height = placeholder.intrinsicContentSize.height
        placeholder.frame = CGRect(
            x: content.minX + inset.width + padding - 2,
            y: content.maxY - inset.height - height,
            width: max(1, content.width - (inset.width + padding) * 2),
            height: height
        )
    }

    func focus() {
        guard !closing, let window, superview != nil else { return }
        if window.firstResponder !== textView {
            window.makeFirstResponder(textView)
        }
        let end = (textView.string as NSString).length
        if textView.selectedRange().length == 0 && textView.selectedRange().location == 0 {
            textView.setSelectedRange(NSRange(location: end, length: 0))
        }
    }

    func close() {
        closing = true
        textView.delegate = nil
        if let window, window.firstResponder === textView {
            window.makeFirstResponder(superview?.superview)
        }
        textView.undoManager?.removeAllActions()
        removeFromSuperview()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === placeholder ? textView : hit
    }

    override func resetCursorRects() {
        let edge = Self.borderWidth
        let handle = CGRect(x: 0, y: handleFrame.minY - edge, width: bounds.width, height: handleFrame.height + edge)
        addCursorRect(handle, cursor: .openHand)
        addCursorRect(CGRect(x: 0, y: 0, width: bounds.width, height: edge), cursor: .openHand)
        addCursorRect(CGRect(x: 0, y: 0, width: edge, height: bounds.height), cursor: .openHand)
        addCursorRect(CGRect(x: bounds.width - edge, y: 0, width: edge, height: bounds.height), cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = event.locationInWindow
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let point = event.locationInWindow
        host?.boxEditorDragged(self, by: CGPoint(x: point.x - start.x, y: point.y - start.y))
        dragStart = point
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        NSCursor.openHand.set()
        host?.boxEditorDragEnded(self)
        if window?.firstResponder !== textView { window?.makeFirstResponder(textView) }
    }

    override func rightMouseDown(with event: NSEvent) {}

    override func scrollWheel(with event: NSEvent) {
        scrollView.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        scrollView.magnify(with: event)
    }

    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !textView.string.isEmpty
        guard !closing, textView.string != reportedText else { return }
        reportedText = textView.string
        host?.boxEditorTextChanged(self)
    }

    func textDidEndEditing(_ notification: Notification) {
        guard !closing else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.closing, self.superview != nil else { return }
            if let window = self.window, window.firstResponder === self.textView { return }
            self.host?.boxEditorWantsToFinish(self)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let paper = isNote ? NSColor(srgbRed: 1, green: 0.96, blue: 0.72, alpha: 1) : NSColor.white
        let accent = isNote ? NSColor(srgbRed: 0.86, green: 0.68, blue: 0.16, alpha: 1) : NSColor.systemBlue
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
        paper.setFill()
        outer.fill()

        NSGraphicsContext.saveGraphicsState()
        outer.addClip()
        accent.withAlphaComponent(isNote ? 0.75 : 0.85).setFill()
        handleFrame.fill()
        NSGraphicsContext.restoreGraphicsState()

        let grip = isNote ? NSColor(white: 0, alpha: 0.55) : NSColor.white
        grip.setFill()
        for column in -3...3 {
            let x = bounds.midX + CGFloat(column) * 5 - 1
            CGRect(x: x, y: handleFrame.midY - 1, width: 2, height: 2).fill()
        }

        accent.setStroke()
        outer.lineWidth = 1.5
        outer.stroke()
    }
}
