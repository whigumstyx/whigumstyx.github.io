import AppKit
import SwiftUI

struct MessageDetailView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore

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

    var body: some View {
        Group {
            if let message {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 12) {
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

                        // Always-visible send/receive metadata (not tabbed — values were easy to miss).
                        HStack(alignment: .top, spacing: 12) {
                            ContactAvatarView(contact: nil, emailFallback: message.from, size: 44)
                                .environmentObject(savedAddresses)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 6) {
                                headerField(label: "From", value: fromDisplay(for: message))
                                headerField(label: "To", value: message.displayTo.isEmpty ? "—" : message.displayTo)
                                let cc = message.cc.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !cc.isEmpty {
                                    headerField(label: "Cc", value: cc)
                                }
                                headerField(
                                    label: "Date",
                                    value: message.date.formatted(date: .long, time: .shortened)
                                )
                            }
                        }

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

    private func headerField(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(appearance.headerFontMeta.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(value)
                .font(appearance.headerFontMeta)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }

    private func fromDisplay(for message: MailMessage) -> String {
        if let contact = savedAddresses.contact(forEmail: message.from),
           !contact.displayName.isEmpty {
            return "\(contact.displayName) <\(contact.email)>"
        }
        return message.from.isEmpty ? "—" : message.from
    }
}
