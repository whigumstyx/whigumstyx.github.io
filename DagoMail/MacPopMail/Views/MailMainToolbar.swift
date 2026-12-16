import AppKit
import SwiftUI

/// Shared inputs for the customizable toolbar parts (max 10 items per builder).
struct MailToolbarModel {
    var store: MailStore
    var mailService: MailService
    var appearance: AppearanceSettings
    var canReply: Bool
    var hasSelection: Bool
    var selectedMessage: MailMessage?

    var onToggleSidebar: () -> Void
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
    var onMove: (MailFolder) -> Void
}

/// First half of the customizable toolbar (≤10 items).
/// Individual items (not ControlGroups) so the user can rearrange freely.
struct MailToolbarPrimary: CustomizableToolbarContent {
    let model: MailToolbarModel

    var body: some CustomizableToolbarContent {
        ToolbarItem(id: "sidebar", placement: .navigation) {
            Button(action: model.onToggleSidebar) {
                Label("Sidebar", systemImage: "sidebar.left")
            }
            .help("Show or hide the mailbox sidebar")
        }

        ToolbarItem(id: "get-mail") {
            Button {
                Task { await model.mailService.checkMail() }
            } label: {
                Label("Get Mail", systemImage: "envelope")
            }
            .disabled(model.mailService.isBusy)
            .help("Get New Mail")
        }

        ToolbarItem(id: "new-message") {
            Button(action: model.onCompose) {
                Label("New Message", systemImage: "square.and.pencil")
            }
            .help("Compose a new message")
        }

        ToolbarItem(id: "send") {
            Button(action: model.onSend) {
                Label("Send", systemImage: "paperplane.fill")
            }
            .help("Write and send a message")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "reply") {
            Button(action: model.onReply) {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
            .disabled(!model.canReply)
            .help("Reply")
        }

        ToolbarItem(id: "reply-all") {
            Button(action: model.onReplyAll) {
                Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
            }
            .disabled(!model.canReply)
            .help("Reply All")
        }

        ToolbarItem(id: "forward") {
            Button(action: model.onForward) {
                Label("Forward", systemImage: "arrowshape.turn.up.right")
            }
            .disabled(!model.canReply)
            .help("Forward")
        }

        ToolbarItem(id: "delete") {
            Button(action: model.onTrash) {
                Label("Delete", systemImage: "trash")
            }
            .disabled(!model.hasSelection)
            .help("Move to Trash")
        }

        ToolbarItem(id: "junk") {
            Button(action: model.onJunk) {
                Label("Junk", systemImage: "xmark.bin")
            }
            .disabled(!model.hasSelection || model.selectedMessage?.folder == .spam)
            .help("Mark as Junk")
        }

        ToolbarItem(id: "flag") {
            Menu {
                FlagMenuContent(
                    current: model.selectedMessage?.flagColor,
                    onSet: { color in
                        guard let id = model.store.selectedMessageID else { return }
                        try? model.mailService.setFlag(id, color: color)
                    },
                    onToggle: {
                        guard let id = model.store.selectedMessageID else { return }
                        try? model.mailService.toggleFlag(id)
                    }
                )
            } label: {
                if let flag = model.selectedMessage?.flagColor {
                    Label {
                        Text("Flag")
                    } icon: {
                        Image(nsImage: flag.menuFlagImage)
                    }
                } else {
                    Label("Flag", systemImage: "flag")
                }
            }
            .disabled(!model.hasSelection)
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
            .disabled(!(model.selectedMessage?.hasViewableAttachments ?? false))
            .help("View attachments")
        }

        ToolbarItem(id: "move") {
            Menu {
                ForEach(model.store.allFolders) { destination in
                    Button {
                        model.onMove(destination)
                    } label: {
                        Label(
                            model.store.displayName(for: destination),
                            systemImage: destination.systemImage
                        )
                    }
                    .disabled(!model.hasSelection || model.selectedMessage?.folder == destination)
                }
            } label: {
                Label("Move", systemImage: "folder")
            }
            .disabled(!model.hasSelection)
            .help("Move to folder")
        }

        ToolbarItem(id: "unread") {
            Button {
                if let id = model.store.selectedMessageID {
                    try? model.store.markRead(id, isRead: false)
                }
            } label: {
                Label("Unread", systemImage: "envelope.badge")
            }
            .disabled(!model.hasSelection || model.selectedMessage?.isRead == false)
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
            .disabled(!model.hasSelection || model.selectedMessage?.isRead == true)
            .help("Mark as Read")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "print") {
            Button(action: model.onPrint) {
                Label("Print", systemImage: "printer")
            }
            .disabled(!model.hasSelection)
            .help("Print")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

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
        guard let toolbar = NSApp.keyWindow?.toolbar ?? NSApp.mainWindow?.toolbar else { return }
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.displayMode = .iconOnly
        toolbar.runCustomizationPalette(nil)
    }
}
