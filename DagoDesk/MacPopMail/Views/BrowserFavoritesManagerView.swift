import SwiftUI

/// Add / edit / reorder / remove browser favorites.
struct BrowserFavoritesManagerView: View {
    @ObservedObject var favorites: BrowserFavoritesStore
    var showsDoneButton: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var newTitle = ""
    @State private var newURL = ""
    @State private var formError: String?
    @State private var editingID: UUID?
    @State private var editTitle = ""
    @State private var editURL = ""

    var body: some View {
        VStack(spacing: 0) {
            if showsDoneButton {
                HStack {
                    Text("Favorites")
                        .font(.headline)
                    Spacer()
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                Divider().lineShadow()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Favorites appear on the bar above the browser page tabs. Drag chips on the bar to rearrange, use the arrows here, or edit titles and URLs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Add favorite")
                            .font(.subheadline.weight(.semibold))
                        TextField("Title", text: $newTitle)
                            .textFieldStyle(.roundedBorder)
                        TextField("https://example.com", text: $newURL)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { addFavorite() }
                        HStack {
                            Button("Add") { addFavorite() }
                                .disabled(newURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button("Import Favorites…") {
                                BrowserFavoritesImport.chooseAndImport()
                            }
                            if let formError {
                                Text(formError)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                        }
                    }

                    if favorites.favorites.isEmpty {
                        Text("No favorites yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(favorites.favorites.enumerated()), id: \.element.id) { index, item in
                                favoriteRow(item, index: index)
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(minWidth: 460, idealWidth: 520, minHeight: 420)
    }

    @ViewBuilder
    private func favoriteRow(_ item: BrowserFavorite, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if editingID == item.id {
                TextField("Title", text: $editTitle)
                    .textFieldStyle(.roundedBorder)
                TextField("URL", text: $editURL)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Save") { saveEdit(item.id) }
                    Button("Cancel") {
                        editingID = nil
                        formError = nil
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayTitle)
                            .font(.body.weight(.medium))
                        Text(item.urlString)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 8)
                    Button {
                        favorites.moveUp(id: item.id)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(index == 0)
                    .help("Move up")

                    Button {
                        favorites.moveDown(id: item.id)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(index >= favorites.favorites.count - 1)
                    .help("Move down")

                    Button("Edit") {
                        editingID = item.id
                        editTitle = item.title
                        editURL = item.urlString
                        formError = nil
                    }
                    Button("Remove", role: .destructive) {
                        favorites.remove(id: item.id)
                        if editingID == item.id { editingID = nil }
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func addFavorite() {
        formError = nil
        let url = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !BrowserFavoritesStore.normalizedURLString(url).isEmpty,
              URL(string: BrowserFavoritesStore.normalizedURLString(url))?.host != nil else {
            formError = "Enter a valid URL (for example https://example.com)."
            return
        }
        _ = favorites.add(title: newTitle, urlString: url)
        newTitle = ""
        newURL = ""
    }

    private func saveEdit(_ id: UUID) {
        formError = nil
        let url = editURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !BrowserFavoritesStore.normalizedURLString(url).isEmpty,
              URL(string: BrowserFavoritesStore.normalizedURLString(url))?.host != nil else {
            formError = "Enter a valid URL (for example https://example.com)."
            return
        }
        favorites.update(id: id, title: editTitle, urlString: url)
        editingID = nil
    }
}
