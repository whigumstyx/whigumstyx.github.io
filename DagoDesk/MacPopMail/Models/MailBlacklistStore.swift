import Combine
import Foundation

enum BlacklistEntryKind: String, Codable, CaseIterable, Identifiable {
    case email
    case domain

    var id: String { rawValue }

    var title: String {
        switch self {
        case .email: return "Email address"
        case .domain: return "Domain"
        }
    }
}

struct BlacklistEntry: Identifiable, Codable, Hashable {
    var id: UUID
    var kind: BlacklistEntryKind
    /// Stored lowercase. Domains are without leading `@`.
    var value: String
    var createdAt: Date

    init(id: UUID = UUID(), kind: BlacklistEntryKind, value: String, createdAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.value = MailBlacklistStore.normalize(value, kind: kind)
        self.createdAt = createdAt
    }

    var displayValue: String {
        switch kind {
        case .email: return value
        case .domain: return "@\(value)"
        }
    }
}

/// Blocked senders / domains — matching mail is moved to Trash on download.
@MainActor
final class MailBlacklistStore: ObservableObject {
    static let shared = MailBlacklistStore()

    @Published var entries: [BlacklistEntry] {
        didSet { persist() }
    }

    private enum Keys {
        static let entries = "dagomail.blacklist"
    }

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.entries),
           let decoded = try? JSONDecoder().decode([BlacklistEntry].self, from: data) {
            entries = decoded.sorted { $0.value < $1.value }
        } else {
            entries = []
        }
    }

    @discardableResult
    func add(kind: BlacklistEntryKind, raw: String) -> BlacklistEntry? {
        let normalized = Self.normalize(raw, kind: kind)
        guard !normalized.isEmpty else { return nil }
        if kind == .email, !SavedAddressStore.looksLikeEmail(normalized) { return nil }
        if kind == .domain, !Self.looksLikeDomain(normalized) { return nil }
        if entries.contains(where: { $0.kind == kind && $0.value == normalized }) {
            return entries.first { $0.kind == kind && $0.value == normalized }
        }
        let entry = BlacklistEntry(kind: kind, value: normalized)
        entries = (entries + [entry]).sorted { $0.value < $1.value }
        return entry
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    func update(_ entry: BlacklistEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        var next = entry
        next.value = Self.normalize(entry.value, kind: entry.kind)
        entries[index] = next
        entries.sort { $0.value < $1.value }
    }

    /// True when the From header matches a blocked address or domain.
    func isBlocked(from header: String) -> Bool {
        let email = SavedAddressStore.normalize(MailAddressParsing.extract(header))
        guard !email.isEmpty else { return false }

        if entries.contains(where: { $0.kind == .email && $0.value == email }) {
            return true
        }

        let domain: String
        if let at = email.firstIndex(of: "@") {
            domain = String(email[email.index(after: at)...])
        } else {
            domain = ""
        }
        guard !domain.isEmpty else { return false }

        return entries.contains { entry in
            guard entry.kind == .domain else { return false }
            // Exact domain or subdomain of a blocked parent (mail.spam.com vs spam.com).
            return domain == entry.value || domain.hasSuffix("." + entry.value)
        }
    }

    /// Apply trash folder to blocked messages. Returns how many were redirected.
    func apply(to messages: inout [MailMessage]) -> Int {
        var count = 0
        for index in messages.indices {
            guard isBlocked(from: messages[index].from) else { continue }
            if messages[index].folder != .trash {
                messages[index].folder = .trash
                messages[index].isRead = true
                count += 1
            }
        }
        return count
    }

    /// Pure string helper — safe to call from nonisolated contexts (e.g. `BlacklistEntry` init).
    nonisolated static func normalize(_ raw: String, kind: BlacklistEntryKind) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if kind == .email {
            value = MailAddressParsing.extract(value)
        } else {
            if value.hasPrefix("@") { value.removeFirst() }
            if value.hasPrefix("www.") { value = String(value.dropFirst(4)) }
            // Paste of full email into domain field → take host part.
            if let at = value.firstIndex(of: "@") {
                value = String(value[value.index(after: at)...])
            }
        }
        return value
    }

    nonisolated static func looksLikeDomain(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("@"),
              !trimmed.contains(" "),
              trimmed.contains(".") else { return false }
        return true
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Keys.entries)
        }
    }
}
