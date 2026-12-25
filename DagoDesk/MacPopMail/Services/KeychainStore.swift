import Foundation
import Security

enum KeychainStore {
    private static let service = "com.whigumstyx.MacPopMail"
    /// Legacy single-account keys (pre multi-account). Still read as fallback / migration source.
    private static let passwordAccount = "mail-password"
    private static let msAccessAccount = "ms-access-token"
    private static let msRefreshAccount = "ms-refresh-token"
    private static let msExpiryAccount = "ms-token-expiry"
    private static let giphyAPIKeyAccount = "giphy-api-key"

    private static func passwordKey(_ accountID: UUID) -> String {
        "mail-password-\(accountID.uuidString)"
    }

    private static func msAccessKey(_ accountID: UUID) -> String {
        "ms-access-token-\(accountID.uuidString)"
    }

    private static func msRefreshKey(_ accountID: UUID) -> String {
        "ms-refresh-token-\(accountID.uuidString)"
    }

    private static func msExpiryKey(_ accountID: UUID) -> String {
        "ms-token-expiry-\(accountID.uuidString)"
    }

    private static func yahooAccessKey(_ accountID: UUID) -> String {
        "yahoo-access-token-\(accountID.uuidString)"
    }

    private static func yahooRefreshKey(_ accountID: UUID) -> String {
        "yahoo-refresh-token-\(accountID.uuidString)"
    }

    private static func yahooExpiryKey(_ accountID: UUID) -> String {
        "yahoo-token-expiry-\(accountID.uuidString)"
    }

    private static func yahooSecretKey(_ accountID: UUID) -> String {
        "yahoo-client-secret-\(accountID.uuidString)"
    }

    // MARK: - Password (POP/IMAP/SMTP basic auth)

    static func savePassword(_ password: String, accountID: UUID) throws {
        try save(password, account: passwordKey(accountID))
    }

    static func loadPassword(accountID: UUID) throws -> String? {
        if let scoped = try load(account: passwordKey(accountID)), !scoped.isEmpty {
            return scoped
        }
        return try load(account: passwordAccount)
    }

    static func deletePassword(accountID: UUID) throws {
        try delete(account: passwordKey(accountID))
    }

    /// Copy legacy global password into a scoped account key when present.
    static func migrateLegacyPassword(to accountID: UUID) {
        guard let legacy = try? load(account: passwordAccount), !legacy.isEmpty else { return }
        if let existing = try? load(account: passwordKey(accountID)), !existing.isEmpty { return }
        try? savePassword(legacy, accountID: accountID)
    }

    // MARK: - Microsoft OAuth tokens

    static func saveMicrosoftTokens(
        access: String,
        refresh: String,
        expiresAt: Date,
        accountID: UUID
    ) throws {
        try save(access, account: msAccessKey(accountID))
        try save(refresh, account: msRefreshKey(accountID))
        try save(String(expiresAt.timeIntervalSince1970), account: msExpiryKey(accountID))
    }

    static func loadMicrosoftAccessToken(accountID: UUID) throws -> String? {
        if let scoped = try load(account: msAccessKey(accountID)), !scoped.isEmpty {
            return scoped
        }
        return try load(account: msAccessAccount)
    }

    static func loadMicrosoftRefreshToken(accountID: UUID) throws -> String? {
        if let scoped = try load(account: msRefreshKey(accountID)), !scoped.isEmpty {
            return scoped
        }
        return try load(account: msRefreshAccount)
    }

    static func loadMicrosoftExpiry(accountID: UUID) throws -> Date? {
        let raw: String?
        if let scoped = try load(account: msExpiryKey(accountID)), !scoped.isEmpty {
            raw = scoped
        } else {
            raw = try load(account: msExpiryAccount)
        }
        guard let raw, let value = TimeInterval(raw) else { return nil }
        return Date(timeIntervalSince1970: value)
    }

    static func deleteMicrosoftTokens(accountID: UUID) throws {
        try delete(account: msAccessKey(accountID))
        try delete(account: msRefreshKey(accountID))
        try delete(account: msExpiryKey(accountID))
    }

    static func hasMicrosoftRefreshToken(accountID: UUID) -> Bool {
        (try? loadMicrosoftRefreshToken(accountID: accountID))?.isEmpty == false
    }

    /// Copy legacy global Microsoft tokens into a scoped account key when present.
    static func migrateLegacyMicrosoftTokens(to accountID: UUID) {
        guard let refresh = try? load(account: msRefreshAccount), !refresh.isEmpty else { return }
        if let existing = try? load(account: msRefreshKey(accountID)), !existing.isEmpty { return }
        let access = (try? load(account: msAccessAccount)) ?? ""
        let expiryRaw = (try? load(account: msExpiryAccount)).flatMap(TimeInterval.init) ?? Date().timeIntervalSince1970
        try? saveMicrosoftTokens(
            access: access,
            refresh: refresh,
            expiresAt: Date(timeIntervalSince1970: expiryRaw),
            accountID: accountID
        )
    }

    static func migrateLegacySecrets(to accountID: UUID) {
        migrateLegacyPassword(to: accountID)
        migrateLegacyMicrosoftTokens(to: accountID)
    }

    // MARK: - Yahoo OAuth tokens

    static func saveYahooTokens(
        access: String,
        refresh: String,
        expiresAt: Date,
        accountID: UUID
    ) throws {
        try save(access, account: yahooAccessKey(accountID))
        try save(refresh, account: yahooRefreshKey(accountID))
        try save(String(expiresAt.timeIntervalSince1970), account: yahooExpiryKey(accountID))
    }

    static func loadYahooAccessToken(accountID: UUID) throws -> String? {
        try load(account: yahooAccessKey(accountID))
    }

    static func loadYahooRefreshToken(accountID: UUID) throws -> String? {
        try load(account: yahooRefreshKey(accountID))
    }

    static func loadYahooExpiry(accountID: UUID) throws -> Date? {
        guard let raw = try load(account: yahooExpiryKey(accountID)),
              let value = TimeInterval(raw) else { return nil }
        return Date(timeIntervalSince1970: value)
    }

    static func deleteYahooTokens(accountID: UUID) throws {
        try delete(account: yahooAccessKey(accountID))
        try delete(account: yahooRefreshKey(accountID))
        try delete(account: yahooExpiryKey(accountID))
    }

    static func hasYahooRefreshToken(accountID: UUID) -> Bool {
        (try? loadYahooRefreshToken(accountID: accountID))?.isEmpty == false
    }

    static func saveYahooClientSecret(_ secret: String, accountID: UUID) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try delete(account: yahooSecretKey(accountID))
        } else {
            try save(trimmed, account: yahooSecretKey(accountID))
        }
    }

    static func loadYahooClientSecret(accountID: UUID) throws -> String? {
        try load(account: yahooSecretKey(accountID))
    }

    static func deleteYahooClientSecret(accountID: UUID) throws {
        try delete(account: yahooSecretKey(accountID))
    }

    // MARK: - Giphy API key

    static func saveGiphyAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try delete(account: giphyAPIKeyAccount)
        } else {
            try save(trimmed, account: giphyAPIKeyAccount)
        }
    }

    static func loadGiphyAPIKey() throws -> String? {
        try load(account: giphyAPIKeyAccount)
    }

    static func deleteGiphyAPIKey() throws {
        try delete(account: giphyAPIKeyAccount)
    }

    // MARK: - Generic

    private static func save(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let existing = SecItemCopyMatching(query as CFDictionary, nil)
        if existing == errSecSuccess {
            let update: [String: Any] = [kSecValueData as String: data]
            let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            guard status == errSecSuccess else {
                throw KeychainError.unexpectedStatus(status)
            }
        } else {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            let status = SecItemAdd(add as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw KeychainError.unexpectedStatus(status)
            }
        }
    }

    private static func load(account: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return value
    }

    private static func delete(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    enum KeychainError: LocalizedError {
        case unexpectedStatus(OSStatus)
        case invalidData

        var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let status):
                return "Keychain error (status \(status))."
            case .invalidData:
                return "Could not decode Keychain data."
            }
        }
    }
}
