import AppKit
import SwiftUI

private enum MessageHeaderTab: String, CaseIterable, Identifiable {
    case from = "From"
    case to = "To"
    case cc = "Cc"
    case date = "Date"

    var id: String { rawValue }
}

struct MessageDetailView: View {
    @EnvironmentObject private var appearance: AppearanceSettings

    let message: MailMessage?
    var onReply: (MailMessage) -> Void
    var onReplyAll: (MailMessage) -> Void
    var onForward: (MailMessage) -> Void
    var onSetFlag: (MailMessage, MessageFlagColor?) -> Void
    var onToggleFlag: (MailMessage) -> Void
    var onMarkSpam: (MailMessage) -> Void
    var onTrash: (MailMessage) -> Void
    var onDeleteForever: (MailMessage) -> Void

    @State private var showAttachmentsSheet = false
    @State private var headerTab: MessageHeaderTab = .from

    var body: some View {
        Group {
            if let message {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(message.displaySubject)
                                .font(appearance.headerFontSubject)
                                .textSelection(.enabled)
                            if let flag = message.flagColor {
                                FlagGlyph(color: flag, pointSize: max(12, appearance.headerFontSize))
                            }
                            if message.hasViewableAttachments {
                                Image(systemName: "paperclip")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Has attachments")
                            }
                            Spacer(minLength: 0)
                        }

                        messageActionButtons(for: message)

                        headerTabs(for: message)

                        Text(headerValue(for: message, tab: resolvedHeaderTab(for: message)))
                            .font(appearance.headerFontMeta)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 2)
                            .padding(.vertical, 4)

                        Divider()
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if message.hasHTML, let html = message.htmlBody {
                        HTMLMailView(
                            html: html,
                            fontFamilyCSS: appearance.bodyCSSFamily,
                            fontSize: appearance.bodyFontSize
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 16)
                    } else {
                        ScrollView {
                            Text(message.body.isEmpty ? "(No content)" : message.body)
                                .font(appearance.bodyFont)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 24)
                                .padding(.bottom, 16)
                                .frame(maxWidth: 900, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if message.hasViewableAttachments {
                        AttachmentsPanel(attachments: message.viewableAttachments)
                    } else if message.remoteHasAttachments || message.needsAttachmentRefresh {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Label("Loading attachments…", systemImage: "paperclip")
                                .font(appearance.uiFontCaption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 56)
                        .background(appearance.themeTemplate.listBackground.opacity(0.92))
                        .overlay(alignment: .top) { Divider() }
                    }
                }
                // Reply / Flag / Trash live on the main customizable toolbar only (no duplicates).
                .contextMenu {
                    if message.hasViewableAttachments {
                        Button("Attachments…") { showAttachmentsSheet = true }
                    }
                    if message.folder == .trash {
                        Button("Delete Forever", role: .destructive) { onDeleteForever(message) }
                    }
                }
                .sheet(isPresented: $showAttachmentsSheet) {
                    AttachmentsSheet(attachments: message.viewableAttachments)
                }
                .onChange(of: message.id) { _, _ in
                    headerTab = .from
                }
            } else {
                ContentUnavailableView(
                    "Select a Message",
                    systemImage: "envelope.open",
                    description: Text("Choose a message from the list to read it.")
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func messageActionButtons(for message: MailMessage) -> some View {
        let canComposeReply = message.folder != .drafts
        return HStack(spacing: 6) {
            actionChip(
                title: "Reply",
                systemImage: "arrowshape.turn.up.left",
                disabled: !canComposeReply
            ) {
                onReply(message)
            }
            actionChip(
                title: "Reply All",
                systemImage: "arrowshape.turn.up.left.2",
                disabled: !canComposeReply
            ) {
                onReplyAll(message)
            }
            actionChip(
                title: "Forward",
                systemImage: "arrowshape.turn.up.right",
                disabled: !canComposeReply
            ) {
                onForward(message)
            }
            if message.folder == .trash {
                actionChip(
                    title: "Delete",
                    systemImage: "trash",
                    tint: .red
                ) {
                    onDeleteForever(message)
                }
            } else {
                actionChip(
                    title: "Delete",
                    systemImage: "trash",
                    tint: .red
                ) {
                    onTrash(message)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func actionChip(
        title: String,
        systemImage: String,
        tint: Color? = nil,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let isTron = appearance.themeTemplate == .tron
        let corner: CGFloat = isTron ? 2 : 6
        let foreground = tint ?? (isTron ? AppThemeTemplate.tronCyanSoft : Color.primary)
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(foreground)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color.primary.opacity(0.1))
            )
            .overlay {
                if isTron {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(
                            tint == .red ? Color.red.opacity(0.7) : AppThemeTemplate.tronLine,
                            lineWidth: 1
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .help(title)
    }

    private func availableTabs(for message: MailMessage) -> [MessageHeaderTab] {
        var tabs: [MessageHeaderTab] = [.from, .to]
        if !message.cc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tabs.append(.cc)
        }
        tabs.append(.date)
        return tabs
    }

    private func resolvedHeaderTab(for message: MailMessage) -> MessageHeaderTab {
        let tabs = availableTabs(for: message)
        return tabs.contains(headerTab) ? headerTab : (tabs.first ?? .from)
    }

    private func headerTabs(for message: MailMessage) -> some View {
        let tabs = availableTabs(for: message)
        let active = resolvedHeaderTab(for: message)
        return HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let selected = active == tab
                Button {
                    headerTab = tab
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .background(
                            RoundedRectangle(
                                cornerRadius: appearance.themeTemplate == .tron ? 2 : 6,
                                style: .continuous
                            )
                            .fill(selected ? Color.primary.opacity(0.12) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(
                                cornerRadius: appearance.themeTemplate == .tron ? 2 : 6,
                                style: .continuous
                            )
                            .strokeBorder(
                                selected ? appearance.themeTemplate.hairline : Color.clear,
                                lineWidth: 1
                            )
                        )
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
    }

    private func headerValue(for message: MailMessage, tab: MessageHeaderTab) -> String {
        switch tab {
        case .from:
            return message.from.isEmpty ? "—" : message.from
        case .to:
            return message.displayTo.isEmpty ? "—" : message.displayTo
        case .cc:
            let cc = message.cc.trimmingCharacters(in: .whitespacesAndNewlines)
            return cc.isEmpty ? "—" : cc
        case .date:
            return message.date.formatted(date: .long, time: .shortened)
        }
    }
}
