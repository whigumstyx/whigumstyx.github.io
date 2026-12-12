import SwiftUI

/// Compose / reply sheet. Named MailComposeView (not ComposeView) and uses
/// `messageText` (not `body`) so it cannot clash with SwiftUI's `var body`.
struct MailComposeView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var toAddress: String
    @State private var subjectText: String
    @State private var messageText: String
    @State private var draftID: UUID

    let accountEmail: String
    var onSend: (MailMessage) async -> Bool
    var onSaveDraft: (MailMessage) throws -> Void

    init(
        existing: MailMessage? = nil,
        replyTo: MailMessage? = nil,
        accountEmail: String,
        onSend: @escaping (MailMessage) async -> Bool,
        onSaveDraft: @escaping (MailMessage) throws -> Void
    ) {
        self.accountEmail = accountEmail
        self.onSend = onSend
        self.onSaveDraft = onSaveDraft

        if let existing {
            _draftID = State(initialValue: existing.id)
            _toAddress = State(initialValue: existing.to)
            _subjectText = State(initialValue: existing.subject)
            _messageText = State(initialValue: existing.body)
        } else if let replyTo {
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: replyTo.from)
            let replySubject = replyTo.subject.hasPrefix("Re:") ? replyTo.subject : "Re: \(replyTo.subject)"
            _subjectText = State(initialValue: replySubject)
            let quoted = replyTo.body
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> \($0)" }
                .joined(separator: "\n")
            _messageText = State(initialValue: "\n\nOn \(replyTo.date.formatted()), \(replyTo.from) wrote:\n\(quoted)")
        } else {
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: "")
            _subjectText = State(initialValue: "")
            _messageText = State(initialValue: "")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("To", text: $toAddress)
                TextField("Subject", text: $subjectText)
            }
            .formStyle(.grouped)
            .padding(.bottom, 4)

            TextEditor(text: $messageText)
                .font(.body)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
        }
        .frame(minWidth: 560, minHeight: 420)
        .navigationTitle("New Message")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Save Draft") {
                    saveDraft()
                }
                Button("Send") {
                    Task { await send() }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(toAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func makeMessage(folder: MailFolder) -> MailMessage {
        MailMessage(
            id: draftID,
            folder: folder,
            from: accountEmail,
            to: toAddress.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subjectText,
            body: messageText,
            date: Date(),
            isRead: true
        )
    }

    private func saveDraft() {
        do {
            try onSaveDraft(makeMessage(folder: .drafts))
            dismiss()
        } catch {
            // Keep sheet open; parent status bar shows errors from send path.
        }
    }

    private func send() async {
        let ok = await onSend(makeMessage(folder: .drafts))
        if ok {
            dismiss()
        }
    }
}
