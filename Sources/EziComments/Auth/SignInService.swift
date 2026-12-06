import Foundation
import os

/// Email-code and Google sign-in and proven sign-out over the authentication endpoints, with
/// the project key, no cookies and no `Origin`. The bearer token lives only in the token store.
actor SignInService {
    static let signInMethodsPath = "/sign-in-methods"
    static let googleStartPath = "/project-sign-in/google"
    static let googleExchangePath = "/project-sign-in/exchange"

    private let client: APIClient
    private let webAuthenticator: WebAuthenticating
    private var tokenStore: TokenStore { client.tokenStore }
    /// The server's definitive answer, kept for the process lifetime.
    private var cachedMethods: SignInMethods?

    init(client: APIClient, webAuthenticator: WebAuthenticating = GoogleSignInSession()) {
        self.client = client
        self.webAuthenticator = webAuthenticator
    }

    var isSignedIn: Bool { tokenStore.sessionToken != nil }

    /// Asks the server to email a sign-in code to `email`.
    func sendCode(email: String) async throws {
        let address = try Self.validatedEmail(email)
        let (data, response) = try await client.postAuth(
            "/email-otp/send-verification-otp", json: AuthSendCodeBody(email: address)
        )
        guard (200..<300).contains(response.statusCode) else {
            throw Self.authError(response, data, field: "email")
        }
    }

    /// Signs in with the emailed code, stores the token from `set-auth-token` and loads the
    /// session the token opens.
    ///
    /// - Throws: ``EziError`` (`.validation` with an `otp` field for a refused code), or a
    ///   ``KeychainError`` when the token cannot be stored.
    func signIn(email: String, code: String) async throws -> WidgetSession {
        let address = try Self.validatedEmail(email)
        let otp = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !otp.isEmpty else {
            throw EziError.validation(fields: [EziFieldError(path: "otp", message: "Enter the code from the email")])
        }
        let (data, response) = try await client.postAuth(
            "/sign-in/email-otp", json: AuthSignInBody(email: address, otp: otp)
        )
        guard (200..<300).contains(response.statusCode) else {
            throw Self.authError(response, data, field: "otp")
        }
        guard (try? JSONDecoder().decode(AuthSignInResponse.self, from: data)) != nil,
              let token = response.value(forHTTPHeaderField: Wire.authTokenHeader)?
                  .trimmingCharacters(in: .whitespaces),
              !token.isEmpty
        else { throw EziError.server(status: response.statusCode) }
        try tokenStore.write(token, to: .session)
        return try await client.session()
    }

    /// The sign-in methods to offer. A 404 (an older server), a network failure or an
    /// unreadable answer means the emailed code only. Google is dropped when `appId` cannot
    /// form the redirect scheme, since the browser could never hand the result back.
    func signInMethods(appId: String?) async -> SignInMethods {
        let methods = await loadSignInMethods()
        guard methods.offersGoogle else { return methods }
        guard let appId, (try? MobileSignInRedirect.scheme(for: appId)) != nil else {
            #if DEBUG
            Logger(subsystem: "com.ezicomment.sdk", category: "sign-in").debug(
                "Google sign-in is hidden: the bundle id \(appId ?? "(none)", privacy: .public) forms no URL scheme"
            )
            #endif
            return SignInMethods(methods: methods.methods.filter { $0 != SignInMethods.google })
        }
        return methods
    }

    private func loadSignInMethods() async -> SignInMethods {
        if let cachedMethods { return cachedMethods }
        guard let (data, response) = try? await client.getAuth(Self.signInMethodsPath) else {
            return .emailOnly
        }
        let methods: SignInMethods
        switch response.statusCode {
        case 200..<300: methods = (try? JSONDecoder().decode(SignInMethods.self, from: data)) ?? .emailOnly
        case 404: methods = .emailOnly
        // A failing or limited server may answer differently next time.
        default: return .emailOnly
        }
        cachedMethods = methods
        return methods
    }

    /// Signs in with Google through the system browser: opens the project sign-in for this
    /// app, takes the one-time code from the custom-scheme redirect, exchanges it with the
    /// PKCE verifier, stores the token and loads the session it opens.
    ///
    /// - Throws: ``GoogleSignInError`` (`.cancelled` for a closed browser or a foreign
    ///   callback, `.didNotFinish` for a 400, `.refused` for a 403), ``EziError`` (`.signedOut`
    ///   for a 401, network and rate-limit failures), or a ``KeychainError``.
    func signInWithGoogle(appId: String?) async throws -> WidgetSession {
        guard let appId else { throw GoogleSignInError.unavailable }
        let scheme = try MobileSignInRedirect.scheme(for: appId)
        let request = try GoogleSignInRequest.make()
        let startURL = try await client.authURL(Self.googleStartPath, query: [
            ("key", client.configuration.projectKey),
            ("platform", AppPlatform.ios.rawValue),
            ("appId", appId),
            ("state", request.state),
            ("code_challenge", request.codeChallenge),
            ("code_challenge_method", "S256"),
        ])
        let callback = try await webAuthenticator.authenticate(url: startURL, callbackScheme: scheme)
        let code = try MobileSignInRedirect.code(from: callback, scheme: scheme, state: request.state)

        let (data, response) = try await client.postAuth(
            Self.googleExchangePath,
            json: ProjectSignInExchangeBody(state: request.state, code: code, codeVerifier: request.codeVerifier)
        )
        switch response.statusCode {
        case 200..<300: break
        case 400: throw GoogleSignInError.didNotFinish
        case 401: throw EziError.signedOut
        case 403: throw GoogleSignInError.refused
        default: throw APIClient.error(status: response.statusCode, body: data, headers: response)
        }
        let body = try? JSONDecoder().decode(AuthSignInResponse.self, from: data)
        let header = response.value(forHTTPHeaderField: Wire.authTokenHeader)?.trimmingCharacters(in: .whitespaces)
        guard let token = header.flatMap({ $0.isEmpty ? nil : $0 }) ?? body?.token, !token.isEmpty else {
            throw EziError.server(status: response.statusCode)
        }
        try tokenStore.write(token, to: .session)
        return try await client.session()
    }

    /// Signs out: the token leaves the store at once and is kept as a pending revocation
    /// until the server confirms. When the server cannot be reached the revocation is
    /// retried by ``retryPendingRevocations()`` at the next launch.
    ///
    /// - Throws: ``EziError/signOutFailed`` when the server did not confirm the revocation.
    func signOut() async throws {
        guard let token = tokenStore.sessionToken else { return }
        // Recorded before the request, so a crash mid-request still revokes it later.
        var pending = (try? tokenStore.pendingRevocations()) ?? []
        if !pending.contains(token) { pending.append(token) }
        try? tokenStore.setPendingRevocations(pending)
        try? tokenStore.delete(.session)

        guard await revoke(token) else { throw EziError.signOutFailed }
        forgetPendingRevocation(token)
    }

    /// Retries every sign-out that did not reach the server; call once at configure.
    /// Returns how many revocations are still pending.
    @discardableResult
    func retryPendingRevocations() async -> Int {
        let pending = (try? tokenStore.pendingRevocations()) ?? []
        for token in pending where await revoke(token) {
            forgetPendingRevocation(token)
        }
        return ((try? tokenStore.pendingRevocations()) ?? []).count
    }

    // MARK: Helpers

    /// True when the session is gone: revoked now, or already unusable (signed out,
    /// expired, refused). False when the server was not reached or failed.
    private func revoke(_ token: String) async -> Bool {
        let response: HTTPURLResponse
        do {
            (_, response) = try await client.postAuth("/sign-out", json: [String: String](), bearer: token)
        } catch {
            return false
        }
        switch response.statusCode {
        case 200..<300: return true
        // The library refuses a token it cannot resolve; nothing is left to revoke.
        case 400, 401, 403, 404: return true
        default: return false
        }
    }

    private func forgetPendingRevocation(_ token: String) {
        let pending = (try? tokenStore.pendingRevocations()) ?? []
        try? tokenStore.setPendingRevocations(pending.filter { $0 != token })
    }

    static func validatedEmail(_ email: String) throws -> String {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !address.contains(where: \.isWhitespace)
        else {
            throw EziError.validation(fields: [EziFieldError(path: "email", message: "Enter a valid email address")])
        }
        return address
    }

    /// The library's own errors are not `ApiErrorBody`; a 4xx there means the input
    /// (address or code) was refused.
    private static func authError(_ response: HTTPURLResponse, _ data: Data, field: String) -> EziError {
        let status = response.statusCode
        if (try? JSONDecoder().decode(ApiErrorBody.self, from: data)) != nil || status == 429 || status >= 500 {
            return APIClient.error(status: status, body: data, headers: response)
        }
        guard (400..<500).contains(status) else { return .server(status: status) }
        let message = field == "otp" ? "The code is not valid or has expired" : "The email address was refused"
        return .validation(fields: [EziFieldError(path: field, message: message)])
    }
}
