import Combine
import Foundation

/// Persisted email signatures (Settings + compose picker).
@MainActor
final class SignatureStore: ObservableObject {
    static let shared = SignatureStore()

    @Published var signatures: [EmailSignature] {
        didSet { persist() }
    }

    /// Applied automatically when composing a new message (nil = none).
    @Published var defaultSignatureID: UUID? {
        didSet { persist() }
    }

    private enum Keys {
        static let signatures = "dagomail.signatures"
        static let defaultID = "dagomail.defaultSignatureID"
    }

    /// RFC 3676 signature delimiter line (`-- ` with trailing space).
    static let delimiter = "\n\n-- \n"

    private init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.signatures),
           let decoded = try? JSONDecoder().decode([EmailSignature].self, from: data) {
            signatures = decoded
        } else {
            signatures = []
        }
        if let raw = defaults.string(forKey: Keys.defaultID),
           let id = UUID(uuidString: raw),
           signatures.contains(where: { $0.id == id }) {
            defaultSignatureID = id
        } else {
            defaultSignatureID = nil
        }
    }

    var defaultSignature: EmailSignature? {
        guard let defaultSignatureID else { return nil }
        return signatures.first { $0.id == defaultSignatureID }
    }

    func signature(id: UUID?) -> EmailSignature? {
        guard let id else { return nil }
        return signatures.first { $0.id == id }
    }

    func addSignature(name: String = "Signature", body: String = "") -> EmailSignature {
        let signature = EmailSignature(name: name, body: body)
        signatures.append(signature)
        if defaultSignatureID == nil {
            defaultSignatureID = signature.id
        }
        return signature
    }

    func update(_ signature: EmailSignature) {
        guard let index = signatures.firstIndex(where: { $0.id == signature.id }) else { return }
        signatures[index] = signature
    }

    func delete(id: UUID) {
        signatures.removeAll { $0.id == id }
        if defaultSignatureID == id {
            defaultSignatureID = signatures.first?.id
        }
    }

    /// Remove a previously appended signature block (from the delimiter onward).
    static func strippingSignature(from text: String) -> String {
        if let range = text.range(of: "\n\n-- \n") {
            return String(text[..<range.lowerBound])
                .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        }
        // Also handle delimiter without the blank line above.
        if let range = text.range(of: "\n-- \n") {
            return String(text[..<range.lowerBound])
                .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        }
        return text
    }

    /// Append `signature` after stripping any existing signature block.
    static func applying(_ signature: EmailSignature?, to text: String) -> String {
        let base = strippingSignature(from: text)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
        guard let signature else { return base }
        let body = signature.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return base }
        if base.isEmpty {
            return "-- \n" + body
        }
        return base + delimiter + body
    }

    private func persist() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(signatures) {
            defaults.set(data, forKey: Keys.signatures)
        }
        if let defaultSignatureID {
            defaults.set(defaultSignatureID.uuidString, forKey: Keys.defaultID)
        } else {
            defaults.removeObject(forKey: Keys.defaultID)
        }
    }
}
