import AppKit
import SwiftUI

/// The drawing layer inside the Word editor. It scrolls with the text and passes clicks on empty space through.
final class WordDrawingCanvas: NSView, NSTextViewDelegate {
    weak var session: WordProcessorSession?

    private enum Drag {
        case none
        case place(kind: WordDrawingKind, start: CGPoint, path: [CGPoint])
        case move(id: UUID, start: CGPoint, original: WordDrawing)
        case resize(id: UUID, handle: Int, original: WordDrawing)
    }

    private var drag: Drag = .none
    private var before: [WordDrawing] = []
    private var rubber: WordDrawing?
    private var editor: NSScrollView?
    private weak var editorText: NSTextView?
    private var editingID: UUID?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    private var extras: WordExtras? { session?.extras }

    func sync() {
        guard let superview else { return }
        if frame != superview.bounds { frame = superview.bounds }
        let wanted = extras?.editingDrawingID
        if wanted != editingID {
            endEditing()
            if let wanted { beginEditing(wanted) }
        } else if let editingID, let editor, let drawing = extras?.drawings.first(where: { $0.id == editingID }) {
            editor.frame = WordDrawingRenderer.textFrame(drawing, in: drawing.frame)
        }
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let extras else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if extras.placing != nil { return self }
        if let editor, editor.frame.contains(local), let hit = editor.hitTest(local) { return hit }
        if handle(at: local) != nil { return self }
        return object(at: local) != nil ? self : nil
    }

    private func object(at p: CGPoint) -> WordDrawing? {
        extras?.drawings.last { WordDrawingRenderer.contains($0, p) }
    }

    private func handles(for drawing: WordDrawing) -> [CGPoint] {
        if drawing.kind.isLine { return drawing.points.map { drawing.absolute($0) } }
        let r = drawing.frame
        return [
            CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
            CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY),
            CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)
        ]
    }

    private func handle(at p: CGPoint) -> Int? {
        guard let selected = extras?.selectedDrawing else { return nil }
        return handles(for: selected).firstIndex { abs($0.x - p.x) <= 6 && abs($0.y - p.y) <= 6 }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let extras else { return }
        for drawing in extras.drawings where drawing.hitFrame.insetBy(dx: -20, dy: -20).intersects(dirtyRect) {
            WordDrawingRenderer.draw(drawing, in: drawing.frame, hidesText: drawing.id == editingID)
        }
        if let selected = extras.selectedDrawing {
            NSColor.controlAccentColor.setStroke()
            if !selected.kind.isLine {
                let outline = NSBezierPath(rect: selected.frame.insetBy(dx: -1, dy: -1))
                outline.lineWidth = 1
                outline.setLineDash([4, 3], count: 2, phase: 0)
                outline.stroke()
            }
            for h in handles(for: selected) {
                let box = NSRect(x: h.x - 4, y: h.y - 4, width: 8, height: 8)
                NSColor.white.setFill()
                box.fill()
                NSColor.controlAccentColor.setStroke()
                NSBezierPath(rect: box).stroke()
            }
        }
        if let rubber {
            WordDrawingRenderer.draw(rubber, in: rubber.frame)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let session, let extras else { return }
        let p = convert(event.locationInWindow, from: nil)
        before = extras.drawings
        let barShown = extras.drawBarVisible

        if let kind = extras.placing {
            drag = .place(kind: kind, start: p, path: [p])
            return
        }
        if let selected = extras.selectedDrawing, let index = handle(at: p) {
            session.commitDrawingEdit()
            before = extras.drawings
            let current = extras.drawings.first { $0.id == selected.id } ?? selected
            drag = .resize(id: selected.id, handle: index, original: current)
            return
        }
        guard let drawing = object(at: p) else { return }
        if editingID != nil { session.commitDrawingEdit() }
        session.selectedImageID = nil
        extras.selectedDrawingID = drawing.id
        if let textView = session.textView { window?.makeFirstResponder(textView) }

        if event.clickCount >= 2 {
            drag = .none
            switch drawing.kind {
            case .chart:
                extras.dialog = .chart(id: drawing.id)
            default:
                if drawing.kind.holdsText {
                    extras.editingDrawingID = drawing.id
                }
            }
            sync()
            return
        }
        extras.heldDrawBar = barShown
        drag = .move(id: drawing.id, start: p, original: drawing)
        sync()
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch drag {
        case .none:
            return
        case .place(let kind, let start, var path):
            path.append(p)
            drag = .place(kind: kind, start: start, path: path)
            rubber = session?.makeDrawing(kind, from: start, to: p, path: path, constrain: event.modifierFlags.contains(.shift))
        case .move(let id, let start, let original):
            update(id) { drawing in
                drawing.frame.origin = CGPoint(
                    x: max(0, original.frame.minX + p.x - start.x),
                    y: max(0, original.frame.minY + p.y - start.y)
                )
            }
        case .resize(let id, let handle, let original):
            update(id) { drawing in
                if original.kind.isLine, original.points.count >= 2 {
                    let a = original.absolute(original.points[0])
                    let b = original.absolute(original.points[1])
                    if handle == 0 { drawing.setLine(from: p, to: b) } else { drawing.setLine(from: a, to: p) }
                    return
                }
                var minX = original.frame.minX, maxX = original.frame.maxX
                var minY = original.frame.minY, maxY = original.frame.maxY
                let x = max(0, p.x), y = max(0, p.y)
                if [0, 6, 7].contains(handle) { minX = min(x, maxX - 16) }
                if [2, 3, 4].contains(handle) { maxX = max(x, minX + 16) }
                if [0, 1, 2].contains(handle) { minY = min(y, maxY - 16) }
                if [4, 5, 6].contains(handle) { maxY = max(y, minY + 16) }
                drawing.frame = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
        }
        needsDisplay = true
    }

    private func update(_ id: UUID, _ change: (inout WordDrawing) -> Void) {
        guard let extras, let index = extras.drawings.firstIndex(where: { $0.id == id }) else { return }
        change(&extras.drawings[index])
    }

    override func mouseUp(with event: NSEvent) {
        guard let session, let extras else { return }
        let p = convert(event.locationInWindow, from: nil)
        switch drag {
        case .none:
            break
        case .place(let kind, let start, let path):
            rubber = nil
            extras.placing = nil
            var drawing = session.makeDrawing(kind, from: start, to: p, path: path + [p], constrain: event.modifierFlags.contains(.shift))
            if drawing == nil || (kind != .freehand && hypot(p.x - start.x, p.y - start.y) < 5) {
                drawing = kind == .freehand ? nil : session.makeDrawing(kind, at: start)
            }
            if let drawing {
                session.addDrawing(drawing)
                if kind == .textBox { extras.editingDrawingID = drawing.id }
                if kind != .textBox, let textView = session.textView { window?.makeFirstResponder(textView) }
            }
        case .move:
            session.recordDrawings(from: before, name: "Move Object")
        case .resize:
            session.recordDrawings(from: before, name: "Resize Object")
        }
        drag = .none
        if extras.heldDrawBar != nil { extras.heldDrawBar = nil }
        sync()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard let extras, let drawing = object(at: p) else { return nil }
        extras.selectedDrawingID = drawing.id
        needsDisplay = true
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        if drawing.kind == .chart { add("Edit Chart…", #selector(editObject)) }
        if drawing.kind.holdsText { add("Edit Text", #selector(editObject)) }
        add("Cut", #selector(cutObject))
        add("Copy", #selector(copyObject))
        add("Duplicate", #selector(duplicateObject))
        menu.addItem(.separator())
        add("Bring to Front", #selector(bringFront))
        add("Send to Back", #selector(sendBack))
        menu.addItem(.separator())
        add("Delete", #selector(deleteObject))
        return menu
    }

    @objc private func editObject() {
        guard let extras, let drawing = extras.selectedDrawing else { return }
        if drawing.kind == .chart {
            extras.dialog = .chart(id: drawing.id)
        } else {
            extras.editingDrawingID = drawing.id
            sync()
        }
    }
    @objc private func cutObject() { session?.cut() }
    @objc private func copyObject() { session?.copy() }
    @objc private func duplicateObject() { session?.duplicateDrawing() }
    @objc private func bringFront() { session?.arrangeDrawing(front: true) }
    @objc private func sendBack() { session?.arrangeDrawing(front: false) }
    @objc private func deleteObject() { session?.deleteSelectedDrawing() }

    private func beginEditing(_ id: UUID) {
        guard let drawing = extras?.drawings.first(where: { $0.id == id }) else { return }
        editingID = id
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = WordDrawingRenderer.textFrame(drawing, in: drawing.frame)
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        guard let text = scroll.documentView as? NSTextView else { return }
        text.drawsBackground = false
        text.isRichText = false
        text.font = NSFont.systemFont(ofSize: drawing.textSize)
        text.textColor = .black
        text.string = drawing.text
        text.alignment = drawing.kind == .textBox ? .left : .center
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.allowsUndo = true
        text.delegate = self
        addSubview(scroll)
        editor = scroll
        editorText = text
        window?.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: (drawing.text as NSString).length, length: 0))
    }

    private let editorUndo = UndoManager()

    func undoManager(for view: NSTextView) -> UndoManager? { editorUndo }

    func textDidChange(_ notification: Notification) {
        guard let text = editorText, let editingID else { return }
        session?.liveEditDrawingText(editingID, text.string)
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        session?.commitDrawingEdit()
        if let body = session?.textView { window?.makeFirstResponder(body) }
        return true
    }

    func textDidEndEditing(_ notification: Notification) {
        guard let id = editingID else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.editingID == id else { return }
            self.session?.commitDrawingEdit()
        }
    }

    func endEditing() {
        guard let editor else { editingID = nil; return }
        editorText?.delegate = nil
        editorUndo.removeAllActions()
        self.editor = nil
        editingID = nil
        if let text = editor.documentView as? NSTextView, window?.firstResponder === text, let body = session?.textView {
            window?.makeFirstResponder(body)
        }
        editor.removeFromSuperview()
        needsDisplay = true
    }
}
