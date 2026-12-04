import UIKit

/// The ezi-comments entry point. Configure once at launch, usually under `#if DEBUG`:
///
/// ```swift
/// EziComments.configure(try EziConfiguration(projectKey: "pk_…", endpoint: "https://…"))
/// EziComments.show()
/// ```
///
/// With `enabled: false` every call is a no-op: no window is created and no request is sent.
@MainActor
public enum EziComments {
    private(set) static var configuration: EziConfiguration?
    private(set) static var runtime: EziRuntime?

    /// True when the SDK is configured and enabled.
    public static var isEnabled: Bool { runtime != nil }

    /// Starts the SDK: removes stale capture files, retries sign-outs that did not reach
    /// the server and shows the launcher or listens for shakes when those are turned on.
    /// Calling it again replaces the previous configuration.
    public static func configure(_ configuration: EziConfiguration) {
        configure(configuration, environment: .live())
    }

    static func configure(_ configuration: EziConfiguration, environment: EziEnvironment) {
        runtime?.stop()
        runtime = nil
        self.configuration = configuration
        guard configuration.enabled else { return }
        let started = EziRuntime(configuration: configuration, environment: environment)
        runtime = started
        started.start()
    }

    /// Captures the current screen and opens the review UI above the app.
    public static func show() {
        runtime?.show()
    }

    /// Closes the review UI and discards an unposted screenshot.
    public static func hide() {
        runtime?.hide()
    }

    /// Names the screen the top view controller shows. The id is dropped when that view
    /// controller is no longer on top. Prefer ``setScreen(_:for:)`` or `.eziScreen(_:)`.
    public static func setScreen(_ id: String) {
        guard configuration?.enabled != false else { return }
        let window = ScreenCapture.referenceWindow(
            ScreenCapture.hostWindows(runtimeScene()?.windows ?? [])
        )
        EziRuntime.screens.setScreen(id, inWindow: window)
    }

    /// Names the screen `viewController` shows, until that view controller disappears.
    /// Ids follow the server's rules: 1 to 200 characters, no control characters; an
    /// invalid id is ignored.
    public static func setScreen(_ id: String, for viewController: UIViewController) {
        guard configuration?.enabled != false else { return }
        EziRuntime.screens.setScreen(id, for: viewController)
    }

    /// Masks `view` with an opaque block in screenshots while it exists.
    public static func redact(_ view: UIView) {
        guard configuration?.enabled != false else { return }
        EziRuntime.redactions.add(view)
    }

    /// Signs the reviewer out. When the server cannot be reached the token is still removed
    /// on this device and the sign-out is retried at the next launch.
    ///
    /// - Throws: ``EziError/signOutFailed`` when the server did not confirm the sign-out.
    public static func signOut() async throws {
        guard let runtime else { return }
        try await runtime.signIn.signOut()
    }

    /// The runtime's scene once configured; before `configure` the app's active scene, so
    /// an id set early still binds to its screen.
    private static func runtimeScene() -> UIWindowScene? {
        if let runtime { return runtime.activeScene() }
        return ScreenCapture.activeScene(in: UIApplication.shared.connectedScenes)
    }
}
