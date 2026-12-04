import CoreMotion
import UIKit

/// Decides when accelerometer samples form a shake: the total acceleration reaches the
/// threshold (gravity alone is 1 g), and shakes closer than the cool-down count once.
struct ShakeRecognizer {
    static let threshold = 2.3
    static let coolDown: TimeInterval = 1.5

    private var lastShake: TimeInterval?

    /// Feeds one sample in g; returns true when it starts a new shake.
    mutating func process(x: Double, y: Double, z: Double, timestamp: TimeInterval) -> Bool {
        let magnitude = (x * x + y * y + z * z).squareRoot()
        guard magnitude.isFinite, magnitude >= Self.threshold else { return false }
        if let lastShake, timestamp - lastShake < Self.coolDown { return false }
        lastShake = timestamp
        return true
    }
}

/// The accelerometer, as a seam for tests.
@MainActor
protocol AccelerometerSource: AnyObject {
    var isAvailable: Bool { get }
    /// Delivers samples (in g) on the main queue until ``stop()``.
    func start(interval: TimeInterval, handler: @escaping @MainActor (_ x: Double, _ y: Double, _ z: Double, _ timestamp: TimeInterval) -> Void)
    func stop()
}

/// `CMMotionManager` accelerometer; needs no permission prompt.
@MainActor
final class CoreMotionAccelerometer: AccelerometerSource {
    private let manager = CMMotionManager()

    var isAvailable: Bool { manager.isAccelerometerAvailable }

    func start(interval: TimeInterval, handler: @escaping @MainActor (Double, Double, Double, TimeInterval) -> Void) {
        manager.accelerometerUpdateInterval = interval
        manager.startAccelerometerUpdates(to: .main) { data, _ in
            guard let data else { return }
            let x = data.acceleration.x, y = data.acceleration.y, z = data.acceleration.z
            let timestamp = data.timestamp
            MainActor.assumeIsolated { handler(x, y, z, timestamp) }
        }
    }

    func stop() {
        manager.stopAccelerometerUpdates()
    }
}

/// Opens the review UI on a shake. Listens only while the app is in the foreground, and
/// never swizzles `motionEnded`, so the host's own shake handling keeps working.
@MainActor
final class ShakeDetector {
    static let sampleInterval: TimeInterval = 0.05

    private let accelerometer: AccelerometerSource
    private let onShake: @MainActor () -> Void
    private var recognizer = ShakeRecognizer()
    private var observers: [NSObjectProtocol] = []
    private(set) var isListening = false

    init(accelerometer: AccelerometerSource, onShake: @escaping @MainActor () -> Void) {
        self.accelerometer = accelerometer
        self.onShake = onShake
    }

    /// Starts following the app's foreground state; listens now when `isAppActive`.
    func start(isAppActive: Bool, center: NotificationCenter = .default) {
        guard observers.isEmpty else { return }
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            },
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pause() }
            },
        ]
        if isAppActive { resume() }
    }

    func stop(center: NotificationCenter = .default) {
        observers.forEach(center.removeObserver)
        observers = []
        pause()
    }

    private func resume() {
        guard !isListening, accelerometer.isAvailable else { return }
        isListening = true
        accelerometer.start(interval: Self.sampleInterval) { [weak self] x, y, z, timestamp in
            guard let self, self.recognizer.process(x: x, y: y, z: z, timestamp: timestamp) else { return }
            self.onShake()
        }
    }

    private func pause() {
        guard isListening else { return }
        isListening = false
        accelerometer.stop()
    }
}
