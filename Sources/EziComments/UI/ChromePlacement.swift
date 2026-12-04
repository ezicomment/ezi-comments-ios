import CoreGraphics
import Foundation

/// The rectangle a floating control (the review capsule, its collapsed mark, the launcher) may
/// occupy: the control of `size` always stays entirely inside `bounds`. Positions are stored as
/// fractions of the free part of the area (0 is the top or leading edge, 1 the bottom or
/// trailing edge), so a rotation or a smaller window maps them back inside.
struct FloatArea: Equatable {
    let bounds: CGRect
    let size: CGSize

    /// How far the control can move sideways and up or down; zero when it fills the bounds.
    var freeWidth: CGFloat { max(0, bounds.width - size.width) }
    var freeHeight: CGFloat { max(0, bounds.height - size.height) }

    /// The top-left corner of the control at `fraction` of the free area.
    func origin(for fraction: CGPoint) -> CGPoint {
        CGPoint(
            x: bounds.minX + ChromePlacement.unit(fraction.x) * freeWidth,
            y: bounds.minY + ChromePlacement.unit(fraction.y) * freeHeight
        )
    }

    /// `origin` moved inside the area, with the control's bottom at or above `floor` (the top
    /// of the keyboard or of a docked panel) unless that would push it above the area.
    func clamp(_ origin: CGPoint, floor: CGFloat = .infinity) -> CGPoint {
        let lowest = max(bounds.minY, min(bounds.minY + freeHeight, floor - size.height))
        return CGPoint(
            x: min(max(origin.x, bounds.minX), bounds.minX + freeWidth),
            y: min(max(origin.y, bounds.minY), lowest)
        )
    }

    /// Where the control sits for the stored `fraction`: there, or lifted above `floor`.
    func placed(_ fraction: CGPoint, floor: CGFloat = .infinity) -> CGPoint {
        clamp(origin(for: fraction), floor: floor)
    }

    /// The fraction of `origin`. A direction the control cannot move in (it fills the bounds)
    /// keeps the `previous` value, so a wider window later restores the reviewer's choice.
    func fraction(of origin: CGPoint, previous: CGPoint) -> CGPoint {
        CGPoint(
            x: freeWidth > 0 ? ChromePlacement.unit((origin.x - bounds.minX) / freeWidth) : previous.x,
            y: freeHeight > 0 ? ChromePlacement.unit((origin.y - bounds.minY) / freeHeight) : previous.y
        )
    }

    /// The part of the screen a control at `fraction` is in, for the move announcement:
    /// "top", "middle left", "bottom right". Sideways only when the control can move sideways.
    func regionName(_ fraction: CGPoint) -> String {
        let vertical = fraction.y < 1.0 / 3 ? "top" : fraction.y > 2.0 / 3 ? "bottom" : "middle"
        guard freeWidth > 0 else { return vertical }
        let horizontal = fraction.x < 1.0 / 3 ? "left" : fraction.x > 2.0 / 3 ? "right" : nil
        return horizontal.map { "\(vertical) \($0)" } ?? vertical
    }
}

/// Where the reviewer left the floating chrome of one project: the review capsule and its
/// collapsed mark (each with its own position), whether the capsule is collapsed, and the
/// launcher. Positions are `FloatArea` fractions.
///
/// Kept in the app's `UserDefaults` per project key, next to the launcher position the SDK
/// always stored there (its key is unchanged, so saved positions survive). Positions are not
/// sensitive. A stored value outside 0...1 is clamped; an unreadable one keeps the default.
@MainActor
final class ChromePlacement: ObservableObject {
    /// The capsule's default place: centred at the top.
    static let defaultCapsule = CGPoint(x: 0.5, y: 0)
    /// The collapsed mark's default place: top trailing, where the capsule's trailing end was.
    static let defaultMark = CGPoint(x: 1, y: 0)
    /// The launcher's default place: the bottom trailing corner.
    static let defaultLauncher = CGPoint(x: 1, y: 1)

    @Published private(set) var capsule = defaultCapsule
    @Published private(set) var mark = defaultMark
    @Published private(set) var launcher = defaultLauncher
    @Published private(set) var collapsed = false

    private let defaults: UserDefaults?
    private let keys: Keys?

    struct Keys: Equatable {
        let capsule: String
        let mark: String
        let collapsed: String
        let launcher: String

        init(projectKey: String) {
            let prefix = "ezi-comments.chrome-placement.\(projectKey)"
            capsule = "\(prefix).capsule"
            mark = "\(prefix).mark"
            collapsed = "\(prefix).collapsed"
            launcher = "ezi-comments.launcher-position.\(projectKey)"
        }
    }

    /// Placement stored in `defaults` for `projectKey`.
    init(defaults: UserDefaults, projectKey: String) {
        self.defaults = defaults
        keys = Keys(projectKey: projectKey)
        load()
    }

    /// Placement kept in memory only (tests, the state gallery).
    init(capsule: CGPoint = defaultCapsule, mark: CGPoint = defaultMark, launcher: CGPoint = defaultLauncher, collapsed: Bool = false) {
        defaults = nil
        keys = nil
        self.capsule = Self.clamped(capsule)
        self.mark = Self.clamped(mark)
        self.launcher = Self.clamped(launcher)
        self.collapsed = collapsed
    }

    func moveCapsule(_ fraction: CGPoint) {
        capsule = Self.clamped(fraction)
        save(capsule, keys?.capsule)
    }

    func moveMark(_ fraction: CGPoint) {
        mark = Self.clamped(fraction)
        save(mark, keys?.mark)
    }

    func moveLauncher(_ fraction: CGPoint) {
        launcher = Self.clamped(fraction)
        save(launcher, keys?.launcher)
    }

    func setCollapsed(_ value: Bool) {
        guard value != collapsed else { return }
        collapsed = value
        if let defaults, let keys { defaults.set(value, forKey: keys.collapsed) }
    }

    /// Forgets every stored value of this project and returns to the defaults.
    func reset() {
        if let defaults, let keys {
            [keys.capsule, keys.mark, keys.collapsed, keys.launcher].forEach(defaults.removeObject(forKey:))
        }
        capsule = Self.defaultCapsule
        mark = Self.defaultMark
        launcher = Self.defaultLauncher
        collapsed = false
    }

    private func load() {
        guard let defaults, let keys else { return }
        capsule = Self.point(defaults.object(forKey: keys.capsule)) ?? capsule
        mark = Self.point(defaults.object(forKey: keys.mark)) ?? mark
        launcher = Self.point(defaults.object(forKey: keys.launcher)) ?? launcher
        if let value = defaults.object(forKey: keys.collapsed) as? Bool { collapsed = value }
    }

    private func save(_ fraction: CGPoint, _ key: String?) {
        guard let defaults, let key else { return }
        defaults.set([Double(fraction.x), Double(fraction.y)], forKey: key)
    }

    /// A stored pair of finite numbers, clamped to 0...1; nil for anything else.
    static func point(_ stored: Any?) -> CGPoint? {
        guard let values = stored as? [Any], values.count == 2,
              let x = (values[0] as? NSNumber)?.doubleValue, let y = (values[1] as? NSNumber)?.doubleValue,
              x.isFinite, y.isFinite
        else { return nil }
        return clamped(CGPoint(x: x, y: y))
    }

    static func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: unit(point.x), y: unit(point.y))
    }

    /// `value` in 0...1; a value that is not finite becomes 0.
    nonisolated static func unit(_ value: CGFloat) -> CGFloat {
        value.isFinite ? min(max(value, 0), 1) : 0
    }
}
