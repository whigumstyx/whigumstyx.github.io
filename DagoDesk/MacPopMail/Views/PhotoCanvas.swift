import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PhotoCanvas: NSViewRepresentable {
    var document: PhotoDocument
    var visible: Bool
    var tool: PhotoTool
    var revision: Int

    func makeNSView(context: Context) -> PhotoCanvasView {
        let view = PhotoCanvasView(document: document)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: PhotoCanvasView, context: Context) {
        view.attach(document)
        view.setVisible(visible)
        view.positionTextEditor()
        view.needsDisplay = true
    }

    static func dismantleNSView(_ view: PhotoCanvasView, coordinator: ()) {
        view.detach()
    }
}

@MainActor
final class PhotoCanvasView: NSView, PhotoTextEditorHost {
    private var document: PhotoDocument
    private var timer: Timer?
    private var phase: CGFloat = 0
    private var panStart: (point: CGPoint, pan: CGSize)?
    private var tracking: NSTrackingArea?
    private var spaceHeld = false
    private var visible = false
    private var outlinePath: (key: Int, path: CGPath)?
    private static let rulerSize: CGFloat = 18
    private var textEditor: PhotoTextEditor?
    private var textLayer: PhotoTextEditorLayer?
    private var handleDrag: HandleDrag?
    private var hoveredHandle: PhotoHandle?
    private var swallowsClick = false
    private var sourceImage: (raster: PhotoRaster, image: CGImage)?

    private struct HandleDrag {
        var handle: PhotoHandle
        var start: PhotoBox
        var origin: PhotoPoint
        var box: PhotoBox
        var layerID: UUID
    }

    /// Surround around the open image. #282828, rgb(40, 40, 40).
    private static let editorBackground = NSColor(srgbRed: 40.0 / 255.0, green: 40.0 / 255.0, blue: 40.0 / 255.0, alpha: 1)

    private static let checker: NSColor = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor(white: 0.78, alpha: 1).setFill()
            rect.fill()
            NSColor(white: 0.62, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 8, height: 8).fill()
            NSRect(x: 8, y: 8, width: 8, height: 8).fill()
            return true
        }
        return NSColor(patternImage: image)
    }()

    init(document: PhotoDocument) {
        self.document = document
        super.init(frame: .zero)
        clipsToBounds = true
        attach(document)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func attach(_ next: PhotoDocument) {
        if next !== document {
            document.redraw = nil
            document.syncTextEditor = nil
            removeTextEditor()
            handleDrag = nil
        }
        document = next
        next.redraw = { [weak self] in
            self?.positionTextEditor()
            self?.needsDisplay = true
            self?.updateTimer()
        }
        next.syncTextEditor = { [weak self] in self?.syncTextEditor() }
    }

    func detach() {
        timer?.invalidate()
        timer = nil
        document.redraw = nil
        document.syncTextEditor = nil
        finishTextLater()
    }

    private func finishTextLater() {
        guard document.textDraft != nil else { return }
        removeTextEditor()
        let owner = document
        DispatchQueue.main.async { owner.finishText() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        positionTextEditor()
    }

    func setVisible(_ shown: Bool) {
        visible = shown
        isHidden = !shown
        updateTimer()
        if !shown {
            finishTextLater()
            spaceHeld = false
            if let window, window.firstResponder === self { window.makeFirstResponder(nil) }
        }
    }

    /// Animates the selection outline only while one is shown.
    private func updateTimer() {
        let needed = visible && document.hasSelection && document.showSelection
        if needed, timer == nil {
            let next = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            next.tolerance = 0.02
            RunLoop.main.add(next, forMode: .common)
            timer = next
        } else if !needed, let timer {
            timer.invalidate()
            self.timer = nil
        }
    }

    private func tick() {
        guard document.hasSelection, document.showSelection else {
            updateTimer()
            return
        }
        guard NSApp.isActive, window?.isVisible == true else { return }
        phase = (phase + 1).truncatingRemainder(dividingBy: 8)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        let tool = PhotoSession.shared.tool
        let cursor: NSCursor = tool == .hand ? .openHand : (tool == .text ? .iBeam : .crosshair)
        addCursorRect(viewport, cursor: cursor)
    }

    // MARK: Geometry

    private var inset: CGFloat { document.showRulers ? Self.rulerSize : 0 }
    private var viewport: CGRect {
        CGRect(x: inset, y: inset, width: max(1, bounds.width - inset), height: max(1, bounds.height - inset))
    }
    private var scale: CGFloat { CGFloat(document.zoom) }

    private var imageOrigin: CGPoint {
        let port = viewport
        let w = CGFloat(document.width) * scale
        let h = CGFloat(document.height) * scale
        return CGPoint(x: (port.midX - w / 2 + document.pan.width).rounded(), y: (port.midY - h / 2 + document.pan.height).rounded())
    }

    private var imageFrame: CGRect {
        CGRect(origin: imageOrigin, size: CGSize(width: CGFloat(document.width) * scale, height: CGFloat(document.height) * scale))
    }

    private func imagePoint(_ view: CGPoint) -> PhotoPoint {
        let origin = imageOrigin
        return PhotoPoint(Double((view.x - origin.x) / scale), Double((view.y - origin.y) / scale))
    }

    private func viewPoint(_ point: PhotoPoint) -> CGPoint {
        let origin = imageOrigin
        return CGPoint(x: origin.x + CGFloat(point.x) * scale, y: origin.y + CGFloat(point.y) * scale)
    }

    private func viewRect(_ rect: PhotoRect) -> CGRect {
        let origin = viewPoint(PhotoPoint(Double(rect.x), Double(rect.y)))
        return CGRect(x: origin.x, y: origin.y, width: CGFloat(rect.width) * scale, height: CGFloat(rect.height) * scale)
    }

    private func fitIfNeeded() {
        guard document.needsFit, bounds.width > 50, bounds.height > 50 else { return }
        document.needsFit = false
        let port = viewport
        let fit = min((port.width - 72) / CGFloat(document.width), (port.height - 72) / CGFloat(document.height))
        let value = PhotoMath.clamp(Double(min(fit, 2)), 0.02, 32)
        document.pan = .zero
        DispatchQueue.main.async { [weak self] in self?.document.setZoom(value) }
    }

    private func zoom(to value: Double, around anchor: CGPoint) {
        let origin = imageOrigin
        let ix = (anchor.x - origin.x) / scale
        let iy = (anchor.y - origin.y) / scale
        document.setZoom(value)
        let port = viewport
        let w = CGFloat(document.width) * scale, h = CGFloat(document.height) * scale
        let nx = anchor.x - ix * scale, ny = anchor.y - iy * scale
        document.pan = CGSize(width: nx - (port.midX - w / 2), height: ny - (port.midY - h / 2))
        positionTextEditor()
        needsDisplay = true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        fitIfNeeded()
        Self.editorBackground.setFill()
        bounds.fill()

        context.saveGState()
        context.clip(to: viewport)
        drawImage(context)
        drawOverlays(context)
        context.restoreGState()

        if document.showRulers { drawRulers(context) }
    }

    private func drawImage(_ context: CGContext) {
        let frame = imageFrame
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 2), blur: 10, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        context.setFillColor(NSColor.darkGray.cgColor)
        context.fill(frame)
        context.restoreGState()
        Self.checker.setFill()
        frame.fill()

        context.saveGState()
        context.clip(to: frame)
        context.interpolationQuality = scale >= 2 ? .none : .medium
        // Isolate the layers so their blend modes mix with one another and not with the checkerboard.
        let isolate = document.state.layers.contains { $0.visible && $0.blend != .normal }
        if isolate { context.beginTransparencyLayer(in: frame, auxiliaryInfo: nil) }
        let activeID = document.state.activeID
        let editing = document.textDraft?.layerID
        for layer in document.state.layers where PhotoImageIO.shows(layer) && layer.id != editing {
            if let drag = handleDrag, drag.layerID == layer.id, let image = previewImage(layer) {
                let box = drag.box
                let center = viewPoint(box.center)
                context.saveGState()
                context.setAlpha(CGFloat(layer.opacity * layer.fill))
                context.setBlendMode(PhotoImageIO.blendMode(layer.blend))
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: CGFloat(box.radians))
                context.scaleBy(x: 1, y: -1)
                let w = CGFloat(box.width) * scale, h = CGFloat(box.height) * scale
                context.draw(image, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                context.restoreGState()
                continue
            }
            if handleDrag == nil, document.pending == nil, let effect = document.effectImage(for: layer) {
                let target = viewRect(PhotoRect(x: effect.x, y: effect.y, width: effect.width, height: effect.height))
                context.saveGState()
                context.setAlpha(CGFloat(layer.opacity))
                context.setBlendMode(.normal)
                context.translateBy(x: target.minX, y: target.maxY)
                context.scaleBy(x: 1, y: -1)
                context.draw(effect.image, in: CGRect(origin: .zero, size: target.size))
                context.restoreGState()
            }
            guard layer.fill > 0, let image = document.image(for: layer) else { continue }
            context.saveGState()
            context.setAlpha(CGFloat(layer.opacity * layer.fill))
            context.setBlendMode(PhotoImageIO.blendMode(layer.blend))
            let target = viewRect(layer.frame)
            if layer.id == activeID, let pending = document.pending {
                context.translateBy(x: target.midX, y: target.midY)
                context.rotate(by: CGFloat(pending.rotate * .pi / 180))
                context.scaleBy(x: CGFloat(pending.scaleX), y: CGFloat(pending.scaleY))
                context.translateBy(x: -target.midX, y: -target.midY)
            }
            context.translateBy(x: target.minX, y: target.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: target.size))
            context.restoreGState()
        }
        if isolate { context.endTransparencyLayer() }
        context.restoreGState()
    }

    private func drawOverlays(_ context: CGContext) {
        let frame = imageFrame
        if document.showGrid { drawGrid(context, frame) }

        let handles = handleLayout()
        if document.showLayerBounds, handles == nil, document.textDraft == nil {
            let layer = document.activeLayer
            let target = viewRect(layer.frame)
            context.saveGState()
            if let pending = document.pending {
                context.translateBy(x: target.midX, y: target.midY)
                context.rotate(by: CGFloat(pending.rotate * .pi / 180))
                context.scaleBy(x: CGFloat(pending.scaleX), y: CGFloat(pending.scaleY))
                context.translateBy(x: -target.midX, y: -target.midY)
            }
            context.setLineWidth(1)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.7).cgColor)
            context.stroke(target.insetBy(dx: -0.5, dy: -0.5))
            context.setStrokeColor(NSColor.systemYellow.cgColor)
            context.setLineDash(phase: 0, lengths: [4, 4])
            context.stroke(target.insetBy(dx: -0.5, dy: -0.5))
            context.restoreGState()
        }

        if document.showSelection, !document.selectionOutline.isEmpty {
            let path = selectionPath()
            var transform = CGAffineTransform(translationX: frame.minX, y: frame.minY).scaledBy(x: scale, y: scale)
            if let moved = path.copy(using: &transform) { strokeAnts(context, moved) }
        }

        let overlay = document.overlay
        if let rect = overlay.rect {
            let box = viewRect(rect)
            let path = overlay.ellipse ? CGPath(ellipseIn: box, transform: nil) : CGPath(rect: box, transform: nil)
            strokeAnts(context, path)
        }
        if overlay.path.count > 1 {
            let path = CGMutablePath()
            path.addLines(between: overlay.path.map(viewPoint))
            strokeAnts(context, path)
        }
        if let (a, b) = overlay.line {
            let path = CGMutablePath()
            path.move(to: viewPoint(a))
            path.addLine(to: viewPoint(b))
            path.addEllipse(in: CGRect(x: viewPoint(a).x - 4, y: viewPoint(a).y - 4, width: 8, height: 8))
            path.addEllipse(in: CGRect(x: viewPoint(b).x - 4, y: viewPoint(b).y - 4, width: 8, height: 8))
            strokeAnts(context, path)
        }
        if let crop = document.cropRect { drawCrop(context, viewRect(crop), frame) }
        if let handles {
            handles.draw(in: context, hovered: handleDrag?.handle ?? hoveredHandle)
            if let drag = handleDrag { drawHandleReadout(drag, near: handles) }
        }

        let session = PhotoSession.shared
        if session.tool == .clone, let source = document.cloneSource {
            let p = viewPoint(source)
            let path = CGMutablePath()
            path.addEllipse(in: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
            path.move(to: CGPoint(x: p.x - 9, y: p.y)); path.addLine(to: CGPoint(x: p.x + 9, y: p.y))
            path.move(to: CGPoint(x: p.x, y: p.y - 9)); path.addLine(to: CGPoint(x: p.x, y: p.y + 9))
            strokeAnts(context, path)
        }
        if session.tool.isPaint, let hover = document.hover {
            let radius = CGFloat(session.options.brushSize) / 2 * scale
            if radius >= 2 {
                let p = viewPoint(hover)
                let box = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
                let path = session.options.squareBrush ? CGPath(rect: box, transform: nil) : CGPath(ellipseIn: box, transform: nil)
                context.setLineWidth(1)
                context.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor)
                context.addPath(path)
                context.strokePath()
            }
        }
    }

    private func previewImage(_ layer: PhotoLayer) -> CGImage? {
        let source = layer.sourceRaster
        if source.sharesStorage(with: layer.raster) { return document.image(for: layer) }
        if let sourceImage, sourceImage.raster.sharesStorage(with: source) { return sourceImage.image }
        guard let image = PhotoImageIO.cgImage(source) else { return nil }
        sourceImage = (source, image)
        return image
    }

    private func drawHandleReadout(_ drag: HandleDrag, near handles: PhotoHandleLayout) {
        let text: String
        switch drag.handle {
        case .resize: text = "\(Int(drag.box.width.rounded())) × \(Int(drag.box.height.rounded()))"
        case .rotate: text = String(format: "%.1f°", PhotoBox.normalized(drag.box.rotation))
        }
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = label.size()
        let bottom = handles.corners.map(\.y).max() ?? handles.center.y
        let port = viewport
        let x = min(max(port.minX + 6, handles.center.x - size.width / 2), port.maxX - size.width - 6)
        let y = min(bottom + 28, port.maxY - size.height - 8)
        NSColor.black.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: CGRect(x: x - 5, y: y - 2, width: size.width + 10, height: size.height + 4), xRadius: 4, yRadius: 4).fill()
        label.draw(at: NSPoint(x: x, y: y))
    }

    private func strokeAnts(_ context: CGContext, _ path: CGPath) {
        context.saveGState()
        context.setLineWidth(1)
        context.setStrokeColor(NSColor.white.cgColor)
        context.addPath(path)
        context.strokePath()
        context.setStrokeColor(NSColor.black.cgColor)
        context.setLineDash(phase: phase, lengths: [4, 4])
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    private func selectionPath() -> CGPath {
        let key = document.revision
        if let outlinePath, outlinePath.key == key { return outlinePath.path }
        let path = CGMutablePath()
        for edge in document.selectionOutline {
            path.move(to: CGPoint(x: Int(edge.x0), y: Int(edge.y0)))
            path.addLine(to: CGPoint(x: Int(edge.x1), y: Int(edge.y1)))
        }
        outlinePath = (key, path)
        return path
    }

    private func drawGrid(_ context: CGContext, _ frame: CGRect) {
        var step = 10.0
        while step * document.zoom < 12 { step *= 2 }
        context.saveGState()
        context.setStrokeColor(NSColor(white: 0.5, alpha: 0.45).cgColor)
        context.setLineWidth(0.5)
        var x = 0.0
        while x <= Double(document.width) {
            let vx = frame.minX + CGFloat(x) * scale
            context.move(to: CGPoint(x: vx, y: frame.minY)); context.addLine(to: CGPoint(x: vx, y: frame.maxY))
            x += step
        }
        var y = 0.0
        while y <= Double(document.height) {
            let vy = frame.minY + CGFloat(y) * scale
            context.move(to: CGPoint(x: frame.minX, y: vy)); context.addLine(to: CGPoint(x: frame.maxX, y: vy))
            y += step
        }
        context.strokePath()
        context.restoreGState()
    }

    private func drawCrop(_ context: CGContext, _ box: CGRect, _ frame: CGRect) {
        let shade = CGMutablePath()
        shade.addRect(frame)
        shade.addRect(box)
        context.addPath(shade)
        context.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        context.fillPath(using: .evenOdd)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1)
        context.stroke(box)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
        for i in 1...2 {
            let t = CGFloat(i) / 3
            context.move(to: CGPoint(x: box.minX + box.width * t, y: box.minY)); context.addLine(to: CGPoint(x: box.minX + box.width * t, y: box.maxY))
            context.move(to: CGPoint(x: box.minX, y: box.minY + box.height * t)); context.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * t))
        }
        context.strokePath()
    }

    private func drawRulers(_ context: CGContext) {
        let size = Self.rulerSize
        let background = NSColor(white: 0.2, alpha: 1)
        background.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: size).fill()
        NSRect(x: 0, y: 0, width: size, height: bounds.height).fill()

        let origin = imageOrigin
        let steps: [Double] = [1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 5000, 10000]
        let major = steps.first { $0 * document.zoom >= 60 } ?? 10000
        let minor = major / 5
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .regular),
            .foregroundColor: NSColor(white: 0.7, alpha: 1)
        ]
        context.saveGState()
        context.setStrokeColor(NSColor(white: 0.55, alpha: 1).cgColor)
        context.setLineWidth(1)

        func ticks(length: CGFloat, offset: CGFloat, vertical: Bool) {
            let first = Int(floor(Double((size - offset) / scale) / minor))
            let last = Int(ceil(Double((length - offset) / scale) / minor))
            guard last >= first, last - first < 2000 else { return }
            for index in first...last {
                let value = Double(index) * minor
                let position = (offset + CGFloat(value) * scale).rounded() + 0.5
                guard position >= size else { continue }
                let isMajor = index % 5 == 0
                let tick: CGFloat = isMajor ? size : 4
                if vertical {
                    context.move(to: CGPoint(x: size - tick, y: position)); context.addLine(to: CGPoint(x: size, y: position))
                } else {
                    context.move(to: CGPoint(x: position, y: size - tick)); context.addLine(to: CGPoint(x: position, y: size))
                }
                if isMajor {
                    let label = NSAttributedString(string: "\(Int(value.rounded()))", attributes: attributes)
                    if vertical {
                        NSGraphicsContext.saveGraphicsState()
                        let rotate = NSAffineTransform()
                        rotate.translateX(by: 1, yBy: position + 2 + label.size().width)
                        rotate.rotate(byDegrees: -90)
                        rotate.concat()
                        label.draw(at: .zero)
                        NSGraphicsContext.restoreGraphicsState()
                    } else {
                        label.draw(at: NSPoint(x: position + 2, y: 0))
                    }
                }
            }
        }
        ticks(length: bounds.width, offset: origin.x, vertical: false)
        ticks(length: bounds.height, offset: origin.y, vertical: true)
        context.strokePath()
        context.restoreGState()

        NSColor(white: 0.1, alpha: 1).setFill()
        NSRect(x: 0, y: size - 1, width: bounds.width, height: 1).fill()
        NSRect(x: size - 1, y: 0, width: 1, height: bounds.height).fill()
        background.setFill()
        NSRect(x: 0, y: 0, width: size - 1, height: size - 1).fill()

        if let hover = document.hover {
            let p = viewPoint(hover)
            NSColor(red: 0.29, green: 0.53, blue: 0.85, alpha: 1).setFill()
            if p.x > size { NSRect(x: p.x, y: 0, width: 1.5, height: size).fill() }
            if p.y > size { NSRect(x: 0, y: p.y, width: size, height: 1.5).fill() }
        }
    }

    // MARK: Input

    private func modifiers(_ event: NSEvent) -> PhotoModifiers {
        let flags = event.modifierFlags
        return PhotoModifiers(shift: flags.contains(.shift), option: flags.contains(.option), command: flags.contains(.command) || flags.contains(.control))
    }

    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    override func mouseDown(with event: NSEvent) {
        swallowsClick = false
        if document.textDraft != nil {
            document.finishText()
            window?.makeFirstResponder(self)
            swallowsClick = true
            return
        }
        window?.makeFirstResponder(self)
        let view = location(event)
        guard viewport.contains(view) else { return }
        let tool = PhotoSession.shared.tool
        if tool == .hand || spaceHeld {
            panStart = (view, document.pan)
            NSCursor.closedHand.set()
            return
        }
        if tool == .zoom {
            let factor = event.modifierFlags.contains(.option) ? 0.8 : 1.25
            zoom(to: document.zoom * factor, around: view)
            return
        }
        let point = imagePoint(view)
        if let handle = handleLayout()?.hit(view) {
            let layer = document.activeLayer
            if layer.locked {
                PhotoSession.shared.status = "The active layer is locked."
                return
            }
            let box = layer.box
            handleDrag = HandleDrag(handle: handle, start: box, origin: point, box: box, layerID: layer.id)
            needsDisplay = true
            return
        }
        if tool == .move, event.clickCount == 2, document.dialog == nil, let layer = document.textLayer(at: point) {
            PhotoSession.shared.tool = .text
            document.beginText(at: point, editing: layer)
            swallowsClick = true
            return
        }
        if tool != .move, document.handlesPinned {
            document.handlesPinned = false
            needsDisplay = true
        }
        document.pointerDown(point, modifiers(event), clickCount: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) {
        let view = location(event)
        if swallowsClick { return }
        if handleDrag != nil {
            document.hover = imagePoint(view)
            continueHandleDrag(imagePoint(view), shift: event.modifierFlags.contains(.shift))
            return
        }
        if let start = panStart {
            document.pan = CGSize(width: start.pan.width + view.x - start.point.x, height: start.pan.height + view.y - start.point.y)
            needsDisplay = true
            return
        }
        let point = imagePoint(view)
        document.hover = point
        document.pointerDragged(point, modifiers(event))
    }

    override func mouseUp(with event: NSEvent) {
        if swallowsClick {
            swallowsClick = false
            textEditor?.focus()
            return
        }
        if let drag = handleDrag {
            handleDrag = nil
            sourceImage = nil
            if drag.box != drag.start, document.activeLayer.id == drag.layerID {
                switch drag.handle {
                case .resize: document.reshapeActiveLayer(to: drag.box, title: "Scale Layer")
                case .rotate: document.reshapeActiveLayer(to: drag.box, title: "Rotate Layer")
                }
            }
            needsDisplay = true
            return
        }
        if let textEditor {
            textEditor.focus()
            return
        }
        if panStart != nil {
            panStart = nil
            window?.invalidateCursorRects(for: self)
            return
        }
        document.pointerUp(imagePoint(location(event)), modifiers(event))
    }

    override func otherMouseDown(with event: NSEvent) { panStart = (location(event), document.pan) }
    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { panStart = nil }

    // Control-click arrives as a right click on some setups; treat it like a press.
    override func rightMouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { mouseDown(with: event) } else { super.rightMouseDown(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        let view = location(event)
        document.hover = viewport.contains(view) ? imagePoint(view) : nil
        let handles = viewport.contains(view) ? handleLayout() : nil
        let hit = handles?.hit(view)
        if hit != hoveredHandle {
            hoveredHandle = hit
            needsDisplay = true
            if hit == nil { window?.invalidateCursorRects(for: self) }
        }
        if let hit, let handles {
            switch hit {
            case .resize(let index):
                let corner = handles.corners[index]
                PhotoHandleCursor.resize(angle: atan2(corner.y - handles.center.y, corner.x - handles.center.x)).set()
            case .rotate:
                PhotoHandleCursor.rotate.set()
            }
        }
        if PhotoSession.shared.tool.isPaint || document.showRulers { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        document.hover = nil
        hoveredHandle = nil
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        window?.invalidateCursorRects(for: self)
    }

    override func scrollWheel(with event: NSEvent) {
        let flags = event.modifierFlags
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        if flags.contains(.command) || flags.contains(.control) {
            let delta = Double(event.scrollingDeltaY * unit)
            zoom(to: document.zoom * pow(1.01, delta), around: location(event))
            return
        }
        var dx = event.scrollingDeltaX * unit
        var dy = event.scrollingDeltaY * unit
        if flags.contains(.shift), dx == 0 { dx = dy; dy = 0 }
        document.pan = CGSize(width: document.pan.width + dx, height: document.pan.height + dy)
        positionTextEditor()
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        zoom(to: document.zoom * (1 + Double(event.magnification)), around: location(event))
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 { spaceHeld = true; return }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceHeld = false; return }
        super.keyUp(with: event)
    }

    // MARK: Corner handles

    private func handleLayout() -> PhotoHandleLayout? {
        let tool = PhotoSession.shared.tool
        guard tool == .move || document.handlesPinned, document.dialog == nil, document.pending == nil,
              document.cropRect == nil, document.textDraft == nil else { return nil }
        let layer = document.activeLayer
        guard layer.visible, !layer.locked else { return nil }
        let box = handleDrag?.box ?? layer.box
        return PhotoHandleLayout(corners: (0..<4).map { viewPoint(box.corner($0)) },
                                 center: viewPoint(box.center), rotation: CGFloat(box.radians))
    }

    private func continueHandleDrag(_ point: PhotoPoint, shift: Bool) {
        guard var drag = handleDrag else { return }
        let start = drag.start
        var box = start
        switch drag.handle {
        case .resize(let index):
            let (sx, sy) = PhotoBox.corners[index]
            let anchor = start.corner((index + 2) % 4)
            let local = start.local(point)
            let grabbed = start.local(drag.origin)
            let dx = (local.x - grabbed.x) * sx, dy = (local.y - grabbed.y) * sy
            let w = start.width, h = start.height
            let projected = ((w + dx) * w + (h + dy) * h) / max(1, w * w + h * h)
            let smallest = max(4 / min(w, h), 8 / Double(scale) / max(w, h))
            var factor = max(min(smallest, 1), projected)
            box.width = w * factor
            box.height = h * factor
            while !box.fits && factor > 0.01 {
                factor *= 0.97
                box.width = w * factor
                box.height = h * factor
            }
            let offset = PhotoBox(center: anchor, width: box.width, height: box.height, rotation: start.rotation)
            box.center = offset.point(sx * box.width / 2, sy * box.height / 2)
        case .rotate:
            let c = start.center
            let a = atan2(drag.origin.y - c.y, drag.origin.x - c.x)
            let b = atan2(point.y - c.y, point.x - c.x)
            var angle = start.rotation + (b - a) * 180 / .pi
            if shift { angle = (angle / 15).rounded() * 15 }
            box.rotation = PhotoBox.normalized(angle)
            guard box.fits else { return }
        }
        drag.box = box
        handleDrag = drag
        needsDisplay = true
    }

    // MARK: Text box

    var textEditorDraft: PhotoTextDraft? { document.textDraft }

    private func syncTextEditor() {
        guard let draft = document.textDraft else {
            removeTextEditor()
            needsDisplay = true
            return
        }
        if textEditor?.draftID != draft.id {
            removeTextEditor()
            let holder = PhotoTextEditorLayer(frame: viewport)
            addSubview(holder)
            let editor = PhotoTextEditor(draft: draft)
            editor.host = self
            holder.addSubview(editor)
            textLayer = holder
            textEditor = editor
            positionTextEditor()
            editor.focus()
            DispatchQueue.main.async { [weak self, weak editor] in
                guard let self, let editor, self.textEditor === editor else { return }
                editor.focus()
            }
            return
        }
        positionTextEditor()
    }

    private func removeTextEditor() {
        textEditor?.close()
        textEditor = nil
        textLayer?.removeFromSuperview()
        textLayer = nil
    }

    func positionTextEditor() {
        guard let editor = textEditor, let holder = textLayer, let draft = document.textDraft else { return }
        if holder.frame != viewport { holder.frame = viewport }
        let origin = viewPoint(PhotoPoint(draft.x, draft.y))
        let content = CGRect(x: origin.x - holder.frame.minX, y: origin.y - holder.frame.minY,
                             width: CGFloat(draft.text.width) * scale, height: CGFloat(draft.text.height) * scale)
        editor.place(content: content, text: draft.text)
    }

    func textEditorChanged(_ editor: PhotoTextEditor) {
        guard editor === textEditor else { return }
        let string = editor.string
        document.updateText { $0.text.string = string }
    }

    func textEditorDragged(_ editor: PhotoTextEditor, handle: PhotoTextHandle, from start: PhotoTextDraft, by delta: CGSize) {
        guard editor === textEditor else { return }
        let dx = Double(delta.width / scale), dy = Double(delta.height / scale)
        document.updateText { draft in
            if handle == .move {
                draft.x = (start.x + dx).rounded()
                draft.y = (start.y + dy).rounded()
                return
            }
            if handle.x != 0 {
                let width = Int((Double(start.text.width) + dx * Double(handle.x)).rounded())
                draft.text.width = min(PhotoRaster.maxSide, max(PhotoTextLayout.minimumWidth(draft.text), width))
                draft.x = handle.x < 0 ? start.x + Double(start.text.width - draft.text.width) : start.x
            }
            if handle.y != 0 {
                let height = Int((Double(start.text.height) + dy * Double(handle.y)).rounded())
                draft.chosenHeight = min(PhotoRaster.maxSide, max(PhotoTextLayout.neededHeight(draft.text), height))
                draft.y = handle.y < 0 ? start.y + Double(start.text.height - draft.chosenHeight) : start.y
            }
        }
    }

    func textEditorWantsToFinish(_ editor: PhotoTextEditor) {
        guard editor === textEditor else { return }
        document.finishText()
        window?.makeFirstResponder(self)
    }

    func textEditorWantsToSave(_ editor: PhotoTextEditor) {
        guard editor === textEditor else { return }
        document.finishText()
        PhotoSession.shared.save(document)
    }
}

// MARK: - Keyboard

@MainActor
enum PhotoKeyMonitor {
    private static var monitor: Any?
    private static var visible = false

    static func setVisible(_ shown: Bool) {
        visible = shown
        if !shown {
            let session = PhotoSession.shared
            if session.showsNewImage { session.showsNewImage = false }
            if let document = session.current, document.dialog != nil { document.closeDialog() }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let handled = MainActor.assumeIsolated { handle(event) }
            return handled ? nil : event
        }
    }

    private static func textHasFocus(_ window: NSWindow) -> Bool {
        var responder = window.firstResponder
        while let current = responder {
            if current is NSText || current is NSTextField || current is NSComboBox { return true }
            responder = current.nextResponder
        }
        return false
    }

    private static func handle(_ event: NSEvent) -> Bool {
        guard visible, NSApp.modalWindow == nil, let window = event.window, window.isKeyWindow,
              window.sheetParent == nil, window.attachedSheet == nil,
              UserDefaults.standard.string(forKey: "dagomail.workspace") == PhotoSession.workspaceToken,
              window === PhotoDropView.window else { return false }
        if textHasFocus(window) { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let session = PhotoSession.shared

        if flags.contains(.command) {
            if flags.contains(.option) || flags.contains(.control) { return false }
            return command(key, shift: flags.contains(.shift), session)
        }
        guard flags.subtracting(.shift).isEmpty else { return false }
        if event.keyCode == 53 {
            if session.showsNewImage { session.showsNewImage = false; return true }
            guard let document = session.current else { return false }
            if document.dialog != nil { document.closeDialog(); return true }
            document.cancelTransient()
            document.handlesPinned = false
            return true
        }
        guard let document = session.current, document.dialog == nil, !session.showsNewImage else { return false }
        switch event.keyCode {
        case 36, 76:
            guard document.pending != nil || document.cropRect != nil else { return false }
            document.applyTransient()
            return true
        case 51, 117:
            document.clearSelection()
            return true
        case 123, 124, 125, 126:
            guard session.tool == .move else { return false }
            let step = flags.contains(.shift) ? 10 : 1
            switch event.keyCode {
            case 123: document.nudge(-step, 0)
            case 124: document.nudge(step, 0)
            case 125: document.nudge(0, step)
            default: document.nudge(0, -step)
            }
            return true
        default:
            break
        }
        switch key {
        case "[": session.options.brushSize = max(1, (session.options.brushSize * 0.8).rounded(.down)); return true
        case "]": session.options.brushSize = min(500, (session.options.brushSize * 1.25).rounded(.up)); return true
        case "+", "=": document.setZoom(document.zoom * 1.25); return true
        case "-": document.setZoom(document.zoom / 1.25); return true
        case "1": document.setZoom(1); return true
        case "0": document.fit(); return true
        case "x": session.swapColors(); return true
        case "d": session.resetColors(); return true
        default:
            if !flags.contains(.shift), let tool = PhotoTool.allCases.first(where: { String($0.key) == key }) {
                session.tool = tool
                return true
            }
            return false
        }
    }

    private static func command(_ key: String, shift: Bool, _ session: PhotoSession) -> Bool {
        switch key {
        case "n": session.showsNewImage = true; return true
        case "o": session.openPanel(); return true
        case "v": session.paste(asNewImage: shift); return true
        default: break
        }
        guard let document = session.current else { return false }
        switch key {
        case "z": if shift { document.redo() } else { document.undo() }
        case "s": if shift { document.present(.export) } else { session.save() }
        case "c": document.copy(merged: shift)
        case "x": document.cut()
        case "a": if shift { document.selectNone() } else { document.selectAll() }
        case "i": document.invertSelection()
        case "w": session.close(document)
        case "=", "+": document.setZoom(document.zoom * 1.25)
        case "-": document.setZoom(document.zoom / 1.25)
        case "0": document.fit()
        case "1": document.setZoom(1)
        case "d": document.selectNone()
        default: return false
        }
        return true
    }
}

// MARK: - Pasteboard and drops

enum PhotoPasteboard {
    static let types: [NSPasteboard.PasteboardType] = [.png, .tiff] + [UTType.jpeg, .gif, .heic, .webP, .bmp].map { NSPasteboard.PasteboardType($0.identifier) }

    static func accepts(_ url: URL) -> Bool {
        MessagesImageCodec.isImage(at: url) || url.pathExtension.lowercased() == PhotoImageIO.projectExtension
    }

    static func files(in pasteboard: NSPasteboard) -> [URL] {
        guard let types = pasteboard.types,
              types.contains(.fileURL) || types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")) else { return [] }
        return EmulatorROMDrop.fileURLs(from: pasteboard).filter(accepts)
    }

    static func images(in pasteboard: NSPasteboard) -> [(data: Data, name: String)] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            for type in types where item.types.contains(type) {
                if let data = item.data(forType: type), MessagesImageCodec.type(of: data) != nil {
                    return (data, "Dropped Image")
                }
            }
            return nil
        }
    }

    static func canDrop(_ pasteboard: NSPasteboard) -> Bool {
        let available = Set(pasteboard.types ?? [])
        if types.contains(where: available.contains) { return true }
        return !files(in: pasteboard).isEmpty
    }
}

/// Window frame of the Photo Layers panel, used so a drop there becomes a layer.
@MainActor
enum PhotoLayerDropRegion {
    static var frameInWindow = NSRect.zero
    static var isActive = false

    static func contains(_ windowPoint: NSPoint) -> Bool {
        isActive && frameInWindow.width > 1 && frameInWindow.height > 1 && frameInWindow.contains(windowPoint)
    }
}

struct PhotoLayerDropRegionProbe: NSViewRepresentable {
    var active: Bool

    func makeNSView(context: Context) -> PhotoLayerDropRegionView {
        let view = PhotoLayerDropRegionView()
        view.active = active
        return view
    }

    func updateNSView(_ view: PhotoLayerDropRegionView, context: Context) {
        view.active = active
        view.publish()
    }

    static func dismantleNSView(_ view: PhotoLayerDropRegionView, coordinator: ()) {
        view.active = false
        view.publish()
    }
}

final class PhotoLayerDropRegionView: NSView {
    var active = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        publish()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        publish()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        publish()
    }

    func publish() {
        let showing = active && window != nil && !isHidden && bounds.width > 1 && bounds.height > 1
        PhotoLayerDropRegion.isActive = showing
        if showing {
            PhotoLayerDropRegion.frameInWindow = convert(bounds, to: nil)
        } else if !active {
            PhotoLayerDropRegion.frameInWindow = .zero
        }
    }
}

struct PhotoDropCatcher: NSViewRepresentable {
    var onTargeted: (Bool, NSPoint?) -> Void
    var onDrop: (NSPasteboard, Bool, NSPoint) -> Bool

    func makeNSView(context: Context) -> PhotoDropView {
        let view = PhotoDropView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: PhotoDropView, context: Context) {
        view.onTargeted = onTargeted
        view.onDrop = onDrop
    }
}

final class PhotoDropView: NSView {
    static weak var window: NSWindow?

    var onTargeted: ((Bool, NSPoint?) -> Void)?
    var onDrop: ((NSPasteboard, Bool, NSPoint) -> Bool)?
    private var checked = -1
    private var result = false

    private static var types: [NSPasteboard.PasteboardType] { EmulatorROMDrop.draggedTypes + PhotoPasteboard.types }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(Self.types)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes(Self.types)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { Self.window = window }
        registerForDraggedTypes(Self.types)
        EmulatorROMDrop.startWatchingDrags()
    }

    private func accepts(_ pasteboard: NSPasteboard) -> Bool {
        if pasteboard.changeCount != checked {
            checked = pasteboard.changeCount
            result = PhotoPasteboard.canDrop(pasteboard)
        }
        return result
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, EmulatorROMDrop.isDragActive, accepts(NSPasteboard(name: .drag)) else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = accepts(sender.draggingPasteboard)
        onTargeted?(accepted, accepted ? sender.draggingLocation : nil)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = accepts(sender.draggingPasteboard)
        onTargeted?(accepted, accepted ? sender.draggingLocation : nil)
        return accepted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onTargeted?(false, nil) }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false, nil)
        EmulatorROMDrop.noteDragFinished()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { accepts(sender.draggingPasteboard) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false, nil)
        return onDrop?(sender.draggingPasteboard, NSEvent.modifierFlags.contains(.option), sender.draggingLocation) ?? false
    }
}
