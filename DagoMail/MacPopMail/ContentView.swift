import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: MailStore
    @EnvironmentObject private var mailService: MailService

    @State private var folder: MailFolder = .inbox
    @State private var selectedID: UUID?
    @State private var showCompose = false
    @State private var showSettings = false
    @State private var composeReply: MailMessage?
    @State private var composeDraft: MailMessage?

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $folder, counts: folderCounts)
                .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 260)
        } content: {
            MessageListView(
                folder: folder,
                messages: store.messages(in: folder),
                selectedID: $selectedID
            )
            .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 420)
            .onChange(of: folder) { _, _ in
                selectedID = store.messages(in: folder).first?.id
            }
        } detail: {
            MessageDetailView(
                message: selectedMessage,
                onReply: { message in
                    composeReply = message
                    composeDraft = nil
                    showCompose = true
                },
                onTrash: { message in
                    try? mailService.moveToTrash(message.id)
                    if selectedID == message.id { selectedID = nil }
                },
                onDeleteForever: { message in
                    try? mailService.deleteForever(message.id)
                    if selectedID == message.id { selectedID = nil }
                }
            )
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await mailService.checkMail() }
                } label: {
                    Label("Check Mail", systemImage: "arrow.clockwise")
                }
                .disabled(mailService.isBusy)

                Button {
                    composeReply = nil
                    if folder == .drafts, let selectedMessage {
                        composeDraft = selectedMessage
                    } else {
                        composeDraft = nil
                    }
                    showCompose = true
                } label: {
                    Label("Compose", systemImage: "square.and.pencil")
                }

                Button {
                    showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            statusBar
        }
        .sheet(isPresented: $showCompose) {
            NavigationStack {
                MailComposeView(
                    existing: composeDraft,
                    replyTo: composeReply,
                    accountEmail: store.account.emailAddress,
                    onSend: { draft in
                        await mailService.send(draft)
                    },
                    onSaveDraft: { draft in
                        try mailService.saveDraft(draft)
                    }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            // Avoid NavigationStack+Form around settings fields — on macOS that combo
            // often steals/blocks TextField first-responder when shown over a split view.
            SettingsView(settings: store.account) { settings, password in
                try store.saveAccount(settings)
                if password.isEmpty {
                    try KeychainStore.deletePassword()
                } else {
                    try KeychainStore.savePassword(password)
                }
            }
        }
        .onAppear {
            if selectedID == nil {
                selectedID = store.messages(in: folder).first?.id
            }
        }
        .onChange(of: selectedID) { _, newValue in
            guard let newValue else { return }
            try? store.markRead(newValue, isRead: true)
        }
    }

    private var selectedMessage: MailMessage? {
        guard let selectedID else { return nil }
        return store.messages.first { $0.id == selectedID }
    }

    private var folderCounts: [MailFolder: Int] {
        Dictionary(uniqueKeysWithValues: MailFolder.allCases.map { folder in
            (folder, store.messages(in: folder).count)
        })
    }

    @ViewBuilder
    private var statusBar: some View {
        if mailService.isBusy || mailService.statusMessage != nil || mailService.lastError != nil {
            HStack(spacing: 10) {
                if mailService.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                if let error = mailService.lastError {
                    Text(error)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else if let status = mailService.statusMessage {
                    Text(status)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}
