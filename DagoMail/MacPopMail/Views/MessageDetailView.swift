import AppKit
import SwiftUI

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

    var body: some View {
        Group {
            if let message {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(message.displaySubject)
                                .font(appearance.uiFontHeadline)
                                .textSelection(.enabled)
                            if let flag = message.flagColor {
                                Image(systemName: "flag.fill")
                                    .foregroundStyle(flag.color)
                                    .imageScale(.medium)
                                    .accessibilityLabel("\(flag.title) flag")
                            }
                            if message.hasViewableAttachments {
                                Image(systemName: "paperclip")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Has attachments")
                            }
                            Spacer(minLength: 0)
                        }

                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                            GridRow {
                                Text("From").foregroundStyle(.secondary)
                                Text(message.from.isEmpty ? "—" : message.from).textSelection(.enabled)
                            }
                            GridRow {
                                Text("To").foregroundStyle(.secondary)
                                Text(message.displayTo.isEmpty ? "—" : message.displayTo)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !message.cc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                GridRow {
                                    Text("Cc").foregroundStyle(.secondary)
                                    Text(message.cc)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            GridRow {
                                Text("Date").foregroundStyle(.secondary)
                                Text(message.date.formatted(date: .long, time: .shortened))
                            }
                        }
                        .font(appearance.uiFontCaption)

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
                        .background(Color(nsColor: .controlBackgroundColor).opacity(0.92))
                        .overlay(alignment: .top) { Divider() }
                    }
                }
                .toolbar {
                    ToolbarItemGroup {
                        Button {
                            onReply(message)
                        } label: {
                            Label("Reply", systemImage: "arrowshape.turn.up.left")
                        }
                        .disabled(message.folder == .drafts)

                        Button {
                            onReplyAll(message)
                        } label: {
                            Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
                        }
                        .disabled(message.folder == .drafts)

                        Button {
                            onForward(message)
                        } label: {
                            Label("Forward", systemImage: "arrowshape.turn.up.right")
                        }
                        .disabled(message.folder == .drafts)

                        Button {
                            showAttachmentsSheet = true
                        } label: {
                            Label("Attachments", systemImage: "paperclip")
                        }
                        .disabled(!message.hasViewableAttachments)
                        .help(message.hasViewableAttachments
                              ? "\(message.viewableAttachments.count) attachment(s)"
                              : "No attachments")

                        Menu {
                            FlagMenuContent(
                                current: message.flagColor,
                                onSet: { onSetFlag(message, $0) },
                                onToggle: { onToggleFlag(message) }
                            )
                        } label: {
                            if let flag = message.flagColor {
                                Label {
                                    Text("Flag")
                                } icon: {
                                    Image(nsImage: flag.menuFlagImage)
                                }
                            } else {
                                Label("Flag", systemImage: "flag")
                            }
                        }

                        if message.folder == .trash {
                            Button(role: .destructive) {
                                onDeleteForever(message)
                            } label: {
                                Label("Delete Forever", systemImage: "trash.slash")
                            }
                        } else {
                            if message.folder != .spam {
                                Button {
                                    onMarkSpam(message)
                                } label: {
                                    Label("Spam", systemImage: "xmark.bin")
                                }
                            }
                            Button {
                                onTrash(message)
                            } label: {
                                Label("Move to Trash", systemImage: "trash")
                            }
                        }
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
}
