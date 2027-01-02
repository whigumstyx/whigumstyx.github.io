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
            return "Fetch Inbox over IMAP and keep copies locally. Common: 993 + TLS, or STARTTLS (e.g. Proton Bridge)."
        }
    }
}

enum MailAuthMethod: String, CaseIterable, Identifiable, Codable, Hashable {
    case password = "Password"
    case microsoft = "Microsoft 365"
    case yahoo = "Yahoo"

    var id: String { rawValue }
}

/// How the socket is secured for POP / IMAP / SMTP.
enum MailSocketSecurity: String, CaseIterable, Identifiable, Codable, Hashable {
    case plain = "None"
    case tls = "TLS"
    case startTLS = "STARTTLS"

    var id: String { rawValue }

    var helpText: String {
        switch self {
        case .plain:
            return "No encryption (rare)."
        case .tls:
            return "Encrypt from the first byte (IMAPS / POP3S / SMTPS)."
        case .startTLS:
            return "Start plain, then upgrade (Proton Mail Bridge, many SMTP 587 servers)."
        }
    }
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

    /// Yahoo Developer Consumer Key (Client ID) — required for Yahoo OAuth sign-in.
    var yahooClientId: String

    /// How Check Mail receives messages when using password auth.
    var receiveProtocol: MailReceiveProtocol

    var popHost: String
    var popPort: Int
    var popSecurity: MailSocketSecurity

    var imapHost: String
    var imapPort: Int
    var imapSecurity: MailSocketSecurity

    var smtpHost: String
    var smtpPort: Int
    var smtpSecurity: MailSocketSecurity

    /// Placeholder / unconfigured account. Prefer `makeEmpty()` when adding a new row.
    static let empty = AccountSettings(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
        displayName: "",
        emailAddress: "",
        username: "",
        authMethod: .password,
        microsoftClientId: "",
        microsoftTenant: "common",
        yahooClientId: "",
        receiveProtocol: .imap,
        popHost: "",
        popPort: 995,
        popSecurity: .tls,
        imapHost: "outlook.office365.com",
        imapPort: 993,
        imapSecurity: .tls,
        smtpHost: "smtp.office365.com",
        smtpPort: 587,
        smtpSecurity: .tls
    )

    /// Defaults for Proton Mail Bridge (must be running locally).
    static func protonBridgeDefaults(
        email: String = "",
        displayName: String = "",
        id: UUID = UUID()
    ) -> AccountSettings {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return AccountSettings(
            id: id,
            displayName: displayName,
            emailAddress: trimmedEmail,
            username: trimmedEmail,
            authMethod: .password,
            microsoftClientId: "",
            microsoftTenant: "common",
            yahooClientId: "",
            receiveProtocol: .imap,
            popHost: "",
            popPort: 995,
            popSecurity: .tls,
            imapHost: "127.0.0.1",
            imapPort: 1143,
            imapSecurity: .startTLS,
            smtpHost: "127.0.0.1",
            smtpPort: 1025,
            smtpSecurity: .startTLS
        )
    }

    /// Defaults for Yahoo Mail IMAP/SMTP (OAuth or app password).
    static func yahooMailDefaults(
        email: String = "",
        displayName: String = "",
        yahooClientId: String = "",
        authMethod: MailAuthMethod = .yahoo,
        id: UUID = UUID()
    ) -> AccountSettings {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return AccountSettings(
            id: id,
            displayName: displayName,
            emailAddress: trimmedEmail,
            username: trimmedEmail,
            authMethod: authMethod,
            microsoftClientId: "",
            microsoftTenant: "common",
            yahooClientId: yahooClientId,
            receiveProtocol: .imap,
            popHost: "",
            popPort: 995,
            popSecurity: .tls,
            imapHost: "imap.mail.yahoo.com",
            imapPort: 993,
            imapSecurity: .tls,
            smtpHost: "smtp.mail.yahoo.com",
            smtpPort: 465,
            smtpSecurity: .tls
        )
    }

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

    /// True when this account is configured for local Proton Mail Bridge.
    var looksLikeProtonBridge: Bool {
        (receiveProtocol == .imap && ProtonBridge.isLoopback(imapHost))
            || ProtonBridge.isLoopback(smtpHost)
    }

    /// True when Get Mail and Send should go through local Proton Mail Bridge.
    var usesProtonBridge: Bool {
        authMethod == .password
            && (looksLikeProtonBridge || Self.looksLikeProtonEmail(emailAddress))
    }

    static func looksLikeProtonEmail(_ raw: String) -> Bool {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let at = email.firstIndex(of: "@") else { return false }
        let domain = String(email[email.index(after: at)...])
        return domain == "proton.me"
            || domain == "protonmail.com"
            || domain == "protonmail.ch"
            || domain == "pm.me"
            || domain.hasSuffix(".proton.me")
    }

    static func looksLikeYahooEmail(_ raw: String) -> Bool {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let at = email.firstIndex(of: "@") else { return false }
        let domain = String(email[email.index(after: at)...])
        return domain == "yahoo.com"
            || domain == "yahoo.co.uk"
            || domain == "yahoo.ca"
            || domain == "yahoo.com.au"
            || domain == "ymail.com"
            || domain == "rocketmail.com"
            || domain.hasSuffix(".yahoo.com")
    }

    var isConfigured: Bool {
        switch authMethod {
        case .microsoft:
            return !microsoftClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .yahoo:
            return !yahooClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !imapHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && imapPort > 0
                && !smtpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && smtpPort > 0
        case .password:
            let identityOK = !emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
        case authMethod, microsoftClientId, microsoftTenant, yahooClientId
        case receiveProtocol
        case popHost, popPort, popUseTLS, popSecurity
        case imapHost, imapPort, imapUseTLS, imapSecurity
        case smtpHost, smtpPort, smtpUseTLS, smtpSecurity
    }

    init(
        id: UUID = UUID(),
        displayName: String,
        emailAddress: String,
        username: String,
        authMethod: MailAuthMethod,
        microsoftClientId: String,
        microsoftTenant: String,
        yahooClientId: String = "",
        receiveProtocol: MailReceiveProtocol,
        popHost: String,
        popPort: Int,
        popSecurity: MailSocketSecurity,
        imapHost: String,
        imapPort: Int,
        imapSecurity: MailSocketSecurity,
        smtpHost: String,
        smtpPort: Int,
        smtpSecurity: MailSocketSecurity
    ) {
        self.id = id
        self.displayName = displayName
        self.emailAddress = emailAddress
        self.username = username
        self.authMethod = authMethod
        self.microsoftClientId = microsoftClientId
        self.microsoftTenant = microsoftTenant
        self.yahooClientId = yahooClientId
        self.receiveProtocol = receiveProtocol
        self.popHost = popHost
        self.popPort = popPort
        self.popSecurity = popSecurity
        self.imapHost = imapHost
        self.imapPort = imapPort
        self.imapSecurity = imapSecurity
        self.smtpHost = smtpHost
        self.smtpPort = smtpPort
        self.smtpSecurity = smtpSecurity
    }

    /// Legacy convenience used by older call sites that only knew a TLS bool.
    init(
        id: UUID = UUID(),
        displayName: String,
        emailAddress: String,
        username: String,
        authMethod: MailAuthMethod,
        microsoftClientId: String,
        microsoftTenant: String,
        yahooClientId: String = "",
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
        self.init(
            id: id,
            displayName: displayName,
            emailAddress: emailAddress,
            username: username,
            authMethod: authMethod,
            microsoftClientId: microsoftClientId,
            microsoftTenant: microsoftTenant,
            yahooClientId: yahooClientId,
            receiveProtocol: receiveProtocol,
            popHost: popHost,
            popPort: popPort,
            popSecurity: popUseTLS ? .tls : .plain,
            imapHost: imapHost,
            imapPort: imapPort,
            imapSecurity: imapUseTLS ? .tls : .plain,
            smtpHost: smtpHost,
            smtpPort: smtpPort,
            smtpSecurity: smtpUseTLS ? .tls : .plain
        )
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
        yahooClientId = try c.decodeIfPresent(String.self, forKey: .yahooClientId) ?? ""
        receiveProtocol = try c.decodeIfPresent(MailReceiveProtocol.self, forKey: .receiveProtocol) ?? .pop3
        popHost = try c.decodeIfPresent(String.self, forKey: .popHost) ?? ""
        popPort = try c.decodeIfPresent(Int.self, forKey: .popPort) ?? 995
        popSecurity = try Self.decodeSecurity(c, securityKey: .popSecurity, legacyTLSKey: .popUseTLS, defaultTLS: true)
        imapHost = try c.decodeIfPresent(String.self, forKey: .imapHost) ?? ""
        imapPort = try c.decodeIfPresent(Int.self, forKey: .imapPort) ?? 993
        imapSecurity = try Self.decodeSecurity(c, securityKey: .imapSecurity, legacyTLSKey: .imapUseTLS, defaultTLS: true)
        smtpHost = try c.decodeIfPresent(String.self, forKey: .smtpHost) ?? ""
        smtpPort = try c.decodeIfPresent(Int.self, forKey: .smtpPort) ?? 465
        smtpSecurity = try Self.decodeSecurity(c, securityKey: .smtpSecurity, legacyTLSKey: .smtpUseTLS, defaultTLS: true)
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
        try c.encode(yahooClientId, forKey: .yahooClientId)
        try c.encode(receiveProtocol, forKey: .receiveProtocol)
        try c.encode(popHost, forKey: .popHost)
        try c.encode(popPort, forKey: .popPort)
        try c.encode(popSecurity, forKey: .popSecurity)
        try c.encode(popSecurity == .tls, forKey: .popUseTLS)
        try c.encode(imapHost, forKey: .imapHost)
        try c.encode(imapPort, forKey: .imapPort)
        try c.encode(imapSecurity, forKey: .imapSecurity)
        try c.encode(imapSecurity == .tls, forKey: .imapUseTLS)
        try c.encode(smtpHost, forKey: .smtpHost)
        try c.encode(smtpPort, forKey: .smtpPort)
        try c.encode(smtpSecurity, forKey: .smtpSecurity)
        try c.encode(smtpSecurity == .tls, forKey: .smtpUseTLS)
    }

    private static func decodeSecurity(
        _ c: KeyedDecodingContainer<CodingKeys>,
        securityKey: CodingKeys,
        legacyTLSKey: CodingKeys,
        defaultTLS: Bool
    ) throws -> MailSocketSecurity {
        if let security = try c.decodeIfPresent(MailSocketSecurity.self, forKey: securityKey) {
            return security
        }
        let useTLS = try c.decodeIfPresent(Bool.self, forKey: legacyTLSKey) ?? defaultTLS
        return useTLS ? .tls : .plain
    }
}

/// On-disk multi-account file (`accounts.json`).
struct AccountsFile: Codable, Equatable {
    var accounts: [AccountSettings]
    var defaultAccountID: UUID?
}

/// Connection rules for Proton Mail Bridge, which listens only on 127.0.0.1.
enum ProtonBridge {
    static let host = "127.0.0.1"
    static let imapPort = 1143
    static let smtpPort = 1025

    struct Endpoint: Equatable {
        var port: Int
        var security: MailSocketSecurity
    }

    static func isLoopback(_ host: String) -> Bool {
        let lower = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower == "127.0.0.1" || lower == "localhost" || lower == "::1" || lower == "[::1]"
    }

    /// Keeps a port and security the user set for Bridge. Settings left over from
    /// another provider become the Bridge defaults.
    static func endpoint(
        host: String,
        port: Int,
        security: MailSocketSecurity,
        defaultPort: Int
    ) -> Endpoint {
        guard isLoopback(host), (1...65535).contains(port) else {
            return Endpoint(port: defaultPort, security: .startTLS)
        }
        return Endpoint(port: port, security: security == .tls ? .tls : .startTLS)
    }

    static func imapEndpoint(for account: AccountSettings) -> Endpoint {
        endpoint(host: account.imapHost, port: account.imapPort, security: account.imapSecurity, defaultPort: imapPort)
    }

    static func smtpEndpoint(for account: AccountSettings) -> Endpoint {
        endpoint(host: account.smtpHost, port: account.smtpPort, security: account.smtpSecurity, defaultPort: smtpPort)
    }

    /// Bridge accepts only a full address. The saved Bridge username comes first,
    /// followed by the email address when the two differ.
    static func usernames(username: String, email: String) -> [String] {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        var result: [String] = []
        for candidate in [user, address] where candidate.contains("@") {
            if !result.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
                result.append(candidate)
            }
        }
        if result.isEmpty, !(user.isEmpty && address.isEmpty) {
            result.append(user.isEmpty ? address : user)
        }
        return result
    }

    static func securityModes(startingWith security: MailSocketSecurity) -> [MailSocketSecurity] {
        security == .tls ? [.tls, .startTLS] : [.startTLS, .tls]
    }

    /// The saved port, then the Bridge default in case the saved port was left over.
    static func ports(startingWith port: Int, defaultPort: Int) -> [Int] {
        guard (1...65535).contains(port) else { return [defaultPort] }
        return port == defaultPort ? [port] : [port, defaultPort]
    }

    /// A wrong Bridge password or username. Rate limiting is not worth another try.
    static func isCredentialFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        if isRateLimited(lower) { return false }
        return lower.contains("no such user")
            || lower.contains("invalid username or password")
            || lower.contains("authentication check")
            || lower.contains("invalid credentials")
            || lower.contains("authentication failed")
            || lower.contains("bridge sign-in failed")
    }

    static func isRateLimited(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("too many login attempts") || lower.contains("too many failed")
    }
}
