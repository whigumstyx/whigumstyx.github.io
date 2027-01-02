import AppKit
import SwiftUI

/// Document-style reader window opened by double-clicking a message in the list.
struct MessageReaderWindowRoot: View {
    let messageID: UUID?
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService
    @EnvironmentObject private var appearance: AppearanceSettings
    @Environment(\.openWindow) private var openWindow

    private var message: MailMessage? {
        guard let messageID else { return nil }
        return store.messages.first { $0.id == messageID }
    }

    private var windowTitle: String {
        message?.displaySubject ?? "Message"
    }

    var body: some View {
        Group {
            if let message {
                MessageDetailView(
                    message: message,
                    isWorkspaceVisible: true,
                    onReply: { presentCompose(.reply($0)) },
                    onReplyAll: { presentCompose(.replyAll($0)) },
                    onForward: { presentCompose(.forward($0)) },
                    onSetFlag: { item, color in
                        try? mailService.setFlag(item.id, color: color)
                    },
                    onToggleFlag: { item in
                        try? mailService.toggleFlag(item.id)
                    },
                    onMarkSpam: { item in
                        try? mailService.markAsSpam(item.id)
                    },
                    onTrash: { item in
                        try? mailService.moveToTrash(item.id)
                    },
                    onDeleteForever: { item in
                        try? mailService.deleteForever(item.id)
                    }
                )
            } else {
                ContentUnavailableView(
                    "Message Unavailable",
                    systemImage: "envelope.open",
                    description: Text("This message is no longer in the mailbox.")
                )
            }
        }
        .frame(minWidth: 520, minHeight: 400)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance.themeTemplate.readerBackground)
        .background(MessageReaderWindowChrome(title: windowTitle, messageID: messageID))
        .onAppear {
            guard let messageID else { return }
            try? store.markRead(messageID, isRead: true)
            Task { await mailService.ensureAttachments(for: messageID) }
        }
        .onChange(of: messageID) { _, newValue in
            guard let newValue else { return }
            try? store.markRead(newValue, isRead: true)
            Task { await mailService.ensureAttachments(for: newValue) }
        }
    }

    private func presentCompose(_ mode: ComposeMode) {
        let sessionID = ComposeSessionStore.shared.register(mode)
        openWindow(id: "compose", value: sessionID)
    }
}

/// Sets the window title to the message subject and tags the window so a later
/// double-click can bring the same reader forward instead of opening a duplicate.
private struct MessageReaderWindowChrome: NSViewRepresentable {
    let title: String
    let messageID: UUID?

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.isHidden = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            window.title = title
            if let messageID {
                window.identifier = MessageReaderWindows.identifier(for: messageID)
            }
            window.isReleasedWhenClosed = false
        }
    }
}

enum MessageReaderWindows {
    static func identifier(for messageID: UUID) -> NSUserInterfaceItemIdentifier {
        NSUserInterfaceItemIdentifier("dagodesk.message-reader.\(messageID.uuidString)")
    }

    /// Brings an already-open reader for this message to the front. Returns whether one was found.
    @discardableResult
    static func bringExistingToFront(messageID: UUID) -> Bool {
        let ident = identifier(for: messageID)
        guard let window = NSApp.windows.first(where: { $0.identifier == ident && $0.isVisible }) else {
            return false
        }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
}
