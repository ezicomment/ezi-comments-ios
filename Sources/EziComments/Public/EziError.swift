import Foundation

/// One invalid input field reported by the server: a dotted path such as `comment.text`.
public struct EziFieldError: Codable, Equatable, Sendable {
    public let path: String
    public let message: String

    public init(path: String, message: String) {
        self.path = path
        self.message = message
    }
}

/// Every failure the SDK reports. Descriptions never contain a token or a sign-in code.
public enum EziError: Error, Equatable, Sendable {
    /// The workspace is read-only until its subscription is renewed.
    case readOnly
    /// This app (platform and app id) is not on the project's allowed apps.
    case appNotAllowed
    /// No valid session: the reviewer must sign in again. The stored token was cleared.
    case signedOut
    /// The reviewer may not use this project.
    case forbidden
    /// The project reached a plan limit.
    case quotaExceeded
    /// Too many requests; `retryAfter` is the server's wait in seconds when it sent one.
    case rateLimited(retryAfter: TimeInterval?)
    /// The request was refused field by field.
    case validation(fields: [EziFieldError])
    /// The image is larger than the server accepts.
    case uploadTooLarge
    /// The image type is not PNG, JPEG, WebP or GIF, or does not match its content.
    case unsupportedImage
    /// The thread does not exist or is not visible to the reviewer.
    case notFound
    /// The server refused the change because of the resource's state.
    case conflict
    /// The session could not be revoked; the token was removed locally and the revocation is
    /// retried at the next launch.
    case signOutFailed
    /// The workspace has not enabled this SDK; `addOn` names it (for example `ios-native`).
    case addOnRequired(addOn: String?)
    /// The server could not be reached.
    case network
    /// The server answered with an unexpected status or body.
    case server(status: Int)

    /// Whether a later identical request may succeed (network trouble or a server fault).
    var isTransient: Bool {
        switch self {
        case .network: return true
        case let .server(status): return status >= 500
        default: return false
        }
    }
}

extension EziError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .readOnly: return "The workspace is read-only until its subscription is renewed."
        case .appNotAllowed: return "This app may not use the project."
        case .signedOut: return "Sign in to continue."
        case .forbidden: return "You do not have access to this project."
        case .quotaExceeded: return "The project has reached its limit."
        case .rateLimited: return "Too many requests, try again later."
        case .validation: return "The request is invalid."
        case .uploadTooLarge: return "The screenshot is too large."
        case .unsupportedImage: return "The screenshot type is not supported."
        case .notFound: return "The thread was not found."
        case .conflict: return "The change conflicts with the thread's current state."
        case .signOutFailed: return "Signing out did not reach the server. It will be retried."
        case .addOnRequired: return "This SDK is not enabled for the workspace."
        case .network: return "The server could not be reached."
        case let .server(status): return "The server answered with an unexpected response (\(status))."
        }
    }
}
