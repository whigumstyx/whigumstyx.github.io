import Foundation

/// Shared plain-text drag prefixes for Browser favorites / page tabs.
enum BrowserDragPayload {
    static let tabPrefix = "dagomail.tab:"
    static let favoritePrefix = "dagomail.favorite:"

    static func tabPayload(for id: UUID) -> String {
        tabPrefix + id.uuidString
    }

    static func favoritePayload(for id: UUID) -> String {
        favoritePrefix + id.uuidString
    }

    static func tabID(fromDragPayload raw: String) -> UUID? {
        guard raw.hasPrefix(tabPrefix) else { return nil }
        return UUID(uuidString: String(raw.dropFirst(tabPrefix.count)))
    }

    static func favoriteID(fromDragPayload raw: String) -> UUID? {
        guard raw.hasPrefix(favoritePrefix) else { return nil }
        return UUID(uuidString: String(raw.dropFirst(favoritePrefix.count)))
    }
}
