import AppKit
import SwiftUI

/// Vertical action toolbar on the leading edge of the main window.
struct MailSideToolbar: View {
    let model: MailToolbarModel
    @Binding var searchText: String
    @State private var showSearchPopover = false

    private let iconSize: CGFloat = 18
    private let buttonSide: CGFloat = 36

    var body: some View {
        VStack(spacing: 6) {
            sideButton("envelope", help: "Get New Mail", disabled: model.mailService.isBusy) {
                Task { await model.mailService.checkMail() }
            }
            sideButton("square.and.pencil", help: "New Message", action: model.onCompose)
            sideButton("paperplane.fill", help: "Send", action: model.onSend)

            Divider().padding(.vertical, 4)

            sideButton("arrowshape.turn.up.left", help: "Reply", disabled: !model.canReply, action: model.onReply)
            sideButton("arrowshape.turn.up.left.2", help: "Reply All", disabled: !model.canReply, action: model.onReplyAll)
            sideButton("arrowshape.turn.up.right", help: "Forward", disabled: !model.canReply, action: model.onForward)

            Divider().padding(.vertical, 4)

            sideButton("trash", help: "Move to Trash", disabled: !model.hasSelection, action: model.onTrash)
            sideButton(
                "xmark.bin",
                help: "Mark as Junk",
                disabled: !model.hasSelection || model.selectedMessage?.folder == .spam,
                action: model.onJunk
            )

            flagMenu

            moveMenu

            sideButton(
                "paperclip",
                help: "Attachments",
                disabled: !(model.selectedMessage?.hasViewableAttachments ?? false),
                action: model.onShowAttachments
            )

            Spacer(minLength: 8)

            searchButton

            sideButton("printer", help: "Print", disabled: !model.hasSelection, action: model.onPrint)
            sideButton("gearshape", help: "Settings", action: model.onShowSettings)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .frame(width: 52)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
        }
    }

    private var flagMenu: some View {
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
            Group {
                if let flag = model.selectedMessage?.flagColor {
                    Image(nsImage: flag.menuFlagImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: iconSize, height: iconSize)
                } else {
                    Image(systemName: "flag")
                        .font(.system(size: iconSize, weight: .medium))
                }
            }
            .frame(width: buttonSide, height: buttonSide)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .disabled(!model.hasSelection)
        .help("Flag")
    }

    private var moveMenu: some View {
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
            Image(systemName: "folder")
                .font(.system(size: iconSize, weight: .medium))
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .disabled(!model.hasSelection)
        .help("Move to folder")
    }

    private var searchButton: some View {
        Button {
            showSearchPopover.toggle()
        } label: {
            Image(systemName: searchText.isEmpty ? "magnifyingglass" : "magnifyingglass.circle.fill")
                .font(.system(size: iconSize, weight: .medium))
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Search mail")
        .popover(isPresented: $showSearchPopover, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Search")
                    .font(.headline)
                TextField("Search mail", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                if !searchText.isEmpty {
                    Button("Clear") { searchText = "" }
                }
            }
            .padding(12)
        }
    }

    private func sideButton(
        _ systemImage: String,
        help: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
        .opacity(disabled ? 0.35 : 1)
    }
}
