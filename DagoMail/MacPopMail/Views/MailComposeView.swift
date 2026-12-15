import SwiftUI

/// Compose / reply / forward sheet. Uses `messageText` (not `body`) so it cannot
/// clash with SwiftUI's `var body`.
struct MailComposeView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var toAddress: String
    @State private var subjectText: String
    @State private var messageText: String
    @State private var draftID: UUID

    let mode: ComposeMode
    let accountEmail: String
    @AppStorage(MailFontKind.emailKey) private var emailFontRaw = MailTypeface.system.rawValue
    @AppStorage(MailFontKind.chromeKey) private var chromeFontRaw = MailTypeface.system.rawValue

    private var emailFace: MailTypeface { .stored(emailFontRaw) }
    private var chromeFace: MailTypeface { .stored(chromeFontRaw) }
    var onSend: (MailMessage) async -> Bool
    var onSaveDraft: (MailMessage) throws -> Void

    init(
        mode: ComposeMode,
        accountEmail: String,
        onSend: @escaping (MailMessage) async -> Bool,
        onSaveDraft: @escaping (MailMessage) throws -> Void
    ) {
        self.mode = mode
        self.accountEmail = accountEmail
        self.onSend = onSend
        self.onSaveDraft = onSaveDraft

        switch mode {
        case .new:
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: "")
            _subjectText = State(initialValue: "")
            _messageText = State(initialValue: "")
        case .draft(let existing):
            _draftID = State(initialValue: existing.id)
            _toAddress = State(initialValue: existing.to)
            _subjectText = State(initialValue: existing.subject)
            _messageText = State(initialValue: existing.body)
        case .reply(let message):
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: Self.extractAddress(message.from))
            _subjectText = State(initialValue: Self.replySubject(message.subject))
            _messageText = State(initialValue: Self.quotedBody(for: message))
        case .replyAll(let message):
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: Self.replyAllRecipients(for: message, accountEmail: accountEmail))
            _subjectText = State(initialValue: Self.replySubject(message.subject))
            _messageText = State(initialValue: Self.quotedBody(for: message))
        case .forward(let message):
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: "")
            _subjectText = State(initialValue: Self.forwardSubject(message.subject))
            _messageText = State(initialValue: Self.forwardedBody(for: message))
        }
    }

    private var canSend: Bool {
        !toAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(mode.navigationTitle)
                    .font(.headline)
                Spacer()
                Button("Save Draft") {
                    saveDraft()
                }
                Button {
                    Task { await send() }
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!canSend)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            VStack(alignment: .leading, spacing: 0) {
                composeField(label: "To", text: $toAddress)
                Divider().padding(.leading, 72)
                composeField(label: "Subject", text: $subjectText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            TextEditor(text: $messageText)
                .font(emailFace.font(size: 15))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 8)
        }
        .frame(minWidth: 560, minHeight: 420, alignment: .topLeading)
        .navigationTitle(mode.navigationTitle)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await send() }
                } label: {
                    Label("Send", systemImage: "paperplane.fill")
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!canSend)
            }
        }
    }

    private func composeField(label: String, text: Binding<String>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(chromeFace.font(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            TextField(label, text: text)
                .font(emailFace.font(size: 15))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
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
            // Keep sheet open; parent surfaces status separately.
        }
    }

    private func send() async {
        let ok = await onSend(makeMessage(folder: .sent))
        if ok { dismiss() }
    }

    // MARK: - Recipients / quoting

    private static func replySubject(_ subject: String) -> String {
        subject.lowercased().hasPrefix("re:") ? subject : "Re: \(subject)"
    }

    private static func forwardSubject(_ subject: String) -> String {
        let lower = subject.lowercased()
        if lower.hasPrefix("fwd:") || lower.hasPrefix("fw:") { return subject }
        return "Fwd: \(subject)"
    }

    private static func quotedBody(for message: MailMessage) -> String {
        let quoted = message.body
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
            .joined(separator: "\n")
        return "\n\nOn \(message.date.formatted()), \(message.from) wrote:\n\(quoted)"
    }

    private static func forwardedBody(for message: MailMessage) -> String {
        """


        Begin forwarded message:

        From: \(message.from)
        To: \(message.to)
        Date: \(message.date.formatted())
        Subject: \(message.subject)

        \(message.body)
        """
    }

    private static func replyAllRecipients(for message: MailMessage, accountEmail: String) -> String {
        let selfAddress = extractAddress(accountEmail).lowercased()
        var addresses: [String] = []
        let from = extractAddress(message.from)
        if !from.isEmpty { addresses.append(from) }
        for part in splitAddresses(message.to) {
            let address = extractAddress(part)
            guard !address.isEmpty else { continue }
            if address.lowercased() == selfAddress { continue }
            if addresses.contains(where: { $0.caseInsensitiveCompare(address) == .orderedSame }) { continue }
            addresses.append(address)
        }
        return addresses.joined(separator: ", ")
    }

    private static func splitAddresses(_ value: String) -> [String] {
        value.split(whereSeparator: { $0 == "," || $0 == ";" }).map(String.init)
    }

    private static func extractAddress(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "<"),
           let end = trimmed.firstIndex(of: ">"),
           start < end {
            return String(trimmed[trimmed.index(after: start)..<end])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }
}
