import Foundation

struct AccountSettings: Codable, Equatable {
    var displayName: String
    var emailAddress: String
    var username: String

    var popHost: String
    var popPort: Int
    var popUseTLS: Bool

    var smtpHost: String
    var smtpPort: Int
    var smtpUseTLS: Bool

    static let empty = AccountSettings(
        displayName: "",
        emailAddress: "",
        username: "",
        popHost: "",
        popPort: 995,
        popUseTLS: true,
        smtpHost: "",
        smtpPort: 465,
        smtpUseTLS: true
    )

    var isConfigured: Bool {
        !emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !popHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !smtpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && popPort > 0
            && smtpPort > 0
    }
}
