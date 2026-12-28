import Combine
import Foundation

/// A user-pinned website shown as its own top chrome tab (like Map / Calculator).
struct WebsiteWorkspace: Identifiable, Codable, Hashable {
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
        if !trimmed.isEmpty, trimmed != "New Tab" { return trimmed }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
        return "Website"
    }
}

/// Persists websites the user pinned into the top tab bar.
@MainActor
final class WebsiteWorkspaceStore: ObservableObject {
    static let shared = WebsiteWorkspaceStore()

    @Published private(set) var sites: [WebsiteWorkspace] {
        didSet { persist() }
    }

    private enum Keys {
        static let sites = "dagomail.websiteWorkspaces"
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.sites),
           let decoded = try? JSONDecoder().decode([WebsiteWorkspace].self, from: data) {
            sites = decoded
        } else {
            sites = []
        }
    }

    func site(id: UUID) -> WebsiteWorkspace? {
        sites.first { $0.id == id }
    }

    /// Adds a site (or returns the existing one when the URL already matches).
    @discardableResult
    func add(title: String, urlString: String) -> WebsiteWorkspace? {
        let url = Self.normalizedURLString(urlString)
        guard !url.isEmpty, url != "about:blank" else { return nil }
        if let existing = sites.first(where: { Self.urlsMatch($0.urlString, url) }) {
            return existing
        }
        let item = WebsiteWorkspace(
            title: Self.preferredTitle(title, urlString: url),
            urlString: url
        )
        sites.append(item)
        return item
    }

    func update(id: UUID, title: String? = nil, urlString: String? = nil) {
        guard let index = sites.firstIndex(where: { $0.id == id }) else { return }
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                sites[index].title = trimmed
            }
        }
        if let urlString {
            let url = Self.normalizedURLString(urlString)
            guard !url.isEmpty else { return }
            sites[index].urlString = url
        }
    }

    func remove(id: UUID) {
        sites.removeAll { $0.id == id }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(sites) {
            UserDefaults.standard.set(data, forKey: Keys.sites)
        }
    }

    nonisolated static func preferredTitle(_ title: String, urlString: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != "New Tab" { return trimmed }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
        return "Website"
    }

    nonisolated static func normalizedURLString(_ raw: String) -> String {
        BrowserFavoritesStore.normalizedURLString(raw)
    }

    nonisolated static func urlsMatch(_ lhs: String, _ rhs: String) -> Bool {
        BrowserFavoritesStore.urlsMatch(lhs, rhs)
    }
}
