import SwiftUI

/// What clearing a mailbox does. Trash and Spam are emptied for good; other mailboxes move to Trash.
struct MailboxContentsRequest: Identifiable {
    let id = UUID()
    let folder: MailFolder
    let name: String
    let messageIDs: Set<UUID>
    let permanently: Bool

    static func applies(to folder: MailFolder) -> Bool {
        !folder.isAccountMailbox
    }

    static func deletesPermanently(_ folder: MailFolder) -> Bool {
        folder.storageFolder == .trash || folder.storageFolder == .spam
    }

    static func menuTitle(for folder: MailFolder) -> String {
        switch folder.storageFolder {
        case .trash: return "Empty Trash…"
        case .spam: return "Empty Spam…"
        default: return "Delete Contents…"
        }
    }

    private var countText: String {
        messageIDs.count == 1 ? "1 message" : "\(messageIDs.count) messages"
    }

    var title: String {
        permanently ? "Empty \(name)?" : "Delete the contents of \(name)?"
    }

    var detail: String {
        permanently
            ? "\(countText) will be permanently deleted. This can’t be undone."
            : "\(countText) will be moved to Trash."
    }

    var confirmTitle: String {
        permanently ? "Delete Forever" : "Move to Trash"
    }
}

struct MailboxContentsMenuItem: View {
    let folder: MailFolder
    @ObservedObject var store: MailStore
    @Binding var request: MailboxContentsRequest?

    var body: some View {
        if MailboxContentsRequest.applies(to: folder) {
            Button(MailboxContentsRequest.menuTitle(for: folder), role: .destructive) {
                let ids = Set(store.messages(in: folder).map(\.id))
                guard !ids.isEmpty else { return }
                request = MailboxContentsRequest(
                    folder: folder,
                    name: store.displayName(for: folder),
                    messageIDs: ids,
                    permanently: MailboxContentsRequest.deletesPermanently(folder)
                )
            }
            .disabled(!store.hasMessages(in: folder))
        }
    }
}

private struct MailboxContentsConfirmation: ViewModifier {
    @Binding var request: MailboxContentsRequest?
    @EnvironmentObject private var mailService: MailService

    func body(content: Content) -> some View {
        content.alert(
            request?.title ?? "",
            isPresented: Binding(
                get: { request != nil },
                set: { if !$0 { request = nil } }
            ),
            presenting: request
        ) { pending in
            Button(pending.confirmTitle, role: .destructive) {
                mailService.emptyMailbox(pending)
            }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(pending.detail)
        }
    }
}

extension View {
    func mailboxContentsConfirmation(_ request: Binding<MailboxContentsRequest?>) -> some View {
        modifier(MailboxContentsConfirmation(request: request))
    }
}

extension MailService {
    func emptyMailbox(_ request: MailboxContentsRequest) {
        do {
            let count = try store.emptyMailbox(request.folder, ids: request.messageIDs, permanently: request.permanently)
            let noun = count == 1 ? "message" : "messages"
            statusMessage = request.permanently
                ? "Deleted \(count) \(noun) forever."
                : "Moved \(count) \(noun) to Trash."
        } catch {
            lastError = error.localizedDescription
        }
    }
}
