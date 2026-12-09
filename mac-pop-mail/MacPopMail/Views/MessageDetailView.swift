import SwiftUI

struct MessageDetailView: View {
    let message: MailMessage?
    var onReply: (MailMessage) -> Void
    var onTrash: (MailMessage) -> Void
    var onDeleteForever: (MailMessage) -> Void

    var body: some View {
        Group {
            if let message {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(message.displaySubject)
                            .font(.title2.weight(.semibold))
                            .textSelection(.enabled)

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

                        Text(message.body.isEmpty ? "(No content)" : message.body)
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(24)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toolbar {
                    ToolbarItemGroup {
                        Button {
                            onReply(message)
                        } label: {
                            Label("Reply", systemImage: "arrowshape.turn.up.left")
                        }
                        .disabled(message.folder == .drafts)

                        if message.folder == .trash {
                            Button(role: .destructive) {
                                onDeleteForever(message)
                            } label: {
                                Label("Delete Forever", systemImage: "trash.slash")
                            }
                        } else {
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
