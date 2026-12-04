import UIKit

/// A window the SDK owns (overlay, launcher). Never captured, never a screen-id source.
class EziWindow: UIWindow {}

/// The frozen screenshot of the host window: drawn at the window's exact size and position
/// by the review canvas, and uploaded from its cache file.
struct CapturedScreen {
    /// The encoded JPEG in `Library/Caches/ezi-comments/`.
    let fileURL: URL
    /// The rendered image with masks applied; its size is ``pointSize`` rounded up to whole
    /// pixels, so draw it in a ``pointSize`` frame.
    let image: UIImage
    /// The size of the encoded JPEG in pixels.
    let pixelSize: CGSize
    /// The host window's size in points.
    let pointSize: CGSize
    /// The host window's frame in its scene, so the canvas in the SDK window (same scene)
    /// sits exactly over it, never shrunk.
    let windowFrame: CGRect
}

/// Why a review session has no screenshot.
enum CaptureSkipReason: Equatable, Sendable {
    /// The host's `shouldCapture` refused the screen.
    case hostDeclined
    /// Rendering, encoding or writing the file failed.
    case failed
}

/// Renders the host window of one scene, before any SDK window shows, so the SDK never
/// photographs itself. Only that scene's windows are drawn: on iPad that is the window the
/// reviewer opened the SDK from, never another app or the other half of a Split View.
@MainActor
enum ScreenCapture {
    static let maxLongEdgePixels: CGFloat = 2000
    static let maxBytes = 10 * 1024 * 1024
    /// Each step scales the image by this factor when the lowest quality is still too large.
    static let downscaleFactor: CGFloat = 0.75
    /// Below this long edge the screenshot is useless; give up instead.
    static let minLongEdgePixels: CGFloat = 200
    /// Opaque mask colour for redacted areas: the inverse surface token, fixed in both modes
    /// so the mask never depends on the reviewer's appearance setting.
    static let redactionColor = UIColor(argb: EziTokens.Colors.inverseSurface.light)

    // MARK: Window selection

    /// The scene the reviewer is using: the foreground-active window scene, preferring the
    /// one holding the key window when several are active (iPad multitasking).
    static func activeScene(in scenes: Set<UIScene>) -> UIWindowScene? {
        let active = scenes.compactMap { $0 as? UIWindowScene }.filter { $0.activationState == .foregroundActive }
        return active.first(where: { scene in scene.windows.contains(where: \.isKeyWindow) }) ?? active.first
    }

    /// Visible host windows, bottom to top; SDK windows and hidden or transparent windows are left out.
    static func hostWindows(_ windows: [UIWindow]) -> [UIWindow] {
        let visible = windows.filter { !($0 is EziWindow) && !$0.isHidden && $0.alpha > 0.01 }
        // Stable sort: windows of one level keep the scene's order.
        return visible.enumerated()
            .sorted { lhs, rhs in
                lhs.element.windowLevel == rhs.element.windowLevel
                    ? lhs.offset < rhs.offset
                    : lhs.element.windowLevel < rhs.element.windowLevel
            }
            .map(\.element)
    }

    /// The host window the capture, viewport and screen id refer to: the key window when it
    /// belongs to the host, else the top normal-level host window.
    static func referenceWindow(_ hostWindows: [UIWindow]) -> UIWindow? {
        if let key = hostWindows.last(where: \.isKeyWindow) { return key }
        return hostWindows.last(where: { $0.windowLevel == .normal }) ?? hostWindows.last
    }

    // MARK: Capture

    /// Captures `scene` into a cache file. Returns nil on any failure; never throws.
    static func capture(
        scene: UIWindowScene,
        redactions: RedactionRegistry,
        extraRedactedRects: [CGRect],
        cache: CaptureCache,
        sessionId: String
    ) -> CapturedScreen? {
        let windows = hostWindows(scene.windows)
        guard let reference = referenceWindow(windows) else { return nil }
        return capture(
            windows: windows, reference: reference, redactions: redactions,
            extraRedactedRects: extraRedactedRects, cache: cache, sessionId: sessionId
        )
    }

    /// Captures `windows` (bottom to top) in `reference` coordinates.
    static func capture(
        windows: [UIWindow],
        reference: UIWindow,
        redactions: RedactionRegistry,
        extraRedactedRects: [CGRect],
        cache: CaptureCache,
        sessionId: String,
        byteLimit: Int = maxBytes,
        afterScreenUpdates: Bool = false
    ) -> CapturedScreen? {
        let pointSize = reference.bounds.size
        guard pointSize.width >= 1, pointSize.height >= 1 else { return nil }
        let screenScale = reference.windowScene?.screen.scale ?? reference.traitCollection.displayScale
        let scale = renderScale(pointSize: pointSize, screenScale: screenScale)
        let masks = redactions.rects(in: windows, reference: reference) + extraRedactedRects
        let image = render(
            windows: windows, reference: reference, scale: scale,
            redactedRects: masks, afterScreenUpdates: afterScreenUpdates
        )
        guard let encoded = encode(image, byteLimit: byteLimit),
              let url = try? cache.write(encoded.data, sessionId: sessionId)
        else { return nil }
        return CapturedScreen(
            fileURL: url, image: image, pixelSize: encoded.pixelSize, pointSize: pointSize,
            windowFrame: reference.frame
        )
    }

    /// The screen's scale, lowered so the long edge stays within ``maxLongEdgePixels``.
    static func renderScale(pointSize: CGSize, screenScale: CGFloat) -> CGFloat {
        let longEdge = max(pointSize.width, pointSize.height)
        return min(max(screenScale, 1), maxLongEdgePixels / longEdge)
    }

    /// Draws each window where it sits relative to `reference`, then fills the masks.
    static func render(
        windows: [UIWindow],
        reference: UIWindow,
        scale: CGFloat,
        redactedRects: [CGRect],
        afterScreenUpdates: Bool
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = scale
        format.opaque = true
        let canvas = CGRect(origin: .zero, size: reference.bounds.size)
        return UIGraphicsImageRenderer(bounds: canvas, format: format).image { context in
            UIColor.black.setFill()
            context.fill(canvas)
            for window in windows {
                let frame = window === reference ? reference.bounds : window.convert(window.bounds, to: reference)
                guard frame.intersects(canvas) else { continue }
                // drawHierarchy reads what the render server shows (visual effects, Metal);
                // it draws nothing for a window that is not on screen, where the layer tree
                // is the only source.
                if !window.drawHierarchy(in: frame, afterScreenUpdates: afterScreenUpdates) {
                    context.cgContext.saveGState()
                    context.cgContext.translateBy(x: frame.minX, y: frame.minY)
                    window.layer.render(in: context.cgContext)
                    context.cgContext.restoreGState()
                }
            }
            redactionColor.setFill()
            for rect in redactedRects {
                let clipped = rect.intersection(canvas)
                if !clipped.isNull, !clipped.isEmpty { context.fill(clipped) }
            }
        }
    }

    /// JPEG at quality 0.8, then 0.6, then 0.6 at a smaller scale until within `byteLimit`.
    /// Nil when even a small image does not fit or the encoder fails.
    static func encode(_ image: UIImage, byteLimit: Int) -> (data: Data, pixelSize: CGSize)? {
        var current = image
        var qualities: [CGFloat] = [0.8, 0.6]
        while true {
            let pixelSize = current.cgImage.map { CGSize(width: $0.width, height: $0.height) }
                ?? CGSize(width: current.size.width * current.scale, height: current.size.height * current.scale)
            for quality in qualities {
                guard let data = current.jpegData(compressionQuality: quality) else { return nil }
                if data.count <= byteLimit { return (data, pixelSize) }
            }
            qualities = [0.6]
            let nextScale = current.scale * downscaleFactor
            guard max(current.size.width, current.size.height) * nextScale >= minLongEdgePixels else { return nil }
            current = rescaled(current, scale: nextScale)
        }
    }

    private static func rescaled(_ image: UIImage, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}

extension UIColor {
    /// A colour from a 0xAARRGGBB token value.
    convenience init(argb: UInt32) {
        self.init(
            red: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255
        )
    }
}
