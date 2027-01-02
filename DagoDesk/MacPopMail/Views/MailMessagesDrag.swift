import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Carries copies of mailbox messages into Messages.
@MainActor
enum MailMessagesDrag {
    static weak var mailStore: MailStore?

    static let payloadType = NSPasteboard.PasteboardType(UTType.dagomailMessage.identifier)
    /// Written by the drag that starts on the body of a mail row.
    static let markerType = NSPasteboard.PasteboardType("com.whigumstyx.dagodesk.mail-copy")
    static let draggedTypes: [NSPasteboard.PasteboardType] = [payloadType, markerType]

    /// The message currently being dragged.
    private static var activePayload: MailDragPayload?

    static func isMailDrag(_ pasteboard: NSPasteboard) -> Bool {
        guard let types = pasteboard.types else { return false }
        return draggedTypes.contains { types.contains($0) }
    }

    static func payload(from pasteboard: NSPasteboard) -> MailDragPayload? {
        guard isMailDrag(pasteboard) else { return nil }
        for type in [markerType, payloadType] {
            guard let data = pasteboard.data(forType: type) else { continue }
            if let payload = try? JSONDecoder().decode(MailDragPayload.self, from: data), !payload.messageIDs.isEmpty {
                return payload
            }
            if let payload = try? PropertyListDecoder().decode(MailDragPayload.self, from: data), !payload.messageIDs.isEmpty {
                return payload
            }
        }
        return activePayload
    }

    /// Puts the dragged messages' text in the reply. The mailbox keeps the originals.
    @discardableResult
    static func drop(_ pasteboard: NSPasteboard, into store: MessagesStore) -> Bool {
        guard let payload = payload(from: pasteboard), let mailStore else { return false }
        let wanted = Set(payload.copyIDs.isEmpty ? payload.messageIDs : payload.copyIDs)
        let messages = mailStore.messages
            .filter { wanted.contains($0.id) }
            .sorted { $0.date < $1.date }
        guard !messages.isEmpty else {
            store.noteStatus("That email is no longer in the mailbox.")
            return false
        }
        let copy = messages.map(text(for:)).joined(separator: "\n\n———\n\n")
        store.appendToDraft(copy)
        return true
    }

    static func text(for message: MailMessage) -> String {
        var lines = ["Subject: \(message.displaySubject)"]
        let from = message.from.trimmingCharacters(in: .whitespacesAndNewlines)
        if !from.isEmpty { lines.append("From: \(from)") }
        let body = bodyText(for: message)
        let header = lines.joined(separator: "\n")
        return body.isEmpty ? header : header + "\n\n" + body
    }

    private static func bodyText(for message: MailMessage) -> String {
        var body = message.body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty, message.hasHTML, let html = message.htmlBody {
            body = RFC822Parser.plainText(fromHTML: html)
        }
        return body.replacingOccurrences(of: #"\n[ \t]*\n(?:[ \t]*\n)+"#, with: "\n\n", options: .regularExpression)
    }

    /// Starts a message drag from the body of a mail row.
    @discardableResult
    static func begin(from view: NSView, event: NSEvent, payload: MailDragPayload, title: String) -> Bool {
        guard view.window != nil, let data = try? JSONEncoder().encode(payload) else { return false }
        let writer = NSPasteboardItem()
        writer.setData(data, forType: payloadType)
        writer.setData(data, forType: markerType)
        let dragged = NSDraggingItem(pasteboardWriter: writer)
        let preview = previewImage(title)
        // The swipe monitor never takes hits, so the list's scroll view carries the drag.
        let host: NSView = view.enclosingScrollView ?? view.window?.contentView ?? view
        let local = host.convert(event.locationInWindow, from: nil)
        let frame = NSRect(
            x: local.x - 16,
            y: local.y - preview.size.height / 2,
            width: preview.size.width,
            height: preview.size.height
        )
        dragged.setDraggingFrame(frame, contents: preview)
        activePayload = payload
        let session = host.beginDraggingSession(with: [dragged], event: event, source: MailRowDragSource.shared)
        session.animatesToStartingPositionsOnCancelOrFail = true
        return true
    }

    private static func previewImage(_ title: String) -> NSImage {
        let label = title.count > 48 ? String(title.prefix(47)) + "…" : title
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let text = NSAttributedString(string: label, attributes: attributes)
        let textSize = text.size()
        let size = NSSize(width: ceil(textSize.width) + 40, height: 28)
        return NSImage(size: size, flipped: false) { rect in
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            let symbol = NSImage(systemSymbolName: "envelope.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.white]))
            symbol?.draw(in: NSRect(x: 8, y: 8, width: 16, height: 12))
            text.draw(at: NSPoint(x: 30, y: (rect.height - textSize.height) / 2))
            return true
        }
    }
}

/// Carries a local mail folder while it is dragged in the sidebar tree.
@MainActor
enum MailFolderDrag {
    static let payloadType = NSPasteboard.PasteboardType(UTType.dagomailFolder.identifier)
    static let markerType = NSPasteboard.PasteboardType("com.whigumstyx.dagodesk.mail-folder")
    static let draggedTypes: [NSPasteboard.PasteboardType] = [payloadType, markerType]

    /// Folder currently being dragged. Used when the pasteboard has not delivered the id yet.
    private(set) static var activeFolderID: UUID?

    static func begin(folderID: UUID) -> NSItemProvider {
        activeFolderID = folderID
        let provider = NSItemProvider()
        let data = Data(folderID.uuidString.utf8)
        provider.registerDataRepresentation(
            forTypeIdentifier: payloadType.rawValue,
            visibility: .ownProcess
        ) { completion in
            completion(data, nil)
            return nil
        }
        provider.registerDataRepresentation(
            forTypeIdentifier: markerType.rawValue,
            visibility: .ownProcess
        ) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    static func isFolderDrag(_ pasteboard: NSPasteboard) -> Bool {
        guard !MailMessagesDrag.isMailDrag(pasteboard) else { return false }
        if let types = pasteboard.types, draggedTypes.contains(where: { types.contains($0) }) {
            return true
        }
        // SwiftUI may not publish the custom type until the drop. The id is set when the drag starts.
        return activeFolderID != nil && NSEvent.pressedMouseButtons & 1 != 0
    }

    static func folderID(from pasteboard: NSPasteboard) -> UUID? {
        guard isFolderDrag(pasteboard) else { return nil }
        for type in [markerType, payloadType] {
            if let raw = pasteboard.string(forType: type), let id = UUID(uuidString: raw) {
                return id
            }
            if let data = pasteboard.data(forType: type),
               let raw = String(data: data, encoding: .utf8),
               let id = UUID(uuidString: raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return id
            }
        }
        return activeFolderID
    }

    static func noteFinished() {
        activeFolderID = nil
        EmulatorROMDrop.noteDragFinished()
    }
}

/// Carries a favorite-folder alias while it is dragged in the sidebar.
@MainActor
enum MailFavoriteFolderDrag {
    static let payloadType = NSPasteboard.PasteboardType(UTType.dagomailFavoriteFolder.identifier)
    static let markerType = NSPasteboard.PasteboardType("com.whigumstyx.dagodesk.mail-favorite-folder")
    static let draggedTypes: [NSPasteboard.PasteboardType] = [payloadType, markerType]

    private(set) static var activeFavoriteID: UUID?

    static func begin(favoriteID: UUID) -> NSItemProvider {
        activeFavoriteID = favoriteID
        let provider = NSItemProvider()
        let data = Data(favoriteID.uuidString.utf8)
        provider.registerDataRepresentation(
            forTypeIdentifier: payloadType.rawValue,
            visibility: .ownProcess
        ) { completion in
            completion(data, nil)
            return nil
        }
        provider.registerDataRepresentation(
            forTypeIdentifier: markerType.rawValue,
            visibility: .ownProcess
        ) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    static func isFavoriteDrag(_ pasteboard: NSPasteboard) -> Bool {
        guard !MailMessagesDrag.isMailDrag(pasteboard) else { return false }
        if let types = pasteboard.types, draggedTypes.contains(where: { types.contains($0) }) {
            return true
        }
        return activeFavoriteID != nil && NSEvent.pressedMouseButtons & 1 != 0
    }

    static func favoriteID(from pasteboard: NSPasteboard) -> UUID? {
        guard isFavoriteDrag(pasteboard) else { return nil }
        for type in [markerType, payloadType] {
            if let raw = pasteboard.string(forType: type), let id = UUID(uuidString: raw) {
                return id
            }
            if let data = pasteboard.data(forType: type),
               let raw = String(data: data, encoding: .utf8),
               let id = UUID(uuidString: raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return id
            }
        }
        return activeFavoriteID
    }

    static func noteFinished() {
        activeFavoriteID = nil
    }
}

/// Where the pointer is over a folder row while a folder is dragged.
enum MailFolderDropZone {
    case before
    case into
    case after

    static func zone(at point: NSPoint, in bounds: NSRect, flipped: Bool) -> MailFolderDropZone {
        let height = max(bounds.height, 1)
        let yFromTop = flipped ? point.y - bounds.minY : bounds.maxY - point.y
        let fraction = yFromTop / height
        if fraction < 0.28 { return .before }
        if fraction > 0.72 { return .after }
        return .into
    }
}

/// Drop target for rearranging local folders. Email drops stay on `mailboxDropTarget`.
struct MailFolderDropCatcher: NSViewRepresentable {
    var accepts: (NSPasteboard) -> Bool
    var onTargeted: (Bool, MailFolderDropZone) -> Void
    var onDrop: (NSPasteboard, MailFolderDropZone) -> Bool

    func makeNSView(context: Context) -> MailFolderDropView {
        let view = MailFolderDropView()
        view.registerForDraggedTypes(MailFolderDrag.draggedTypes + MailFavoriteFolderDrag.draggedTypes)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MailFolderDropView, context: Context) {
        view.accepts = accepts
        view.onTargeted = onTargeted
        view.onDrop = onDrop
    }
}

final class MailFolderDropView: NSView {
    var accepts: ((NSPasteboard) -> Bool)?
    var onTargeted: ((Bool, MailFolderDropZone) -> Void)?
    var onDrop: ((NSPasteboard, MailFolderDropZone) -> Bool)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        EmulatorROMDrop.startWatchingDrags()
    }

    private var checkedCount = -1
    private var checkedResult = false

    private func canDrop(_ pasteboard: NSPasteboard) -> Bool {
        if pasteboard.changeCount != checkedCount {
            checkedCount = pasteboard.changeCount
            checkedResult = accepts?(pasteboard) ?? false
        }
        return checkedResult
    }

    private func zone(for sender: NSDraggingInfo) -> MailFolderDropZone {
        let point = convert(sender.draggingLocation, from: nil)
        return MailFolderDropZone.zone(at: point, in: bounds, flipped: isFlipped)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, EmulatorROMDrop.isDragActive, canDrop(NSPasteboard(name: .drag)) else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = canDrop(sender.draggingPasteboard)
        onTargeted?(accepted, zone(for: sender))
        return accepted ? .move : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = canDrop(sender.draggingPasteboard)
        onTargeted?(accepted, zone(for: sender))
        return accepted ? .move : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false, .into)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false, .into)
        MailFolderDrag.noteFinished()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        canDrop(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false, .into)
        let moved = onDrop?(sender.draggingPasteboard, zone(for: sender)) ?? false
        MailFolderDrag.noteFinished()
        return moved
    }
}

private final class MailRowDragSource: NSObject, NSDraggingSource {
    static let shared = MailRowDragSource()

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.copy, .move] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        EmulatorROMDrop.noteDragFinished()
    }
}

// MARK: - Dropping on a conversation in the list

/// Opens a conversation from the Messages list when an email is dropped on it.
private struct MessagesChatMailDrop: ViewModifier {
    let store: MessagesStore
    let chatID: Int64
    let isEnabled: Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isEnabled {
                    MailMessagesDropCatcher(
                        accepts: MailMessagesDrag.isMailDrag,
                        types: MailMessagesDrag.draggedTypes,
                        onTargeted: { targeted = $0 },
                        onDrop: { pasteboard in
                            guard MailMessagesDrag.payload(from: pasteboard) != nil else { return false }
                            store.selectChat(chatID)
                            return MailMessagesDrag.drop(pasteboard, into: store)
                        }
                    )
                }
            }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .background(Color.accentColor.opacity(0.12))
                        .allowsHitTesting(false)
                }
            }
    }
}

/// Attaches pictures and files dragged out of Messages, and emails dragged from the mailbox,
/// to an email being written.
private struct ComposeMessagesDrop: ViewModifier {
    @Binding var isTargeted: Bool
    let onAttach: ([URL]) -> Bool
    let onMail: ([UUID]) -> Bool

    func body(content: Content) -> some View {
        content.overlay {
            MailMessagesDropCatcher(
                accepts: { MessagesImageExport.isExport($0) || MailMessagesDrag.isMailDrag($0) },
                types: [MessagesImageExport.markerType] + MailMessagesDrag.draggedTypes,
                onTargeted: { isTargeted = $0 },
                onDrop: { pasteboard in
                    if let payload = MailMessagesDrag.payload(from: pasteboard) {
                        return onMail(payload.messageIDs)
                    }
                    let urls = EmulatorROMDrop.fileURLs(from: pasteboard)
                    return !urls.isEmpty && onAttach(urls)
                }
            )
        }
    }
}

/// Moves emails dropped on a sidebar mailbox into that mailbox.
private struct MailboxDropTarget: ViewModifier {
    let folder: MailFolder
    let store: MailStore
    @Binding var targetedFolder: MailFolder?
    let onMove: ([UUID], MailFolder) -> Bool
    var onFavoriteDrop: ((UUID) -> Void)? = nil

    func body(content: Content) -> some View {
        content.overlay {
            MailMessagesDropCatcher(
                accepts: { pasteboard in
                    guard let payload = MailMessagesDrag.payload(from: pasteboard) else { return false }
                    return !store.holdsAll(payload.messageIDs, in: folder)
                },
                types: MailMessagesDrag.draggedTypes,
                onTargeted: { isOver in
                    if isOver {
                        targetedFolder = folder
                    } else if targetedFolder == folder {
                        targetedFolder = nil
                    }
                },
                onDrop: { pasteboard in
                    guard let payload = MailMessagesDrag.payload(from: pasteboard), !payload.messageIDs.isEmpty else {
                        return false
                    }
                    return onMove(payload.messageIDs, folder)
                }
            )
            .padding(.vertical, -4)
            .padding(.horizontal, -8)
        }
        .overlay {
            if let onFavoriteDrop {
                MailMessagesDropCatcher(
                    accepts: { MailFavoriteFolderDrag.isFavoriteDrag($0) },
                    types: MailFavoriteFolderDrag.draggedTypes,
                    onTargeted: { isOver in
                        if isOver {
                            targetedFolder = folder
                        } else if targetedFolder == folder {
                            targetedFolder = nil
                        }
                    },
                    onDrop: { pasteboard in
                        guard let favoriteID = MailFavoriteFolderDrag.favoriteID(from: pasteboard) else {
                            return false
                        }
                        onFavoriteDrop(favoriteID)
                        return true
                    }
                )
                .padding(.vertical, -4)
                .padding(.horizontal, -8)
            }
        }
    }
}

extension View {
    func messagesChatMailDrop(store: MessagesStore, chatID: Int64, isEnabled: Bool) -> some View {
        modifier(MessagesChatMailDrop(store: store, chatID: chatID, isEnabled: isEnabled))
    }

    func composeMessagesDrop(
        isTargeted: Binding<Bool>,
        onMail: @escaping ([UUID]) -> Bool,
        onAttach: @escaping ([URL]) -> Bool
    ) -> some View {
        modifier(ComposeMessagesDrop(isTargeted: isTargeted, onAttach: onAttach, onMail: onMail))
    }

    func mailboxDropTarget(
        _ folder: MailFolder,
        store: MailStore,
        targeted: Binding<MailFolder?>,
        onMove: @escaping ([UUID], MailFolder) -> Bool,
        onFavoriteDrop: ((UUID) -> Void)? = nil
    ) -> some View {
        modifier(
            MailboxDropTarget(
                folder: folder,
                store: store,
                targetedFolder: targeted,
                onMove: onMove,
                onFavoriteDrop: onFavoriteDrop
            )
        )
    }
}

struct MailMessagesDropCatcher: NSViewRepresentable {
    var accepts: (NSPasteboard) -> Bool
    var types: [NSPasteboard.PasteboardType]
    var onTargeted: (Bool) -> Void
    var onDrop: (NSPasteboard) -> Bool
    var refuses = false

    func makeNSView(context: Context) -> MailMessagesDropView {
        let view = MailMessagesDropView()
        view.registerForDraggedTypes(types)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MailMessagesDropView, context: Context) {
        view.accepts = accepts
        view.onTargeted = onTargeted
        view.onDrop = onDrop
        view.refuses = refuses
    }
}

final class MailMessagesDropView: NSView {
    var refuses = false
    var accepts: ((NSPasteboard) -> Bool)?
    var onTargeted: ((Bool) -> Void)?
    var onDrop: ((NSPasteboard) -> Bool)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        EmulatorROMDrop.startWatchingDrags()
    }

    private var checkedCount = -1
    private var checkedResult = false

    private func canDrop(_ pasteboard: NSPasteboard) -> Bool {
        if pasteboard.changeCount != checkedCount {
            checkedCount = pasteboard.changeCount
            checkedResult = accepts?(pasteboard) ?? false
        }
        return checkedResult
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, EmulatorROMDrop.isDragActive, canDrop(NSPasteboard(name: .drag)) else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = !refuses && canDrop(sender.draggingPasteboard)
        onTargeted?(accepted)
        return accepted ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        !refuses && canDrop(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false)
        EmulatorROMDrop.noteDragFinished()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !refuses && canDrop(sender.draggingPasteboard)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        return onDrop?(sender.draggingPasteboard) ?? false
    }
}

// MARK: - Dragging files out of Messages

/// Lies over a Messages file. Dragging it carries a copy out to an email or Finder.
struct MessagesFileDragSource: NSViewRepresentable {
    var url: URL
    var name: String
    var toolTip: String
    var onDoubleClick: (() -> Void)? = nil
    var calendarEvent: MessageCalendarEvent? = nil

    func makeNSView(context: Context) -> MessagesFileDragSourceView {
        let view = MessagesFileDragSourceView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MessagesFileDragSourceView, context: Context) {
        view.url = url
        view.name = name
        view.toolTip = toolTip
        view.onDoubleClick = onDoubleClick
        view.calendarEvent = calendarEvent
    }
}

final class MessagesFileDragSourceView: NSView, NSDraggingSource {
    var url: URL?
    var name = ""
    var onDoubleClick: (() -> Void)?
    var calendarEvent: MessageCalendarEvent?
    private var downPoint: NSPoint?
    private var started = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        switch event.type {
        case .leftMouseDown where !event.modifierFlags.contains(.control),
             .leftMouseDragged,
             .leftMouseUp:
            return super.hitTest(point)
        default:
            return nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        downPoint = event.locationInWindow
        started = false
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !started, let downPoint, let url else { return }
        let point = event.locationInWindow
        guard hypot(point.x - downPoint.x, point.y - downPoint.y) > 4 else { return }
        started = true
        let exported: URL?
        if let calendarEvent {
            exported = MessagesCalendarDrop.export(calendarEvent)
        } else {
            exported = MessagesImageExport.temporaryCopy(of: url, name: name)
        }
        guard let file = exported else {
            MessagesStore.shared.noteStatus("\(name) could not be copied.")
            return
        }
        let writer = NSPasteboardItem()
        writer.setString(file.absoluteString, forType: .fileURL)
        writer.setString("1", forType: MessagesImageExport.markerType)
        if let calendarEvent {
            writer.setData(calendarEvent.ics, forType: MessagesCalendarDrop.markerType)
        }
        let dragged = NSDraggingItem(pasteboardWriter: writer)
        let icon = NSWorkspace.shared.icon(forFile: file.path)
        let local = convert(point, from: nil)
        dragged.setDraggingFrame(NSRect(x: local.x - 24, y: local.y - 24, width: 48, height: 48), contents: icon)
        MessagesImageExport.isDragging = true
        let session = beginDraggingSession(with: [dragged], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        downPoint = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MessagesImageExport.isDragging = false
        downPoint = nil
        EmulatorROMDrop.noteDragFinished()
    }
}

/// A file sent in a Messages conversation.
struct MessagesFileChip: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    let file: MessageFile
    let isFromMe: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                .resizable()
                .frame(width: 24, height: 24)
            Text(file.name)
                .font(appearance.sidebarListFont(.rightRailMessages))
                .foregroundStyle(isFromMe ? Color.white : Color.primary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isFromMe ? Color.accentColor : Color.primary.opacity(0.08))
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            MessagesFileDragSource(
                url: file.url,
                name: file.name,
                toolTip: "Drag \(file.name) into an email, a folder, or its program tab. Double-click to open.",
                onDoubleClick: open
            )
        }
        .help("Drag \(file.name) into an email, a folder, or its program tab. Double-click to open.")
        .contextMenu {
            Button("Open", action: open)
            Button("Save to Folder") {
                MessagesAttachmentFolder.shared.saveFile(url: file.url, name: file.name)
            }
            Button("Copy") {
                guard let copy = MessagesImageExport.temporaryCopy(of: file.url, name: file.name) else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([copy as NSURL])
            }
        }
    }

    private func open() {
        guard let copy = MessagesImageExport.temporaryCopy(of: file.url, name: file.name) else {
            MessagesStore.shared.noteStatus("\(file.name) could not be opened.")
            return
        }
        if DagoDeskFileOpening.open(copy) { return }
        NSWorkspace.shared.open(copy)
    }
}
