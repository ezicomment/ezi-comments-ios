import UIKit

/// What the runtime needs from the outside world; tests replace the parts that need a host
/// app (scenes, foreground state, the accelerometer, the Keychain, the network).
@MainActor
struct EziEnvironment {
    var tokenStore: (EziConfiguration) -> TokenStore
    var transport: HTTPTransport
    var cache: CaptureCache
    var defaults: UserDefaults
    /// The scene the reviewer is using, or nil before one is active.
    var activeScene: () -> UIWindowScene?
    var isAppActive: () -> Bool
    var accelerometer: () -> AccelerometerSource
    var notificationCenter: NotificationCenter

    static func live() -> EziEnvironment {
        EziEnvironment(
            tokenStore: { KeychainTokenStore(projectKey: $0.projectKey) },
            transport: URLSessionTransport(),
            cache: .standard(),
            defaults: .standard,
            activeScene: { ScreenCapture.activeScene(in: UIApplication.shared.connectedScenes) },
            isAppActive: { UIApplication.shared.applicationState == .active },
            accelerometer: { CoreMotionAccelerometer() },
            notificationCenter: .default
        )
    }
}

/// The running SDK for one enabled configuration. Exists only when `enabled` is true, so a
/// disabled SDK holds no client, window or sensor.
@MainActor
final class EziRuntime {
    /// Views marked for redaction, shared by every configuration.
    static let redactions = RedactionRegistry()
    /// Host screen ids, shared by every configuration.
    static let screens = ScreenIdentity()

    let configuration: EziConfiguration
    let client: APIClient
    let signIn: SignInService
    let uploader: ScreenshotUploader
    let overlay = OverlayController()
    /// Replaces the server for the debug state gallery and UI tests.
    var backendOverride: ReviewBackend?
    private let environment: EziEnvironment
    private(set) var launcher: LauncherWindow?
    private(set) var shake: ShakeDetector?
    private var sceneObserver: NSObjectProtocol?
    /// The launch-time retry of sign-outs that did not reach the server.
    private(set) var revocationRetry: Task<Int, Never>?

    init(configuration: EziConfiguration, environment: EziEnvironment) {
        self.configuration = configuration
        self.environment = environment
        client = APIClient(
            configuration: configuration,
            tokenStore: environment.tokenStore(configuration),
            transport: environment.transport
        )
        signIn = SignInService(client: client)
        uploader = ScreenshotUploader(client: client)
    }

    var backend: ReviewBackend {
        backendOverride ?? LiveReviewBackend(client: client, signInService: signIn, uploader: uploader)
    }

    var draftStore: DraftStore { DraftStore(cache: environment.cache) }

    /// Where the reviewer left the capsule, its collapsed mark and the launcher, per project.
    private(set) lazy var placement = ChromePlacement(defaults: environment.defaults, projectKey: configuration.projectKey)

    /// Cleans stale capture files, retries pending sign-outs and starts the opt-in triggers.
    func start() {
        let cache = environment.cache
        Task.detached(priority: .utility) { cache.removeStaleFiles() }
        let signIn = signIn
        revocationRetry = Task { await signIn.retryPendingRevocations() }

        if configuration.launcher {
            attachLauncher()
            sceneObserver = environment.notificationCenter.addObserver(
                forName: UIScene.didActivateNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.attachLauncher() }
            }
        }
        if configuration.shakeToOpen {
            let detector = ShakeDetector(accelerometer: environment.accelerometer()) {
                EziComments.show()
            }
            detector.start(isAppActive: environment.isAppActive(), center: environment.notificationCenter)
            shake = detector
        }
    }

    /// Removes every window and sensor this runtime created.
    func stop() {
        hide()
        if let sceneObserver { environment.notificationCenter.removeObserver(sceneObserver) }
        sceneObserver = nil
        launcher?.isHidden = true
        launcher = nil
        shake?.stop(center: environment.notificationCenter)
        shake = nil
        revocationRetry?.cancel()
    }

    /// Puts the launcher in the active scene, moving it when another scene became active.
    private func attachLauncher() {
        guard let scene = environment.activeScene() else { return }
        if let launcher {
            if launcher.windowScene !== scene { launcher.windowScene = scene }
            return
        }
        launcher = LauncherWindow(
            windowScene: scene, placement: placement, notificationCenter: environment.notificationCenter
        ) { EziComments.show() }
        launcher?.isHidden = overlay.isPresented
    }

    func activeScene() -> UIWindowScene? {
        environment.activeScene()
    }

    // MARK: Review

    /// Captures the host window, then presents the review window. Returns the session, or
    /// nil when no host window is visible. A second call while open returns the open session.
    /// A draft saved less than an hour ago (the host was evicted while the reviewer read the
    /// sign-in code) is restored with the screenshot it points at.
    @discardableResult
    func show() -> CaptureSession? {
        if let open = overlay.session { return open }
        guard let scene = environment.activeScene() else { return nil }
        let windows = ScreenCapture.hostWindows(scene.windows)
        let restored = draftStore.restorable().flatMap { record in
            restoreSession(record, windows: windows).map { ($0, record.draft) }
        }
        guard let session = restored?.0 ?? makeSession(windows: windows) else { return nil }
        present(ReviewModel(
            session: session,
            backend: backend,
            draftStore: draftStore,
            restoredDraft: restored?.1,
            placement: placement
        ), in: scene)
        return session
    }

    /// Shows a prepared model (the state gallery uses this with fixture data).
    func present(_ model: ReviewModel, in scene: UIWindowScene, start: Bool = true) {
        launcher?.isHidden = true
        model.onClose = { EziComments.hide() }
        overlay.present(model, in: scene)
        if start { Task { await model.start() } }
    }

    /// Rebuilds the session of a saved draft from its cache file.
    func restoreSession(_ record: DraftRecord, windows: [UIWindow]) -> CaptureSession? {
        guard let reference = ScreenCapture.referenceWindow(windows) else { return nil }
        var capture: CapturedScreen?
        if let pointSize = record.pointSize {
            let url = environment.cache.fileURL(sessionId: record.sessionId)
            guard let stored = UIImage(contentsOfFile: url.path), let cgImage = stored.cgImage, pointSize.width > 0 else {
                return nil
            }
            let image = UIImage(cgImage: cgImage, scale: CGFloat(cgImage.width) / pointSize.width, orientation: .up)
            capture = CapturedScreen(
                fileURL: url,
                image: image,
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                pointSize: pointSize,
                windowFrame: record.windowFrame
            )
        }
        return CaptureSession(
            id: record.sessionId,
            screenId: record.screenId,
            device: record.device,
            capture: capture,
            skipReason: capture == nil ? .failed : nil,
            hintResolver: ViewHintResolver(windows: [], reference: reference),
            cache: environment.cache,
            windowFrame: record.windowFrame
        )
    }

    func hide() {
        overlay.dismiss()
        launcher?.isHidden = false
    }

    /// Resolves the screen, asks the host, captures (before any SDK window shows) and
    /// collects the device context for the window the reviewer is looking at.
    func makeSession(windows: [UIWindow]) -> CaptureSession? {
        guard let reference = ScreenCapture.referenceWindow(windows) else { return nil }
        let sessionId = UUID().uuidString.lowercased()
        let screenId = Self.screens.resolve(in: reference)

        var capture: CapturedScreen?
        var skipReason: CaptureSkipReason?
        if configuration.shouldCapture?(screenId) == false {
            skipReason = .hostDeclined
        } else {
            capture = ScreenCapture.capture(
                windows: windows,
                reference: reference,
                redactions: Self.redactions,
                extraRedactedRects: configuration.redactedRects?() ?? [],
                cache: environment.cache,
                sessionId: sessionId
            )
            if capture == nil { skipReason = .failed }
        }
        return CaptureSession(
            id: sessionId,
            screenId: screenId,
            device: .current(for: reference),
            capture: capture,
            skipReason: skipReason,
            hintResolver: ViewHintResolver(windows: windows, reference: reference),
            cache: environment.cache,
            windowFrame: reference.frame
        )
    }
}
