import AppKit
import SwiftUI

// MARK: - Emoji picker

struct ComposeEmojiPicker: View {
    var onPick: (String) -> Void

    private struct Category: Identifiable {
        let id: String
        let title: String
        let emojis: [String]
    }

    private let categories: [Category] = [
        Category(id: "smileys", title: "Smileys", emojis: [
            "😀", "😃", "😄", "😁", "😆", "😅", "😂", "🤣", "😊", "😇",
            "🙂", "😉", "😍", "🥰", "😘", "😗", "😋", "😜", "🤔", "🤨",
            "😐", "😑", "😶", "🙄", "😏", "😣", "😥", "😮", "🤐", "😯",
            "😪", "😫", "🥱", "😴", "😌", "😛", "😝", "🤤", "😒", "😓",
            "😔", "😕", "🙃", "🤑", "😲", "☹️", "🙁", "😖", "😞", "😟",
            "😤", "😢", "😭", "😦", "😧", "😨", "😩", "🤯", "😬", "😰",
            "😱", "🥵", "🥶", "😳", "🤪", "😵", "😡", "😠", "🤬", "😷",
            "🤒", "🤕", "🤢", "🤮", "🥴", "😎", "🤓", "🧐", "🤠", "🥳"
        ]),
        Category(id: "gestures", title: "Gestures", emojis: [
            "👍", "👎", "👏", "🙌", "👐", "🤝", "✌️", "🤞", "🤟", "🤘",
            "👌", "🤌", "🤏", "👈", "👉", "👆", "👇", "☝️", "✋", "🤚",
            "🖐️", "🖖", "👋", "🤙", "💪", "🙏", "✍️", "💅", "🤳", "💃"
        ]),
        Category(id: "hearts", title: "Hearts", emojis: [
            "❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "🤎", "💔",
            "❣️", "💕", "💞", "💓", "💗", "💖", "💘", "💝", "💟", "♥️"
        ]),
        Category(id: "objects", title: "Objects", emojis: [
            "🎉", "🎊", "🎈", "🎁", "🏆", "🥇", "🎯", "🔥", "✨", "⭐",
            "🌟", "💫", "⚡", "☀️", "🌈", "☁️", "❄️", "☕", "🍕", "🍔",
            "🍟", "🍰", "🎂", "🍺", "🍻", "🥂", "🍾", "🎵", "🎶", "📷",
            "💻", "📱", "✉️", "📧", "📎", "📌", "✅", "❌", "⚠️", "💡"
        ]),
        Category(id: "animals", title: "Animals", emojis: [
            "🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼", "🐨", "🐯",
            "🦁", "🐮", "🐷", "🐸", "🐵", "🐔", "🐧", "🐦", "🐤", "🦄",
            "🐝", "🦋", "🐌", "🐞", "🐢", "🐙", "🐠", "🐟", "🐬", "🐳"
        ])
    ]

    @State private var selectedCategoryID = "smileys"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Emojis")
                    .font(.headline)
                Spacer()
                Button("Character Viewer…") {
                    NSApp.orderFrontCharacterPalette(nil)
                }
                .help("Open the macOS Character Viewer for the full emoji set")
            }

            Picker("Category", selection: $selectedCategoryID) {
                ForEach(categories) { category in
                    Text(category.title).tag(category.id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            let emojis = categories.first(where: { $0.id == selectedCategoryID })?.emojis ?? []
            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8),
                    spacing: 4
                ) {
                    ForEach(emojis, id: \.self) { emoji in
                        Button {
                            onPick(emoji)
                        } label: {
                            Text(emoji)
                                .font(.system(size: 22))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(emoji)
                    }
                }
            }
            .frame(height: 220)
        }
        .padding(12)
        .frame(width: 340)
    }
}

// MARK: - Giphy picker

struct ComposeGiphyPicker: View {
    var onInsert: (Data, GiphyService.GIF) -> Void

    @State private var query = ""
    @State private var results: [GiphyService.GIF] = []
    @State private var isLoading = false
    @State private var insertingID: String?
    @State private var errorText: String?
    @State private var draftAPIKey = ""
    @State private var hasAPIKey = GiphyService.apiKey() != nil
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("GIF")
                    .font(.headline)
                Spacer()
                Text("Powered by GIPHY")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if hasAPIKey {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search Giphy", text: $query)
                        .textFieldStyle(.plain)
                        .onSubmit { Task { await load(query: query) } }
                    SearchClearButton(text: $query)
                }
                .padding(8)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

                if isLoading && results.isEmpty {
                    ProgressView("Loading GIFs…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let errorText, results.isEmpty {
                    Text(errorText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
                        .multilineTextAlignment(.center)
                } else {
                    ScrollView {
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                            spacing: 8
                        ) {
                            ForEach(results) { gif in
                                Button {
                                    Task { await insert(gif) }
                                } label: {
                                    ZStack {
                                        GiphyThumbnail(url: gif.previewURL)
                                            .frame(height: 96)
                                            .frame(maxWidth: .infinity)
                                            .clipped()
                                            .background(Color(nsColor: .quaternaryLabelColor).opacity(0.25))
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        if insertingID == gif.id {
                                            Color.black.opacity(0.35)
                                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            ProgressView()
                                                .controlSize(.small)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(insertingID != nil)
                                .help(gif.title)
                            }
                        }
                    }
                    .frame(height: 260)
                }
            } else {
                apiKeySetup
            }
        }
        .padding(12)
        .frame(width: 360)
        .onAppear {
            hasAPIKey = GiphyService.apiKey() != nil
            if hasAPIKey {
                Task { await load(query: "") }
            }
        }
        .onChange(of: query) { _, newValue in
            searchTask?.cancel()
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                await load(query: newValue)
            }
        }
    }

    private var apiKeySetup: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a free Giphy API key to search and insert GIFs.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("Giphy API key", text: $draftAPIKey)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Save key") {
                    saveAPIKey()
                }
                .disabled(draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Get a key…") {
                    if let url = URL(string: "https://developers.giphy.com/dashboard/") {
                        DagoDeskLinkOpening.open(url)
                    }
                }
            }

            Text("You can also manage the key later in Settings → Appearance.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 180, alignment: .topLeading)
    }

    private func saveAPIKey() {
        let trimmed = draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try KeychainStore.saveGiphyAPIKey(trimmed)
            hasAPIKey = true
            draftAPIKey = ""
            errorText = nil
            Task { await load(query: "") }
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func load(query: String) async {
        guard hasAPIKey else { return }
        isLoading = true
        errorText = nil
        do {
            results = try await GiphyService.search(query: query)
        } catch is CancellationError {
            // Ignore.
        } catch {
            results = []
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    @MainActor
    private func insert(_ gif: GiphyService.GIF) async {
        insertingID = gif.id
        defer { insertingID = nil }
        do {
            let data = try await GiphyService.downloadData(from: gif.insertURL)
            onInsert(data, gif)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Thumbnail

private struct GiphyThumbnail: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            image = nil
            if let data = try? await GiphyService.downloadData(from: url),
               let loaded = NSImage(data: data) {
                image = loaded
            }
        }
    }
}
