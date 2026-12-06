import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

/// Why a Google sign-in ended without a session. Network, rate-limit and signed-out answers
/// stay ``EziError``.
enum GoogleSignInError: Error, Equatable, Sendable {
    /// The reviewer closed the browser or declined on Google's page, or the callback did not
    /// belong to this sign-in. The sheet returns quietly.
    case cancelled
    /// The app cannot receive the redirect (no bundle id, or one that forms no URL scheme),
    /// or no window can present the browser.
    case unavailable
    /// The server could not finish the handoff (expired, already used, or an error).
    case didNotFinish
    /// Google answered with an address it has not verified.
    case unverified
    /// The account may not review the project (access policy or a ban).
    case refused
}

/// The one-time values of a Google sign-in: `state` and the PKCE verifier (32 random bytes
/// each, base64url without padding) and the S256 challenge. They live in memory for one flow.
struct GoogleSignInRequest: Equatable, Sendable {
    let state: String
    let codeVerifier: String

    var codeChallenge: String { Self.challenge(for: codeVerifier) }

    /// - Throws: ``GoogleSignInError/unavailable`` when the system has no random bytes.
    static func make() throws -> GoogleSignInRequest {
        GoogleSignInRequest(state: try randomValue(), codeVerifier: try randomValue())
    }

    /// The RFC 7636 S256 challenge: base64url(SHA-256(ASCII verifier)).
    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func randomValue() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw GoogleSignInError.unavailable
        }
        return base64URL(Data(bytes))
    }
}

/// The custom-scheme redirect the server sends the sign-in result to, mirroring
/// `mobileSignInRedirectScheme` in core. The SDK never sends a redirect URI; the server derives
/// the same scheme from the app id.
enum MobileSignInRedirect {
    static let path = "/google-sign-in"
    private static let suffix = ".ezicomments"

    /// The app id in lower case with `_` turned into `-`, plus `.ezicomments`.
    ///
    /// - Throws: ``GoogleSignInError/unavailable`` when the result is not a URL scheme
    ///   (empty, a leading non-letter, or a character outside `a-z`, `0-9`, `.` and `-`).
    static func scheme(for appId: String) throws -> String {
        let mapped = appId.lowercased().replacingOccurrences(of: "_", with: "-")
        guard let first = mapped.unicodeScalars.first, ("a"..."z").contains(first),
              mapped.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "-" })
        else { throw GoogleSignInError.unavailable }
        return mapped + suffix
    }

    /// The one-time code from the callback for the pending `state`.
    ///
    /// - Throws: ``GoogleSignInError/cancelled`` for another sign-in's callback (a different
    ///   `state`, scheme or path) or a cancel on Google's page; `.refused`, `.unverified` or
    ///   `.didNotFinish` for the other failures the server reports.
    static func code(from url: URL, scheme: String, state: String) throws -> String {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.path == path
        else { throw GoogleSignInError.cancelled }
        func value(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value
        }
        guard value("state") == state else { throw GoogleSignInError.cancelled }
        if let code = value("code"), !code.isEmpty { return code }
        switch value("result") {
        case "cancelled": throw GoogleSignInError.cancelled
        case "refused": throw GoogleSignInError.refused
        default:
            switch value("reason") {
            // The library answers `account_not_linked` when an unverified Google address
            // meets an existing account, `email_not_verified` for a new one.
            case "email_not_verified", "account_not_linked": throw GoogleSignInError.unverified
            default: throw GoogleSignInError.didNotFinish
            }
        }
    }
}

/// Opens a URL in the system's web-authentication browser and returns the callback URL.
/// The seam lets tests answer without a browser.
protocol WebAuthenticating: Sendable {
    /// - Throws: ``GoogleSignInError/cancelled`` when the reviewer closed the browser or the
    ///   task was cancelled; ``GoogleSignInError/unavailable`` when it could not open.
    @MainActor
    func authenticate(url: URL, callbackScheme: String) async throws -> URL
}

/// `ASWebAuthenticationSession` over the key window of the reviewer's scene (the review
/// window while it is open). It shares Safari's cookies, so a Google login there is reused,
/// and it intercepts the custom scheme itself: the host app needs no URL type.
struct GoogleSignInSession: WebAuthenticating {
    @MainActor
    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        guard let window = Self.presentingWindow() else { throw GoogleSignInError.unavailable }
        let flow = Flow(anchor: window)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                flow.start(url: url, scheme: callbackScheme, continuation: continuation)
            }
        } onCancel: {
            Task { @MainActor in flow.cancel() }
        }
    }

    @MainActor
    private static func presentingWindow() -> UIWindow? {
        guard let scene = ScreenCapture.activeScene(in: UIApplication.shared.connectedScenes) else { return nil }
        return scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first { !$0.isHidden }
    }

    /// One browser session; resumes its continuation exactly once.
    @MainActor
    private final class Flow: NSObject, ASWebAuthenticationPresentationContextProviding {
        private let anchor: UIWindow
        private var session: ASWebAuthenticationSession?
        private var continuation: CheckedContinuation<URL, Error>?

        init(anchor: UIWindow) {
            self.anchor = anchor
        }

        func start(url: URL, scheme: String, continuation: CheckedContinuation<URL, Error>) {
            self.continuation = continuation
            // Holds the flow strongly until it finishes; `finish` drops the session, which
            // breaks the cycle.
            let completion: ASWebAuthenticationSession.CompletionHandler = { callback, error in
                let outcome = Self.outcome(callback, error)
                Task { @MainActor in self.finish(outcome) }
            }
            let session: ASWebAuthenticationSession
            if #available(iOS 17.4, *) {
                session = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme), completionHandler: completion)
            } else {
                session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme, completionHandler: completion)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            if !session.start() { finish(.failure(.unavailable)) }
        }

        func cancel() {
            session?.cancel()
            finish(.failure(.cancelled))
        }

        nonisolated private static func outcome(_ callback: URL?, _ error: Error?) -> Result<URL, GoogleSignInError> {
            if let callback { return .success(callback) }
            if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                return .failure(.cancelled)
            }
            return .failure(.unavailable)
        }

        private func finish(_ result: Result<URL, GoogleSignInError>) {
            guard let continuation else { return }
            self.continuation = nil
            session = nil
            continuation.resume(with: result.mapError { $0 as Error })
        }

        nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            MainActor.assumeIsolated { anchor }
        }
    }
}
