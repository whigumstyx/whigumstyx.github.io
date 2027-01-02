import Combine
import Foundation

struct BrowserRecentSearch: Identifiable, Codable, Hashable {
    var id: UUID
    var query: String
    var lastSearched: Date

    init(id: UUID = UUID(), query: String, lastSearched: Date = Date()) {
        self.id = id
        self.query = query
        self.lastSearched = lastSearched
    }
}

/// Recent Browser searches, plus DuckDuckGo related-search suggestions.
@MainActor
final class BrowserSearchHistoryStore: ObservableObject {
    static let shared = BrowserSearchHistoryStore()

    @Published private(set) var searches: [BrowserRecentSearch] {
        didSet { persist() }
    }

    private enum Keys {
        static let searches = "dagomail.browser.recentSearches"
    }

    private let maxSearches = 80

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.searches),
           let decoded = try? JSONDecoder().decode([BrowserRecentSearch].self, from: data) {
            searches = decoded.sorted { $0.lastSearched > $1.lastSearched }
        } else {
            searches = []
        }
    }

    func record(_ raw: String) {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        if let index = searches.firstIndex(where: { $0.query.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            searches[index].query = query
            searches[index].lastSearched = Date()
            let updated = searches.remove(at: index)
            searches.insert(updated, at: 0)
        } else {
            searches.insert(BrowserRecentSearch(query: query), at: 0)
        }
        if searches.count > maxSearches {
            searches = Array(searches.prefix(maxSearches))
        }
    }

    /// Recent searches. An empty query returns the newest searches.
    func matching(_ query: String, limit: Int = 6) -> [BrowserRecentSearch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else {
            return Array(searches.prefix(limit))
        }
        let folded = needle.lowercased()
        return searches
            .filter { $0.query.lowercased().contains(folded) }
            .prefix(limit)
            .map { $0 }
    }

    func clearAll() {
        searches = []
    }

    /// True when the address bar text will be sent to DuckDuckGo instead of opened as a URL.
    nonisolated static func isSearchQuery(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let url = URL(string: trimmed), url.scheme != nil, url.host != nil {
            return false
        }
        if trimmed.contains(".") && !trimmed.contains(" ") {
            return false
        }
        return true
    }

    /// DuckDuckGo autocomplete (`type=list`). Failures return an empty list.
    nonisolated static func relatedSearches(for query: String, limit: Int = 6) async -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "duckduckgo.com"
        components.path = "/ac/"
        components.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "type", value: "list")
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("DagoDesk", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return []
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [Any],
                  json.count >= 2,
                  let phrases = json[1] as? [String] else {
                return []
            }
            var seen = Set<String>()
            var results: [String] = []
            for phrase in phrases {
                let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = text.lowercased()
                guard !text.isEmpty, !seen.contains(key) else { continue }
                seen.insert(key)
                results.append(text)
                if results.count >= limit { break }
            }
            return results
        } catch {
            return []
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(searches) {
            UserDefaults.standard.set(data, forKey: Keys.searches)
        }
    }
}
