import Foundation

enum MailReceiveProtocol: String, CaseIterable, Identifiable, Codable, Hashable {
    case pop3 = "POP3"
    case imap = "IMAP"

    var id: String { rawValue }

    var helpText: String {
        switch self {
        case .pop3:
            return "Download mail from the server (classic POP). Common port: 995 + TLS."
        case .imap:
            return "Fetch Inbox over IMAP and keep copies locally. Common port: 993 + TLS."
        }
    }
}

enum MailAuthMethod: String, CaseIterable, Identifiable, Codable, Hashable {
    case password = "Password"
    case microsoft = "Microsoft 365"

    var id: String { rawValue }
}

struct AccountSettings: Codable, Equatable, Identifiable, Hashable {
    var id: UUID
    var displayName: String
    var emailAddress: String
    var username: String

    var authMethod: MailAuthMethod

    /// Azure app (public client) application (client) ID — required for Microsoft sign-in.
    var microsoftClientId: String
    /// Directory tenant: `common`, `consumers`, `organizations`, or a tenant GUID.
    var microsoftTenant: String

    /// How Check Mail receives messages when using password auth.
    var receiveProtocol: MailReceiveProtocol

    var popHost: String
    var popPort: Int
    var popUseTLS: Bool

    var imapHost: String
    var imapPort: Int
    var imapUseTLS: Bool

    var smtpHost: String
    var smtpPort: Int
    var smtpUseTLS: Bool

    /// Placeholder / unconfigured account. Prefer `makeEmpty()` when adding a new row.
    static let empty = AccountSettings(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
        displayName: "",
        emailAddress: "",
        username: "",
        authMethod: .password,
        microsoftClientId: "",
        microsoftTenant: "common",
        receiveProtocol: .imap,
        popHost: "",
        popPort: 995,
        popUseTLS: true,
        imapHost: "outlook.office365.com",
        imapPort: 993,
        imapUseTLS: true,
        smtpHost: "smtp.office365.com",
        smtpPort: 587,
        smtpUseTLS: true
    )

    static func makeEmpty() -> AccountSettings {
        var account = empty
        account.id = UUID()
        return account
    }

    var listLabel: String {
        let email = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty, !name.isEmpty, name.caseInsensitiveCompare(email) != .orderedSame {
            return "\(name) — \(email)"
        }
        if !email.isEmpty { return email }
        if !name.isEmpty { return name }
        return "Untitled account"
    }

    var isConfigured: Bool {
        switch authMethod {
        case .microsoft:
            return !microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .password:
            let identityOK = !emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let smtpOK = !smtpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && smtpPort > 0
            switch receiveProtocol {
            case .pop3:
                return identityOK && smtpOK
                    && !popHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && popPort > 0
            case .imap:
                return identityOK && smtpOK
                    && !imapHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && imapPort > 0
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case id
        case displayName, emailAddress, username
        case authMethod, microsoftClientId, microsoftTenant
        case receiveProtocol
        case popHost, popPort, popUseTLS
        case imapHost, imapPort, imapUseTLS
        case smtpHost, smtpPort, smtpUseTLS
    }

    init(
        id: UUID = UUID(),
        displayName: String,
        emailAddress: String,
        username: String,
        authMethod: MailAuthMethod,
        microsoftClientId: String,
        microsoftTenant: String,
        receiveProtocol: MailReceiveProtocol,
        popHost: String,
        popPort: Int,
        popUseTLS: Bool,
        imapHost: String,
        imapPort: Int,
        imapUseTLS: Bool,
        smtpHost: String,
        smtpPort: Int,
        smtpUseTLS: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.emailAddress = emailAddress
        self.username = username
        self.authMethod = authMethod
        self.microsoftClientId = microsoftClientId
        self.microsoftTenant = microsoftTenant
        self.receiveProtocol = receiveProtocol
        self.popHost = popHost
        self.popPort = popPort
        self.popUseTLS = popUseTLS
        self.imapHost = imapHost
        self.imapPort = imapPort
        self.imapUseTLS = imapUseTLS
        self.smtpHost = smtpHost
        self.smtpPort = smtpPort
        self.smtpUseTLS = smtpUseTLS
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        emailAddress = try c.decodeIfPresent(String.self, forKey: .emailAddress) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        authMethod = try c.decodeIfPresent(MailAuthMethod.self, forKey: .authMethod) ?? .password
        microsoftClientId = try c.decodeIfPresent(String.self, forKey: .microsoftClientId) ?? ""
        microsoftTenant = try c.decodeIfPresent(String.self, forKey: .microsoftTenant) ?? "common"
        receiveProtocol = try c.decodeIfPresent(MailReceiveProtocol.self, forKey: .receiveProtocol) ?? .pop3
        popHost = try c.decodeIfPresent(String.self, forKey: .popHost) ?? ""
        popPort = try c.decodeIfPresent(Int.self, forKey: .popPort) ?? 995
        popUseTLS = try c.decodeIfPresent(Bool.self, forKey: .popUseTLS) ?? true
        imapHost = try c.decodeIfPresent(String.self, forKey: .imapHost) ?? ""
        imapPort = try c.decodeIfPresent(Int.self, forKey: .imapPort) ?? 993
        imapUseTLS = try c.decodeIfPresent(Bool.self, forKey: .imapUseTLS) ?? true
        smtpHost = try c.decodeIfPresent(String.self, forKey: .smtpHost) ?? ""
        smtpPort = try c.decodeIfPresent(Int.self, forKey: .smtpPort) ?? 465
        smtpUseTLS = try c.decodeIfPresent(Bool.self, forKey: .smtpUseTLS) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(displayName, forKey: .displayName)
        try c.encode(emailAddress, forKey: .emailAddress)
        try c.encode(username, forKey: .username)
        try c.encode(authMethod, forKey: .authMethod)
        try c.encode(microsoftClientId, forKey: .microsoftClientId)
        try c.encode(microsoftTenant, forKey: .microsoftTenant)
        try c.encode(receiveProtocol, forKey: .receiveProtocol)
        try c.encode(popHost, forKey: .popHost)
        try c.encode(popPort, forKey: .popPort)
        try c.encode(popUseTLS, forKey: .popUseTLS)
        try c.encode(imapHost, forKey: .imapHost)
        try c.encode(imapPort, forKey: .imapPort)
        try c.encode(imapUseTLS, forKey: .imapUseTLS)
        try c.encode(smtpHost, forKey: .smtpHost)
        try c.encode(smtpPort, forKey: .smtpPort)
        try c.encode(smtpUseTLS, forKey: .smtpUseTLS)
    }
}

/// On-disk multi-account file (`accounts.json`).
struct AccountsFile: Codable, Equatable {
    var accounts: [AccountSettings]
    var defaultAccountID: UUID?
}
