import AppKit
import SwiftUI

struct MessageDetailView: View {
    let message: MailMessage?
    var onReply: (MailMessage) -> Void
    var onReplyAll: (MailMessage) -> Void
    var onForward: (MailMessage) -> Void
    var onSetFlag: (MailMessage, MessageFlagColor?) -> Void
    var onToggleFlag: (MailMessage) -> Void
    var onMarkSpam: (MailMessage) -> Void
    var onTrash: (MailMessage) -> Void
    var onDeleteForever: (MailMessage) -> Void

    var body: some View {
        Group {
            if let message {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(message.displaySubject)
                                .font(.title2.weight(.semibold))
                                .textSelection(.enabled)
                            if let flag = message.flagColor {
                                Image(systemName: "flag.fill")
                                    .foregroundStyle(flag.color)
                                    .imageScale(.medium)
                                    .accessibilityLabel("\(flag.title) flag")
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
                                Text(message.to.isEmpty ? "—" : message.to).textSelection(.enabled)
                            }
                            GridRow {
                                Text("Date").foregroundStyle(.secondary)
                                Text(message.date.formatted(date: .long, time: .shortened))
                            }
                        }
                        .font(.callout)

                        Divider()
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if message.hasHTML, let html = message.htmlBody {
                        HTMLMailView(html: html)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                    } else {
                        ScrollView {
                            Text(message.body.isEmpty ? "(No content)" : message.body)
                                .font(.body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 24)
                                .padding(.bottom, 24)
                                .frame(maxWidth: 900, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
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
