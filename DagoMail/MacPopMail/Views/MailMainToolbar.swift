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

        ToolbarItem(id: "reply-group") {
            ControlGroup {
                Button(action: model.onReply) {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
                .disabled(!model.canReply)
                Button(action: model.onReplyAll) {
                    Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                }
                .disabled(!model.canReply)
                Button(action: model.onForward) {
                    Label("Forward", systemImage: "arrowshape.turn.up.right")
                }
                .disabled(!model.canReply)
            }
        }

        ToolbarItem(id: "delete-junk-group") {
            ControlGroup {
                Button(action: model.onTrash) {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(!model.hasSelection)
                Button(action: model.onJunk) {
                    Label("Junk", systemImage: "xmark.bin")
                }
                .disabled(!model.hasSelection || model.selectedMessage?.folder == .spam)
            }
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
        }

        ToolbarItem(id: "attachments") {
            Button(action: model.onShowAttachments) {
                Label("Attachments", systemImage: "paperclip")
            }
            .disabled(!(model.selectedMessage?.hasViewableAttachments ?? false))
            .help("View attachments")
        }
    }
}

/// Second half of the customizable toolbar (≤10 items).
struct MailToolbarSecondary: CustomizableToolbarContent {
    let model: MailToolbarModel

    var body: some CustomizableToolbarContent {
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
        }

        ToolbarItem(id: "body-font") {
            Menu {
                Section("Message body font") {
                    ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                        Button {
                            model.appearance.bodyFontName = name
                        } label: {
                            checkLabel(name, selected: model.appearance.bodyFontName == name)
                        }
                    }
                }
                Divider()
                Section("Body size") {
                    ForEach(AppearanceSettings.bodySizes, id: \.self) { size in
                        Button {
                            model.appearance.bodyFontSize = size
                        } label: {
                            checkLabel(
                                "\(Int(size)) pt",
                                selected: abs(model.appearance.bodyFontSize - size) < 0.1
                            )
                        }
                    }
                }
            } label: {
                Label("Body Font", systemImage: "textformat")
            }
            .help("Font for the email body")
        }

        ToolbarItem(id: "ui-font") {
            Menu {
                Section("Theme") {
                    ForEach(AppThemeTemplate.allCases) { theme in
                        Button {
                            model.appearance.themeTemplate = theme
                        } label: {
                            checkLabel(theme.rawValue, selected: model.appearance.themeTemplate == theme)
                        }
                    }
                }
                Divider()
                Section("Menu & folder font") {
                    ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                        Button {
                            model.appearance.uiFontName = name
                        } label: {
                            checkLabel(name, selected: model.appearance.uiFontName == name)
                        }
                    }
                }
                Divider()
                Section("UI size") {
                    ForEach(AppearanceSettings.uiSizes, id: \.self) { size in
                        Button {
                            model.appearance.uiFontSize = size
                        } label: {
                            checkLabel(
                                "\(Int(size)) pt",
                                selected: abs(model.appearance.uiFontSize - size) < 0.1
                            )
                        }
                    }
                }
            } label: {
                Label("UI Font", systemImage: "textformat.size")
            }
            .help("Theme, fonts for menus, folders, and message list")
        }

        ToolbarItem(id: "font-sizes") {
            ControlGroup {
                Button {
                    model.appearance.bumpBodySize(-1)
                } label: {
                    Label("Smaller", systemImage: "textformat.size.smaller")
                }
                Button {
                    model.appearance.bumpBodySize(1)
                } label: {
                    Label("Bigger", systemImage: "textformat.size.larger")
                }
            }
        }

        ToolbarItem(id: "read-unread-group") {
            ControlGroup {
                Button {
                    if let id = model.store.selectedMessageID {
                        try? model.store.markRead(id, isRead: false)
                    }
                } label: {
                    Label("Unread", systemImage: "envelope.badge")
                }
                .disabled(!model.hasSelection || model.selectedMessage?.isRead == false)

                Button {
                    if let id = model.store.selectedMessageID {
                        try? model.store.markRead(id, isRead: true)
                    }
                } label: {
                    Label("Read", systemImage: "envelope.open")
                }
                .disabled(!model.hasSelection || model.selectedMessage?.isRead == true)
            }
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "print") {
            Button(action: model.onPrint) {
                Label("Print", systemImage: "printer")
            }
            .disabled(!model.hasSelection)
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "settings") {
            Button(action: model.onShowSettings) {
                Label("Settings", systemImage: "gearshape")
            }
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "flexible-space") {
            Spacer()
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)
    }

    @ViewBuilder
    private func checkLabel(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
            if selected {
                Image(systemName: "checkmark")
            }
        }
    }
}
