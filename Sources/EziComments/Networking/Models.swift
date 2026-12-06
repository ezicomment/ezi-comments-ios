import Foundation

// Wire DTOs of the mobile contract. Field names and nullability match the server's schemas;
// the shared contract fixtures decode into these types and encode back to the same JSON.
// Times stay ISO 8601 strings, exactly as sent.

/// A key the server always sends, possibly as `null`. Encodes `null` instead of omitting it,
/// and a missing key fails decoding, so a dropped field is caught rather than read as nil.
@propertyWrapper
struct Nullable<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    var wrappedValue: Value?

    init(wrappedValue: Value?) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? nil : try container.decode(Value.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue {
            try container.encode(wrappedValue)
        } else {
            try container.encodeNil()
        }
    }
}

/// A key a newer server always sends, possibly as `null`, and an older server omits: a missing
/// key reads as nil, and it always encodes (as `null` when empty) so the round trip is exact.
@propertyWrapper
struct NullIfMissing<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    var wrappedValue: Value?

    init(wrappedValue: Value?) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        wrappedValue = try Nullable<Value>(from: decoder).wrappedValue
    }

    func encode(to encoder: Encoder) throws {
        try Nullable(wrappedValue: wrappedValue).encode(to: encoder)
    }
}

/// A flag a newer server always sends and an older server omits: a missing key reads as false.
@propertyWrapper
struct FalseIfMissing: Codable, Sendable, Equatable {
    var wrappedValue: Bool

    init(wrappedValue: Bool) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Bool.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    func decode<Value>(_ type: NullIfMissing<Value>.Type, forKey key: Key) throws -> NullIfMissing<Value> {
        try decodeIfPresent(type, forKey: key) ?? NullIfMissing(wrappedValue: nil)
    }

    func decode(_ type: FalseIfMissing.Type, forKey key: Key) throws -> FalseIfMissing {
        try decodeIfPresent(type, forKey: key) ?? FalseIfMissing(wrappedValue: false)
    }
}

/// A string enumeration that keeps values a newer server may add, so one new value never
/// makes a whole response unreadable.
protocol OpenEnum: RawRepresentable, Codable, Hashable, Sendable where RawValue == String {
    init(rawValue: String)
}

/// Removes control characters and surrounding whitespace, which the server refuses in every
/// free-text device field.
func cleanDeviceText(_ value: String) -> String {
    let scalars = value.unicodeScalars.filter { $0.properties.generalCategory != .control }
    return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
}

// MARK: - Shared values

struct AppPlatform: OpenEnum {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let ios = AppPlatform(rawValue: "ios")
    static let android = AppPlatform(rawValue: "android")
}

struct AppFramework: OpenEnum {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let native = AppFramework(rawValue: "native")
    static let reactNative = AppFramework(rawValue: "react-native")
    static let flutter = AppFramework(rawValue: "flutter")
}

struct ThreadStatus: OpenEnum {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let open = ThreadStatus(rawValue: "open")
    static let resolved = ThreadStatus(rawValue: "resolved")
}

struct ThreadLifecycle: OpenEnum {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let open = ThreadLifecycle(rawValue: "open")
    static let approved = ThreadLifecycle(rawValue: "approved")
    static let inProgress = ThreadLifecycle(rawValue: "in_progress")
    static let fixed = ThreadLifecycle(rawValue: "fixed")
    static let resolved = ThreadLifecycle(rawValue: "resolved")
}

struct ViewHintKind: OpenEnum {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let accessibilityIdentifier = ViewHintKind(rawValue: "accessibilityIdentifier")
}

struct AttachmentKind: OpenEnum {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    static let upload = AttachmentKind(rawValue: "upload")
    static let screenshot = AttachmentKind(rawValue: "screenshot")
}

struct Author: Codable, Equatable, Sendable {
    let id: String
    let displayName: String
    /// True for a deleted account; `displayName` is then "Deleted user".
    @FalseIfMissing var deleted: Bool = false
    /// True when the person left, was removed from or was banned from the workspace.
    @FalseIfMissing var formerMember: Bool = false
}

// MARK: - Authentication (library-owned endpoints)

struct AuthSendCodeBody: Codable, Equatable, Sendable {
    let email: String
    var type = "sign-in"
}

struct AuthSignInBody: Codable, Equatable, Sendable {
    let email: String
    let otp: String
}

struct AuthUser: Codable, Equatable, Sendable {
    let id: String
    let email: String
    let emailVerified: Bool
    let name: String
    @Nullable var image: String?
    let createdAt: String
    let updatedAt: String
}

struct AuthSignInResponse: Codable, Equatable, Sendable {
    let token: String
    let user: AuthUser
}

struct AuthSignOutResponse: Codable, Equatable, Sendable {
    let success: Bool
}

/// The answer of `GET /api/auth/sign-in-methods`. Names this SDK does not know are kept as
/// sent and ignored, so a method a newer server adds never breaks sign-in.
struct SignInMethods: Codable, Equatable, Sendable {
    static let emailCode = "email-code"
    static let google = "google"
    /// What an older server (404) or an unreadable answer means: the emailed code only.
    static let emailOnly = SignInMethods(methods: [emailCode])

    let methods: [String]

    var offersGoogle: Bool { methods.contains(Self.google) }
}

/// The body of `POST /api/auth/project-sign-in/exchange`.
struct ProjectSignInExchangeBody: Codable, Equatable, Sendable {
    let state: String
    let code: String
    let codeVerifier: String
}

// MARK: - Session

struct WidgetSession: Codable, Equatable, Sendable {
    struct Project: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let screenshotCapture: Bool
        /// The web widget's technical-details setting; mirrored for the contract, unused on
        /// mobile. Servers from before the setting omit it, so it reads as false like the core
        /// schema.
        var debugCapture = false

        init(id: String, name: String, screenshotCapture: Bool, debugCapture: Bool = false) {
            self.id = id
            self.name = name
            self.screenshotCapture = screenshotCapture
            self.debugCapture = debugCapture
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            screenshotCapture = try container.decode(Bool.self, forKey: .screenshotCapture)
            debugCapture = try container.decodeIfPresent(Bool.self, forKey: .debugCapture) ?? false
        }
    }

    struct Access: OpenEnum {
        let rawValue: String
        init(rawValue: String) { self.rawValue = rawValue }
        static let allowed = Access(rawValue: "allowed")
        static let refused = Access(rawValue: "refused")
    }

    let project: Project
    @Nullable var user: Author?
    let access: Access
}

// MARK: - Screen anchors

struct ScreenTarget: Codable, Equatable, Sendable {
    var kind = "screen"
    let platform: AppPlatform
    let framework: AppFramework
    let appId: String
    let screenId: String
    let appVersion: String
    let build: String

    init(
        platform: AppPlatform = .ios,
        framework: AppFramework = .native,
        appId: String,
        screenId: String,
        appVersion: String,
        build: String
    ) {
        self.platform = platform
        self.framework = framework
        self.appId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.screenId = cleanDeviceText(screenId)
        self.appVersion = cleanDeviceText(appVersion)
        self.build = cleanDeviceText(build)
    }
}

struct ScreenPoint: Codable, Equatable, Sendable {
    let fx: Double
    let fy: Double
}

struct RegionRect: Codable, Equatable, Sendable {
    let fx: Double
    let fy: Double
    let fw: Double
    let fh: Double
}

struct ViewHint: Codable, Equatable, Sendable {
    let kind: ViewHintKind
    let value: String

    init(kind: ViewHintKind, value: String) {
        self.kind = kind
        self.value = cleanDeviceText(value)
    }
}

struct DeviceContext: Codable, Equatable, Sendable {
    let viewportW: Int
    let viewportH: Int
    let scale: Double
    let osVersion: String
    let deviceModel: String

    init(viewportW: Int, viewportH: Int, scale: Double, osVersion: String, deviceModel: String) {
        self.viewportW = viewportW
        self.viewportH = viewportH
        self.scale = scale
        self.osVersion = cleanDeviceText(osVersion)
        self.deviceModel = cleanDeviceText(deviceModel)
    }
}

struct ScreenAnchor: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = ScreenAnchor.currentSchemaVersion
    let point: ScreenPoint
    var region: RegionRect?
    var viewHint: ViewHint?
    let device: DeviceContext
}

struct Provenance: Codable, Equatable, Sendable {
    var commitSha: String?
    var branch: String?
    var deploymentId: String?
}

// MARK: - Requests

struct NewComment: Codable, Equatable, Sendable {
    let text: String
    var attachmentIds: [String]?
}

typealias AddCommentBody = NewComment

struct CreateScreenThreadBody: Codable, Equatable, Sendable {
    let target: ScreenTarget
    let screenAnchor: ScreenAnchor
    let comment: NewComment
    var provenance: Provenance?
    /// Generated once per draft and kept across retries, so a replay returns the first thread.
    let clientRequestId: String

    init(
        target: ScreenTarget,
        screenAnchor: ScreenAnchor,
        comment: NewComment,
        provenance: Provenance? = nil,
        clientRequestId: String = UUID().uuidString.lowercased()
    ) {
        self.target = target
        self.screenAnchor = screenAnchor
        self.comment = comment
        self.provenance = provenance
        self.clientRequestId = clientRequestId
    }
}

/// The threads of one screen. Encodes as the query string's name-value pairs (all strings).
struct ListScreenThreadsQuery: Codable, Equatable, Sendable {
    let platform: AppPlatform
    let appId: String
    let screenId: String
    var status: ThreadStatus?
    var lifecycle: ThreadLifecycle?
    var cursor: String?
    var limit: Int?

    init(
        platform: AppPlatform = .ios,
        appId: String,
        screenId: String,
        status: ThreadStatus? = nil,
        lifecycle: ThreadLifecycle? = nil,
        cursor: String? = nil,
        limit: Int? = nil
    ) {
        self.platform = platform
        self.appId = appId
        self.screenId = cleanDeviceText(screenId)
        self.status = status
        self.lifecycle = lifecycle
        self.cursor = cursor
        self.limit = limit
    }

    private enum CodingKeys: String, CodingKey {
        case platform, appId, screenId, status, lifecycle, cursor, limit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        platform = try container.decode(AppPlatform.self, forKey: .platform)
        appId = try container.decode(String.self, forKey: .appId)
        screenId = try container.decode(String.self, forKey: .screenId)
        status = try container.decodeIfPresent(ThreadStatus.self, forKey: .status)
        lifecycle = try container.decodeIfPresent(ThreadLifecycle.self, forKey: .lifecycle)
        cursor = try container.decodeIfPresent(String.self, forKey: .cursor)
        if let rawLimit = try container.decodeIfPresent(String.self, forKey: .limit) {
            guard let value = Int(rawLimit) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .limit, in: container, debugDescription: "limit is not an integer"
                )
            }
            limit = value
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        for (name, value) in pairs {
            guard let key = CodingKeys(rawValue: name) else { continue }
            try container.encode(value, forKey: key)
        }
    }

    /// The query's name-value pairs in a stable order.
    var pairs: [(String, String)] {
        var result: [(String, String)] = [
            ("platform", platform.rawValue), ("appId", appId), ("screenId", screenId),
        ]
        if let status { result.append(("status", status.rawValue)) }
        if let lifecycle { result.append(("lifecycle", lifecycle.rawValue)) }
        if let cursor { result.append(("cursor", cursor)) }
        if let limit { result.append(("limit", String(limit))) }
        return result
    }

    var queryItems: [URLQueryItem] {
        pairs.map { URLQueryItem(name: $0.0, value: $0.1) }
    }
}

/// The multipart form of a screenshot upload, described as the contract fixture names it.
struct UploadForm: Codable, Equatable, Sendable {
    struct File: Codable, Equatable, Sendable {
        let fileName: String
        let contentType: String
    }

    let file: File
    var kind = AttachmentKind.screenshot
    let threadId: String
}

// MARK: - Responses

struct CommentAttachment: Codable, Equatable, Sendable {
    let id: String
    let kind: AttachmentKind
    let url: String
    let name: String
    let contentType: String
    let size: Int
    let width: Int?
    let height: Int?
}

struct ThreadComment: Codable, Equatable, Sendable {
    struct Agent: Codable, Equatable, Sendable {
        let label: String
    }

    let id: String
    let author: Author
    let text: String
    let attachments: [CommentAttachment]
    @Nullable var agent: Agent?
    let createdAt: String
    /// Set when an admin hid the comment; reviewers then receive "Hidden by an admin" as the text.
    @NullIfMissing var hidden: Marker? = nil
    /// Set for a line the service wrote; `kind` stays open to kinds a newer server adds.
    @NullIfMissing var system: SystemLine? = nil
    /// Sent on member views only, so always null for reviewers. Kept for the exact round trip.
    @NullIfMissing var aiIncluded: Marker? = nil
}

extension ThreadComment {
    struct Marker: Codable, Equatable, Sendable {
        let at: String
    }

    struct SystemLine: Codable, Equatable, Sendable {
        let kind: String
    }
}

struct ExternalLink: Codable, Equatable, Sendable {
    let provider: String
    let externalId: String
    let key: String?
    let label: String
    let url: String
    let createdAt: String
    let createdBy: Author?
}

struct ThreadApproval: Codable, Equatable, Sendable {
    @Nullable var by: Author?
    let at: String
}

struct ThreadClaim: Codable, Equatable, Sendable {
    @Nullable var by: Author?
    @Nullable var via: String?
    let claimedAt: String
    let expiresAt: String
}

struct ThreadFix: Codable, Equatable, Sendable {
    let url: String
    let summary: String
    @Nullable var by: Author?
    @Nullable var via: String?
    let at: String
}

struct ThreadViewer: Codable, Equatable, Sendable {
    let canDelete: Bool
    let canApprove: Bool
}

struct ScreenThreadView: Codable, Equatable, Sendable {
    let id: String
    let pageKey: String
    let target: ScreenTarget
    let screenAnchor: ScreenAnchor
    let status: ThreadStatus
    let lifecycle: ThreadLifecycle
    let commentCount: Int
    let createdBy: Author
    let createdAt: String
    let updatedAt: String
    let lastActivityAt: String
    let externalLinks: [ExternalLink]
    let comments: [ThreadComment]
    @Nullable var resolvedBy: Author?
    @Nullable var resolvedAt: String?
    @Nullable var approval: ThreadApproval?
    @Nullable var claim: ThreadClaim?
    @Nullable var fix: ThreadFix?
    let provenance: Provenance?
    let viewer: ThreadViewer
}

struct ScreenThreadListItem: Codable, Equatable, Sendable {
    struct RootComment: Codable, Equatable, Sendable {
        let text: String
        let createdAt: String
    }

    let id: String
    let pageKey: String
    let target: ScreenTarget
    let screenAnchor: ScreenAnchor
    let status: ThreadStatus
    let lifecycle: ThreadLifecycle
    let commentCount: Int
    let createdBy: Author
    let createdAt: String
    let updatedAt: String
    let lastActivityAt: String
    let externalLinks: [ExternalLink]
    @Nullable var rootComment: RootComment?
    @Nullable var fixUrl: String?
    @Nullable var claimedVia: String?
}

struct ScreenThreadListResponse: Codable, Equatable, Sendable {
    let threads: [ScreenThreadListItem]
    @Nullable var nextCursor: String?
}

/// The body of every API error response.
struct ApiErrorBody: Codable, Equatable, Sendable {
    struct Detail: Codable, Equatable, Sendable {
        let code: String
        let message: String
        let fields: [EziFieldError]?
        let reason: String?
    }

    let error: Detail
}
