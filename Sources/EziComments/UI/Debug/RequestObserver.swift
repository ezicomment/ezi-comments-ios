#if DEBUG
import Foundation

/// Debug-only: configures the SDK with the live environment but reports every HTTP request
/// the SDK starts, so the example app can prove that a disabled SDK sends nothing.
@_spi(StateGallery)
@MainActor
public enum EziRequestObserver {
    /// Same as `EziComments.configure(_:)`, calling `onRequest` with the method and path of
    /// each request before it is sent. With `enabled: false` no runtime exists, so nothing
    /// can be reported.
    public static func configure(
        _ configuration: EziConfiguration,
        onRequest: @escaping @Sendable (_ method: String, _ path: String) -> Void
    ) {
        var environment = EziEnvironment.live()
        environment.transport = ObservedTransport(wrapped: environment.transport, onRequest: onRequest)
        EziComments.configure(configuration, environment: environment)
    }
}

private struct ObservedTransport: HTTPTransport {
    let wrapped: HTTPTransport
    let onRequest: @Sendable (String, String) -> Void

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        onRequest(request.httpMethod ?? "GET", request.url?.path ?? "")
        return try await wrapped.send(request)
    }
}
#endif
