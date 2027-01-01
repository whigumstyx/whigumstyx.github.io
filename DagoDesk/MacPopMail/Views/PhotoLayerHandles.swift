import AppKit

// MARK: - Editable text

/// The words and style of a text layer, kept so the text can be edited again.
struct PhotoText: Codable, Equatable {
    var string: String
    var fontName: String
    var fontSize: Double
    var color: PhotoColor
    var width: Int
    var height: Int
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false

    enum CodingKeys: String, CodingKey {
        case string, fontName, fontSize, color, width, height, bold, italic, underline, strikethrough
    }

    init(string: String, fontName: String, fontSize: Double, color: PhotoColor, width: Int, height: Int,
         bold: Bool = false, italic: Bool = false, underline: Bool = false, strikethrough: Bool = false) {
        self.string = string
        self.fontName = fontName
        self.fontSize = fontSize
        self.color = color
        self.width = width
        self.height = height
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strikethrough = strikethrough
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        string = try c.decode(String.self, forKey: .string)
        fontName = try c.decode(String.self, forKey: .fontName)
        fontSize = try c.decode(Double.self, forKey: .fontSize)
        color = try c.decode(PhotoColor.self, forKey: .color)
        width = try c.decode(Int.self, forKey: .width)
        height = try c.decode(Int.self, forKey: .height)
        bold = try c.decodeIfPresent(Bool.self, forKey: .bold) ?? false
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        underline = try c.decodeIfPresent(Bool.self, forKey: .underline) ?? false
        strikethrough = try c.decodeIfPresent(Bool.self, forKey: .strikethrough) ?? false
    }

    var font: NSFont {
        let size = CGFloat(max(1, fontSize))
        var base = NSFont(name: fontName, size: size) ?? NSFont.systemFont(ofSize: size)
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        if !traits.isEmpty { base = NSFontManager.shared.convert(base, toHaveTrait: traits) }
        return base
    }

    var isEmpty: Bool { string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var layerName: String {
        String(string.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24)).replacingOccurrences(of: "\n", with: " ")
    }
}

/// Lays out text the same way in the editor and in the finished layer.
enum PhotoTextLayout {
    static let inset = NSSize(width: 2, height: 2)
    static let padding: CGFloat = 2

    static func attributes(_ text: PhotoText) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [
            .font: text.font,
            .foregroundColor: PhotoImageIO.nsColor(text.color)
        ]
        if text.underline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if text.strikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return attrs
    }

    private static func withLayout<T>(_ text: PhotoText, _ body: (NSLayoutManager, NSTextContainer) -> T) -> T {
        let storage = NSTextStorage(string: text.string, attributes: attributes(text))
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: max(1, CGFloat(text.width) - inset.width * 2), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = padding
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        return withExtendedLifetime(storage) { body(layout, container) }
    }

    static func lineHeight(_ text: PhotoText) -> Int {
        Int(ceil(NSLayoutManager().defaultLineHeight(for: text.font) + inset.height * 2))
    }

    /// Height the words need at this box width.
    static func neededHeight(_ text: PhotoText) -> Int {
        let used = withLayout(text) { layout, container -> CGFloat in
            var rect = layout.usedRect(for: container)
            if layout.extraLineFragmentTextContainer != nil { rect = rect.union(layout.extraLineFragmentRect) }
            return rect.maxY
        }
        return max(lineHeight(text), Int(ceil(used + inset.height * 2)))
    }

    static func minimumWidth(_ text: PhotoText) -> Int {
        max(12, Int(ceil(text.fontSize * 1.2 + 8)))
    }

    static func raster(_ text: PhotoText) -> PhotoRaster? {
        let w = text.width, h = text.height
        guard PhotoRaster.isValidSize(w, h) else { return nil }
        var raster = PhotoRaster(width: w, height: h)
        withLayout(text) { layout, container in
            let glyphs = layout.glyphRange(for: container)
            PhotoImageIO.draw(into: &raster) { context in
                context.translateBy(x: 0, y: CGFloat(h))
                context.scaleBy(x: 1, y: -1)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                layout.drawGlyphs(forGlyphRange: glyphs, at: NSPoint(x: inset.width, y: inset.height))
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        return raster
    }
}

/// A text box being typed into.
struct PhotoTextDraft {
    let id = UUID()
    var layerID: UUID?
    var text: PhotoText
    /// Top-left of the upright box in image pixels.
    var x: Double
    var y: Double
    var rotation: Double
    /// Height chosen by dragging a resize handle.
    var chosenHeight: Int
    var original: PhotoText?
    var originalOrigin: PhotoPoint?

    var frame: CGRect { CGRect(x: x, y: y, width: Double(text.width), height: Double(text.height)) }

    mutating func fitHeight() {
        text.height = min(PhotoRaster.maxSide, max(chosenHeight, PhotoTextLayout.neededHeight(text)))
    }
}

// MARK: - Layer shape

/// A rectangle turned around its center, in image pixels. Rotation is clockwise in degrees.
struct PhotoBox: Equatable {
    var center: PhotoPoint
    var width: Double
    var height: Double
    var rotation: Double

    var radians: Double { rotation * .pi / 180 }

    func point(_ localX: Double, _ localY: Double) -> PhotoPoint {
        let c = cos(radians), s = sin(radians)
        return PhotoPoint(center.x + localX * c - localY * s, center.y + localX * s + localY * c)
    }

    func local(_ point: PhotoPoint) -> PhotoPoint {
        let dx = point.x - center.x, dy = point.y - center.y
        let c = cos(radians), s = sin(radians)
        return PhotoPoint(dx * c + dy * s, -dx * s + dy * c)
    }

    func contains(_ point: PhotoPoint) -> Bool {
        let p = local(point)
        return abs(p.x) <= width / 2 && abs(p.y) <= height / 2
    }

    static let corners: [(Double, Double)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]

    func corner(_ index: Int) -> PhotoPoint {
        let (sx, sy) = Self.corners[index]
        return point(sx * width / 2, sy * height / 2)
    }

    var isUpright: Bool { abs(rotation.truncatingRemainder(dividingBy: 360)) < 0.001 }

    var pixelSize: (Int, Int) {
        if isUpright { return (max(1, Int(width.rounded())), max(1, Int(height.rounded()))) }
        let c = abs(cos(radians)), s = abs(sin(radians))
        return (max(1, Int((width * c + height * s - 0.001).rounded(.up))),
                max(1, Int((width * s + height * c - 0.001).rounded(.up))))
    }

    var fits: Bool {
        let (w, h) = pixelSize
        return PhotoRaster.isValidSize(w, h)
    }

    static func normalized(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value > 180 { value -= 360 }
        if value <= -180 { value += 360 }
        return abs(value) < 0.001 ? 0 : value
    }
}

/// The untouched pixels behind a scaled, turned, or text layer.
struct PhotoLayerShape {
    var source: PhotoRaster
    var width: Double
    var height: Double
    var rotation: Double
    var text: PhotoText?
    /// The pixels this shape produced. Any other change to the layer drops the shape.
    var rendered: PhotoRaster
}

extension PhotoLayer {
    var liveShape: PhotoLayerShape? {
        guard let shape, shape.rendered.sharesStorage(with: raster) else { return nil }
        return shape
    }

    var text: PhotoText? { liveShape?.text }
    var sourceRaster: PhotoRaster { liveShape?.source ?? raster }

    var box: PhotoBox {
        if let shape = liveShape {
            return PhotoBox(center: center, width: shape.width, height: shape.height, rotation: shape.rotation)
        }
        return PhotoBox(center: center, width: Double(raster.width), height: Double(raster.height), rotation: 0)
    }

    /// Redraws the layer from `source` into `box`.
    @discardableResult
    mutating func place(_ source: PhotoRaster, in box: PhotoBox, text: PhotoText? = nil) -> Bool {
        guard box.fits else { return false }
        var next = box
        next.rotation = PhotoBox.normalized(box.rotation)
        let (w, h) = next.pixelSize
        let rendered: PhotoRaster
        if next.isUpright {
            rendered = source.scaled(width: w, height: h)
            next.width = Double(w)
            next.height = Double(h)
        } else {
            guard let image = PhotoImageIO.cgImage(source) else { return false }
            var out = PhotoRaster(width: w, height: h)
            let radians = next.radians
            PhotoImageIO.draw(into: &out) { context in
                context.interpolationQuality = .high
                context.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
                context.rotate(by: CGFloat(-radians))
                context.draw(image, in: CGRect(x: -next.width / 2, y: -next.height / 2, width: next.width, height: next.height))
            }
            rendered = out
        }
        raster = rendered
        x = Int((next.center.x - Double(w) / 2).rounded())
        y = Int((next.center.y - Double(h) / 2).rounded())
        shape = PhotoLayerShape(source: source, width: next.width, height: next.height, rotation: next.rotation,
                                text: text, rendered: rendered)
        return true
    }

    @discardableResult
    mutating func placeText(_ text: PhotoText, center: PhotoPoint, rotation: Double) -> Bool {
        guard let source = PhotoTextLayout.raster(text) else { return false }
        let box = PhotoBox(center: center, width: Double(text.width), height: Double(text.height), rotation: rotation)
        return place(source, in: box, text: text)
    }

    /// Applies a new size or angle. Text is drawn again at the new size so it stays sharp.
    @discardableResult
    mutating func reshape(to box: PhotoBox) -> Bool {
        if var text = self.text {
            let factor = box.width / Double(max(1, text.width))
            if abs(factor - 1) > 0.0005 {
                text.fontSize = max(1, text.fontSize * factor)
                text.width = max(1, Int((Double(text.width) * factor).rounded()))
                text.height = max(1, Int((Double(text.height) * factor).rounded()))
                guard PhotoRaster.isValidSize(text.width, text.height) else { return false }
                text.height = min(PhotoRaster.maxSide, max(text.height, PhotoTextLayout.neededHeight(text)))
            }
            return placeText(text, center: box.center, rotation: box.rotation)
        }
        return place(sourceRaster, in: box)
    }
}

// MARK: - Handle geometry

enum PhotoHandle: Equatable {
    case resize(Int)
    case rotate(Int)
}

/// Where the corner squares and rotation arrows sit on screen.
struct PhotoHandleLayout {
    static let square: CGFloat = 9
    static let arrowOffset: CGFloat = 17

    let corners: [CGPoint]
    let center: CGPoint
    let rotation: CGFloat

    func arrowCenter(_ index: Int) -> CGPoint {
        let (sx, sy) = PhotoBox.corners[index]
        let offset = Self.arrowOffset * 0.72
        let lx = CGFloat(sx) * offset, ly = CGFloat(sy) * offset
        let c = cos(rotation), s = sin(rotation)
        let corner = corners[index]
        return CGPoint(x: corner.x + lx * c - ly * s, y: corner.y + lx * s + ly * c)
    }

    func hit(_ point: CGPoint) -> PhotoHandle? {
        func distance(_ other: CGPoint) -> CGFloat { hypot(point.x - other.x, point.y - other.y) }
        if let index = corners.indices.min(by: { distance(corners[$0]) < distance(corners[$1]) }),
           distance(corners[index]) <= 8 {
            return .resize(index)
        }
        for index in corners.indices where distance(arrowCenter(index)) <= 11 {
            return .rotate(index)
        }
        return nil
    }

    func draw(in context: CGContext, hovered: PhotoHandle?) {
        let accent = NSColor(srgbRed: 0.29, green: 0.53, blue: 0.85, alpha: 1)
        context.saveGState()
        defer { context.restoreGState() }

        context.setLineWidth(1.5)
        context.setStrokeColor(accent.cgColor)
        context.addLines(between: corners)
        context.closePath()
        context.strokePath()

        for index in corners.indices {
            drawArrow(context, index: index, active: hovered == .rotate(index))
        }
        for index in corners.indices {
            let side = Self.square
            let corner = corners[index]
            context.saveGState()
            context.translateBy(x: corner.x, y: corner.y)
            context.rotate(by: rotation)
            let rect = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
            context.setFillColor((hovered == .resize(index) ? accent : NSColor.white).cgColor)
            context.fill(rect)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.75).cgColor)
            context.setLineWidth(1)
            context.stroke(rect)
            context.restoreGState()
        }
    }

    /// A curved arrow with a head on each end, bending around the corner.
    private func drawArrow(_ context: CGContext, index: Int, active: Bool) {
        let (sx, sy) = PhotoBox.corners[index]
        let outward = atan2(CGFloat(sy), CGFloat(sx)) + rotation
        let middle = arrowCenter(index)
        let radius: CGFloat = 9
        let pivot = CGPoint(x: middle.x - cos(outward) * radius, y: middle.y - sin(outward) * radius)
        let spread: CGFloat = 0.85
        let start = outward - spread, end = outward + spread
        func at(_ angle: CGFloat) -> CGPoint { CGPoint(x: pivot.x + cos(angle) * radius, y: pivot.y + sin(angle) * radius) }

        let path = CGMutablePath()
        path.addArc(center: pivot, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        for (angle, direction) in [(start, CGFloat(-1)), (end, CGFloat(1))] {
            let tip = at(angle)
            let heading = angle + direction * .pi / 2
            for side: CGFloat in [-0.7, 0.7] {
                path.move(to: tip)
                path.addLine(to: CGPoint(x: tip.x - cos(heading + side) * 4.5, y: tip.y - sin(heading + side) * 4.5))
            }
        }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.addPath(path)
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.8).cgColor)
        context.setLineWidth(4)
        context.strokePath()
        context.addPath(path)
        context.setStrokeColor((active ? NSColor.systemYellow : NSColor.white).cgColor)
        context.setLineWidth(1.8)
        context.strokePath()
    }
}

@MainActor
enum PhotoHandleCursor {
    private static var cache: [Int: NSCursor] = [:]

    static func resize(angle: CGFloat) -> NSCursor {
        let step = ((Int((angle * 180 / .pi / 15).rounded()) % 12) + 12) % 12
        if let cached = cache[step] { return cached }
        let direction = -CGFloat(step) * 15 * .pi / 180
        let cursor = make { path in
            let c = CGPoint(x: 12, y: 12)
            for sign: CGFloat in [1, -1] {
                let heading = direction + (sign < 0 ? .pi : 0)
                let tip = CGPoint(x: c.x + cos(heading) * 9, y: c.y + sin(heading) * 9)
                path.move(to: c)
                path.line(to: tip)
                for side: CGFloat in [-0.7, 0.7] {
                    path.move(to: tip)
                    path.line(to: CGPoint(x: tip.x - cos(heading + side) * 5, y: tip.y - sin(heading + side) * 5))
                }
            }
        }
        cache[step] = cursor
        return cursor
    }

    static let rotate: NSCursor = make { path in
        let c = NSPoint(x: 12, y: 12)
        path.appendArc(withCenter: c, radius: 7, startAngle: 30, endAngle: 300)
        let angle = 300 * CGFloat.pi / 180
        let tip = NSPoint(x: c.x + cos(angle) * 7, y: c.y + sin(angle) * 7)
        let heading = angle + .pi / 2
        for side: CGFloat in [-0.7, 0.7] {
            path.move(to: tip)
            path.line(to: NSPoint(x: tip.x - cos(heading + side) * 5, y: tip.y - sin(heading + side) * 5))
        }
    }

    private static func make(_ build: @escaping (NSBezierPath) -> Void) -> NSCursor {
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
            let path = NSBezierPath()
            build(path)
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.white.setStroke()
            path.lineWidth = 4
            path.stroke()
            NSColor.black.setStroke()
            path.lineWidth = 1.8
            path.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 12, y: 12))
    }
}

// MARK: - Text box editor

@MainActor
protocol PhotoTextEditorHost: AnyObject {
    func textEditorChanged(_ editor: PhotoTextEditor)
    func textEditorDragged(_ editor: PhotoTextEditor, handle: PhotoTextHandle, from start: PhotoTextDraft, by delta: CGSize)
    func textEditorWantsToFinish(_ editor: PhotoTextEditor)
    func textEditorWantsToSave(_ editor: PhotoTextEditor)
    var textEditorDraft: PhotoTextDraft? { get }
}

/// Which part of the text box is dragged. Zero on both axes moves it.
struct PhotoTextHandle: Equatable {
    var x = 0
    var y = 0
    static let move = PhotoTextHandle()
    static let all = [(-1, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)].map { PhotoTextHandle(x: $0.0, y: $0.1) }
}

private final class PhotoTextView: NSTextView {
    weak var editor: PhotoTextEditor?
    private let ownUndo = UndoManager()

    override var undoManager: UndoManager? { ownUndo }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if event.keyCode == 53 || (isReturn && event.modifierFlags.contains(.command)), !hasMarkedText() {
            if let editor { editor.host?.textEditorWantsToFinish(editor) }
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if window?.firstResponder === self, flags == .command, event.charactersIgnoringModifiers?.lowercased() == "s", let editor {
            editor.host?.textEditorWantsToSave(editor)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func scrollWheel(with event: NSEvent) { editor?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { editor?.magnify(with: event) }
}

/// Holds the text view in image pixels and scales it to the canvas zoom.
private final class PhotoTextHolder: NSView {
    override var isFlipped: Bool { true }
}

final class PhotoTextEditorLayer: NSView {
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// In-place editor for a Photo text box. Drag the strip above the text or the border to move it,
/// and drag a square handle to resize it.
@MainActor
final class PhotoTextEditor: NSView, NSTextViewDelegate {
    static let stripHeight: CGFloat = 13
    static let border: CGFloat = 4
    static let margin: CGFloat = 6

    let draftID: UUID
    weak var host: PhotoTextEditorHost?
    private let holder = PhotoTextHolder()
    private let textView: PhotoTextView
    private let placeholder = NSTextField(labelWithString: "Type text")
    private var style: PhotoText?
    private var drag: (handle: PhotoTextHandle, start: CGPoint, draft: PhotoTextDraft)?
    private var closing = false

    var string: String { textView.string }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(draft: PhotoTextDraft) {
        draftID = draft.id
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 200, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = PhotoTextLayout.padding
        layout.addTextContainer(container)
        textView = PhotoTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 24), textContainer: container)
        super.init(frame: .zero)

        textView.editor = self
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        textView.textContainerInset = PhotoTextLayout.inset
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.textStorage?.setAttributedString(NSAttributedString(string: draft.text.string, attributes: PhotoTextLayout.attributes(draft.text)))
        textView.delegate = self

        holder.clipsToBounds = true
        holder.addSubview(textView)
        addSubview(holder)
        placeholder.lineBreakMode = .byClipping
        placeholder.isHidden = !draft.text.string.isEmpty
        addSubview(placeholder)
    }

    required init?(coder: NSCoder) { nil }

    /// Outer frame for a text box drawn at `content` in a flipped view.
    static func outerFrame(around content: CGRect) -> CGRect {
        let side = border + margin
        return CGRect(x: content.minX - side, y: content.minY - side - stripHeight,
                      width: content.width + side * 2, height: content.height + side * 2 + stripHeight)
    }

    private var chrome: CGRect { bounds.insetBy(dx: Self.margin, dy: Self.margin) }
    private var content: CGRect {
        let box = chrome
        return CGRect(x: box.minX + Self.border, y: box.minY + Self.stripHeight + Self.border,
                      width: max(1, box.width - Self.border * 2), height: max(1, box.height - Self.stripHeight - Self.border * 2))
    }
    private var strip: CGRect { CGRect(x: chrome.minX, y: chrome.minY, width: chrome.width, height: Self.stripHeight) }

    private func position(of handle: PhotoTextHandle) -> CGPoint {
        let box = chrome
        let x = handle.x < 0 ? box.minX : (handle.x > 0 ? box.maxX : box.midX)
        let y = handle.y < 0 ? box.minY : (handle.y > 0 ? box.maxY : box.midY)
        return CGPoint(x: x, y: y)
    }

    private func handle(at point: CGPoint) -> PhotoTextHandle? {
        PhotoTextHandle.all.first { handle in
            let p = position(of: handle)
            return abs(point.x - p.x) <= 7 && abs(point.y - p.y) <= 7
        }
    }

    func place(content frame: CGRect, text: PhotoText) {
        let outer = Self.outerFrame(around: frame)
        if self.frame != outer { self.frame = outer }
        let area = content
        holder.frame = area
        let pixels = NSSize(width: text.width, height: text.height)
        if holder.bounds.size != pixels { holder.setBoundsSize(pixels) }
        textView.frame = NSRect(origin: .zero, size: pixels)

        if style?.fontName != text.fontName || style?.fontSize != text.fontSize || style?.color != text.color
            || style?.bold != text.bold || style?.italic != text.italic
            || style?.underline != text.underline || style?.strikethrough != text.strikethrough {
            let attributes = PhotoTextLayout.attributes(text)
            textView.font = text.font
            let color = PhotoImageIO.nsColor(text.color)
            textView.textColor = color
            textView.insertionPointColor = color
            textView.typingAttributes = attributes
            let selected = textView.selectedRange()
            textView.textStorage?.setAttributedString(NSAttributedString(string: textView.string, attributes: attributes))
            textView.setSelectedRange(selected)
            placeholder.textColor = color.withAlphaComponent(0.45)
        }
        style = text

        let zoom = area.width / CGFloat(max(1, text.width))
        let size = max(1, CGFloat(text.fontSize) * zoom)
        if placeholder.font?.pointSize != size || placeholder.font?.fontName != text.font.fontName {
            placeholder.font = NSFont(descriptor: text.font.fontDescriptor, size: size) ?? .systemFont(ofSize: size)
        }
        let left = (PhotoTextLayout.inset.width + PhotoTextLayout.padding) * zoom
        placeholder.frame = CGRect(x: area.minX + left - 2, y: area.minY + PhotoTextLayout.inset.height * zoom,
                                   width: max(1, area.width - left * 2), height: placeholder.intrinsicContentSize.height)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    func focus() {
        guard !closing, let window, superview != nil else { return }
        if window.firstResponder !== textView { window.makeFirstResponder(textView) }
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

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if handle(at: local) != nil { return self }
        guard chrome.contains(local) else { return nil }
        if content.contains(local) { return textView }
        return self
    }

    override func resetCursorRects() {
        let box = chrome
        let area = content
        addCursorRect(CGRect(x: box.minX, y: box.minY, width: box.width, height: area.minY - box.minY), cursor: .openHand)
        addCursorRect(CGRect(x: box.minX, y: area.maxY, width: box.width, height: box.maxY - area.maxY), cursor: .openHand)
        addCursorRect(CGRect(x: box.minX, y: area.minY, width: area.minX - box.minX, height: area.height), cursor: .openHand)
        addCursorRect(CGRect(x: area.maxX, y: area.minY, width: box.maxX - area.maxX, height: area.height), cursor: .openHand)
        for handle in PhotoTextHandle.all {
            let p = position(of: handle)
            let angle = atan2(CGFloat(handle.y), CGFloat(handle.x))
            addCursorRect(CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12), cursor: PhotoHandleCursor.resize(angle: angle))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let draft = host?.textEditorDraft else { return }
        let local = convert(event.locationInWindow, from: nil)
        let grabbed = handle(at: local) ?? .move
        drag = (grabbed, event.locationInWindow, draft)
        if grabbed == .move { NSCursor.closedHand.set() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = event.locationInWindow
        host?.textEditorDragged(self, handle: drag.handle, from: drag.draft,
                                by: CGSize(width: point.x - drag.start.x, height: drag.start.y - point.y))
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        window?.invalidateCursorRects(for: self)
        if window?.firstResponder !== textView { window?.makeFirstResponder(textView) }
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) { superview?.superview?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { superview?.superview?.magnify(with: event) }

    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !textView.string.isEmpty
        guard !closing else { return }
        host?.textEditorChanged(self)
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.systemBlue
        let box = chrome
        let outline = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
        NSColor(white: 0.5, alpha: 0.12).setFill()
        outline.fill()

        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        accent.withAlphaComponent(0.9).setFill()
        strip.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.setFill()
        for column in -3...3 {
            CGRect(x: box.midX + CGFloat(column) * 5 - 1, y: strip.midY - 1, width: 2, height: 2).fill()
        }
        accent.setStroke()
        outline.lineWidth = 1.5
        outline.stroke()

        for handle in PhotoTextHandle.all {
            let p = position(of: handle)
            let square = CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)
            NSColor.white.setFill()
            square.fill()
            accent.setStroke()
            let path = NSBezierPath(rect: square)
            path.lineWidth = 1
            path.stroke()
        }
    }
}
