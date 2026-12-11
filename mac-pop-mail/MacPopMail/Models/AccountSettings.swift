import Foundation

enum ReceiveProtocol: String, CaseIterable, Identifiable, Codable {
    case pop3 = "POP3"
    case imap = "IMAP"

    var id: String { rawValue }

    var helpText: String {
        switch self {
        case .pop3: return "Download mail from the server (classic POP). Common port: 995 + TLS."
        case .imap: return "Fetch Inbox over IMAP and keep copies locally. Common port: 993 + TLS."
        }
    }
}

struct AccountSettings: Codable, Equatable {
    var displayName: String
    var emailAddress: String
    var username: String

    /// How Check Mail receives messages.
    var receiveProtocol: ReceiveProtocol

    var popHost: String
    var popPort: Int
    var popUseTLS: Bool

    var imapHost: String
    var imapPort: Int
    var imapUseTLS: Bool

    var smtpHost: String
    var smtpPort: Int
    var smtpUseTLS: Bool

    static let empty = AccountSettings(
        displayName: "",
        emailAddress: "",
        username: "",
        receiveProtocol: .pop3,
        popHost: "",
        popPort: 995,
        popUseTLS: true,
        imapHost: "",
        imapPort: 993,
        imapUseTLS: true,
        smtpHost: "",
        smtpPort: 465,
        smtpUseTLS: true
    )

    var isConfigured: Bool {
        let identityOK = !emailAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let smtpOK = !smtpHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && smtpPort > 0
        let receiveOK: Bool
        switch receiveProtocol {
        case .pop3:
            receiveOK = !popHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && popPort > 0
        case .imap:
            receiveOK = !imapHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && imapPort > 0
        }
        return identityOK && smtpOK && receiveOK
    }

    enum CodingKeys: String, CodingKey {
        case displayName, emailAddress, username
        case receiveProtocol
        case popHost, popPort, popUseTLS
        case imapHost, imapPort, imapUseTLS
        case smtpHost, smtpPort, smtpUseTLS
    }

    init(
        displayName: String,
        emailAddress: String,
        username: String,
        receiveProtocol: ReceiveProtocol,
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
        self.displayName = displayName
        self.emailAddress = emailAddress
        self.username = username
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
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        emailAddress = try c.decodeIfPresent(String.self, forKey: .emailAddress) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        receiveProtocol = try c.decodeIfPresent(ReceiveProtocol.self, forKey: .receiveProtocol) ?? .pop3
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
}
