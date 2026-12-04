import Foundation

/// Sends one HTTP request. The seam lets tests answer without a network.
protocol HTTPTransport: Sendable {
    /// - Throws: `URLError` (or another transport error) when no response arrived.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `URLSession` transport, kept apart from the host app: an ephemeral session (no shared
/// cache or credentials) with cookies turned off entirely, so the sign-in `Set-Cookie` is
/// never stored or replayed. The SDK authenticates with the bearer token alone, and
/// `URLSession` never adds an `Origin` header.
struct URLSessionTransport: HTTPTransport {
    let session: URLSession

    init(session: URLSession = URLSession(configuration: URLSessionTransport.makeConfiguration())) {
        self.session = session
    }

    static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        configuration.waitsForConnectivity = false
        return configuration
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}
