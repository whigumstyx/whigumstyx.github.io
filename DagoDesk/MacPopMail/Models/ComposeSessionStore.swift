import Foundation

/// Holds compose payloads for document-style windows (avoids encoding full messages into openWindow).
@MainActor
final class ComposeSessionStore {
    static let shared = ComposeSessionStore()

    private var modes: [UUID: ComposeMode] = [:]

    func register(_ mode: ComposeMode) -> UUID {
        let id = UUID()
        modes[id] = mode
        return id
    }

    func bind(_ id: UUID, _ mode: ComposeMode) {
        modes[id] = mode
    }

    func mode(for id: UUID) -> ComposeMode? {
        modes[id]
    }

    /// Returns an existing mode, or binds a blank new message for unregistered window IDs.
    func resolve(_ id: UUID) -> ComposeMode {
        if let existing = modes[id] { return existing }
        modes[id] = .new
        return .new
    }

    func remove(_ id: UUID) {
        modes[id] = nil
    }
}
