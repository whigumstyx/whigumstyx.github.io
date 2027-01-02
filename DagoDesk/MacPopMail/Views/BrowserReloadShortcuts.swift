import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Whether the Browser workspace is the tab on screen. Menu shortcuts follow this.
@MainActor
final class BrowserWorkspaceFocus: ObservableObject {
    static let shared = BrowserWorkspaceFocus()
    @Published private(set) var isActive = false

    func setActive(_ active: Bool) {
        if isActive != active {
            isActive = active
        }
    }
}

/// Escape closes the Browser find bar while that bar is open.
@MainActor
final class BrowserFindBarFocus {
    static let shared = BrowserFindBarFocus()
    var isOpen = false
}

/// Firefox-style reload for the Browser workspace.
/// Command-R, F5, and the Reload Page menu item reload the current tab.
/// Command-Shift-R and Hard Reload bypass the cache.
/// The toolbar Reload button keeps its own stop-while-loading behavior.
@MainActor
enum BrowserReloadShortcuts {
    private static var monitor: Any?

    static func update(active: Bool) {
        BrowserWorkspaceFocus.shared.setActive(active)
        installMonitorIfNeeded()
    }

    static func reloadPage() {
        guard canReload else { return }
        activeBridge.reloadPage()
    }

    static func hardReload() {
        guard canReload else { return }
        activeBridge.reloadFromOrigin()
    }

    /// Reloads only while Browser is showing and no text field is using the key.
    static var canReload: Bool {
        BrowserWorkspaceFocus.shared.isActive && !textFieldClaimsReloadKey()
    }

    private static var activeBridge: BrowserBridge {
        let session = BrowserSessionController.shared
        return session.bridge(for: session.selectedTabID)
    }

    private static func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let key = BrowserReloadKey(event)
            let consumed = MainActor.assumeIsolated { handle(key) }
            return consumed ? nil : event
        }
    }

    /// Handles F5, and Command-R / Command-Shift-R while Browser is showing.
    /// Consuming Command-Shift-R keeps Mailbox → Get New Mail from also firing.
    private static func handle(_ event: BrowserReloadKey) -> Bool {
        guard BrowserWorkspaceFocus.shared.isActive, !event.isARepeat else { return false }
        guard NSApp.modalWindow == nil, !event.hasAttachedSheet else { return false }
        let flags = event.flags
        let key = event.characters
        if flags.isEmpty, Int(event.keyCode) == kVK_F5 {
            guard canReload else { return false }
            reloadPage()
            return true
        }
        if flags == .command, key == "r" {
            guard canReload else { return false }
            reloadPage()
            return true
        }
        if flags == [.command, .shift], key == "r" {
            guard canReload else { return false }
            hardReload()
            return true
        }
        if flags == .command, key == "f" {
            NotificationCenter.default.post(name: .dagoDeskBrowserFind, object: nil)
            return true
        }
        if flags.isEmpty, Int(event.keyCode) == kVK_Escape, BrowserFindBarFocus.shared.isOpen {
            NotificationCenter.default.post(name: .dagoDeskBrowserFindClose, object: nil)
            return true
        }
        return false
    }

    /// A focused text field keeps keys it uses for typing. Reload shortcuts are not typing keys.
    private static func textFieldClaimsReloadKey() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        let editingText = responder is NSTextView || responder is NSTextField
        guard editingText else { return false }
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags.contains(.command) { return false }
        if Int(event.keyCode) == kVK_F5 { return false }
        return true
    }
}

/// Key fields copied off `NSEvent` so the monitor can hop to the main actor.
private struct BrowserReloadKey: Sendable {
    var isARepeat: Bool
    var hasAttachedSheet: Bool
    var flags: NSEvent.ModifierFlags
    var characters: String
    var keyCode: UInt16

    init(_ event: NSEvent) {
        isARepeat = event.isARepeat
        hasAttachedSheet = event.window?.attachedSheet != nil
        flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
        keyCode = event.keyCode
    }
}

/// Browser menu reload commands. Shortcuts appear only while Browser is the active workspace.
struct BrowserReloadMenuContent: View {
    @ObservedObject var focus: BrowserWorkspaceFocus

    var body: some View {
        Button("Reload Page") {
            BrowserReloadShortcuts.reloadPage()
        }
        .disabled(!focus.isActive)
        .keyboardShortcut(focus.isActive ? KeyboardShortcut("r", modifiers: .command) : nil)

        Button("Hard Reload") {
            BrowserReloadShortcuts.hardReload()
        }
        .disabled(!focus.isActive)
        .keyboardShortcut(focus.isActive ? KeyboardShortcut("r", modifiers: [.command, .shift]) : nil)
    }
}
