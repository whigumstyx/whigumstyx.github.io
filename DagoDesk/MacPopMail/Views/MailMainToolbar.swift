import AppKit
import SwiftUI

/// Shared inputs for the customizable toolbar parts (max 10 items per builder).
struct MailToolbarModel {
    var store: MailStore
    var mailService: MailService
    var appearance: AppearanceSettings
    /// When false (Address Book / Calendar / Browser), mail actions stay in the
    /// toolbar for stable customization IDs but are disabled.
    var mailActionsEnabled: Bool
    var canReply: Bool
    var hasSelection: Bool
    var selectedMessage: MailMessage?

    var onCompose: () -> Void
    var onSend: () -> Void
    var onReply: () -> Void
    var onReplyAll: () -> Void
    var onForward: () -> Void
    var onTrash: () -> Void
    var onJunk: () -> Void
    var onShowAttachments: () -> Void
    var onShowSettings: () -> Void
    var onPrint: () -> Void
    var onPrintAsPDF: () -> Void
    var onMove: (MailFolder) -> Void

    var canUseSelection: Bool { mailActionsEnabled && hasSelection }
    var canUseReply: Bool { mailActionsEnabled && canReply }
}

/// First half of the customizable toolbar (≤10 items).
/// Individual items (not ControlGroups) so the user can rearrange freely.
struct MailToolbarPrimary: CustomizableToolbarContent {
    let model: MailToolbarModel

    var body: some CustomizableToolbarContent {
        // Sidebar toggle comes from NavigationSplitView — do not add a second one.
        ToolbarItem(id: "get-mail") {
            Menu {
                GetMailMenuContent()
            } label: {
                Label("Get Mail", systemImage: "envelope")
            } primaryAction: {
                Task { await model.mailService.checkMail() }
            }
            .disabled(!model.mailActionsEnabled || model.mailService.isBusy)
            .help("Get New Mail — click to fetch, or choose an auto-check interval")
        }

        ToolbarItem(id: "new-message") {
            Button(action: model.onCompose) {
                Label("New Message", systemImage: "square.and.pencil")
            }
            .disabled(!model.mailActionsEnabled)
            .help("Compose a new message")
        }

        ToolbarItem(id: "send") {
            Button(action: model.onSend) {
                Label("Send", systemImage: "paperplane.fill")
            }
            .disabled(!model.mailActionsEnabled)
            .help("Write and send a message")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "reply") {
            Button(action: model.onReply) {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
            .disabled(!model.canUseReply)
            .help("Reply")
        }

        ToolbarItem(id: "reply-all") {
            Button(action: model.onReplyAll) {
                Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
            }
            .disabled(!model.canUseReply)
            .help("Reply All")
        }

        ToolbarItem(id: "forward") {
            Button(action: model.onForward) {
                Label("Forward", systemImage: "arrowshape.turn.up.right")
            }
            .disabled(!model.canUseReply)
            .help("Forward")
        }

        ToolbarItem(id: "delete") {
            Button(action: model.onTrash) {
                Label("Delete", systemImage: "trash")
                    .foregroundStyle(.red)
            }
            .disabled(!model.canUseSelection)
            .help("Move to Trash")
        }

        ToolbarItem(id: "junk") {
            Button(action: model.onJunk) {
                Label("Junk", systemImage: "xmark.bin")
            }
            .disabled(!model.canUseSelection || model.selectedMessage?.folder == .spam)
            .help("Mark as Junk")
        }

        ToolbarItem(id: "flag") {
            Menu {
                FlagMenuContent(
                    current: model.selectedMessage?.flagColor,
                    onSet: { color in
                        guard model.mailActionsEnabled,
                              let id = model.store.selectedMessageID else { return }
                        try? model.mailService.setFlag(id, color: color)
                    },
                    onToggle: {
                        guard model.mailActionsEnabled,
                              let id = model.store.selectedMessageID else { return }
                        try? model.mailService.toggleFlag(id)
                    }
                )
            } label: {
                // Keep icon stable so toolbar customization does not rebuild item identity.
                Label("Flag", systemImage: "flag")
            }
            .disabled(!model.canUseSelection)
            .help("Flag")
        }
    }
}

/// Second half: remaining actions plus flexible / fixed spacers for the customize palette.
struct MailToolbarSecondary: CustomizableToolbarContent {
    let model: MailToolbarModel

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "attachments") {
            Button(action: model.onShowAttachments) {
                Label("Attachments", systemImage: "paperclip")
            }
            .disabled(!model.mailActionsEnabled || !(model.selectedMessage?.hasViewableAttachments ?? false))
            .help("View attachments")
        }

        ToolbarItem(id: "unread") {
            Button {
                if let id = model.store.selectedMessageID {
                    try? model.store.markRead(id, isRead: false)
                }
            } label: {
                Label("Unread", systemImage: "envelope.badge")
            }
            .disabled(!model.canUseSelection || model.selectedMessage?.isRead == false)
            .help("Mark as Unread")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "read") {
            Button {
                if let id = model.store.selectedMessageID {
                    try? model.store.markRead(id, isRead: true)
                }
            } label: {
                Label("Read", systemImage: "envelope.open")
            }
            .disabled(!model.canUseSelection || model.selectedMessage?.isRead == true)
            .help("Mark as Read")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "print") {
            Button(action: model.onPrint) {
                Label("Print", systemImage: "printer")
            }
            .disabled(!model.canUseSelection)
            .help("Print")
        }

        ToolbarItem(id: "print-as-pdf") {
            Button(action: model.onPrintAsPDF) {
                Label("Print as PDF", systemImage: "doc.richtext")
            }
            .disabled(!model.canUseSelection)
            .help("Print as PDF")
        }

        ToolbarItem(id: "settings") {
            Button(action: model.onShowSettings) {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings")
        }

        /// Default flexible spacer so trailing items can sit on the right; also in the palette.
        ToolbarItem(id: "flexible-space-1") {
            Spacer()
        }

        ToolbarItem(id: "flexible-space-2") {
            Spacer()
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "fixed-space-1") {
            Color.clear
                .frame(width: 16)
                .accessibilityLabel("Space")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "fixed-space-2") {
            Color.clear
                .frame(width: 16)
                .accessibilityLabel("Space")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)
    }
}

enum MailToolbarActions {
    /// Opens the system Customize Toolbar sheet for the key window.
    static func customize() {
        // Wait a beat so we are not inside SwiftUI's toolbar commit / transaction.
        DispatchQueue.main.async {
            guard let toolbar = NSApp.keyWindow?.toolbar ?? NSApp.mainWindow?.toolbar else { return }
            // Only open the palette — do not flip autosave/customization flags here.
            // Mutating those while applyItemCustomizations runs freezes with EXC_BREAKPOINT.
            toolbar.runCustomizationPalette(nil)
        }
    }
}
