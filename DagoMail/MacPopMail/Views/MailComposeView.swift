import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Compose / reply / forward window root (opened via WindowGroup, not a modal sheet).
/// With `defaultValue:`, WindowGroup provides `Binding<UUID>` (non-optional).
struct ComposeWindowRoot: View {
    @Binding var sessionID: UUID
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService

    var body: some View {
        MailComposeView(
            mode: ComposeSessionStore.shared.resolve(sessionID),
            accountEmail: store.account.emailAddress,
            onSend: { draft in
                await mailService.send(draft)
            },
            onSaveDraft: { draft in
                try mailService.saveDraft(draft)
            }
        )
        .onDisappear {
            ComposeSessionStore.shared.remove(sessionID)
        }
    }
}

/// Compose / reply / forward content. Uses `messageText` (not `body`) so it cannot
/// clash with SwiftUI's `var body`.
struct MailComposeView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var signatureStore: SignatureStore
    @EnvironmentObject private var appearance: AppearanceSettings

    @State private var toAddress: String
    @State private var subjectText: String
    @State private var messageText: String
    @State private var attributedBody: NSAttributedString
    @StateObject private var editorBridge = ComposeEditorBridge()
    @State private var draftID: UUID
    @State private var pendingAttachments: [MailAttachment]
    @State private var quotedSource: MailMessage?
    @State private var selectedSignatureID: UUID?
    @State private var didApplyDefaultSignature = false
    @State private var isFileDropTargeted = false

    let mode: ComposeMode
    let accountEmail: String
    var onSend: (MailMessage) async -> Bool
    var onSaveDraft: (MailMessage) throws -> Void

    private var showsSignaturePicker: Bool {
        switch mode {
        case .new, .draft: return true
        case .reply, .replyAll, .forward: return true
        }
    }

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
            _attributedBody = State(initialValue: ComposeRichTextHTML.attributed(fromPlain: ""))
            _pendingAttachments = State(initialValue: [])
            _quotedSource = State(initialValue: nil)
        case .draft(let existing):
            let plain = existing.body
            _draftID = State(initialValue: existing.id)
            _toAddress = State(initialValue: existing.to)
            _subjectText = State(initialValue: existing.subject)
            _messageText = State(initialValue: plain)
            _attributedBody = State(initialValue: Self.attributedBody(for: existing))
            _pendingAttachments = State(initialValue: existing.viewableAttachments)
            _quotedSource = State(initialValue: nil)
        case .reply(let message):
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: Self.extractAddress(message.from))
            _subjectText = State(initialValue: Self.replySubject(message.subject))
            _messageText = State(initialValue: "")
            _attributedBody = State(initialValue: ComposeRichTextHTML.attributed(fromPlain: ""))
            _pendingAttachments = State(initialValue: [])
            _quotedSource = State(initialValue: message)
        case .replyAll(let message):
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: Self.replyAllRecipients(for: message, accountEmail: accountEmail))
            _subjectText = State(initialValue: Self.replySubject(message.subject))
            _messageText = State(initialValue: "")
            _attributedBody = State(initialValue: ComposeRichTextHTML.attributed(fromPlain: ""))
            _pendingAttachments = State(initialValue: [])
            _quotedSource = State(initialValue: message)
        case .forward(let message):
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: "")
            _subjectText = State(initialValue: Self.forwardSubject(message.subject))
            _messageText = State(initialValue: "")
            _attributedBody = State(initialValue: ComposeRichTextHTML.attributed(fromPlain: ""))
            _pendingAttachments = State(initialValue: message.viewableAttachments)
            _quotedSource = State(initialValue: message)
        }
    }

    private var canSend: Bool {
        !toAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var quoteTitle: String {
        switch mode {
        case .forward: return "Forwarded message"
        case .reply, .replyAll: return "Original message"
        default: return "Original message"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(mode.chromeTitle)
                    .font(appearance.composeTitleFont)
                    .lineLimit(2)
                    .help(mode.chromeTitle)
                Spacer(minLength: 12)
                Button {
                    addAttachments()
                } label: {
                    Label("Attach", systemImage: "paperclip")
                }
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

            if !pendingAttachments.isEmpty {
                composeAttachmentsBar
                Divider()
            }

            if showsSignaturePicker {
                signaturePickerBar
                Divider()
            }

            ComposeFormatBar(bridge: editorBridge)
            Divider()

            ComposeRichTextEditor(attributedText: $attributedBody, bridge: editorBridge)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 8)
                .onChange(of: attributedBody.string) { _, newValue in
                    messageText = newValue
                }
                // Keep the original / forwarded message pinned under the reply editor.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let quotedSource {
                        originalMessagePane(quotedSource)
                    }
                }
        }
        .frame(minWidth: 560, minHeight: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if isFileDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .padding(8)
                    .background(
                        Color.accentColor.opacity(0.08)
                            .padding(8)
                    )
                    .allowsHitTesting(false)
            }
        }
        // Finder / desktop files.
        .dropDestination(for: URL.self) { urls, _ in
            importAttachmentURLs(urls)
        } isTargeted: { targeted in
            isFileDropTargeted = targeted
        }
        // Attachments dragged from a message reader chip.
        .dropDestination(for: MailAttachment.self) { attachments, _ in
            for attachment in attachments {
                appendAttachment(attachment)
            }
            return !attachments.isEmpty
        } isTargeted: { targeted in
            isFileDropTargeted = targeted
        }
        .navigationTitle(mode.navigationTitle)
        .onAppear {
            applyDefaultSignatureIfNeeded()
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .automatic) {
                Button {
                    addAttachments()
                } label: {
                    Label("Attach", systemImage: "paperclip")
                }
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

    private var composeAttachmentsBar: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 8) {
                ForEach(pendingAttachments) { attachment in
                    HStack(spacing: 6) {
                        Image(systemName: "doc")
                            .foregroundStyle(.secondary)
                        Text(attachment.filename)
                            .lineLimit(1)
                            .frame(maxWidth: 140)
                        Text(attachment.displaySize)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Button {
                            pendingAttachments.removeAll { $0.id == attachment.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Remove attachment")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Dropdown above the message body to pick / clear a signature.
    private var signaturePickerBar: some View {
        HStack(spacing: 10) {
            Text("Signature")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Picker("Signature", selection: $selectedSignatureID) {
                Text("None").tag(Optional<UUID>.none)
                ForEach(signatureStore.signatures) { signature in
                    Text(signature.name).tag(Optional(signature.id))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 260)
            .onChange(of: selectedSignatureID) { _, newValue in
                applySignature(id: newValue)
            }

            if signatureStore.signatures.isEmpty {
                Text("Add signatures in Settings")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private func applyDefaultSignatureIfNeeded() {
        guard !didApplyDefaultSignature else { return }
        didApplyDefaultSignature = true
        // Only auto-insert for brand-new messages (not drafts that already have a body).
        guard case .new = mode else { return }
        guard let defaultID = signatureStore.defaultSignatureID,
              signatureStore.signature(id: defaultID) != nil else { return }
        selectedSignatureID = defaultID
        applySignature(id: defaultID)
    }

    private func applySignature(id: UUID?) {
        let signature = signatureStore.signature(id: id)
        let nextPlain = SignatureStore.applying(signature, to: attributedBody.string)
        attributedBody = ComposeRichTextHTML.attributed(fromPlain: nextPlain)
        messageText = nextPlain
    }

    private static func attributedBody(for message: MailMessage) -> NSAttributedString {
        if let html = message.htmlBody,
           !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let data = html.data(using: .utf8),
           let parsed = try? NSAttributedString(
            data: data,
            options: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue
            ],
            documentAttributes: nil
           ) {
            return parsed
        }
        return ComposeRichTextHTML.attributed(fromPlain: message.body)
    }

    private func originalMessagePane(_ message: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            // Match received-mail header typography (Header font setting).
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(quoteTitle, systemImage: "envelope.open")
                        .font(appearance.headerFontMeta)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }

                Text(message.displaySubject)
                    .font(appearance.headerFontSubject)
                    .textSelection(.enabled)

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
                .font(appearance.headerFontMeta)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)

            Divider()

            Group {
                if message.hasHTML, let html = message.htmlBody {
                    HTMLMailView(
                        html: html,
                        fontFamilyCSS: appearance.bodyCSSFamily,
                        fontSize: appearance.bodyFontSize
                    )
                } else {
                    ScrollView {
                        Text(quotePlainBody(for: message))
                            .font(appearance.bodyFont)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                    }
                }
            }
            .frame(minHeight: 160, idealHeight: 220, maxHeight: 280)
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.92))
    }

    private func quotePlainBody(for message: MailMessage) -> String {
        let plain = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !plain.isEmpty { return plain }
        let preview = message.preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preview.isEmpty, preview != "(No content)" { return preview }
        return "(No content)"
    }

    private func composeField(label: String, text: Binding<String>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            TextField(label, text: text)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func makeMessage(folder: MailFolder) -> MailMessage {
        let replyPlain = attributedBody.string
        let replyHTML = ComposeRichTextHTML.html(from: attributedBody)
        let quote: String?
        if let quotedSource {
            switch mode {
            case .forward:
                quote = Self.forwardedBody(for: quotedSource)
            default:
                quote = Self.quotedBody(for: quotedSource)
            }
        } else {
            quote = nil
        }

        let composedBody: String
        if let quote {
            let prefix = replyPlain.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedQuote = quote.trimmingCharacters(in: .whitespacesAndNewlines)
            composedBody = prefix.isEmpty ? trimmedQuote : prefix + "\n\n" + trimmedQuote
        } else {
            composedBody = replyPlain
        }

        let composedHTML = ComposeRichTextHTML.combining(bodyHTML: replyHTML, quotePlain: quote)

        return MailMessage(
            id: draftID,
            folder: folder,
            from: accountEmail,
            to: toAddress.trimmingCharacters(in: .whitespacesAndNewlines),
            subject: subjectText,
            body: composedBody,
            htmlBody: composedHTML,
            date: Date(),
            isRead: true,
            attachments: pendingAttachments,
            remoteHasAttachments: !pendingAttachments.isEmpty,
            attachmentsProbed: true
        )
    }

    private func addAttachments() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach"
        panel.message = "Choose files to attach"
        guard panel.runModal() == .OK else { return }
        _ = importAttachmentURLs(panel.urls)
    }

    @discardableResult
    private func importAttachmentURLs(_ urls: [URL]) -> Bool {
        var imported = false
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            guard url.isFileURL,
                  let data = try? Data(contentsOf: url),
                  !data.isEmpty else { continue }
            let filename = url.lastPathComponent
            let mime = mimeType(for: url) ?? "application/octet-stream"
            let attachment = MailAttachment(
                filename: filename,
                mimeType: mime,
                byteCount: data.count,
                isInline: false,
                contentBase64: data.base64EncodedString()
            )
            if appendAttachment(attachment) {
                imported = true
            }
        }
        return imported
    }

    @discardableResult
    private func appendAttachment(_ attachment: MailAttachment) -> Bool {
        // Fresh id so the same file can be re-attached after removal.
        let copy = MailAttachment(
            filename: attachment.filename,
            mimeType: attachment.mimeType,
            byteCount: attachment.byteCount,
            isInline: attachment.isInline,
            contentBase64: attachment.contentBase64
        )
        guard !copy.contentBase64.isEmpty else { return false }
        if pendingAttachments.contains(where: {
            $0.filename == copy.filename && $0.byteCount == copy.byteCount
        }) {
            return false
        }
        pendingAttachments.append(copy)
        return true
    }

    private func mimeType(for url: URL) -> String? {
        if let type = UTType(filenameExtension: url.pathExtension),
           let mime = type.preferredMIMEType {
            return mime
        }
        return nil
    }

    private func saveDraft() {
        do {
            try onSaveDraft(makeMessage(folder: .drafts))
            dismiss()
        } catch {
            // Keep window open; parent surfaces status separately.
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

    private static func quoteSourceText(for message: MailMessage) -> String {
        let plain = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !plain.isEmpty { return plain }
        if message.hasHTML, let html = message.htmlBody {
            // Lightweight fallback when only HTML was stored.
            return html
                .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func quotedBody(for message: MailMessage) -> String {
        let quoted = quoteSourceText(for: message)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
            .joined(separator: "\n")
        return "On \(message.date.formatted()), \(message.from) wrote:\n\(quoted)"
    }

    private static func forwardedBody(for message: MailMessage) -> String {
        """
        Begin forwarded message:

        From: \(message.from)
        To: \(message.displayTo)
        Date: \(message.date.formatted())
        Subject: \(message.subject)

        \(quoteSourceText(for: message))
        """
    }

    private static func replyAllRecipients(for message: MailMessage, accountEmail: String) -> String {
        let selfAddress = MailAddressParsing.extract(accountEmail).lowercased()
        var addresses: [String] = []
        let from = MailAddressParsing.extract(message.from)
        if !from.isEmpty { addresses.append(from) }
        for part in MailAddressParsing.split(message.to) + MailAddressParsing.split(message.cc) {
            let address = MailAddressParsing.extract(part)
            guard !address.isEmpty else { continue }
            if address.lowercased() == selfAddress { continue }
            if addresses.contains(where: { $0.caseInsensitiveCompare(address) == .orderedSame }) { continue }
            addresses.append(address)
        }
        return addresses.joined(separator: ", ")
    }

    private static func extractAddress(_ value: String) -> String {
        MailAddressParsing.extract(value)
    }
}
