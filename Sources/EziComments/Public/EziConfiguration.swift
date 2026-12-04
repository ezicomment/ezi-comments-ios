import CoreGraphics
import Foundation

/// Why an ``EziConfiguration`` was refused. The message names the problem, never a secret.
public struct EziConfigurationError: Error, Equatable, Sendable, LocalizedError {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// How the host app starts ezi-comments. Built once, usually under `#if DEBUG`.
///
/// Equality compares the values only; the `shouldCapture` and `redactedRects` closures are
/// not comparable and are ignored by `==`.
public struct EziConfiguration: Equatable, Sendable {
    /// Hosts that may use cleartext `http://`, the same rule as the web widget.
    static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    /// The project's public key (`pk_` plus 16 to 64 letters, digits, `_` or `-`).
    public let projectKey: String
    /// The ezi-comments origin, without a path, query or trailing slash.
    public let endpoint: URL
    /// When false the SDK creates no window and sends no request.
    public let enabled: Bool
    /// Shows the floating launcher button. Off by default.
    public let launcher: Bool
    /// Opens the review UI on a shake. Off by default.
    public let shakeToOpen: Bool
    /// Asked with the resolved screen id before every capture; `false` opens the review UI
    /// without a screenshot. Nil captures every screen.
    public let shouldCapture: (@MainActor @Sendable (String) -> Bool)?
    /// Extra rects to mask in the screenshot, in the host window's coordinate space (points).
    /// Views marked with `.eziRedacted()` or ``EziComments/redact(_:)`` are masked as well.
    public let redactedRects: (@MainActor @Sendable () -> [CGRect])?

    /// - Throws: ``EziConfigurationError`` when the key or the endpoint is not allowed.
    public init(
        projectKey: String,
        endpoint: String,
        enabled: Bool = true,
        launcher: Bool = false,
        shakeToOpen: Bool = false,
        shouldCapture: (@MainActor @Sendable (String) -> Bool)? = nil,
        redactedRects: (@MainActor @Sendable () -> [CGRect])? = nil
    ) throws {
        let key = projectKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidProjectKey(key) else {
            throw EziConfigurationError("The project key must start with pk_ followed by 16 to 64 letters, digits, _ or -.")
        }
        self.projectKey = key
        self.endpoint = try Self.validatedEndpoint(endpoint)
        self.enabled = enabled
        self.launcher = launcher
        self.shakeToOpen = shakeToOpen
        self.shouldCapture = shouldCapture
        self.redactedRects = redactedRects
    }

    public static func == (lhs: EziConfiguration, rhs: EziConfiguration) -> Bool {
        lhs.projectKey == rhs.projectKey && lhs.endpoint == rhs.endpoint && lhs.enabled == rhs.enabled
            && lhs.launcher == rhs.launcher && lhs.shakeToOpen == rhs.shakeToOpen
    }

    static func isValidProjectKey(_ key: String) -> Bool {
        guard key.hasPrefix("pk_") else { return false }
        let rest = key.dropFirst(3)
        guard (16...64).contains(rest.count) else { return false }
        return rest.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
        }
    }

    /// Debug builds also accept `http` to a private-network host, so the example app on a real
    /// device can reach the developer's machine over Wi-Fi. Release builds never do.
    #if DEBUG
    static let allowsPrivateNetworkHTTP = true
    #else
    static let allowsPrivateNetworkHTTP = false
    #endif

    /// Whether `host` is a private-network address (RFC 1918 IPv4) or a `.local` mDNS name.
    static func isPrivateNetworkHost(_ host: String) -> Bool {
        if host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).compactMap { UInt8($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return false }
        switch (parts[0], parts[1]) {
        case (10, _), (192, 168): return true
        case (172, 16...31): return true
        default: return false
        }
    }

    /// An `https` origin, or `http` on a loopback host (and, in debug builds, on a private-network
    /// host); no credentials, path, query or fragment.
    static func validatedEndpoint(_ raw: String, allowsPrivateNetwork: Bool = allowsPrivateNetworkHTTP) throws -> URL {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let refusal = EziConfigurationError(
            "The endpoint must be an https origin (or http on localhost, 127.0.0.1 or [::1]; debug builds also allow private-network hosts) without a path or query."
        )
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty
        else { throw refusal }
        let mayUseHTTP = loopbackHosts.contains(host) || (allowsPrivateNetwork && isPrivateNetworkHost(host))
        guard scheme == "https" || (scheme == "http" && mayUseHTTP) else { throw refusal }
        guard components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/"
        else { throw refusal }

        var origin = components
        origin.scheme = scheme
        origin.path = ""
        guard let url = origin.url else { throw refusal }
        return url
    }
}
