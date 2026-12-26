import Foundation

/// Builds SASL initial responses for IMAP/SMTP OAuth (XOAUTH2 / OAUTHBEARER).
enum MailOAuthSASL {
    /// Google-style XOAUTH2 string (also accepted by Yahoo for IMAP/SMTP).
    static func xoauth2Base64(user: String, accessToken: String) -> String {
        let raw = "user=\(user)\u{01}auth=Bearer \(accessToken)\u{01}\u{01}"
        return Data(raw.utf8).base64EncodedString()
    }

    /// RFC 7628 OAUTHBEARER initial response (Yahoo documents this form).
    static func oauthBearerBase64(
        user: String,
        accessToken: String,
        host: String,
        port: Int
    ) -> String {
        let raw = "n,a=\(user),\u{01}host=\(host)\u{01}port=\(port)\u{01}auth=Bearer \(accessToken)\u{01}\u{01}"
        return Data(raw.utf8).base64EncodedString()
    }
}
