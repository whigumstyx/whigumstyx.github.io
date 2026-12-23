import SwiftUI

/// Messages tab in the trailing pop-out: conversation list, thread, and reply.
struct MessagesRailView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @EnvironmentObject private var savedAddresses: SavedAddressStore
    @ObservedObject private var store = MessagesStore.shared

    var body: some View {
        VStack(spacing: 0) {
            if let chat = store.selectedChat {
                threadHeader(chat)
                Divider()
                threadList
                Divider()
                replyBar
            } else {
                conversationList
            }
            if let status = store.status, !status.isEmpty {
                statusBar(status)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { store.refresh() }
        .onReceive(Timer.publish(every: 4, on: .main, in: .common).autoconnect()) { _ in
            store.refresh()
        }
    }

    private var conversationList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Messages")
                    .font(appearance.rightSidebarFont(weight: .semibold))
                Spacer(minLength: 0)
                Button("Refresh") { store.refresh() }
                    .buttonStyle(.plain)
                    .font(appearance.rightSidebarFont())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if store.chats.isEmpty {
                Spacer(minLength: 0)
                Text(store.status == nil ? "Loading Messages…" : "Messages")
                    .font(appearance.rightSidebarFont())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(12)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(store.chats) { chat in
                            Button {
                                store.selectChat(chat.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(chat.title)
                                            .font(appearance.rightSidebarFont(weight: .semibold))
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Text(chat.date == .distantPast ? "" : chat.date.formatted(date: .omitted, time: .shortened))
                                            .font(appearance.rightSidebarFont(delta: -1))
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(chat.preview.isEmpty ? " " : chat.preview)
                                        .font(appearance.rightSidebarFont(delta: -1))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().opacity(0.5)
                        }
                    }
                }
            }
        }
    }

    private func threadHeader(_ chat: MessageChat) -> some View {
        HStack(spacing: 6) {
            Button {
                store.selectChat(nil)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .help("Back to conversations")

            Text(chat.title)
                .font(appearance.rightSidebarFont(weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }

    private var threadList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(store.bubbles) { bubble in
                        bubbleRow(bubble)
                            .id(bubble.id)
                    }
                }
                .padding(8)
            }
            .onChange(of: store.bubbles.last?.id) { _, id in
                guard let id else { return }
                proxy.scrollTo(id, anchor: .bottom)
            }
        }
    }

    private func bubbleRow(_ bubble: MessageBubble) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            if bubble.isFromMe {
                Spacer(minLength: 24)
            } else if let contact = contact(for: bubble) {
                ContactAvatarView(
                    contact: contact,
                    emailFallback: contact.email,
                    size: 22,
                    showsContactMenu: true,
                    allowsPhotoDrop: false
                )
                .environmentObject(savedAddresses)
            }
            VStack(alignment: bubble.isFromMe ? .trailing : .leading, spacing: 2) {
                Text(bubble.text.isEmpty ? " " : bubble.text)
                    .font(appearance.rightSidebarFont())
                    .foregroundStyle(bubble.isFromMe ? Color.white : Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(bubble.isFromMe ? Color.accentColor : Color.primary.opacity(0.08))
                    )
                Text(bubble.date.formatted(date: .omitted, time: .shortened))
                    .font(appearance.rightSidebarFont(delta: -2))
                    .foregroundStyle(.secondary)
            }
            if !bubble.isFromMe { Spacer(minLength: 24) }
        }
    }

    /// Address-book match for an incoming text. Unknown senders stay without an avatar.
    private func contact(for bubble: MessageBubble) -> SavedContact? {
        let sender = bubble.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = savedAddresses.contact(forHandle: sender) {
            return match
        }
        guard sender.isEmpty, let handle = store.selectedChat?.handle else { return nil }
        return savedAddresses.contact(forHandle: handle)
    }

    private var replyBar: some View {
        HStack(spacing: 6) {
            TextField("Reply", text: $store.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(appearance.rightSidebarFont())
                .lineLimit(1...4)
                .onSubmit { store.sendDraft() }
            Button {
                store.sendDraft()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 18))
            }
            .buttonStyle(.plain)
            .disabled(store.isSending || store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Send with Messages")
        }
        .padding(8)
    }

    private func statusBar(_ status: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(status)
                .font(appearance.rightSidebarFont())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.needsMessagesFolderAccess {
                Button("Choose Messages History…") {
                    store.chooseMessagesHistory()
                }
                .font(appearance.rightSidebarFont())
            }
            if store.needsPrivacyAccess {
                Button("Open Privacy Settings") {
                    store.openPrivacySettings()
                }
                .font(appearance.rightSidebarFont())
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
