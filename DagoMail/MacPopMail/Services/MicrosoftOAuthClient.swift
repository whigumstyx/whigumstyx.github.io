import AppKit
import AuthenticationServices
import CryptoKit
import Foundation

/// Microsoft identity platform OAuth (public client + PKCE) for Graph mail.
final class MicrosoftOAuthClient: NSObject, ASWebAuthenticationPresentationContextProviding {
    @MainActor static let shared = MicrosoftOAuthClient()

    static let redirectURI = "macpopmail://auth"
    static let scopes = [
        "openid",
        "profile",
        "email",
        "offline_access",
        "User.Read",
        "Mail.Read",
        "Mail.Send"
    ].joined(separator: " ")

    enum OAuthError: LocalizedError {
        case missingClientId
        case badRedirect
        case token(String)
        case cancelled
        case missingRefresh
        case sessionFailedToStart
        case timedOut

        var errorDescription: String? {
            switch self {
            case .missingClientId:
                return "Enter your Azure Application (client) ID in Settings first."
            case .badRedirect:
                return """
                Microsoft sign-in did not return an authorization code. In Azure → App registration → Authentication, add a Mobile and desktop redirect URI exactly: macpopmail://auth (not a Web redirect). Also set Allow public client flows = Yes.
                """
            case .token(let message):
                return "Microsoft token error: \(message)"
            case .cancelled:
                return "Microsoft sign-in was cancelled."
            case .missingRefresh:
                return "Not signed in to Microsoft. Use Sign in with Microsoft in Settings."
            case .sessionFailedToStart:
                return "Could not open the Microsoft sign-in window. Quit other auth prompts, then try again."
            case .timedOut:
                return """
                Sign-in timed out. A browser/login window should have opened. If Microsoft showed an error, fix Azure redirect URI to exactly macpopmail://auth under Mobile and desktop applications, then try again.
                """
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
        // Callback may no-op because authContinuation is already nil; resume here.
        pending?.resume(throwing: reason)
    }

    /// Sign-in with a hard timeout so Settings never spins indefinitely.
    @MainActor
    func signIn(
        clientId: String,
        tenant: String,
        accountID: UUID,
        timeoutSeconds: TimeInterval = 180
    ) async throws -> (email: String, displayName: String) {
        try await withThrowingTaskGroup(of: (email: String, displayName: String).self) { group in
            group.addTask { @MainActor in
                try await self.performSignIn(clientId: clientId, tenant: tenant, accountID: accountID)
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
        tenant: String,
        accountID: UUID
    ) async throws -> (email: String, displayName: String) {
        let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { throw OAuthError.missingClientId }

        let tenantPath = tenant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "common"
            : tenant.trimmingCharacters(in: .whitespacesAndNewlines)

        let verifier = Self.makeCodeVerifier()
        let challenge = Self.makeCodeChallenge(verifier)
        let state = UUID().uuidString

        var components = URLComponents(string: "https://login.microsoftonline.com/\(tenantPath)/oauth2/v2.0/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedId),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "select_account")
        ]

        guard let authURL = components.url else { throw OAuthError.badRedirect }

        // Cancel any previous attempt so the spinner cannot hang forever.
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
            tenant: tenantPath,
            accountID: accountID
        )

        let profile = try await GraphMailClient.fetchProfile(
            accessToken: try await validAccessToken(
                clientId: trimmedId,
                tenant: tenantPath,
                accountID: accountID
            )
        )
        return profile
    }

    func signOut(accountID: UUID) throws {
        try KeychainStore.deleteMicrosoftTokens(accountID: accountID)
    }

    @MainActor
    func validAccessToken(clientId: String, tenant: String, accountID: UUID) async throws -> String {
        let trimmedId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { throw OAuthError.missingClientId }

        let existingAccess = try KeychainStore.loadMicrosoftAccessToken(accountID: accountID)
        let existingExpiry = try KeychainStore.loadMicrosoftExpiry(accountID: accountID)
        if let access = existingAccess,
           let expiry = existingExpiry,
           expiry > Date().addingTimeInterval(60) {
            return access
        }

        guard let refresh = try KeychainStore.loadMicrosoftRefreshToken(accountID: accountID), !refresh.isEmpty else {
            throw OAuthError.missingRefresh
        }

        let tenantPath = tenant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "common"
            : tenant.trimmingCharacters(in: .whitespacesAndNewlines)

        try await refreshTokens(
            refreshToken: refresh,
            clientId: trimmedId,
            tenant: tenantPath,
            accountID: accountID
        )
        guard let access = try KeychainStore.loadMicrosoftAccessToken(accountID: accountID) else {
            throw OAuthError.missingRefresh
        }
        return access
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        if let key = NSApplication.shared.keyWindow {
            return key
        }
        if let visible = NSApplication.shared.windows.first(where: { $0.isVisible }) {
            return visible
        }
        return NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    }

    // MARK: - Token HTTP

    private func exchangeCode(
        code: String,
        verifier: String,
        clientId: String,
        tenant: String,
        accountID: UUID
    ) async throws {
        var request = URLRequest(url: URL(string: "https://login.microsoftonline.com/\(tenant)/oauth2/v2.0/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "client_id": clientId,
            "scope": Self.scopes,
            "code": code,
            "redirect_uri": Self.redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": verifier
        ]
        request.httpBody = Self.formURLEncoded(body).data(using: .utf8)
        try await storeTokens(from: request, accountID: accountID)
    }

    private func refreshTokens(
        refreshToken: String,
        clientId: String,
        tenant: String,
        accountID: UUID
    ) async throws {
        var request = URLRequest(url: URL(string: "https://login.microsoftonline.com/\(tenant)/oauth2/v2.0/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "client_id": clientId,
            "scope": Self.scopes,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token"
        ]
        request.httpBody = Self.formURLEncoded(body).data(using: .utf8)
        try await storeTokens(from: request, accountID: accountID)
    }

    private func storeTokens(from request: URLRequest, accountID: UUID) async throws {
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
        let previousRefresh = try KeychainStore.loadMicrosoftRefreshToken(accountID: accountID)
        let refresh = (json["refresh_token"] as? String) ?? previousRefresh ?? ""
        let expiresIn = (json["expires_in"] as? Double) ?? (json["expires_in"] as? Int).map(Double.init) ?? 3600
        let expiry = Date().addingTimeInterval(expiresIn)
        try KeychainStore.saveMicrosoftTokens(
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
        if text.contains("AADSTS50194") || text.localizedCaseInsensitiveContains("not configured as a multi-tenant") {
            return """
            Azure app is single-tenant, so Tenant cannot be "common". Fix one of these: (1) Azure → App registration → Authentication → Supported account types → "Accounts in any organizational directory and personal Microsoft accounts", Save; or (2) put your Directory (tenant) ID in the Tenant field instead of common (Azure → Microsoft Entra ID → Overview).
            """
        }
        if text.contains("AADSTS50011") || text.localizedCaseInsensitiveContains("reply url") {
            return """
            Redirect URI mismatch. In Azure → Authentication → Mobile and desktop applications, add exactly: macpopmail://auth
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
