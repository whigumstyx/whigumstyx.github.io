import Combine
import Foundation

struct BrowserFavorite: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var urlString: String

    init(id: UUID = UUID(), title: String, urlString: String) {
        self.id = id
        self.title = title
        self.urlString = urlString
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
        return urlString
    }
}

/// Bookmarks shown on the Browser favorites bar.
@MainActor
final class BrowserFavoritesStore: ObservableObject {
    static let shared = BrowserFavoritesStore()

    @Published private(set) var favorites: [BrowserFavorite] {
        didSet { persist() }
    }

    private enum Keys {
        static let favorites = "dagomail.browser.favorites"
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.favorites),
           let decoded = try? JSONDecoder().decode([BrowserFavorite].self, from: data) {
            favorites = decoded
        } else {
            favorites = [
                BrowserFavorite(title: "DuckDuckGo", urlString: "https://www.duckduckgo.com")
            ]
        }
    }

    @discardableResult
    func add(title: String, urlString: String) -> BrowserFavorite? {
        let url = Self.normalizedURLString(urlString)
        guard !url.isEmpty else { return nil }
        if let existing = favorites.first(where: { Self.urlsMatch($0.urlString, url) }) {
            return existing
        }
        let item = BrowserFavorite(
            title: Self.preferredTitle(title, urlString: url),
            urlString: url
        )
        favorites.append(item)
        return item
    }

    func update(id: UUID, title: String, urlString: String) {
        guard let index = favorites.firstIndex(where: { $0.id == id }) else { return }
        let url = Self.normalizedURLString(urlString)
        guard !url.isEmpty else { return }
        favorites[index].title = Self.preferredTitle(title, urlString: url)
        favorites[index].urlString = url
    }

    func remove(id: UUID) {
        favorites.removeAll { $0.id == id }
    }

    func move(from source: IndexSet, to destination: Int) {
        favorites.move(fromOffsets: source, toOffset: destination)
    }

    /// Drag-and-drop reorder: insert `id` before `targetID`, or at the end when `targetID` is nil.
    func move(_ id: UUID, before targetID: UUID?) {
        guard let from = favorites.firstIndex(where: { $0.id == id }) else { return }
        if let targetID, from == favorites.firstIndex(where: { $0.id == targetID }) {
            return
        }
        var items = favorites
        let item = items.remove(at: from)
        if let targetID, let to = items.firstIndex(where: { $0.id == targetID }) {
            items.insert(item, at: to)
        } else {
            items.append(item)
        }
        favorites = items
    }

    func moveUp(id: UUID) {
        guard let index = favorites.firstIndex(where: { $0.id == id }), index > 0 else { return }
        favorites.swapAt(index, index - 1)
    }

    func moveDown(id: UUID) {
        guard let index = favorites.firstIndex(where: { $0.id == id }),
              index < favorites.count - 1 else { return }
        favorites.swapAt(index, index + 1)
    }

    func contains(urlString: String) -> Bool {
        let url = Self.normalizedURLString(urlString)
        return favorites.contains { Self.urlsMatch($0.urlString, url) }
    }

    func favorite(matchingURL urlString: String) -> BrowserFavorite? {
        let url = Self.normalizedURLString(urlString)
        return favorites.first { Self.urlsMatch($0.urlString, url) }
    }

    /// Adds imported bookmarks. Existing favorites stay. Duplicate, empty, and javascript: URLs are skipped.
    @discardableResult
    func importBookmarks(_ bookmarks: [BrowserFavoritesImport.Bookmark]) -> (added: Int, skipped: Int) {
        var items = favorites
        var added = 0
        var skipped = 0
        for bookmark in bookmarks {
            let raw = bookmark.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty || Self.isSkippedImportURL(raw) {
                skipped += 1
                continue
            }
            let url = Self.normalizedURLString(raw)
            if url.isEmpty || Self.isSkippedImportURL(url) {
                skipped += 1
                continue
            }
            if items.contains(where: { Self.urlsMatch($0.urlString, url) }) {
                skipped += 1
                continue
            }
            items.append(
                BrowserFavorite(
                    title: Self.preferredTitle(bookmark.title, urlString: url),
                    urlString: url
                )
            )
            added += 1
        }
        if added > 0 {
            favorites = items
        }
        return (added, skipped)
    }

    nonisolated static func isSkippedImportURL(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("javascript:") { return true }
        if URL(string: trimmed)?.scheme?.lowercased() == "javascript" { return true }
        return false
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: Keys.favorites)
        }
    }

    nonisolated static func preferredTitle(_ title: String, urlString: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
        return "Favorite"
    }

    nonisolated static func normalizedURLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let url = URL(string: trimmed), url.scheme != nil, url.host != nil {
            return url.absoluteString
        }
        if trimmed.contains("."), let url = URL(string: "https://\(trimmed)") {
            return url.absoluteString
        }
        return trimmed
    }

    nonisolated static func urlsMatch(_ lhs: String, _ rhs: String) -> Bool {
        let a = normalizedURLString(lhs).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let b = normalizedURLString(rhs).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return a.caseInsensitiveCompare(b) == .orderedSame
    }
}
