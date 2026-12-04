import UIKit

/// One review session: the frozen capture of the host window, the screen it shows and the
/// device it ran on. Created by `show()` before the SDK window appears.
@MainActor
final class CaptureSession {
    /// Lower-case UUID; also names the capture's cache file.
    let id: String
    /// The resolved screen id the composer shows and threads are filed under.
    let screenId: String
    let device: DeviceContext
    /// Nil when the host declined the screen or the capture failed; posting still works.
    let capture: CapturedScreen?
    let skipReason: CaptureSkipReason?
    let hintResolver: ViewHintResolver
    /// The host window's frame in its scene; the canvas sits exactly over it, also when
    /// there is no capture.
    let windowFrame: CGRect
    /// Set while an upload still needs the cache file, so closing the review keeps it.
    var keepsCaptureFile = false

    private let cache: CaptureCache

    init(
        id: String,
        screenId: String,
        device: DeviceContext,
        capture: CapturedScreen?,
        skipReason: CaptureSkipReason?,
        hintResolver: ViewHintResolver,
        cache: CaptureCache,
        windowFrame: CGRect? = nil
    ) {
        self.id = id
        self.screenId = screenId
        self.device = device
        self.capture = capture
        self.skipReason = skipReason
        self.hintResolver = hintResolver
        self.cache = cache
        self.windowFrame = windowFrame ?? capture?.windowFrame ?? hintResolver.reference.frame
    }

    /// The view hint at a pin given as fractions of the screenshot.
    func viewHint(atFraction fx: Double, _ fy: Double) -> ViewHint? {
        hintResolver.hint(atFraction: fx, fy)
    }

    /// Called when the review closes: deletes the cache file unless an upload still needs it.
    func end() {
        guard !keepsCaptureFile else { return }
        deleteCaptureFile()
    }

    /// Deletes the cache file, after a post's final upload outcome or a cancel.
    func deleteCaptureFile() {
        keepsCaptureFile = false
        if let url = capture?.fileURL { cache.delete(url) }
    }
}
