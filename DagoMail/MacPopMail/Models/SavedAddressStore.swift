import Combine
import Foundation

/// Addresses collected from compose / send, used for To autofill.
@MainActor
final class SavedAddressStore: ObservableObject {
    static let shared = SavedAddressStore()

    @Published private(set) var addresses: [String] {
        didSet { persist() }
    }

    private enum Keys {
        static let addresses = "dagomail.savedAddresses"
    }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.addresses),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            addresses = Self.normalizedList(decoded)
        } else if let legacy = defaults.stringArray(forKey: Keys.addresses) {
            addresses = Self.normalizedList(legacy)
        } else {
            addresses = []
        }
    }

    /// Suggestions for the token currently being typed (after the last comma).
    func suggestions(matching query: String, limit: Int = 8) -> [String] {
        let needle = Self.normalize(query)
        guard !needle.isEmpty else {
            return Array(addresses.prefix(limit))
        }
        return addresses
            .filter { $0.contains(needle) }
            .prefix(limit)
            .map { $0 }
    }

    func remember(from header: String) {
        let parts = MailAddressParsing.split(header)
        guard !parts.isEmpty else { return }
        var next = Set(addresses)
        for part in parts {
            let email = Self.normalize(MailAddressParsing.extract(part))
            guard Self.looksLikeEmail(email) else { continue }
            next.insert(email)
        }
        addresses = next.sorted()
    }

    func add(_ raw: String) {
        let email = Self.normalize(MailAddressParsing.extract(raw))
        guard Self.looksLikeEmail(email) else { return }
        if !addresses.contains(email) {
            addresses = (addresses + [email]).sorted()
        }
    }

    func update(from old: String, to newRaw: String) {
        let oldEmail = Self.normalize(old)
        let newEmail = Self.normalize(MailAddressParsing.extract(newRaw))
        guard Self.looksLikeEmail(newEmail) else { return }
        var next = addresses.filter { $0 != oldEmail }
        if !next.contains(newEmail) {
            next.append(newEmail)
        }
        addresses = next.sorted()
    }

    func remove(_ email: String) {
        let target = Self.normalize(email)
        addresses = addresses.filter { $0 != target }
    }

    /// First-run helper: learn recipients from previously sent mail.
    func seedIfEmpty(from messages: [MailMessage]) {
        guard addresses.isEmpty else { return }
        for message in messages where message.folder == .sent {
            remember(from: message.to)
            remember(from: message.cc)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(addresses) {
            UserDefaults.standard.set(data, forKey: Keys.addresses)
        }
    }

    nonisolated static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    nonisolated static func looksLikeEmail(_ value: String) -> Bool {
        let parts = value.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2,
              !parts[0].isEmpty,
              parts[1].contains(".") else { return false }
        return true
    }

    nonisolated private static func normalizedList(_ values: [String]) -> [String] {
        Array(Set(values.map { normalize(MailAddressParsing.extract($0)) }.filter(looksLikeEmail))).sorted()
    }
}
