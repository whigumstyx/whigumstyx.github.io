import AppKit
import SwiftUI

/// Reply box for Messages. Pasted and dropped pictures become attachments.
struct MessagesReplyTextView: NSViewRepresentable {
    @Binding var text: String
    var font: NSFont
    var focusRequest: Int
    var store: MessagesStore
    /// Called after the user clicks in the reply box.
    var onClick: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = MessagesReplyScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layout.addTextContainer(container)

        let view = MessagesReplyField(frame: .zero, textContainer: container)
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isEditable = true
        view.isSelectable = true
        view.drawsBackground = false
        view.textColor = .textColor
        view.insertionPointColor = .textColor
        view.font = font
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.string = text
        view.delegate = context.coordinator
        view.store = store
        view.onClick = onClick
        view.updateDragTypeRegistration()
        scroll.documentView = view
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        guard let view = scroll.documentView as? NSTextView else { return }
        TextViewUndoCleanup.clear(view, manager: coordinator.undoManager)
        view.delegate = nil
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MessagesReplyField else { return }
        context.coordinator.parent = self
        view.store = store
        view.onClick = onClick
        if view.font != font {
            view.font = font
        }
        if view.string != text {
            view.string = text
            view.font = font
            view.textColor = .textColor
            let end = NSRange(location: (text as NSString).length, length: 0)
            view.setSelectedRange(end)
            view.scrollRangeToVisible(end)
            context.coordinator.undoManager.removeAllActions()
        }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                view.window?.makeFirstResponder(view)
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MessagesReplyTextView
        var focusRequest: Int
        let undoManager = UndoManager()

        init(_ parent: MessagesReplyTextView) {
            self.parent = parent
            focusRequest = parent.focusRequest
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}

/// Keeps the text view tall enough that a click anywhere in the box places the caret.
private final class MessagesReplyScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let view = documentView as? NSTextView else { return }
        let size = contentSize
        if view.minSize != NSSize(width: 0, height: size.height) || view.frame.width != size.width {
            view.minSize = NSSize(width: 0, height: size.height)
            view.setFrameSize(NSSize(width: size.width, height: max(view.frame.height, size.height)))
        }
    }
}

@MainActor
private final class MessagesReplyField: NSTextView {
    weak var store: MessagesStore?
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        // NSTextView tracks the press until the button comes up, so the caret is placed first.
        super.mouseDown(with: event)
        guard !event.modifierFlags.contains(.control) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onClick?()
        }
    }

    private var canPasteImage: Bool {
        store != nil && MessagesImageTransfer.canPaste(.general)
    }

    override func paste(_ sender: Any?) {
        if let store, MessagesImageTransfer.paste(.general, into: store) { return }
        super.paste(sender)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), isEditable, canPasteImage { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if window?.firstResponder === self, flags == .command, event.keyCode == 36 || event.keyCode == 76 {
            store?.sendDraft()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + MessagesImageTransfer.draggedTypes
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if MessagesImageExport.isExport(sender.draggingPasteboard) { return [] }
        return MessagesImageTransfer.canDrop(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if MessagesImageExport.isExport(sender.draggingPasteboard) { return [] }
        return MessagesImageTransfer.canDrop(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if MessagesImageExport.isExport(sender.draggingPasteboard) { return false }
        return MessagesImageTransfer.canDrop(sender.draggingPasteboard) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if MessagesImageExport.isExport(sender.draggingPasteboard) { return false }
        if let store, MessagesImageTransfer.drop(sender.draggingPasteboard, into: store) { return true }
        return super.performDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let pasteboard = sender?.draggingPasteboard,
           MessagesImageExport.isExport(pasteboard) || MessagesImageTransfer.canDrop(pasteboard) { return }
        super.concludeDragOperation(sender)
    }
}
