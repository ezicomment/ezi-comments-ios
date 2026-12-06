import Foundation

/// Wire names shared with the server.
enum Wire {
    static let apiBasePath = "/api/v1"
    static let authBasePath = "/api/auth"
    static let projectKeyHeader = "x-ezi-project-key"
    static let authTokenHeader = "set-auth-token"
}

/// The screen thread operations the SDK calls, authenticated with the project key and the
/// stored bearer token. Requests never carry a cookie or an `Origin`. A response meaning
/// "signed out" clears the token it was sent with.
actor APIClient {
    let configuration: EziConfiguration
    let tokenStore: TokenStore
    private let transport: HTTPTransport

    init(
        configuration: EziConfiguration,
        tokenStore: TokenStore,
        transport: HTTPTransport = URLSessionTransport()
    ) {
        self.configuration = configuration
        self.tokenStore = tokenStore
        self.transport = transport
    }

    // MARK: Operations

    func session() async throws -> WidgetSession {
        try await call("GET", "/session")
    }

    func listScreenThreads(_ query: ListScreenThreadsQuery) async throws -> ScreenThreadListResponse {
        try await call("GET", "/screen-threads", query: query.pairs)
    }

    func getScreenThread(id: String) async throws -> ScreenThreadView {
        try await call("GET", "/screen-threads/\(Self.pathSegment(id))")
    }

    /// Sends the draft's `clientRequestId`, so repeating the call after a lost response
    /// returns the thread the first call created.
    func createScreenThread(_ body: CreateScreenThreadBody) async throws -> ScreenThreadView {
        try await call("POST", "/screen-threads", json: body)
    }

    func addComment(threadId: String, _ body: AddCommentBody) async throws -> ThreadComment {
        try await call("POST", "/threads/\(Self.pathSegment(threadId))/comments", json: body)
    }

    /// Uploads a screenshot for a thread the reviewer just created (`kind=screenshot`).
    func uploadScreenshot(_ form: UploadForm, data: Data) async throws -> CommentAttachment {
        let multipart = form.multipart(data: data)
        return try await call(
            "POST", "/uploads", body: multipart.body(), contentType: multipart.contentType
        )
    }

    // MARK: Authentication endpoints (used by the sign-in service)

    /// Posts JSON to an authentication endpoint with the project key and an optional bearer.
    func postAuth<Body: Encodable>(
        _ path: String, json body: Body, bearer: String? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let url = try makeURL(Wire.authBasePath + path)
        let request = try makeRequest(
            url: url, method: "POST", bearer: bearer,
            body: Self.encoder.encode(body), contentType: "application/json"
        )
        return try await send(request)
    }

    /// Reads an authentication endpoint with the project key and no bearer.
    func getAuth(_ path: String) async throws -> (Data, HTTPURLResponse) {
        let url = try makeURL(Wire.authBasePath + path)
        let request = try makeRequest(url: url, method: "GET", bearer: nil, body: nil, contentType: nil)
        return try await send(request)
    }

    /// The absolute URL of an authentication endpoint with `query`, for the system browser.
    func authURL(_ path: String, query: [(String, String)]) throws -> URL {
        try makeURL(Wire.authBasePath + path, query: query)
    }

    // MARK: Plumbing

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static var decoder: JSONDecoder { JSONDecoder() }

    private func call<Response: Decodable>(
        _ method: String, _ path: String, query: [(String, String)] = []
    ) async throws -> Response {
        try await call(method, path, query: query, body: nil, contentType: nil)
    }

    private func call<Body: Encodable, Response: Decodable>(
        _ method: String, _ path: String, json body: Body
    ) async throws -> Response {
        try await call(method, path, body: Self.encoder.encode(body), contentType: "application/json")
    }

    private func call<Response: Decodable>(
        _ method: String,
        _ path: String,
        query: [(String, String)] = [],
        body: Data?,
        contentType: String?
    ) async throws -> Response {
        // Every app operation needs a session; without a token the answer is known.
        guard let token = tokenStore.sessionToken else { throw EziError.signedOut }
        let url = try makeURL(Wire.apiBasePath + path, query: query)
        let request = try makeRequest(
            url: url, method: method, bearer: token, body: body, contentType: contentType
        )
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            let error = Self.error(status: response.statusCode, body: data, headers: response)
            if error == .signedOut { clearToken(ifStill: token) }
            throw error
        }
        do {
            return try Self.decoder.decode(Response.self, from: data)
        } catch {
            throw EziError.server(status: response.statusCode)
        }
    }

    /// Clears the token only when it is still the stored one, so a sign-in that finished
    /// while this request was in flight keeps its new token.
    private func clearToken(ifStill token: String) {
        guard tokenStore.sessionToken == token else { return }
        try? tokenStore.delete(.session)
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw EziError.network
        }
    }

    private func makeURL(_ path: String, query: [(String, String)] = []) throws -> URL {
        var text = configuration.endpoint.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        text += path
        if !query.isEmpty {
            text += "?" + query.map { "\(Self.queryEscaped($0.0))=\(Self.queryEscaped($0.1))" }
                .joined(separator: "&")
        }
        guard let url = URL(string: text) else { throw EziError.server(status: 0) }
        return url
    }

    private func makeRequest(
        url: URL, method: String, bearer: String?, body: Data?, contentType: String?
    ) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue(configuration.projectKey, forHTTPHeaderField: Wire.projectKeyHeader)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private static let unreservedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Percent-encodes everything but unreserved characters, so `+`, `&` and `=` survive.
    static func queryEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? value
    }

    static func pathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? value
    }

    // MARK: Error mapping

    /// Maps an error response to ``EziError`` from its `ApiErrorBody`, or its status alone.
    static func error(status: Int, body: Data, headers: HTTPURLResponse?) -> EziError {
        let retryAfter = headers.flatMap { retryAfterSeconds($0.value(forHTTPHeaderField: "Retry-After")) }
        guard let detail = try? decoder.decode(ApiErrorBody.self, from: body).error else {
            switch status {
            case 401: return .signedOut
            case 404: return .notFound
            case 409: return .conflict
            case 413: return .uploadTooLarge
            case 415: return .unsupportedImage
            case 429: return .rateLimited(retryAfter: retryAfter)
            default: return .server(status: status)
            }
        }
        switch detail.code {
        // Without an `Origin`, the server answers ORIGIN_NOT_ALLOWED only when the request
        // has no valid session, so both codes mean the reviewer must sign in again.
        case "AUTH_REQUIRED", "ORIGIN_NOT_ALLOWED": return .signedOut
        case "FORBIDDEN", "PROJECT_KEY_INVALID": return .forbidden
        case "APP_NOT_ALLOWED": return .appNotAllowed
        case "QUOTA_EXCEEDED": return .quotaExceeded
        case "WORKSPACE_READ_ONLY": return .readOnly
        case "ADD_ON_REQUIRED": return .addOnRequired(addOn: detail.reason)
        case "NOT_FOUND": return .notFound
        case "CONFLICT": return .conflict
        case "UPLOAD_TOO_LARGE": return .uploadTooLarge
        case "UNSUPPORTED_MEDIA_TYPE": return .unsupportedImage
        case "RATE_LIMITED": return .rateLimited(retryAfter: retryAfter)
        case "VALIDATION_FAILED": return .validation(fields: detail.fields ?? [])
        default: return .server(status: status)
        }
    }

    /// `Retry-After` as seconds: a non-negative integer, or an HTTP date from now.
    static func retryAfterSeconds(_ value: String?, now: Date = Date()) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if let seconds = Int(value) { return seconds >= 0 ? TimeInterval(seconds) : nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else { return nil }
        return max(0, date.timeIntervalSince(now))
    }
}
