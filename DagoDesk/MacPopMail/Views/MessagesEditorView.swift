import AppKit
import PhotosUI
import SwiftUI

private enum MessageEditorTab: String, CaseIterable, Identifiable {
    case emoji = "Emoji"
    case giphy = "Giphy"
    case files = "Files"
    case photo = "Photo"
    case link = "Link"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .emoji: return "face.smiling"
        case .giphy: return "photo.on.rectangle.angled"
        case .files: return "paperclip"
        case .photo: return "photo"
        case .link: return "link"
        }
    }
}

/// Messages reply editor. Each function is a Browser-style tab.
struct MessagesEditorView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject var store: MessagesStore
    /// When set, the editor fills this height and the panels grow with it.
    var height: CGFloat? = nil
    /// Off when the surrounding conversation already accepts drops.
    var acceptsDrops = true

    @State private var selectedTab: MessageEditorTab?
    @State private var giphyLink = ""
    @State private var linkDraft = ""
    @State private var giphyResults: [GiphyService.GIF] = []
    @State private var giphyQuery = ""
    @State private var giphyBusy = false
    @State private var photoPicks: [PhotosPickerItem] = []

    private var tabOverlap: CGFloat { FolderTabShape.defaultFlare * 2 }
    private let outlineBlue = Color(red: 0, green: 122 / 255, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabStrip
            if selectedTab != nil {
                selectedPanel
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
                    .frame(maxWidth: .infinity, alignment: .top)
            }
            textEditor
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .frame(maxWidth: .infinity, maxHeight: height == nil ? nil : .infinity, alignment: .top)
            attachmentStrip
            if height != nil {
                Spacer(minLength: 0)
            }
            replyBar
        }
        .frame(height: height, alignment: .top)
        .messagesImageDrop(store: store, isEnabled: acceptsDrops)
    }

    private var tabStrip: some View {
        let tabs = Array(MessageEditorTab.allCases)
        return OverlappingTabLayout(overlap: tabOverlap, fillsWidth: true) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                tabChip(tab)
                    .tabWidthEase(animateFromZero: false)
                    .zIndex(Double(tabs.count - index))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: max(32, CGFloat(appearance.browserTabFontSize) + 18))
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private func tabChip(_ tab: MessageEditorTab) -> some View {
        let selected = selectedTab == tab
        let shape = FolderTabShape()
        let darkChrome = appearance.preferredColorScheme == .dark
            || appearance.themeTemplate == .italian
            || appearance.themeTemplate == .tron
        return Button {
            selectedTab = selectedTab == tab ? nil : tab
        } label: {
            HStack(spacing: 4) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(selected ? outlineBlue : Color.secondary)
                Text(tab.rawValue)
                    .font(appearance.browserTabFont(weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.leading, FolderTabShape.defaultFlare + 4)
            .padding(.trailing, FolderTabShape.defaultFlare + 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            ZStack {
                shape.fill(appearance.themeTemplate.chromeBackground)
                shape.fill(selected ? Color.white.opacity(darkChrome ? 0.2 : 0.62) : Color.primary.opacity(0.1))
                if selected {
                    shape.fill(outlineBlue.opacity(darkChrome ? 0.14 : 0.1))
                }
                FolderTabOutline()
                    .stroke(
                        selected ? outlineBlue : outlineBlue.opacity(0.82),
                        style: StrokeStyle(lineWidth: selected ? 2.25 : 1.5, lineCap: .round, lineJoin: .round)
                    )
            }
        }
        .folderTabRightShadow()
        .help(tab.rawValue)
    }

    private var textEditor: some View {
        MessagesReplyTextView(
            text: $store.draft,
            font: appearance.sidebarListNSFont(.rightRailMessages),
            focusRequest: store.draftFocusRequest,
            store: store,
            onClick: closeExtras
        )
            .overlay(alignment: .topLeading) {
                if store.draft.isEmpty {
                    Text("Reply")
                        .font(appearance.sidebarListFont(.rightRailMessages))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: store.attachments.isEmpty ? 64 : 40, maxHeight: height == nil ? 110 : .infinity)
            .padding(4)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .onTapGesture { closeExtras() }
            }
    }

    /// Folds the open extras panel away and leaves whatever it inserted in the reply.
    private func closeExtras() {
        guard selectedTab != nil else { return }
        selectedTab = nil
    }

    @ViewBuilder
    private var selectedPanel: some View {
        switch selectedTab {
        case .emoji:
            emojiPanel
        case .giphy:
            giphyPanel
        case .files:
            filePanel(
                title: "Drop files here, or choose files to send with Messages.",
                button: "Choose Files…",
                imagesOnly: false
            )
        case .photo:
            photoPanel
        case .link:
            linkPanel
        case nil:
            EmptyView()
        }
    }

    private var emojiPanel: some View {
        let emojis = ["😀", "😂", "😊", "😍", "🥰", "😘", "😎", "🤔", "😅", "😭", "😡", "👍", "👎", "👏", "🙏", "💪", "❤️", "🔥", "✨", "🎉", "⭐", "✅"]
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 28), spacing: 2)], spacing: 2) {
                ForEach(emojis, id: \.self) { emoji in
                    Button {
                        store.draft.append(emoji)
                    } label: {
                        Text(emoji)
                            .font(.system(size: 18))
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.plain)
                    .help(emoji)
                }
            }
        }
        .frame(minHeight: 92, maxHeight: 92)
    }

    private var giphyPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("Giphy link", text: $giphyLink)
                    .textFieldStyle(.plain)
                    .font(appearance.sidebarListFont(.rightRailMessages))
                    .onSubmit { Task { await addGiphyLink() } }
                Button("Add") {
                    Task { await addGiphyLink() }
                }
                .disabled(giphyLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || giphyBusy)
            }
            .padding(6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            Button("Open Giphy") {
                if let url = URL(string: "https://giphy.com") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.plain)
            .font(appearance.sidebarListFont(.rightRailMessages))

            if GiphyService.apiKey() != nil {
                TextField("Search Giphy", text: $giphyQuery)
                    .textFieldStyle(.roundedBorder)
                    .font(appearance.sidebarListFont(.rightRailMessages))
                    .onSubmit { Task { await searchGiphy() } }
                    .searchClearButton($giphyQuery)
                if giphyBusy && giphyResults.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(giphyResults) { gif in
                                Button {
                                    Task { await store.attachGiphyGIF(gif) }
                                } label: {
                                    AsyncImage(url: gif.previewURL) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: {
                                        Color.primary.opacity(0.08)
                                    }
                                    .frame(width: 72, height: 54)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .help(gif.title)
                            }
                        }
                    }
                    .frame(height: 58)
                }
            } else {
                Text("A Giphy link places the GIF in the message. Search needs the Giphy key in Settings.")
                    .font(appearance.sidebarListFont(.rightRailMessages, delta: -1))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxHeight: height == nil ? nil : .infinity, alignment: .top)
        .onAppear {
            if GiphyService.apiKey() != nil, giphyResults.isEmpty {
                Task { await searchGiphy() }
            }
        }
    }

    private var photoPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Drag pictures into the conversation, paste one into the reply, or choose some.")
                .font(appearance.sidebarListFont(.rightRailMessages))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                PhotosPicker(selection: $photoPicks, matching: .images) {
                    Text("Photos…")
                }
                Button("Files…") { store.chooseFiles(imagesOnly: true) }
                Button("Paste") {
                    if !MessagesImageTransfer.paste(.general, into: store) {
                        store.noteStatus("Copy a picture first, then choose Paste.")
                    }
                }
            }
            .font(appearance.sidebarListFont(.rightRailMessages))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .onChange(of: photoPicks) { _, picks in
            guard !picks.isEmpty else { return }
            photoPicks = []
            Task { await attachPhotos(picks) }
        }
    }

    private func attachPhotos(_ picks: [PhotosPickerItem]) async {
        let chat = store.selectedChatID
        for pick in picks {
            let data = try? await pick.loadTransferable(type: Data.self)
            guard store.selectedChatID == chat else { return }
            if let data, store.attachImage(data: data, name: "Photo") { continue }
            store.noteStatus("A photo from the library could not be attached.")
        }
    }

    private func filePanel(title: String, button: String, imagesOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(appearance.sidebarListFont(.rightRailMessages))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(button) {
                store.chooseFiles(imagesOnly: imagesOnly)
            }
            .font(appearance.sidebarListFont(.rightRailMessages))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var linkPanel: some View {
        HStack(spacing: 6) {
            TextField("https://", text: $linkDraft)
                .textFieldStyle(.plain)
                .font(appearance.sidebarListFont(.rightRailMessages))
                .onSubmit { insertLink() }
            Button("Insert") { insertLink() }
                .disabled(linkDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(6)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    @ViewBuilder
    private var attachmentStrip: some View {
        if !store.attachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.attachments) { attachment in
                        attachmentChip(attachment)
                    }
                }
                .padding(.horizontal, 8)
            }
            .frame(height: attachmentStripHeight)
            .padding(.top, 6)
        }
    }

    private var attachmentStripHeight: CGFloat {
        store.attachments.contains { $0.preview != nil } ? 56 : 22
    }

    @ViewBuilder
    private func attachmentChip(_ attachment: MessagesAttachment) -> some View {
        if let data = attachment.preview, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    MessagesFileDragSource(
                        url: attachment.url,
                        name: attachment.name,
                        toolTip: "Drag \(attachment.name) into an email to attach it"
                    )
                }
                .overlay(alignment: .topTrailing) {
                    Button {
                        store.removeAttachment(attachment.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white, Color.black.opacity(0.7))
                            .padding(2)
                    }
                    .buttonStyle(.plain)
                    .help("Remove \(attachment.name)")
                }
                .help(attachment.name)
        } else {
            HStack(spacing: 4) {
                Text(attachment.name)
                    .font(appearance.sidebarListFont(.rightRailMessages, delta: -1))
                    .lineLimit(1)
                    .overlay {
                        MessagesFileDragSource(
                            url: attachment.url,
                            name: attachment.name,
                            toolTip: "Drag \(attachment.name) into an email to attach it"
                        )
                    }
                Button {
                    store.removeAttachment(attachment.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .help("Remove \(attachment.name)")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
    }

    private var replyBar: some View {
        HStack(spacing: 6) {
            if store.isEditingMessage {
                Text("Sends with \(MessagesStore.editedNote)")
                    .font(appearance.sidebarListFont(.rightRailMessages, delta: -1))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button {
                    store.cancelEditingMessage()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Send without \(MessagesStore.editedNote)")
            }
            Spacer(minLength: 0)
            Button {
                store.sendDraft()
            } label: {
                Text("Send")
                    .font(appearance.sidebarListFont(.rightRailMessages, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(outlineBlue, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .opacity(store.canSend ? 1 : 0.5)
            }
            .buttonStyle(.plain)
            .disabled(!store.canSend)
            .help("Send with Messages (Command-Return)")
        }
        .padding(8)
    }

    private func insertLink() {
        let link = linkDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { return }
        if store.draft.isEmpty {
            store.draft = link
        } else if store.draft.hasSuffix(" ") || store.draft.hasSuffix("\n") {
            store.draft += link
        } else {
            store.draft += " " + link
        }
        linkDraft = ""
    }

    private func addGiphyLink() async {
        giphyBusy = true
        await store.attachGiphyLink(giphyLink)
        giphyBusy = false
        if store.attachments.contains(where: { $0.name.lowercased().hasSuffix(".gif") || $0.name.lowercased().contains("giphy") }) {
            giphyLink = ""
        }
    }

    private func searchGiphy() async {
        giphyBusy = true
        do {
            giphyResults = try await GiphyService.search(query: giphyQuery)
        } catch {
            store.noteStatus(error.localizedDescription)
        }
        giphyBusy = false
    }

}
