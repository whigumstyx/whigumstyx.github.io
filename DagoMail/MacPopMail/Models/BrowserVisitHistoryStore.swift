import Combine
import Foundation

struct BrowserVisit: Identifiable, Codable, Hashable {
    var id: UUID
    var urlString: String
    var title: String
    var lastVisited: Date

    init(id: UUID = UUID(), urlString: String, title: String, lastVisited: Date = Date()) {
        self.id = id
        self.urlString = urlString
        self.title = title
        self.lastVisited = lastVisited
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != "New Tab" { return trimmed }
        if let host = URL(string: urlString)?.host, !host.isEmpty { return host }
        return urlString
    }
}

/// Persisted Browser visit list used for address-bar autofill suggestions.
@MainActor
final class BrowserVisitHistoryStore: ObservableObject {
    static let shared = BrowserVisitHistoryStore()

    @Published private(set) var visits: [BrowserVisit] {
        didSet { persist() }
    }

    private enum Keys {
        static let visits = "dagomail.browser.visitHistory"
    }

    private let maxVisits = 500

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.visits),
           let decoded = try? JSONDecoder().decode([BrowserVisit].self, from: data) {
            visits = decoded.sorted { $0.lastVisited > $1.lastVisited }
        } else {
            visits = []
        }
    }

    /// Records a successful navigation (skips blank pages).
    func record(urlString: String, title: String?) {
        let url = Self.normalizedURLString(urlString)
        guard !url.isEmpty,
              url != "about:blank",
              !url.hasPrefix("about:") else { return }

        let pageTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = visits.firstIndex(where: { Self.urlsMatch($0.urlString, url) }) {
            visits[index].urlString = url
            if !pageTitle.isEmpty {
                visits[index].title = pageTitle
            }
            visits[index].lastVisited = Date()
            let updated = visits.remove(at: index)
            visits.insert(updated, at: 0)
        } else {
            visits.insert(
                BrowserVisit(urlString: url, title: pageTitle, lastVisited: Date()),
                at: 0
            )
        }
        if visits.count > maxVisits {
            visits = Array(visits.prefix(maxVisits))
        }
    }

    /// Address-bar suggestions ranked by match quality then recency.
    func suggestions(matching query: String, limit: Int = 8) -> [BrowserVisit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Array(visits.prefix(limit))
        }
        let needle = trimmed.lowercased()

        struct Ranked {
            let visit: BrowserVisit
            let score: Int
        }

        var ranked: [Ranked] = []
        ranked.reserveCapacity(visits.count)
        for visit in visits {
            let url = visit.urlString.lowercased()
            let host = URL(string: visit.urlString)?.host?.lowercased() ?? ""
            let title = visit.title.lowercased()
            var score = 0
            if url == needle || url == "https://\(needle)" || url == "http://\(needle)" {
                score = 100
            } else if host.hasPrefix(needle) || url.hasPrefix(needle) || url.hasPrefix("https://\(needle)") {
                score = 80
            } else if host.contains(needle) || url.contains(needle) {
                score = 50
            } else if title.contains(needle) {
                score = 30
            } else {
                continue
            }
            ranked.append(Ranked(visit: visit, score: score))
        }

        return ranked
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.visit.lastVisited > $1.visit.lastVisited
            }
            .prefix(limit)
            .map(\.visit)
    }

    func clearAll() {
        visits = []
    }

    nonisolated static func normalizedURLString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let url = URL(string: trimmed), url.scheme != nil {
            return url.absoluteString
        }
        if trimmed.contains("."), let url = URL(string: "https://\(trimmed)") {
            return url.absoluteString
        }
        return trimmed
    }

    nonisolated static func urlsMatch(_ a: String, _ b: String) -> Bool {
        let left = normalizedURLString(a).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let right = normalizedURLString(b).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return left == right
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(visits) {
            UserDefaults.standard.set(data, forKey: Keys.visits)
        }
    }
}
