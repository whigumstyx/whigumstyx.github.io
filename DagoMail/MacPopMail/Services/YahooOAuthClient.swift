import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

/// Yahoo OAuth 2.0 (authorization code + PKCE) for IMAP/SMTP XOAUTH2.
/// Requires a Yahoo Developer app with `mail-r` / `mail-w` scopes approved.
final class YahooOAuthClient: NSObject, ASWebAuthenticationPresentationContextProviding {
    @MainActor static let shared = YahooOAuthClient()

    static let redirectURI = "macpopmail://auth"
    static let authorizeURL = "https://api.login.yahoo.com/oauth2/request_auth"
    static let tokenURL = "https://api.login.yahoo.com/oauth2/get_token"
    static let userInfoURL = "https://api.login.yahoo.com/openid/v1/userinfo"
    /// `mail-w` covers read+write for IMAP/SMTP; `openid`/`email` fill the account address after sign-in.
    static let scopes = "openid email mail-r mail-w offline_access"

    enum OAuthError: LocalizedError {
        case missingClientId
        case badRedirect
        case token(String)
        case cancelled
        case missingRefresh
        case sessionFailedToStart
        case timedOut
        case missingEmail

        var errorDescription: String? {
            switch self {
            case .missingClientId:
                return "Enter your Yahoo Client ID (Consumer Key) in Settings first."
            case .badRedirect:
                return """
                Yahoo sign-in did not return an authorization code. In Yahoo Developer → your app, set the callback / redirect URI to exactly: macpopmail://auth
                """
            case .token(let message):
                return "Yahoo token error: \(message)"
            case .cancelled:
                return "Yahoo sign-in was cancelled."
            case .missingRefresh:
                return "Not signed in to Yahoo. Use Sign in with Yahoo in Settings."
            case .sessionFailedToStart:
                return "Could not open the Yahoo sign-in window. Quit other auth prompts, then try again."
            case .timedOut:
                return """
                Yahoo sign-in timed out. If Yahoo rejected the redirect, set the app callback to macpopmail://auth. \
                Mail scopes (mail-r / mail-w) require Yahoo approval — otherwise use Password + a Yahoo app password.
                """
            case .missingEmail:
                return "Yahoo did not return an email address. Enter your Yahoo address in Settings, then sign in again."
            }
        }
    }

    private var session: ASWebAuthenticationSession?
    private var authContinuation: CheckedContinuation<URL, Error>?
    private var pendingCancelError: OAuthError = .cancelled

    @MainActor
    func cancelSignIn(reason: OAuthError = .cancelled) {
        pendingCancelError = reason
        let pending = authContinuation
        authContinuation = nil
        let active = session
        session = nil
        active?.cancel()
        pending?.resume(throwing: reason)
    }

    @MainActor
    func signIn(
        clientId: String,
        clientSecret: String?,
        accountID: UUID,
        preferredEmail: String = "",
        timeoutSeconds: TimeInterval = 180
    ) async throws -> (email: String, displayName: String) {
        try await withThrowingTaskGroup(of: (email: String, displayName: String).self) { group in
            group.addTask { @MainActor in
                try await self.performSignIn(
                    clientId: clientId,
                    clientSecret: clientSecret,
                    accountID: accountID,
                    preferredEmail: preferredEmail
                )
            }
            group.addTask { @MainActor in
                try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                self.cancelSignIn(reason: .timedOut)
                throw OAuthError.timedOut
            }
            do {
                let result = try await group.next()!
                group.cancelAll()
                return result
            } catch {
                group.cancelAll()
                throw error
            }
        }
    }

    @MainActor
    private func performSignIn(
        clientId: String,
        clientSecret: String?,
        accountID: UUID,
        preferredEmail: String
    ) async throws -> (email: String, displayName: String) {
        let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { throw OAuthError.missingClientId }

        let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let secret, !secret.isEmpty {
            try KeychainStore.saveYahooClientSecret(secret, accountID: accountID)
        }

        let verifier = Self.makeCodeVerifier()
        let challenge = Self.makeCodeChallenge(verifier)
        let state = UUID().uuidString

        var components = URLComponents(string: Self.authorizeURL)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedId),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "language", value: "en-us")
        ]
        guard let authURL = components.url else { throw OAuthError.badRedirect }

        cancelSignIn()

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            self.authContinuation = continuation

            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: "macpopmail"
            ) { [weak self] url, error in
                Task { @MainActor in
                    guard let self, let pending = self.authContinuation else { return }
                    self.authContinuation = nil
                    self.session = nil

                    if let error {
                        let ns = error as NSError
                        if ns.domain == ASWebAuthenticationSessionErrorDomain,
                           ns.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                            pending.resume(throwing: self.pendingCancelError)
                            self.pendingCancelError = .cancelled
                        } else {
                            pending.resume(throwing: error)
                        }
                        return
                    }
                    guard let url else {
                        pending.resume(throwing: OAuthError.badRedirect)
                        return
                    }
                    pending.resume(returning: url)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session

            if !session.start() {
                self.authContinuation = nil
                self.session = nil
                continuation.resume(throwing: OAuthError.sessionFailedToStart)
            }
        }

        let code = try Self.code(from: callbackURL, expectedState: state)
        try await exchangeCode(
            code: code,
            verifier: verifier,
            clientId: trimmedId,
            clientSecret: try KeychainStore.loadYahooClientSecret(accountID: accountID),
            accountID: accountID
        )

        let token = try await validAccessToken(clientId: trimmedId, accountID: accountID)
        if let profile = try? await fetchProfile(accessToken: token) {
            return profile
        }

        let fallback = preferredEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fallback.isEmpty else { throw OAuthError.missingEmail }
        return (email: fallback, displayName: "")
    }

    func signOut(accountID: UUID) throws {
        try KeychainStore.deleteYahooTokens(accountID: accountID)
    }

    @MainActor
    func validAccessToken(clientId: String, accountID: UUID) async throws -> String {
        let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { throw OAuthError.missingClientId }

        let existingAccess = try KeychainStore.loadYahooAccessToken(accountID: accountID)
        let existingExpiry = try KeychainStore.loadYahooExpiry(accountID: accountID)
        if let access = existingAccess,
           let expiry = existingExpiry,
           expiry > Date().addingTimeInterval(60) {
            return access
        }

        guard let refresh = try KeychainStore.loadYahooRefreshToken(accountID: accountID), !refresh.isEmpty else {
            throw OAuthError.missingRefresh
        }

        try await refreshTokens(
            refreshToken: refresh,
            clientId: trimmedId,
            clientSecret: try KeychainStore.loadYahooClientSecret(accountID: accountID),
            accountID: accountID
        )
        guard let access = try KeychainStore.loadYahooAccessToken(accountID: accountID) else {
            throw OAuthError.missingRefresh
        }
        return access
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let key = NSApplication.shared.keyWindow {
            return key
        }
        if let visible = NSApplication.shared.windows.first(where: { $0.isVisible }) {
            return visible
        }
        return NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    }

    // MARK: - Profile

    private func fetchProfile(accessToken: String) async throws -> (email: String, displayName: String) {
        var request = URLRequest(url: URL(string: Self.userInfoURL)!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OAuthError.missingEmail
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OAuthError.missingEmail
        }
        let email = (json["email"] as? String)
            ?? (json["email_address"] as? String)
            ?? ""
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OAuthError.missingEmail }
        let name = (json["name"] as? String)
            ?? (json["nickname"] as? String)
            ?? ""
        return (email: trimmed, displayName: name)
    }

    // MARK: - Token HTTP

    private func exchangeCode(
        code: String,
        verifier: String,
        clientId: String,
        clientSecret: String?,
        accountID: UUID
    ) async throws {
        var body = [
            "client_id": clientId,
            "redirect_uri": Self.redirectURI,
            "code": code,
            "grant_type": "authorization_code",
            "code_verifier": verifier
        ]
        if let clientSecret, !clientSecret.isEmpty {
            body["client_secret"] = clientSecret
        }
        try await storeTokens(body: body, clientId: clientId, clientSecret: clientSecret, accountID: accountID)
    }

    private func refreshTokens(
        refreshToken: String,
        clientId: String,
        clientSecret: String?,
        accountID: UUID
    ) async throws {
        var body = [
            "client_id": clientId,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token",
            "redirect_uri": Self.redirectURI
        ]
        if let clientSecret, !clientSecret.isEmpty {
            body["client_secret"] = clientSecret
        }
        try await storeTokens(body: body, clientId: clientId, clientSecret: clientSecret, accountID: accountID)
    }

    private func storeTokens(
        body: [String: String],
        clientId: String,
        clientSecret: String?,
        accountID: UUID
    ) async throws {
        var request = URLRequest(url: URL(string: Self.tokenURL)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if let clientSecret, !clientSecret.isEmpty {
            let basic = Data("\(clientId):\(clientSecret)".utf8).base64EncodedString()
            request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = Self.formURLEncoded(body).data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OAuthError.token("No HTTP response")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OAuthError.token("Invalid JSON")
        }
        if http.statusCode >= 400 {
            let description = (json["error_description"] as? String)
                ?? (json["error"] as? String)
                ?? String(data: data, encoding: .utf8)
                ?? "HTTP \(http.statusCode)"
            throw OAuthError.token(Self.friendlyTokenError(description))
        }
        guard let access = json["access_token"] as? String else {
            throw OAuthError.token("Missing access_token")
        }
        let previousRefresh = try KeychainStore.loadYahooRefreshToken(accountID: accountID)
        let refresh = (json["refresh_token"] as? String) ?? previousRefresh ?? ""
        let expiresIn = (json["expires_in"] as? Double) ?? (json["expires_in"] as? Int).map(Double.init) ?? 3600
        let expiry = Date().addingTimeInterval(expiresIn)
        try KeychainStore.saveYahooTokens(
            access: access,
            refresh: refresh,
            expiresAt: expiry,
            accountID: accountID
        )
    }

    private static func code(from url: URL, expectedState: String) throws -> String {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw OAuthError.badRedirect
        }
        if let err = items.first(where: { $0.name == "error" })?.value {
            let detail = items.first(where: { $0.name == "error_description" })?.value ?? err
            throw OAuthError.token(detail.replacingOccurrences(of: "+", with: " "))
        }
        let state = items.first(where: { $0.name == "state" })?.value
        guard state == expectedState else { throw OAuthError.badRedirect }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            throw OAuthError.badRedirect
        }
        return code
    }

    private static func makeCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    private static func makeCodeChallenge(_ verifier: String) -> String {
        let hash = SHA256.hash(data: Data(verifier.utf8))
        return Data(hash).base64URLEncodedString()
    }

    private static func formURLEncoded(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
    }

    private static func friendlyTokenError(_ raw: String) -> String {
        let text = raw.replacingOccurrences(of: "+", with: " ")
        if text.localizedCaseInsensitiveContains("invalid_scope")
            || text.localizedCaseInsensitiveContains("mail-r")
            || text.localizedCaseInsensitiveContains("mail-w") {
            return """
            \(text) — Yahoo mail scopes are not approved on this app. Request mail-r/mail-w in Yahoo Developer / Sender Hub, \
            or use Sign-in method → Password with a Yahoo app password instead.
            """
        }
        if text.localizedCaseInsensitiveContains("redirect") {
            return """
            \(text) — Set the Yahoo app redirect / callback URI to exactly: macpopmail://auth
            """
        }
        return text
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
