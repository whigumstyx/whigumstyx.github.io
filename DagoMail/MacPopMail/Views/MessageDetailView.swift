import AppKit
import SwiftUI

struct MessageDetailView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @EnvironmentObject private var store: MailStore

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
    @State private var dismissedMailingListBannerIDs: Set<UUID> = []

    var body: some View {
        Group {
            if let message {
                VStack(alignment: .leading, spacing: 0) {
                    if message.isFromMailingList,
                       !dismissedMailingListBannerIDs.contains(message.id) {
                        mailingListBanner(for: message)
                    }

                    thunderbirdHeader(for: message)
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Divider()

                    if message.hasHTML, let html = message.htmlBody {
                        HTMLMailView(
                            html: html,
                            fontFamilyCSS: appearance.bodyCSSFamily,
                            fontSize: appearance.bodyFontSize
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 16)
                    } else {
                        PlainMailBodyView(
                            text: message.body.isEmpty ? "(No content)" : message.body,
                            fontName: appearance.bodyFontName,
                            fontSize: appearance.bodyFontSize
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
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

    /// Apple Mail–style cue when List-Unsubscribe / List-Id / Precedence: list is present.
    private func mailingListBanner(for message: MailMessage) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "envelope.badge")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text("This message is from a mailing list.")
                .font(appearance.uiFontCaption)
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: 8)

            if let url = message.mailingListUnsubscribeURL {
                Button("Unsubscribe") {
                    openUnsubscribe(url)
                }
                .buttonStyle(.plain)
                .font(appearance.uiFontCaption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .help(url.absoluteString)
            }

            Button {
                dismissedMailingListBannerIDs.insert(message.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss mailing list notice")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.92))
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("This message is from a mailing list")
    }

    private func openUnsubscribe(_ url: URL) {
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "http" || scheme == "https" {
            NotificationCenter.default.post(
                name: .dagoMailOpenBrowserURL,
                object: nil,
                userInfo: ["url": url.absoluteString]
            )
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Thunderbird-style header: avatar + From / Subject / To / Reply-To, folder + time on the right.
    private func thunderbirdHeader(for message: MailMessage) -> some View {
        let replyTo = message.replyTo.trimmingCharacters(in: .whitespacesAndNewlines)
        let toLine = message.displayTo
        let cc = message.cc.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(alignment: .top, spacing: 12) {
            ContactAvatarView(
                contact: savedAddresses.contact(forEmail: message.from),
                emailFallback: message.from,
                size: 48
            )
                .environmentObject(savedAddresses)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(fromDisplay(for: message))
                    .font(appearance.headerFontFrom)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(message.displaySubject)
                        .font(appearance.headerFontSubject)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                    if let flag = message.flagColor {
                        FlagGlyph(color: flag, pointSize: max(11, appearance.headerFontSize - 1))
                    }
                    if message.hasViewableAttachments {
                        Image(systemName: "paperclip")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Has attachments")
                    }
                }

                labeledMetaLine(label: "To", value: toLine.isEmpty ? "—" : toLine)

                if !replyTo.isEmpty {
                    labeledMetaLine(label: "Reply-To", value: replyTo)
                }

                if !cc.isEmpty {
                    labeledMetaLine(label: "Cc", value: cc)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: message.folder.systemImage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(folderLocationLabel(for: message))
                        .font(appearance.headerFontMeta)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(headerTime(for: message.date))
                    .font(appearance.headerFontMeta)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "From \(fromDisplay(for: message)), subject \(message.displaySubject), to \(toLine.isEmpty ? "none" : toLine)"
                + (replyTo.isEmpty ? "" : ", reply-to \(replyTo)")
        )
    }

    private func labeledMetaLine(label: String, value: String) -> some View {
        (Text("\(label): ")
            .font(appearance.headerFontMeta.weight(.semibold))
            .foregroundStyle(.primary)
         + Text(value)
            .font(appearance.headerFontMeta)
            .foregroundStyle(.secondary))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fromDisplay(for message: MailMessage) -> String {
        if let contact = savedAddresses.contact(forEmail: message.from),
           !contact.displayName.isEmpty {
            return "\(contact.displayName) <\(contact.email)>"
        }
        let trimmed = message.from.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "(Unknown sender)" : trimmed
    }

    private func folderLocationLabel(for message: MailMessage) -> String {
        let folderName = store.displayName(for: message.folder)
        let linked = store.account(for: message.accountID) ?? store.account
        let accountName = linked.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let accountEmail = linked.emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = accountName.isEmpty ? accountEmail : accountName
        if label.isEmpty { return folderName }
        return "\(folderName) - \(label)"
    }

    private func headerTime(for date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Yesterday \(date.formatted(date: .omitted, time: .shortened))"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// Plain-text mail body with selection that opens postal addresses on the Map tab.
private struct PlainMailBodyView: NSViewRepresentable {
    let text: String
    let fontName: String
    let fontSize: Double

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let textView = MapAwareTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: scroll.contentSize.width,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.onSelectionEnded = { context.coordinator.handleSelection($0) }
        scroll.documentView = textView
        context.coordinator.textView = textView
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? MapAwareTextView else { return }
        if textView.string != text {
            textView.string = text
        }
        textView.font = Self.nsFont(named: fontName, size: fontSize)
        textView.textColor = NSColor.labelColor
        textView.onSelectionEnded = { context.coordinator.handleSelection($0) }
        let width = max(scrollView.contentSize.width, 100)
        textView.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        textView.frame.size.width = width
    }

    private static func nsFont(named name: String, size: Double) -> NSFont {
        let point = CGFloat(max(10, size))
        if name == "System" || name.isEmpty {
            return NSFont.systemFont(ofSize: point)
        }
        return NSFont(name: name, size: point) ?? NSFont.systemFont(ofSize: point)
    }

    final class Coordinator {
        weak var textView: MapAwareTextView?
        private var lastOpened = ""

        func handleSelection(_ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard MapSessionController.looksLikePostalAddress(trimmed) else { return }
            let normalized = MapSessionController.normalizedQuery(trimmed)
            guard normalized != lastOpened else { return }
            lastOpened = normalized
            Task { @MainActor in
                MapSessionController.shared.revealAddress(normalized)
            }
        }
    }
}

private final class MapAwareTextView: NSTextView {
    var onSelectionEnded: ((String) -> Void)?

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        reportSelection()
    }

    override func keyUp(with event: NSEvent) {
        super.keyUp(with: event)
        if event.modifierFlags.contains(.shift) {
            reportSelection()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu(title: "")
        let text = currentSelectionText()
        guard let kind = MapSessionController.selectionKind(for: text) else { return menu }
        if menu.items.contains(where: {
            $0.action == #selector(searchCompanyWebsiteMenuAction(_:))
                || $0.action == #selector(findOnMapMenuAction(_:))
                || $0.action == #selector(openWebsiteMenuAction(_:))
        }) {
            return menu
        }

        var insertAt = 0
        switch kind {
        case .address, .phone:
            let web = NSMenuItem(
                title: "Search for Company Website",
                action: #selector(searchCompanyWebsiteMenuAction(_:)),
                keyEquivalent: ""
            )
            web.target = self
            web.representedObject = text
            menu.insertItem(web, at: insertAt)
            insertAt += 1

            let map = NSMenuItem(
                title: kind == .phone ? "Find Address on Map" : "Show on Map",
                action: #selector(findOnMapMenuAction(_:)),
                keyEquivalent: ""
            )
            map.target = self
            map.representedObject = text
            menu.insertItem(map, at: insertAt)
            insertAt += 1

        case .website:
            let open = NSMenuItem(
                title: "Open Website",
                action: #selector(openWebsiteMenuAction(_:)),
                keyEquivalent: ""
            )
            open.target = self
            open.representedObject = text
            menu.insertItem(open, at: insertAt)
            insertAt += 1

            let map = NSMenuItem(
                title: "Find on Map",
                action: #selector(findOnMapMenuAction(_:)),
                keyEquivalent: ""
            )
            map.target = self
            map.representedObject = text
            menu.insertItem(map, at: insertAt)
            insertAt += 1
        }

        menu.insertItem(.separator(), at: insertAt)
        return menu
    }

    @objc private func searchCompanyWebsiteMenuAction(_ sender: NSMenuItem) {
        let text = (sender.representedObject as? String) ?? currentSelectionText()
        Task { @MainActor in
            MapSessionController.shared.searchForCompanyWebsite(text)
        }
    }

    @objc private func findOnMapMenuAction(_ sender: NSMenuItem) {
        let text = (sender.representedObject as? String) ?? currentSelectionText()
        Task { @MainActor in
            MapSessionController.shared.findOnMap(text)
        }
    }

    @objc private func openWebsiteMenuAction(_ sender: NSMenuItem) {
        let text = (sender.representedObject as? String) ?? currentSelectionText()
        Task { @MainActor in
            MapSessionController.shared.openWebsiteSelection(text)
        }
    }

    private func currentSelectionText() -> String {
        let value = string
        guard let range = selectedRanges.first as? NSRange,
              range.length > 0,
              let swiftRange = Range(range, in: value) else { return "" }
        return String(value[swiftRange])
    }

    private func reportSelection() {
        let text = currentSelectionText()
        guard !text.isEmpty else { return }
        onSelectionEnded?(text)
    }
}
