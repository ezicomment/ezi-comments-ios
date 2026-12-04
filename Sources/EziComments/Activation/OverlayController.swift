import SwiftUI
import UIKit

/// Presents the review UI in an SDK-owned window above the host (`.alert + 1`), so the
/// host's view controller stack is never touched, and gives the key window back on dismiss.
@MainActor
final class OverlayController {
    static let windowLevel = UIWindow.Level.alert + 1

    private(set) var window: EziWindow?
    private(set) var session: CaptureSession?
    private(set) var model: ReviewModel?
    private var metrics: WindowMetrics?
    private weak var previousKeyWindow: UIWindow?

    var isPresented: Bool { window != nil }

    func present(_ model: ReviewModel, in scene: UIWindowScene) {
        guard window == nil else { return }
        previousKeyWindow = scene.windows.first { $0.isKeyWindow && !($0 is EziWindow) }

        let overlay = EziWindow(windowScene: scene)
        overlay.windowLevel = Self.windowLevel
        overlay.backgroundColor = .clear
        let metrics = WindowMetrics()
        metrics.window = overlay
        let host = ReviewHostingController(
            rootView: AnyView(ReviewRootView(model: model, metrics: metrics)),
            metrics: metrics
        )
        host.view.backgroundColor = .clear
        // VoiceOver stays inside the review while it is open.
        host.view.accessibilityViewIsModal = true
        overlay.rootViewController = host
        overlay.makeKeyAndVisible()

        window = overlay
        session = model.session
        self.model = model
        self.metrics = metrics
    }

    /// Hides the window, ends the session (deleting a capture file no upload needs) and
    /// restores the host's key window.
    func dismiss() {
        guard let overlay = window else { return }
        overlay.endEditing(true)
        overlay.isHidden = true
        overlay.rootViewController = nil
        window = nil
        model?.reviewClosed()
        model = nil
        metrics?.stop()
        metrics = nil
        session?.end()
        session = nil
        if let previous = previousKeyWindow, previous.windowScene != nil, !previous.isHidden {
            previous.makeKey()
        }
        previousKeyWindow = nil
    }
}
