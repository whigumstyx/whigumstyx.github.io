import AppKit
import SwiftUI

/// Customizable window toolbar, split out of ContentView so the Swift compiler
/// does not stall type-checking one giant `body`.
struct MailMainToolbar: ToolbarContent {
    @ObservedObject var store: MailStore
    @ObservedObject var mailService: MailService
    @ObservedObject var appearance: AppearanceSettings

    let canReply: Bool
    let hasSelection: Bool
    let selectedMessage: MailMessage?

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

    var body: some ToolbarContent {
        coreItems
        actionItems
        fontItems
        utilityItems
    }

    @ToolbarContentBuilder
    private var coreItems: some ToolbarContent {
        ToolbarItem(id: "sidebar", placement: .navigation) {
            Button(action: onToggleSidebar) {
                Label("Sidebar", systemImage: "sidebar.left")
            }
            .help("Show or hide the mailbox sidebar")
        }

        ToolbarItem(id: "get-mail") {
            Button {
                Task { await mailService.checkMail() }
            } label: {
                Label("Get Mail", systemImage: "envelope")
            }
            .disabled(mailService.isBusy)
            .help("Get New Mail")
        }

        ToolbarItem(id: "new-message") {
            Button(action: onCompose) {
                Label("New Message", systemImage: "square.and.pencil")
            }
            .help("Compose a new message")
        }

        ToolbarItem(id: "send") {
            Button(action: onSend) {
                Label("Send", systemImage: "paperplane.fill")
            }
            .help("Write and send a message")
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)
    }

    @ToolbarContentBuilder
    private var actionItems: some ToolbarContent {
        ToolbarItem(id: "reply-group") {
            ControlGroup {
                Button(action: onReply) {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
                .disabled(!canReply)
                Button(action: onReplyAll) {
                    Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                }
                .disabled(!canReply)
                Button(action: onForward) {
                    Label("Forward", systemImage: "arrowshape.turn.up.right")
                }
                .disabled(!canReply)
            }
        }

        ToolbarItem(id: "delete-junk-group") {
            ControlGroup {
                Button(action: onTrash) {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(!hasSelection)
                Button(action: onJunk) {
                    Label("Junk", systemImage: "xmark.bin")
                }
                .disabled(!hasSelection || selectedMessage?.folder == .spam)
            }
        }

        ToolbarItem(id: "flag") {
            Menu {
                FlagMenuContent(
                    current: selectedMessage?.flagColor,
                    onSet: { color in
                        guard let id = store.selectedMessageID else { return }
                        try? mailService.setFlag(id, color: color)
                    },
                    onToggle: {
                        guard let id = store.selectedMessageID else { return }
                        try? mailService.toggleFlag(id)
                    }
                )
            } label: {
                if let flag = selectedMessage?.flagColor {
                    Label {
                        Text("Flag")
                    } icon: {
                        Image(nsImage: flag.menuFlagImage)
                    }
                } else {
                    Label("Flag", systemImage: "flag")
                }
            }
            .disabled(!hasSelection)
        }

        ToolbarItem(id: "attachments") {
            Button(action: onShowAttachments) {
                Label("Attachments", systemImage: "paperclip")
            }
            .disabled(!(selectedMessage?.hasViewableAttachments ?? false))
            .help("View attachments")
        }

        ToolbarItem(id: "move") {
            Menu {
                ForEach(MailFolder.allCases) { destination in
                    Button {
                        onMove(destination)
                    } label: {
                        Label(destination.rawValue, systemImage: destination.systemImage)
                    }
                    .disabled(!hasSelection || selectedMessage?.folder == destination)
                }
            } label: {
                Label("Move", systemImage: "folder")
            }
            .disabled(!hasSelection)
        }
    }

    @ToolbarContentBuilder
    private var fontItems: some ToolbarContent {
        ToolbarItem(id: "body-font") {
            Menu {
                Section("Message body font") {
                    ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                        Button {
                            appearance.bodyFontName = name
                        } label: {
                            fontMenuLabel(name, selected: appearance.bodyFontName == name)
                        }
                    }
                }
                Divider()
                Section("Body size") {
                    ForEach(AppearanceSettings.bodySizes, id: \.self) { size in
                        Button {
                            appearance.bodyFontSize = size
                        } label: {
                            fontMenuLabel("\(Int(size)) pt", selected: abs(appearance.bodyFontSize - size) < 0.1)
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
                Section("Menu & folder font") {
                    ForEach(AppearanceSettings.fontChoices, id: \.self) { name in
                        Button {
                            appearance.uiFontName = name
                        } label: {
                            fontMenuLabel(name, selected: appearance.uiFontName == name)
                        }
                    }
                }
                Divider()
                Section("UI size") {
                    ForEach(AppearanceSettings.uiSizes, id: \.self) { size in
                        Button {
                            appearance.uiFontSize = size
                        } label: {
                            fontMenuLabel("\(Int(size)) pt", selected: abs(appearance.uiFontSize - size) < 0.1)
                        }
                    }
                }
            } label: {
                Label("UI Font", systemImage: "textformat.size")
            }
            .help("Font for menus, folders, and message list")
        }

        ToolbarItem(id: "font-sizes") {
            ControlGroup {
                Button {
                    appearance.bumpBodySize(-1)
                } label: {
                    Label("Smaller", systemImage: "textformat.size.smaller")
                }
                Button {
                    appearance.bumpBodySize(1)
                } label: {
                    Label("Bigger", systemImage: "textformat.size.larger")
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var utilityItems: some ToolbarContent {
        ToolbarItem(id: "read-unread-group") {
            ControlGroup {
                Button {
                    if let id = store.selectedMessageID {
                        try? store.markRead(id, isRead: false)
                    }
                } label: {
                    Label("Unread", systemImage: "envelope.badge")
                }
                .disabled(!hasSelection || selectedMessage?.isRead == false)

                Button {
                    if let id = store.selectedMessageID {
                        try? store.markRead(id, isRead: true)
                    }
                } label: {
                    Label("Read", systemImage: "envelope.open")
                }
                .disabled(!hasSelection || selectedMessage?.isRead == true)
            }
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "print") {
            Button(action: onPrint) {
                Label("Print", systemImage: "printer")
            }
            .disabled(!hasSelection)
        }
        .defaultCustomization(.hidden, options: .alwaysAvailable)

        ToolbarItem(id: "settings") {
            Button(action: onShowSettings) {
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
    private func fontMenuLabel(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
            if selected {
                Image(systemName: "checkmark")
            }
        }
    }
}
