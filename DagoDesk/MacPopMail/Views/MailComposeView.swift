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
        let mode = ComposeSessionStore.shared.resolve(sessionID)
        let sending = Self.sendingAccount(for: mode, store: store)
        MailComposeView(
            mode: mode,
            accountEmail: sending.emailAddress,
            accountID: sending.id,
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

    private static func sendingAccount(for mode: ComposeMode, store: MailStore) -> AccountSettings {
        switch mode {
        case .new:
            return store.account
        case .draft(let message), .reply(let message), .replyAll(let message), .forward(let message):
            return store.account(for: message.accountID) ?? store.account
        }
    }
}

/// Compose / reply / forward content. Uses `messageText` (not `body`) so it cannot
/// clash with SwiftUI's `var body`.
struct MailComposeView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService
    @EnvironmentObject private var signatureStore: SignatureStore
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore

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
    /// Height of the new-message editor when a quoted original is shown (reply/forward).
    /// Window growth goes to the original pane; drag the separator to change this.
    @AppStorage(ColumnLayoutStorage.composeBodyHeightKey) private var composeBodyHeightStorage = ColumnLayoutStorage.composeBodyHeightDefault
    @State private var composeBodyHeightDragStart: CGFloat?

    private var composeBodyHeight: CGFloat {
        get { CGFloat(composeBodyHeightStorage) }
        nonmutating set { composeBodyHeightStorage = Double(newValue) }
    }

    let mode: ComposeMode
    let accountEmail: String
    let accountID: UUID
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
        accountID: UUID,
        onSend: @escaping (MailMessage) async -> Bool,
        onSaveDraft: @escaping (MailMessage) throws -> Void
    ) {
        self.mode = mode
        self.onSend = onSend
        self.onSaveDraft = onSaveDraft

        switch mode {
        case .new:
            self.accountEmail = accountEmail
            self.accountID = accountID
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: "")
            _subjectText = State(initialValue: "")
            _messageText = State(initialValue: "")
            _attributedBody = State(initialValue: ComposeRichTextHTML.attributed(fromPlain: ""))
            _pendingAttachments = State(initialValue: [])
            _quotedSource = State(initialValue: nil)
        case .draft(let existing):
            self.accountID = existing.accountID ?? accountID
            self.accountEmail = accountEmail
            let plain = existing.body
            _draftID = State(initialValue: existing.id)
            _toAddress = State(initialValue: existing.to)
            _subjectText = State(initialValue: existing.subject)
            _messageText = State(initialValue: plain)
            _attributedBody = State(initialValue: Self.attributedBody(for: existing))
            _pendingAttachments = State(initialValue: existing.viewableAttachments)
            _quotedSource = State(initialValue: nil)
        case .reply(let message):
            self.accountID = message.accountID ?? accountID
            self.accountEmail = accountEmail
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: Self.extractAddress(message.from))
            _subjectText = State(initialValue: Self.replySubject(message.subject))
            _messageText = State(initialValue: "")
            _attributedBody = State(initialValue: ComposeRichTextHTML.attributed(fromPlain: ""))
            _pendingAttachments = State(initialValue: [])
            _quotedSource = State(initialValue: message)
        case .replyAll(let message):
            self.accountID = message.accountID ?? accountID
            self.accountEmail = accountEmail
            _draftID = State(initialValue: UUID())
            _toAddress = State(initialValue: Self.replyAllRecipients(for: message, accountEmail: accountEmail))
            _subjectText = State(initialValue: Self.replySubject(message.subject))
            _messageText = State(initialValue: "")
            _attributedBody = State(initialValue: ComposeRichTextHTML.attributed(fromPlain: ""))
            _pendingAttachments = State(initialValue: [])
            _quotedSource = State(initialValue: message)
        case .forward(let message):
            self.accountID = message.accountID ?? accountID
            self.accountEmail = accountEmail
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
                    .font(appearance.bodyFont.weight(.semibold))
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
            .font(appearance.bodyFont)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().lineShadow()

            VStack(alignment: .leading, spacing: 0) {
                RecipientAddressField(
                    label: "To",
                    text: $toAddress,
                    addressBook: savedAddresses,
                    font: appearance.bodyFont
                )
                Divider().lineShadow().padding(.leading, 72)
                composeField(label: "Subject", text: $subjectText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider().lineShadow()

            if showsSignaturePicker {
                signaturePickerBar
                Divider().lineShadow()
            }

            ComposeFormatBar(
                bridge: editorBridge,
                textSize: CGFloat(appearance.bodyFontSize),
                onAttachGIF: { attachment in
                    _ = appendAttachment(attachment)
                }
            )
            Divider().lineShadow()

            if let quotedSource {
                // Reply/forward: fixed compose height (drag separator) + flexible original pane
                // (window bottom stretch reveals more of the previous email).
                composeWithQuotedSplit(quotedSource)
            } else {
                ComposeRichTextEditor(
                    attributedText: $attributedBody,
                    bridge: editorBridge,
                    fontSize: CGFloat(appearance.bodyFontSize),
                    onAttachFiles: { urls in
                        _ = importAttachmentURLs(urls)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 8)
                .onChange(of: attributedBody.string) { _, newValue in
                    messageText = newValue
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !pendingAttachments.isEmpty {
                        AttachmentsPanel(attachments: pendingAttachments) { attachment in
                            pendingAttachments.removeAll { $0.id == attachment.id }
                        }
                    }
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
        // Pictures and files dragged out of Messages, and mailbox rows attached as `.eml`.
        .composeMessagesDrop(
            isTargeted: $isFileDropTargeted,
            onMail: { ids in
                let unique = Array(Set(ids))
                guard !unique.isEmpty else { return false }
                Task { await importDraggedMessages(unique) }
                return true
            },
            onAttach: { urls in importAttachmentURLs(urls) }
        )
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

    /// Dropdown above the message body to pick / clear a signature.
    private var signaturePickerBar: some View {
        HStack(spacing: 10) {
            Text("Signature")
                .font(appearance.bodyFont.weight(.semibold))
                .foregroundStyle(.secondary)

            Picker("Signature", selection: $selectedSignatureID) {
                Text("None").tag(Optional<UUID>.none)
                ForEach(signatureStore.signatures) { signature in
                    Text(signature.name).tag(Optional(signature.id))
                }
            }
            .labelsHidden()
            .font(appearance.bodyFont)
            .frame(maxWidth: 260)
            .onChange(of: selectedSignatureID) { _, newValue in
                applySignature(id: newValue)
            }

            if signatureStore.signatures.isEmpty {
                Text("Add signatures in Settings")
                    .font(appearance.bodyFont)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .font(appearance.bodyFont)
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
        attributedBody = ComposeRichTextHTML.attributed(
            fromPlain: nextPlain,
            fontSize: CGFloat(appearance.bodyFontSize)
        )
        messageText = nextPlain
    }

    private static func attributedBody(for message: MailMessage) -> NSAttributedString {
        let size = CGFloat(AppearanceSettings.shared.bodyFontSize)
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
            // Keep HTML font sizes / faces from the quoted message when present.
            return parsed
        }
        return ComposeRichTextHTML.attributed(fromPlain: message.body, fontSize: size)
    }

    /// Editor + drag handle + original message. Compose height is sticky; leftover
    /// vertical space (including window growth) goes to the quoted pane.
    private func composeWithQuotedSplit(_ message: MailMessage) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let minCompose: CGFloat = 96
                let minQuote: CGFloat = 140
                let handleHeight: CGFloat = 10
                let maxCompose = max(minCompose, geo.size.height - minQuote - handleHeight)
                let clampedCompose = min(max(composeBodyHeight, minCompose), maxCompose)

                VStack(spacing: 0) {
                    ComposeRichTextEditor(
                        attributedText: $attributedBody,
                        bridge: editorBridge,
                        fontSize: CGFloat(appearance.bodyFontSize),
                        onAttachFiles: { urls in
                            _ = importAttachmentURLs(urls)
                        }
                    )
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: clampedCompose, alignment: .top)
                    .clipped()
                    .onChange(of: attributedBody.string) { _, newValue in
                        messageText = newValue
                    }

                    composeQuoteResizeHandle(maxCompose: maxCompose, minCompose: minCompose)
                        .frame(height: handleHeight)

                    originalMessagePane(message)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                .onAppear {
                    composeBodyHeight = min(max(composeBodyHeight, minCompose), maxCompose)
                }
                .onChange(of: maxCompose) { _, newMax in
                    if composeBodyHeight > newMax {
                        composeBodyHeight = newMax
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if !pendingAttachments.isEmpty {
                AttachmentsPanel(attachments: pendingAttachments) { attachment in
                    pendingAttachments.removeAll { $0.id == attachment.id }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func composeQuoteResizeHandle(maxCompose: CGFloat, minCompose: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
                .frame(maxWidth: .infinity)
                .lineShadow()
            Color.clear
                .contentShape(Rectangle())
                .onHover { hovering in
                    if hovering {
                        NSCursor.resizeUpDown.push()
                    } else {
                        NSCursor.pop()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if composeBodyHeightDragStart == nil {
                                composeBodyHeightDragStart = composeBodyHeight
                            }
                            let start = composeBodyHeightDragStart ?? composeBodyHeight
                            composeBodyHeight = min(
                                max(start + value.translation.height, minCompose),
                                maxCompose
                            )
                        }
                        .onEnded { _ in
                            composeBodyHeightDragStart = nil
                        }
                )
                .help("Drag to resize the new message")
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .zIndex(1)
    }

    private func originalMessagePane(_ message: MailMessage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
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

            Divider().lineShadow()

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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                .font(appearance.bodyFont)
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            TextField(label, text: text)
                .font(appearance.bodyFont)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func makeMessage(folder: MailFolder) -> MailMessage {
        // If paths already leaked into the body (older drops), promote them to real attachments.
        reclaimFilePathsFromBody()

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
            attachmentsProbed: true,
            accountID: accountID
        )
    }

    /// Convert any `file://` / absolute path tokens left in the body into MIME attachments
    /// and remove those tokens so they are not sent as plain-text “file roots”.
    private func reclaimFilePathsFromBody() {
        let plain = attributedBody.string as NSString
        guard plain.length > 0 else { return }

        var urls: [URL] = []
        var ranges: [NSRange] = []

        // file://… links
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            detector.enumerateMatches(
                in: plain as String,
                options: [],
                range: NSRange(location: 0, length: plain.length)
            ) { match, _, _ in
                guard let match, let url = match.url, url.isFileURL else { return }
                urls.append(url)
                ranges.append(match.range)
            }
        }

        // Absolute POSIX paths that exist on disk (common NSTextView drop leftover).
        let pathPattern = #"(?m)(^|\s)(/Users/[^\s]+|/Volumes/[^\s]+|/private/[^\s]+)"#
        if let regex = try? NSRegularExpression(pattern: pathPattern) {
            regex.enumerateMatches(
                in: plain as String,
                options: [],
                range: NSRange(location: 0, length: plain.length)
            ) { match, _, _ in
                guard let match, match.numberOfRanges >= 3,
                      let pathRange = Range(match.range(at: 2), in: plain as String) else { return }
                let path = String((plain as String)[pathRange])
                let url = URL(fileURLWithPath: path)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
                      !isDir.boolValue else { return }
                urls.append(url)
                ranges.append(match.range(at: 2))
            }
        }

        guard !urls.isEmpty else { return }
        _ = importAttachmentURLs(urls)

        let mutable = NSMutableAttributedString(attributedString: attributedBody)
        for range in ranges.sorted(by: { $0.location > $1.location }) {
            guard NSMaxRange(range) <= mutable.length else { continue }
            mutable.replaceCharacters(in: range, with: "")
        }
        // Collapse leftover blank lines from removed paths.
        let cleaned = mutable.string
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        attributedBody = ComposeRichTextHTML.attributed(
            fromPlain: cleaned,
            fontSize: CGFloat(appearance.bodyFontSize)
        )
        messageText = attributedBody.string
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

    /// Drag one or more mailbox messages onto compose → attach each as `.eml`.
    @MainActor
    private func importDraggedMessages(_ ids: [UUID]) async {
        let showBar = TransferStatusController.showsImport(fileCount: ids.count)
        if showBar {
            TransferStatus.beginExport(
                title: "Exporting mail…",
                detail: TransferStatusController.count(ids.count, "message"),
                fraction: 0
            )
        }
        var exported = 0
        for (index, id) in ids.enumerated() {
            if showBar {
                TransferStatus.step(
                    title: "Exporting mail…",
                    detail: "\(index + 1) of \(ids.count)",
                    done: index,
                    total: ids.count
                )
            }
            if store.messages.first(where: { $0.id == id })?.needsAttachmentRefresh == true {
                await mailService.ensureAttachments(for: id)
            }
            guard let message = store.messages.first(where: { $0.id == id }),
                  let attachment = MailEMLExporter.attachment(from: message) else { continue }
            if appendAttachment(attachment) { exported += 1 }
        }
        if showBar {
            if exported > 0 {
                TransferStatus.succeed("Exported \(TransferStatusController.count(exported, "message"))")
            } else {
                TransferStatus.fail("Couldn’t export mail", detail: "No messages were attached.")
            }
        }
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
            $0.filename == copy.filename && $0.byteCount == copy.byteCount && $0.contentBase64 == copy.contentBase64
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
        let draft = makeMessage(folder: .sent)
        let ok = await onSend(draft)
        if ok {
            savedAddresses.remember(from: draft.to)
            dismiss()
        }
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
