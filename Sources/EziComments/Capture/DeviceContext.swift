import UIKit

extension DeviceContext {
    static let maxViewportPoints = 100_000
    static let maxScale = 16.0
    static let osVersionMaxLength = 32
    static let deviceModelMaxLength = 64

    /// The device as seen from `window`: the viewport is that window's size in whole points
    /// (half the screen in Split View, the window size under Stage Manager), never the screen.
    @MainActor
    static func current(for window: UIWindow) -> DeviceContext {
        let scale = window.windowScene?.screen.scale ?? window.traitCollection.displayScale
        return make(
            viewport: window.bounds.size,
            scale: scale,
            osVersion: UIDevice.current.systemVersion,
            deviceModel: modelIdentifier()
        )
    }

    /// Builds a context the server accepts: integer viewport within 1 to 100,000 points,
    /// scale within (0, 16], text without control characters, within the length limits.
    static func make(viewport: CGSize, scale: CGFloat, osVersion: String, deviceModel: String) -> DeviceContext {
        func points(_ value: CGFloat) -> Int {
            guard value.isFinite else { return 1 }
            return min(max(Int(value.rounded()), 1), maxViewportPoints)
        }
        let validScale = scale.isFinite && scale > 0 ? min(Double(scale), maxScale) : 1
        return DeviceContext(
            viewportW: points(viewport.width),
            viewportH: points(viewport.height),
            scale: validScale,
            osVersion: limited(osVersion, osVersionMaxLength, fallback: "unknown"),
            deviceModel: limited(deviceModel, deviceModelMaxLength, fallback: "unknown")
        )
    }

    /// The hardware model identifier, for example `iPhone17,3` or `iPad16,3`. The simulator
    /// reports the simulated model's identifier rather than the Mac's `arm64`.
    static func modelIdentifier(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let simulated = environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty {
            return simulated
        }
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return machine.isEmpty ? "unknown" : machine
    }

    private static func limited(_ value: String, _ maxLength: Int, fallback: String) -> String {
        let cleaned = cleanDeviceText(String(cleanDeviceText(value).prefix(maxLength)))
        return cleaned.isEmpty ? fallback : cleaned
    }
}
