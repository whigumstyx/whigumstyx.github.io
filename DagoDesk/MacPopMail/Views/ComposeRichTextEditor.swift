import AppKit
import SwiftUI

/// Formatting actions for the compose NSTextView (first-responder targets).
enum ComposeFormatAction {
    case bold
    case italic
    case underline
    case strikethrough
    case superscript
    case subscriptText
    case unscript
    case alignLeft
    case alignCenter
    case alignRight
    case alignJustify
    case bulletList
    case numberedList
    case increaseIndent
    case decreaseIndent
    case textColor
    case highlight
    case insertLink
    case clearFormatting
    case fontSize(CGFloat)
    case fontFamily(String)
    case insertTable(rows: Int, columns: Int)
    case insertEmoji(String)
    case insertGIF(Data)
}

/// Shared bridge so the format bar can reach the active compose text view.
@MainActor
final class ComposeEditorBridge: ObservableObject {
    weak var textView: NSTextView?
    /// Default size for new typing when the caret has no richer font yet.
    var baseFontSize: CGFloat = 14

    private var defaultFont: NSFont {
        NSFont.systemFont(ofSize: baseFontSize)
    }

    func focus() {
        textView?.window?.makeFirstResponder(textView)
    }

    /// Ensure typing attributes have a font; do not rewrite existing runs.
    func ensureTypingFont(in textView: NSTextView) {
        if textView.typingAttributes[.font] == nil {
            textView.typingAttributes[.font] = defaultFont
        }
        if textView.font == nil {
            textView.font = defaultFont
        }
    }

    func apply(_ action: ComposeFormatAction) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)

        switch action {
        case .bold:
            toggleFontTrait(.boldFontMask, in: textView)
        case .italic:
            toggleFontTrait(.italicFontMask, in: textView)
        case .underline:
            textView.underline(nil)
        case .strikethrough:
            toggleStrikethrough(in: textView)
        case .superscript:
            textView.superscript(nil)
        case .subscriptText:
            // `subscript` is a Swift keyword — call the NSTextView action via backticks.
            textView.`subscript`(nil)
        case .unscript:
            textView.unscript(nil)
        case .alignLeft:
            textView.alignLeft(nil)
        case .alignCenter:
            textView.alignCenter(nil)
        case .alignRight:
            textView.alignRight(nil)
        case .alignJustify:
            textView.alignJustified(nil)
        case .bulletList:
            toggleList(in: textView, ordered: false)
        case .numberedList:
            toggleList(in: textView, ordered: true)
        case .increaseIndent:
            changeIndent(in: textView, delta: 36)
        case .decreaseIndent:
            changeIndent(in: textView, delta: -36)
        case .textColor:
            NSColorPanel.shared.setTarget(textView)
            NSColorPanel.shared.setAction(#selector(NSTextView.changeColor(_:)))
            NSColorPanel.shared.orderFront(nil)
        case .highlight:
            applyHighlight(in: textView)
        case .insertLink:
            insertLink(in: textView)
        case .clearFormatting:
            clearFormatting(in: textView)
        case .fontSize(let size):
            changeFontSize(in: textView, to: size)
        case .fontFamily(let name):
            changeFontFamily(in: textView, to: name)
        case .insertTable(let rows, let columns):
            insertTable(in: textView, rows: rows, columns: columns)
        case .insertEmoji(let emoji):
            insertEmoji(emoji, in: textView)
        case .insertGIF(let data):
            insertGIF(data, in: textView)
        }
    }

    func insertEmoji(_ emoji: String) {
        apply(.insertEmoji(emoji))
    }

    func insertGIFData(_ data: Data) {
        apply(.insertGIF(data))
    }

    private func toggleFontTrait(_ trait: NSFontTraitMask, in textView: NSTextView) {
        let range = textView.selectedRange()
        let manager = NSFontManager.shared
        if range.length == 0 {
            let current = textView.typingAttributes[.font] as? NSFont ?? defaultFont
            let hasTrait = manager.traits(of: current).intersection(trait) == trait
            let next = hasTrait
                ? manager.convert(current, toNotHaveTrait: trait)
                : manager.convert(current, toHaveTrait: trait)
            textView.typingAttributes[.font] = next
            return
        }
        guard let storage = textView.textStorage else { return }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let current = (value as? NSFont) ?? defaultFont
            let hasTrait = manager.traits(of: current).intersection(trait) == trait
            let next = hasTrait
                ? manager.convert(current, toNotHaveTrait: trait)
                : manager.convert(current, toHaveTrait: trait)
            storage.addAttribute(.font, value: next, range: subrange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    private func toggleStrikethrough(in textView: NSTextView) {
        let range = textView.selectedRange()
        guard range.length > 0, let storage = textView.textStorage else {
            var typing = textView.typingAttributes
            let current = (typing[.strikethroughStyle] as? Int) ?? 0
            typing[.strikethroughStyle] = current == 0 ? NSUnderlineStyle.single.rawValue : 0
            textView.typingAttributes = typing
            return
        }
        storage.beginEditing()
        var anyOff = false
        storage.enumerateAttribute(.strikethroughStyle, in: range) { value, _, _ in
            if (value as? Int) ?? 0 == 0 { anyOff = true }
        }
        let style = anyOff ? NSUnderlineStyle.single.rawValue : 0
        storage.addAttribute(.strikethroughStyle, value: style, range: range)
        storage.endEditing()
        textView.didChangeText()
    }

    private func applyHighlight(in textView: NSTextView) {
        let range = textView.selectedRange()
        let color = NSColor.systemYellow.withAlphaComponent(0.45)
        if range.length == 0 {
            var typing = textView.typingAttributes
            typing[.backgroundColor] = color
            textView.typingAttributes = typing
            return
        }
        textView.textStorage?.addAttribute(.backgroundColor, value: color, range: range)
        textView.didChangeText()
    }

    private func insertLink(in textView: NSTextView) {
        let alert = NSAlert()
        alert.messageText = "Insert Link"
        alert.informativeText = "Enter a URL for the selected text (or insert the URL as text)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = "https://"
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let urlString = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlString), !urlString.isEmpty else { return }

        let range = textView.selectedRange()
        if range.length == 0 {
            let linkAttrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key.link: url,
                NSAttributedString.Key.foregroundColor: NSColor.linkColor,
                NSAttributedString.Key.underlineStyle: NSUnderlineStyle.single.rawValue,
                NSAttributedString.Key.font: (textView.typingAttributes[.font] as? NSFont) ?? defaultFont
            ]
            let link = NSAttributedString(string: urlString, attributes: linkAttrs)
            textView.insertText(link, replacementRange: range)
        } else {
            textView.textStorage?.addAttributes(
                [
                    NSAttributedString.Key.link: url,
                    NSAttributedString.Key.foregroundColor: NSColor.linkColor,
                    NSAttributedString.Key.underlineStyle: NSUnderlineStyle.single.rawValue
                ],
                range: range
            )
            textView.didChangeText()
        }
    }

    private func clearFormatting(in textView: NSTextView) {
        let range = textView.selectedRange()
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key.font: defaultFont,
            NSAttributedString.Key.foregroundColor: NSColor.textColor
        ]
        if range.length == 0 {
            textView.typingAttributes = attrs
            return
        }
        guard let storage = textView.textStorage else { return }
        let plain = (storage.string as NSString).substring(with: range)
        storage.replaceCharacters(in: range, with: NSAttributedString(string: plain, attributes: attrs))
        textView.didChangeText()
    }

    private func changeFontSize(in textView: NSTextView, to size: CGFloat) {
        let clamped = max(8, min(size, 72))
        baseFontSize = clamped
        let range = textView.selectedRange()
        if range.length == 0 {
            let current = textView.typingAttributes[.font] as? NSFont ?? defaultFont
            let next = NSFont(descriptor: current.fontDescriptor, size: clamped) ?? NSFont.systemFont(ofSize: clamped)
            textView.typingAttributes[.font] = next
            textView.font = next
            return
        }
        guard let storage = textView.textStorage else { return }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let current = (value as? NSFont) ?? defaultFont
            let next = NSFont(descriptor: current.fontDescriptor, size: clamped) ?? NSFont.systemFont(ofSize: clamped)
            storage.addAttribute(.font, value: next, range: subrange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    private func changeFontFamily(in textView: NSTextView, to name: String) {
        let range = textView.selectedRange()
        let apply: (NSFont) -> NSFont = { current in
            let size = current.pointSize
            if name == "System" {
                let traits = NSFontManager.shared.traits(of: current)
                return NSFontManager.shared.font(
                    withFamily: NSFont.systemFont(ofSize: size).familyName ?? ".AppleSystemUIFont",
                    traits: traits,
                    weight: 5,
                    size: size
                ) ?? NSFont.systemFont(ofSize: size)
            }
            return NSFont(name: name, size: size) ?? current
        }
        if range.length == 0 {
            let current = textView.typingAttributes[.font] as? NSFont ?? defaultFont
            textView.typingAttributes[.font] = apply(current)
            return
        }
        guard let storage = textView.textStorage else { return }
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let current = (value as? NSFont) ?? defaultFont
            storage.addAttribute(.font, value: apply(current), range: subrange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    private func insertEmoji(_ emoji: String, in textView: NSTextView) {
        let trimmed = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let font = (textView.typingAttributes[.font] as? NSFont) ?? defaultFont
        let color = (textView.typingAttributes[.foregroundColor] as? NSColor) ?? NSColor.textColor
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key.font: font,
            NSAttributedString.Key.foregroundColor: color
        ]
        let piece = NSAttributedString(string: trimmed, attributes: attrs)
        let range = textView.selectedRange()
        if textView.shouldChangeText(in: range, replacementString: trimmed) {
            textView.textStorage?.replaceCharacters(in: range, with: piece)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: range.location + (trimmed as NSString).length, length: 0))
        }
    }

    private func insertGIF(_ data: Data, in textView: NSTextView) {
        guard !data.isEmpty, let image = NSImage(data: data) else { return }
        let maxWidth: CGFloat = 280
        let size = image.size
        let scale = size.width > maxWidth ? maxWidth / max(size.width, 1) : 1
        let display = NSSize(
            width: max(1, size.width * scale),
            height: max(1, size.height * scale)
        )
        // Image-only attachment — avoids FileWrapper / contents APIs that trip older SDKs.
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(origin: .zero, size: display)

        let piece = NSMutableAttributedString(attachment: attachment)
        let newlineAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key.font: defaultFont,
            NSAttributedString.Key.foregroundColor: NSColor.textColor
        ]
        piece.append(NSAttributedString(string: "\n", attributes: newlineAttrs))

        let range = textView.selectedRange()
        if textView.shouldChangeText(in: range, replacementString: piece.string) {
            textView.textStorage?.replaceCharacters(in: range, with: piece)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: range.location + piece.length, length: 0))
        }
    }

    private func insertTable(in textView: NSTextView, rows: Int, columns: Int) {
        let safeRows = max(1, min(rows, 20))
        let safeCols = max(1, min(columns, 10))
        let table = NSTextTable()
        table.numberOfColumns = safeCols
        // Default layout is automatic; older SDKs don't expose `.automatic` in Swift.
        table.collapsesBorders = true
        table.hidesEmptyCells = false

        let result = NSMutableAttributedString()
        let cellFont = defaultFont
        let cellPadding: CGFloat = 6

        for row in 0..<safeRows {
            for col in 0..<safeCols {
                let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: col, columnSpan: 1)
                block.setWidth(1.0, type: .absoluteValueType, for: .border)
                block.setBorderColor(NSColor.separatorColor)
                block.setWidth(cellPadding, type: .absoluteValueType, for: .padding)
                block.setValue(100.0 / CGFloat(safeCols), type: .percentageValueType, for: .width)

                let style = (NSParagraphStyle.default.mutableCopy() as? NSMutableParagraphStyle)
                    ?? NSMutableParagraphStyle()
                style.textBlocks = [block]

                let placeholder = (row == 0) ? "Header \(col + 1)" : " "
                let cellAttrs: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key.font: cellFont,
                    NSAttributedString.Key.foregroundColor: NSColor.textColor,
                    NSAttributedString.Key.paragraphStyle: style
                ]
                let cell = NSMutableAttributedString(string: placeholder + "\n", attributes: cellAttrs)
                result.append(cell)
            }
        }

        // Blank paragraph after the table so typing continues below it.
        let afterAttrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key.font: cellFont,
            NSAttributedString.Key.foregroundColor: NSColor.textColor,
            NSAttributedString.Key.paragraphStyle: NSParagraphStyle.default
        ]
        let after = NSMutableAttributedString(string: "\n", attributes: afterAttrs)
        result.append(after)

        let insertion = textView.selectedRange()
        if textView.shouldChangeText(in: insertion, replacementString: result.string) {
            textView.textStorage?.replaceCharacters(in: insertion, with: result)
            textView.didChangeText()
            let cursor = insertion.location + result.length - 1
            textView.setSelectedRange(NSRange(location: min(cursor, textView.string.utf16.count), length: 0))
        }
    }

    private func toggleList(in textView: NSTextView, ordered: Bool) {
        let range = textView.selectedRange()
        let ns = textView.string as NSString
        let lineRange = ns.lineRange(for: range)
        if lineRange.length == 0, textView.string.isEmpty {
            let marker = ordered ? "1. " : "• "
            textView.insertText(marker, replacementRange: range)
            return
        }
        let lines = ns.substring(with: lineRange)
            .split(separator: "\n", omittingEmptySubsequences: false)
        var next: [String] = []
        var index = 1
        for line in lines {
            let raw = String(line)
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if ordered {
                if trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil {
                    next.append(trimmed.replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression))
                } else if trimmed.hasPrefix("• ") {
                    next.append(String(format: "%d. %@", index, String(trimmed.dropFirst(2))))
                    index += 1
                } else {
                    next.append(String(format: "%d. %@", index, raw))
                    index += 1
                }
            } else {
                if trimmed.hasPrefix("• ") {
                    next.append(String(trimmed.dropFirst(2)))
                } else if trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil {
                    let stripped = trimmed.replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression)
                    next.append("• \(stripped)")
                } else {
                    next.append("• \(raw)")
                }
            }
        }
        let replacement = next.joined(separator: "\n")
        if textView.shouldChangeText(in: lineRange, replacementString: replacement) {
            textView.replaceCharacters(in: lineRange, with: replacement)
            textView.didChangeText()
        }
    }

    private func changeIndent(in textView: NSTextView, delta: CGFloat) {
        let range = textView.selectedRange()
        guard let storage = textView.textStorage else { return }
        let paragraphRange = (storage.string as NSString).paragraphRange(for: range)
        storage.beginEditing()
        storage.enumerateAttribute(.paragraphStyle, in: paragraphRange, options: []) { value, subrange, _ in
            let style = ((value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle)
                ?? NSMutableParagraphStyle()
            style.headIndent = max(0, style.headIndent + delta)
            style.firstLineHeadIndent = max(0, style.firstLineHeadIndent + delta)
            storage.addAttribute(.paragraphStyle, value: style, range: subrange)
        }
        storage.endEditing()
        textView.didChangeText()
    }
}

/// NSTextView that turns Finder file drops/pastes into real MIME attachments
/// instead of inserting bare file paths (“file roots”) into the body.
final class ComposeBodyTextView: NSTextView {
    var onAttachFiles: (([URL]) -> Void)?

    override func awakeFromNib() {
        super.awakeFromNib()
        registerForFileDrags()
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        registerForFileDrags()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForFileDrags()
    }

    private func registerForFileDrags() {
        registerForDraggedTypes([.fileURL])
    }

    private func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        return urls.filter(\.isFileURL)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !fileURLs(from: sender.draggingPasteboard).isEmpty {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !fileURLs(from: sender.draggingPasteboard).isEmpty {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if !fileURLs(from: sender.draggingPasteboard).isEmpty {
            return true
        }
        return super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = fileURLs(from: sender.draggingPasteboard)
        if !urls.isEmpty {
            onAttachFiles?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let pasteboard = sender?.draggingPasteboard, MessagesImageExport.isExport(pasteboard) { return }
        super.concludeDragOperation(sender)
    }

    override func paste(_ sender: Any?) {
        let urls = fileURLs(from: .general)
        if !urls.isEmpty {
            onAttachFiles?(urls)
            return
        }
        super.paste(sender)
    }
}

/// NSTextView-backed rich body editor for compose.
struct ComposeRichTextEditor: NSViewRepresentable {
    @Binding var attributedText: NSAttributedString
    @ObservedObject var bridge: ComposeEditorBridge
    /// Default body size for new typing (selection can still use other sizes).
    var fontSize: CGFloat = 14
    /// Finder drops / file pastes become MIME attachments instead of path text.
    var onAttachFiles: (([URL]) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        // Build the full text system explicitly. Passing `textContainer: nil` (or a
        // parameterless NSTextView init) is fragile once NSTextView is subclassed —
        // some AppKit paths force-unwrap a missing storage/container at first paint.
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)
        let containerWidth = max(scroll.contentSize.width, 1)
        let textContainer = NSTextContainer(size: NSSize(
            width: containerWidth,
            height: CGFloat.greatestFiniteMagnitude
        ))
        textContainer.widthTracksTextView = true
        textContainer.containerSize = NSSize(
            width: containerWidth,
            height: CGFloat.greatestFiniteMagnitude
        )
        layoutManager.addTextContainer(textContainer)

        let textView = ComposeBodyTextView(frame: .zero, textContainer: textContainer)
        textView.delegate = context.coordinator
        textView.onAttachFiles = onAttachFiles
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.importsGraphics = true
        textView.usesFontPanel = true
        textView.usesRuler = false
        textView.isAutomaticQuoteSubstitutionEnabled = true
        textView.isAutomaticDashSubstitutionEnabled = true
        textView.isAutomaticTextReplacementEnabled = true
        textView.isAutomaticSpellingCorrectionEnabled = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        let baseFont = NSFont.systemFont(ofSize: fontSize)
        textView.font = baseFont
        textView.typingAttributes = [
            NSAttributedString.Key.font: baseFont,
            NSAttributedString.Key.foregroundColor: NSColor.textColor
        ]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.string = ""
        bridge.baseFontSize = fontSize
        if attributedText.length > 0 {
            textStorage.setAttributedString(attributedText)
        }

        scroll.documentView = textView
        context.coordinator.bridge = bridge
        bridge.textView = textView
        return scroll
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        TextViewUndoCleanup.clear(textView, manager: coordinator.undoManager)
        textView.delegate = nil
        coordinator.bridge?.textView = nil
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? ComposeBodyTextView else { return }
        // Only seed the default when the bridge has no richer size from the format bar yet.
        if abs(bridge.baseFontSize - fontSize) < 0.25 || textView.string.isEmpty {
            bridge.baseFontSize = fontSize
        }
        bridge.textView = textView
        textView.onAttachFiles = onAttachFiles
        context.coordinator.parent = self
        context.coordinator.bridge = bridge
        bridge.ensureTypingFont(in: textView)

        if !context.coordinator.isEditing,
           !textView.attributedString().isEqual(to: attributedText) {
            let selected = textView.selectedRange()
            textView.textStorage?.setAttributedString(attributedText)
            let maxLen = textView.string.utf16.count
            let location = min(selected.location, maxLen)
            let length = min(selected.length, max(0, maxLen - location))
            textView.setSelectedRange(NSRange(location: location, length: length))
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposeRichTextEditor
        var bridge: ComposeEditorBridge?
        var isEditing = false
        let undoManager = UndoManager()

        init(_ parent: ComposeRichTextEditor) {
            self.parent = parent
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textDidBeginEditing(_ notification: Notification) {
            isEditing = true
        }

        func textDidEndEditing(_ notification: Notification) {
            isEditing = false
            publish(notification)
        }

        func textDidChange(_ notification: Notification) {
            publish(notification)
        }

        private func publish(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.attributedText = textView.attributedString()
        }
    }
}

enum ComposeRichTextHTML {
    static func html(from attributed: NSAttributedString) -> String {
        guard attributed.length > 0 else { return "" }
        let range = NSRange(location: 0, length: attributed.length)
        guard let data = try? attributed.data(
            from: range,
            documentAttributes: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue
            ]
        ),
        let full = String(data: data, encoding: .utf8) else {
            return escape(attributed.string).replacingOccurrences(of: "\n", with: "<br>\n")
        }
        return full
    }

    static func attributed(fromPlain plain: String, fontSize: CGFloat = 14) -> NSAttributedString {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: fontSize),
            NSAttributedString.Key.foregroundColor: NSColor.textColor
        ]
        return NSAttributedString(string: plain, attributes: attrs)
    }

    /// Keep bold/italic traits but force every run to one point size.
    static func normalized(_ attributed: NSAttributedString, fontSize: CGFloat) -> NSAttributedString {
        let mutable = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: mutable.length)
        guard full.length > 0 else { return mutable }
        mutable.enumerateAttribute(.font, in: full, options: []) { value, range, _ in
            let current = (value as? NSFont) ?? NSFont.systemFont(ofSize: fontSize)
            guard abs(current.pointSize - fontSize) > 0.25 else { return }
            let next = NSFont(descriptor: current.fontDescriptor, size: fontSize)
                ?? NSFont.systemFont(ofSize: fontSize)
            mutable.addAttribute(.font, value: next, range: range)
        }
        return mutable
    }

    static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Merge reply body HTML with a quoted plain-text block.
    static func combining(bodyHTML: String, quotePlain: String?) -> String? {
        let trimmedBody = bodyHTML.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = quotePlain?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmedBody.isEmpty && quote.isEmpty { return nil }
        if quote.isEmpty { return trimmedBody.isEmpty ? nil : trimmedBody }

        let quoteBlock = """
        <br><br>
        <blockquote type="cite" style="margin:0 0 0 0.8ex;border-left:1px solid #ccc;padding-left:1ex;white-space:pre-wrap;">
        \(escape(quote))
        </blockquote>
        """
        if trimmedBody.isEmpty { return quoteBlock }
        // Prefer injecting before </body> when Apple’s HTML writer produced a full document.
        if let range = trimmedBody.range(of: "</body>", options: .caseInsensitive) {
            return trimmedBody.replacingCharacters(in: range, with: quoteBlock + "</body>")
        }
        return trimmedBody + quoteBlock
    }
}

/// Thunderbird/Mail-style formatting toolbar above the compose editor.
struct ComposeFormatBar: View {
    @ObservedObject var bridge: ComposeEditorBridge
    /// Chrome label size (not the editor run size).
    var textSize: CGFloat = 14
    /// Optional: also queue the GIF as a real MIME attachment when inserting from Giphy.
    var onAttachGIF: ((MailAttachment) -> Void)? = nil
    @State private var fontFamily = "System"
    @State private var selectedFontSize: CGFloat = 14
    @State private var showEmojiPicker = false
    @State private var showGiphyPicker = false
    @State private var didSeedFontSize = false

    private let families = [
        "System", "Helvetica", "Helvetica Neue", "Arial", "Arial Black",
        "Times New Roman", "Georgia", "Palatino", "Menlo", "Courier New",
        "Verdana", "Trebuchet MS", "Impact"
    ]
    private let fontSizes: [CGFloat] = [10, 11, 12, 13, 14, 16, 18, 20, 24, 28, 32, 36, 48, 72]
    private let buttonSide: CGFloat = 32
    private let iconSize: CGFloat = 15

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Font + size first so the controls the user asked for are always visible.
            HStack(spacing: 6) {
                Picker("Font", selection: $fontFamily) {
                    ForEach(families, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .font(.system(size: textSize))
                .controlSize(.regular)
                .frame(minWidth: 140, idealWidth: 168, maxWidth: 200)
                .help("Font family")
                .onChange(of: fontFamily) { _, name in
                    bridge.apply(.fontFamily(name))
                }

                Picker("Size", selection: $selectedFontSize) {
                    ForEach(fontSizes, id: \.self) { size in
                        Text("\(Int(size))").tag(size)
                    }
                }
                .labelsHidden()
                .font(.system(size: textSize))
                .controlSize(.regular)
                .frame(width: 64)
                .help("Font size")
                .onChange(of: selectedFontSize) { _, size in
                    bridge.apply(.fontSize(size))
                }

                Button {
                    stepFontSize(-1)
                } label: {
                    Image(systemName: "textformat.size.smaller")
                        .font(.system(size: iconSize, weight: .semibold))
                        .frame(width: buttonSide, height: buttonSide)
                }
                .help("Smaller")

                Button {
                    stepFontSize(1)
                } label: {
                    Image(systemName: "textformat.size.larger")
                        .font(.system(size: iconSize, weight: .semibold))
                        .frame(width: buttonSide, height: buttonSide)
                }
                .help("Larger")

                barDivider

                formatButton("bold", help: "Bold") { bridge.apply(.bold) }
                formatButton("italic", help: "Italic") { bridge.apply(.italic) }
                formatButton("underline", help: "Underline") { bridge.apply(.underline) }
                formatButton("strikethrough", help: "Strikethrough") { bridge.apply(.strikethrough) }

                barDivider

                formatButton("character.superscript", help: "Superscript") { bridge.apply(.superscript) }
                formatButton("character.subscript", help: "Subscript") { bridge.apply(.subscriptText) }
                Button {
                    bridge.apply(.unscript)
                } label: {
                    Text("Xₙ")
                        .font(.system(size: textSize - 1, weight: .semibold))
                        .frame(width: buttonSide, height: buttonSide)
                }
                .help("Remove super/subscript")

                barDivider

                formatButton("link", help: "Insert link") { bridge.apply(.insertLink) }
                formatButton("paintpalette", help: "Text color") { bridge.apply(.textColor) }
                formatButton("paintbrush.pointed", help: "Highlight") { bridge.apply(.highlight) }
                formatButton("eraser", help: "Clear formatting") { bridge.apply(.clearFormatting) }

                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                formatButton("list.bullet", help: "Bulleted list") { bridge.apply(.bulletList) }
                formatButton("list.number", help: "Numbered list") { bridge.apply(.numberedList) }
                formatButton("decrease.indent", help: "Decrease indent") { bridge.apply(.decreaseIndent) }
                formatButton("increase.indent", help: "Increase indent") { bridge.apply(.increaseIndent) }

                barDivider

                formatButton("text.alignleft", help: "Align left") { bridge.apply(.alignLeft) }
                formatButton("text.aligncenter", help: "Align center") { bridge.apply(.alignCenter) }
                formatButton("text.alignright", help: "Align right") { bridge.apply(.alignRight) }
                formatButton("text.justify", help: "Justify") { bridge.apply(.alignJustify) }

                barDivider

                Menu {
                    Button("2×2") { bridge.apply(.insertTable(rows: 2, columns: 2)) }
                    Button("3×3") { bridge.apply(.insertTable(rows: 3, columns: 3)) }
                    Button("4×4") { bridge.apply(.insertTable(rows: 4, columns: 4)) }
                    Divider()
                    Button("3×2") { bridge.apply(.insertTable(rows: 3, columns: 2)) }
                    Button("2×3") { bridge.apply(.insertTable(rows: 2, columns: 3)) }
                    Button("5×3") { bridge.apply(.insertTable(rows: 5, columns: 3)) }
                    Button("4×5") { bridge.apply(.insertTable(rows: 4, columns: 5)) }
                } label: {
                    Image(systemName: "tablecells")
                        .font(.system(size: iconSize, weight: .semibold))
                        .frame(width: buttonSide, height: buttonSide)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .help("Insert table")

                Button {
                    showEmojiPicker.toggle()
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: iconSize, weight: .semibold))
                        .frame(width: buttonSide, height: buttonSide)
                        .contentShape(Rectangle())
                }
                .help("Insert emoji")
                .popover(isPresented: $showEmojiPicker, arrowEdge: .bottom) {
                    ComposeEmojiPicker { emoji in
                        bridge.insertEmoji(emoji)
                        showEmojiPicker = false
                    }
                }

                Button {
                    showGiphyPicker.toggle()
                } label: {
                    Text("GIF")
                        .font(.system(size: textSize - 2, weight: .bold))
                        .frame(width: buttonSide + 4, height: buttonSide)
                        .contentShape(Rectangle())
                }
                .help("Insert GIF from Giphy")
                .popover(isPresented: $showGiphyPicker, arrowEdge: .bottom) {
                    ComposeGiphyPicker { data, gif in
                        bridge.insertGIFData(data)
                        let safeTitle = gif.title
                            .replacingOccurrences(of: "/", with: "-")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        let filename = (safeTitle.isEmpty ? "giphy" : String(safeTitle.prefix(40))) + ".gif"
                        onAttachGIF?(
                            MailAttachment(
                                filename: filename,
                                mimeType: "image/gif",
                                byteCount: data.count,
                                isInline: false,
                                contentBase64: data.base64EncodedString()
                            )
                        )
                        showGiphyPicker = false
                    }
                }

                Button {
                    NSFontPanel.shared.orderFront(nil)
                    bridge.focus()
                } label: {
                    Image(systemName: "textformat")
                        .font(.system(size: iconSize, weight: .semibold))
                        .frame(width: buttonSide, height: buttonSide)
                }
                .help("Show Fonts panel")

                Spacer(minLength: 0)
            }
        }
        .font(.system(size: textSize))
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 76)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
        .onAppear {
            guard !didSeedFontSize else { return }
            selectedFontSize = nearestFontSize(bridge.baseFontSize)
            didSeedFontSize = true
        }
    }

    private func nearestFontSize(_ value: CGFloat) -> CGFloat {
        fontSizes.min(by: { abs($0 - value) < abs($1 - value) }) ?? 14
    }

    private func stepFontSize(_ delta: Int) {
        let current = nearestFontSize(selectedFontSize)
        guard let idx = fontSizes.firstIndex(of: current) else { return }
        let nextIdx = min(fontSizes.count - 1, max(0, idx + delta))
        selectedFontSize = fontSizes[nextIdx]
    }

    private var barDivider: some View {
        Divider()
            .frame(height: 24)
            .padding(.horizontal, 2)
    }

    private func formatButton(_ systemImage: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(Rectangle())
        }
        .help(help)
    }
}
