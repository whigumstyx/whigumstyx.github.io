import Foundation
import Security

enum KeychainStore {
    private static let service = "com.whigumstyx.MacPopMail"
    private static let passwordAccount = "mail-password"
    private static let msAccessAccount = "ms-access-token"
    private static let msRefreshAccount = "ms-refresh-token"
    private static let msExpiryAccount = "ms-token-expiry"
    private static let giphyAPIKeyAccount = "giphy-api-key"

    // MARK: - Password (POP/IMAP/SMTP basic auth)

    static func savePassword(_ password: String) throws {
        try save(password, account: passwordAccount)
    }

    static func loadPassword() throws -> String? {
        try load(account: passwordAccount)
    }

    static func deletePassword() throws {
        try delete(account: passwordAccount)
    }

    // MARK: - Microsoft OAuth tokens

    static func saveMicrosoftTokens(access: String, refresh: String, expiresAt: Date) throws {
        try save(access, account: msAccessAccount)
        try save(refresh, account: msRefreshAccount)
        try save(String(expiresAt.timeIntervalSince1970), account: msExpiryAccount)
    }

    static func loadMicrosoftAccessToken() throws -> String? {
        try load(account: msAccessAccount)
    }

    static func loadMicrosoftRefreshToken() throws -> String? {
        try load(account: msRefreshAccount)
    }

    static func loadMicrosoftExpiry() throws -> Date? {
        guard let raw = try load(account: msExpiryAccount), let value = TimeInterval(raw) else {
            return nil
        }
        return Date(timeIntervalSince1970: value)
    }

    static func deleteMicrosoftTokens() throws {
        try delete(account: msAccessAccount)
        try delete(account: msRefreshAccount)
        try delete(account: msExpiryAccount)
    }

    static func hasMicrosoftRefreshToken() -> Bool {
        (try? loadMicrosoftRefreshToken())?.isEmpty == false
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
