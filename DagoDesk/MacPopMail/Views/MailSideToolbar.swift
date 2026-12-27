import AppKit
import SwiftUI

/// Vertical mail actions on the left edge of the Mail tab.
struct MailSideToolbar: View {
    let model: MailToolbarModel
    @Binding var searchText: String
    @State private var showSearchPopover = false

    private let iconSize: CGFloat = 18
    private let buttonSide: CGFloat = 36

    private var isTron: Bool {
        model.appearance.themeTemplate == .tron
    }

    private var chromeBackground: Color {
        model.appearance.themeTemplate.chromeBackground
    }

    private var hairline: Color {
        model.appearance.themeTemplate.hairline
    }

    private var iconTint: Color {
        isTron ? AppThemeTemplate.tronCyanSoft : Color.primary
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                actionCluster
                toolbarDivider
                utilityCluster
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
        }
        .frame(width: 52)
        .frame(maxHeight: .infinity)
        .background(chromeBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(hairline)
                .frame(width: 1)
        }
        .foregroundStyle(iconTint)
    }

    @ViewBuilder
    private var actionCluster: some View {
        getMailMenu
        toolbarButton("square.and.pencil", help: "New Message", action: model.onCompose)

        toolbarDivider

        toolbarButton("arrowshape.turn.up.left", help: "Reply", disabled: !model.canReply, action: model.onReply)
        toolbarButton("arrowshape.turn.up.left.2", help: "Reply All", disabled: !model.canReply, action: model.onReplyAll)
        toolbarButton("arrowshape.turn.up.right", help: "Forward", disabled: !model.canReply, action: model.onForward)

        toolbarDivider

        toolbarButton("trash", help: "Move to Trash", disabled: !model.hasSelection, action: model.onTrash)
        toolbarButton(
            "xmark.bin",
            help: "Mark as Junk",
            disabled: !model.hasSelection || model.selectedMessage?.folder == .spam,
            action: model.onJunk
        )

        flagMenu
        toolbarButton(
            "paperclip",
            help: "Attachments",
            disabled: !(model.selectedMessage?.hasViewableAttachments ?? false),
            action: model.onShowAttachments
        )
    }

    @ViewBuilder
    private var utilityCluster: some View {
        searchButton
        toolbarButton("gearshape", help: "Settings", action: model.onShowSettings)
    }

    private var toolbarDivider: some View {
        Divider()
            .overlay(hairline)
            .frame(width: 22)
            .padding(.vertical, 4)
    }

    private var getMailMenu: some View {
        Menu {
            GetMailMenuContent()
        } label: {
            Image(systemName: "envelope")
                .font(.system(size: iconSize, weight: .medium))
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(Rectangle())
                .overlay {
                    if isTron {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(AppThemeTemplate.tronLine, lineWidth: 1)
                            .padding(3)
                            .allowsHitTesting(false)
                    }
                }
        } primaryAction: {
            Task { await model.mailService.checkMail() }
        }
        .menuStyle(.borderlessButton)
        .disabled(model.mailService.isBusy)
        .help("Get New Mail — click to fetch, or choose an auto-check interval")
        .opacity(model.mailService.isBusy ? 0.35 : 1)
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

    private func toolbarButton(
        _ systemImage: String,
        help: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(systemImage == "trash" ? Color.red : iconTint)
                .frame(width: buttonSide, height: buttonSide)
                .contentShape(Rectangle())
                .overlay {
                    if isTron {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(AppThemeTemplate.tronLine, lineWidth: 1)
                            .padding(3)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
        .opacity(disabled ? 0.35 : 1)
    }
}
