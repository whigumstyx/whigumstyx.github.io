import SwiftUI

// Build stamp: compose-messageBody-v2 — if you still see "Invalid redeclaration of 'body'",
// you are building an outdated unzip. Re-download the branch zip / open this file and confirm
// the message text state is named `messageBody`, not `body`.
struct ComposeView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var to: String
    @State private var subject: String
    /// Message text — must not be named `body` (clashes with SwiftUI's `var body`).
    @State private var messageBody: String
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
            _to = State(initialValue: existing.to)
            _subject = State(initialValue: existing.subject)
            _messageBody = State(initialValue: existing.body)
        } else if let replyTo {
            _draftID = State(initialValue: UUID())
            _to = State(initialValue: replyTo.from)
            let subject = replyTo.subject.hasPrefix("Re:") ? replyTo.subject : "Re: \(replyTo.subject)"
            _subject = State(initialValue: subject)
            let quoted = replyTo.body
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> \($0)" }
                .joined(separator: "\n")
            _messageBody = State(initialValue: "\n\nOn \(replyTo.date.formatted()), \(replyTo.from) wrote:\n\(quoted)")
        } else {
            _draftID = State(initialValue: UUID())
            _to = State(initialValue: "")
            _subject = State(initialValue: "")
            _messageBody = State(initialValue: "")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("To", text: $to)
                TextField("Subject", text: $subject)
            }
            .formStyle(.grouped)
            .padding(.bottom, 4)

            TextEditor(text: $messageBody)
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
                .disabled(to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func makeMessage(folder: MailFolder) -> MailMessage {
        MailMessage(
            id: draftID,
            folder: folder,
            from: accountEmail,
            to: to.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subject,
            body: messageBody,
            date: Date(),
            isRead: true
        )
    }

    private func saveDraft() {
        do {
            try onSaveDraft(makeMessage(folder: .drafts))
            dismiss()
        } catch {
            // Surface via parent status; keep sheet open.
        }
    }

    private func send() async {
        let ok = await onSend(makeMessage(folder: .drafts))
        if ok {
            dismiss()
        }
    }
}
