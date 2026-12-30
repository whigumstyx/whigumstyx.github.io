import AppKit
import SwiftUI

/// Mail actions across the top of the Mail tab.
struct MailTopToolbar: View {
    let model: MailToolbarModel

    private let iconSize: CGFloat = 19
    private let buttonSide: CGFloat = 34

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
        HStack(spacing: 2) {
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

            toolbarDivider

            labeledToolbarButton("printer", title: "Print", disabled: !model.hasSelection, action: model.onPrint)
            labeledToolbarButton("doc.richtext", title: "Print as PDF", disabled: !model.hasSelection, action: model.onPrintAsPDF)

            Spacer(minLength: 8)

            toolbarButton("gearshape", help: "Settings", action: model.onShowSettings)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(hairline)
                .frame(height: 1)
        }
        .lineShadow()
        .foregroundStyle(iconTint)
    }

    private var toolbarDivider: some View {
        Divider()
            .overlay(hairline)
            .frame(height: 21)
            .padding(.horizontal, 4)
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
        .accessibilityLabel(help)
    }

    private func labeledToolbarButton(
        _ systemImage: String,
        title: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(iconTint)
            .padding(.horizontal, 8)
            .frame(height: buttonSide)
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
        .help(title)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(title)
    }
}
