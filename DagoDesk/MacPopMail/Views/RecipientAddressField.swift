import SwiftUI

/// To-field with autofill from saved addresses (comma-separated recipients OK).
struct RecipientAddressField: View {
    let label: String
    @Binding var text: String
    @ObservedObject var addressBook: SavedAddressStore
    var font: Font = .body
    /// Email line under the contact name — one size smaller when provided.
    var emailFont: Font?

    @EnvironmentObject private var appearance: AppearanceSettings
    @State private var showSuggestions = false
    @FocusState private var isFocused: Bool

    private var suggestionEmailFont: Font {
        emailFont ?? appearance.bodyFontSmaller
    }

    private var currentToken: String {
        Self.tokenBeingEdited(in: text)
    }

    private var suggestions: [SavedContact] {
        guard isFocused else { return [] }
        let token = currentToken
        let existing = Self.completedEmails(in: text)
        return addressBook.suggestions(matching: token)
            .filter { !existing.contains($0.email) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text(label)
                    .font(font)
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .leading)
                TextField(label, text: $text)
                    .font(font)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onChange(of: text) { _, _ in
                        showSuggestions = isFocused && !suggestions.isEmpty
                    }
                    .onChange(of: isFocused) { _, focused in
                        showSuggestions = focused && !suggestions.isEmpty
                    }
                    .onSubmit {
                        if let first = suggestions.first {
                            applySuggestion(first)
                        }
                        showSuggestions = false
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if showSuggestions, !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions) { suggestion in
                        Button {
                            applySuggestion(suggestion)
                        } label: {
                            HStack(spacing: 10) {
                                ContactAvatarView(contact: suggestion, size: 24)
                                    .environmentObject(addressBook)
                                VStack(alignment: .leading, spacing: 1) {
                                    if !suggestion.displayName.isEmpty {
                                        Text(suggestion.displayName)
                                            .font(font.weight(.medium))
                                    }
                                    Text(suggestion.email)
                                        .font(suggestionEmailFont)
                                        .foregroundStyle(appearance.linkColor)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 72)
                    }
                }
                .padding(.leading, 72)
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func applySuggestion(_ contact: SavedContact) {
        text = Self.replacingCurrentToken(in: text, with: contact.email)
        showSuggestions = false
        // Keep focus so the user can type another recipient.
        isFocused = true
    }

    /// Text after the last comma/semicolon (or the whole field).
    static func tokenBeingEdited(in value: String) -> String {
        if let comma = value.lastIndex(where: { $0 == "," || $0 == ";" }) {
            return String(value[value.index(after: comma)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func replacingCurrentToken(in value: String, with email: String) -> String {
        if let comma = value.lastIndex(where: { $0 == "," || $0 == ";" }) {
            let prefix = value[...comma]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return prefix + " " + email
        }
        return email
    }

    /// Addresses already finished (everything except the in-progress token).
    static func completedEmails(in value: String) -> Set<String> {
        guard let comma = value.lastIndex(where: { $0 == "," || $0 == ";" }) else {
            return []
        }
        let completed = String(value[..<comma])
        return Set(
            MailAddressParsing.split(completed).map {
                SavedAddressStore.normalize(MailAddressParsing.extract($0))
            }
        )
    }
}
