import AppKit
import Carbon.HIToolbox

/// Keyboard shortcuts for the Word workspace. They act only while that workspace is showing.
@MainActor
enum WordShortcuts {
    static weak var session: WordProcessorSession?
    static var isActive = false
    private static var monitor: Any?

    static func update(session: WordProcessorSession, active: Bool) {
        if active {
            self.session = session
            isActive = true
        } else if self.session === session {
            isActive = false
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let key = WordShortcutKey(event)
            let consumed = MainActor.assumeIsolated { handle(key) }
            return consumed ? nil : event
        }
    }

    private static func handle(_ event: WordShortcutKey) -> Bool {
        guard isActive, let session, let textView = session.textView, let window = textView.window,
              event.windowID == ObjectIdentifier(window), !textView.isHiddenOrHasHiddenAncestor,
              NSApp.modalWindow == nil, window.attachedSheet == nil, session.extras.dialog == nil else { return false }
        let extras = session.extras
        // Leave typing in the find bar and other fields alone.
        if let other = window.firstResponder as? NSTextView, other !== textView { return false }
        let flags = event.flags
        let key = event.characters
        let code = Int(event.keyCode)
        if flags.isEmpty, code == kVK_F9, extras.preview == nil {
            session.updateFields()
            return true
        }

        if extras.preview != nil, flags.isEmpty, code == kVK_Escape {
            session.togglePreview()
            return true
        }
        if flags.isEmpty || flags == .shift {
            if code == kVK_Escape, flags.isEmpty, extras.placing != nil || extras.selectedDrawingID != nil || extras.formatPainter {
                extras.placing = nil
                extras.formatPainter = false
                session.deselectDrawing()
                extras.canvas?.sync()
                session.report(nil)
                return true
            }
            guard extras.selectedDrawingID != nil, extras.editingDrawingID == nil else { return false }
            let step: CGFloat = flags == .shift ? 10 : 1
            switch code {
            case kVK_Delete, kVK_ForwardDelete: session.deleteSelectedDrawing(); return true
            case kVK_LeftArrow: session.nudgeDrawing(dx: -step, dy: 0); return true
            case kVK_RightArrow: session.nudgeDrawing(dx: step, dy: 0); return true
            case kVK_UpArrow: session.nudgeDrawing(dx: 0, dy: -step); return true
            case kVK_DownArrow: session.nudgeDrawing(dx: 0, dy: step); return true
            case kVK_Return:
                session.editSelectedDrawing(); return true
            default: return false
            }
        }
        guard !event.isARepeat else { return false }

        if flags == .command {
            if extras.selectedDrawingID != nil {
                switch key {
                case "c": session.copy(); return true
                case "x": session.cut(); return true
                case "d": session.duplicateDrawing(); return true
                default: break
                }
            }
            if key == "v", session.hasCopiedDrawing {
                session.paste()
                return true
            }
        }
        if extras.preview != nil {
            if flags == [.command, .shift], key == "o" { session.togglePreview(); return true }
            if flags == .command, key == "p" { session.printDocument(); return true }
            return false
        }

        if flags == .command {
            switch key {
            case "o": OfficeDocumentStore.shared.openWordFromPanel(); return true
            case "p": session.printDocument(); return true
            case "k": session.present(.hyperlink); return true
            default: break
            }
            switch code {
            case kVK_F10: session.toggleFormattingMarks(); return true
            case kVK_F12: session.present(.table); return true
            case kVK_Return, kVK_ANSI_KeypadEnter: session.insertPageBreak(); return true
            default: return false
            }
        }
        if flags == [.command, .shift] {
            if code == kVK_ANSI_Semicolon { session.checkSpelling(); return true }
            switch key {
            case "o": session.togglePreview(); return true
            case "c": session.setRecordChanges(!extras.recordChanges); return true
            default: return false
            }
        }
        if flags == [.command, .option] {
            switch key {
            case "f": session.showFind(); return true
            case "c":
                extras.showComments = true
                session.present(.comment(id: nil))
                return true
            default: return false
            }
        }
        return false
    }
}

/// Key fields copied off `NSEvent` so the monitor can hop to the main actor.
private struct WordShortcutKey: Sendable {
    var windowID: ObjectIdentifier?
    var flags: NSEvent.ModifierFlags
    var characters: String
    var keyCode: UInt16
    var isARepeat: Bool

    init(_ event: NSEvent) {
        windowID = event.window.map { ObjectIdentifier($0) }
        flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
        keyCode = event.keyCode
        isARepeat = event.isARepeat
    }
}
