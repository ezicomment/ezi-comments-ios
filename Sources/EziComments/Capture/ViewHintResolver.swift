import UIKit

/// Finds the host's `accessibilityIdentifier` under a point, best effort. UIKit views are
/// found by `hitTest` and a walk up the superviews; SwiftUI keeps identifiers on
/// accessibility elements, which it may create only while an assistive client is running,
/// so a SwiftUI hint can be missing.
@MainActor
struct ViewHintResolver {
    /// Host windows, bottom to top, captured with the screenshot.
    let windows: [UIWindow]
    /// The window the screenshot shows; points are in its coordinate space.
    let reference: UIWindow

    /// Element trees are searched this deep at most, so a cyclic tree cannot hang the UI.
    static let maxElementDepth = 12

    /// The identifier under `point` (in reference window points), or nil.
    func hint(at point: CGPoint) -> ViewHint? {
        guard let value = identifier(at: point) else { return nil }
        let hint = ViewHint(kind: .accessibilityIdentifier, value: value)
        return hint.value.isEmpty ? nil : hint
    }

    /// The identifier under a point given as fractions of the screenshot.
    func hint(atFraction fx: Double, _ fy: Double) -> ViewHint? {
        let size = reference.bounds.size
        return hint(at: CGPoint(x: size.width * fx, y: size.height * fy))
    }

    private func identifier(at point: CGPoint) -> String? {
        for window in windows.reversed() {
            let local = reference.convert(point, to: window)
            guard window.bounds.contains(local), let hit = window.hitTest(local, with: nil) else { continue }
            // Accessibility frames are in screen coordinates.
            let screenPoint = UIAccessibility.convertToScreenCoordinates(CGRect(origin: local, size: .zero), in: window).origin
            // Labels and images ignore touches, so hitTest stops at their container; an
            // identified view drawn under the point inside it is the more precise hint.
            let hitPoint = window.convert(local, to: hit)
            if let id = Self.identifiedDescendant(of: hit, at: hitPoint, depth: 0) { return id }
            var view: UIView? = hit
            while let current = view {
                if let id = Self.nonEmpty(current.accessibilityIdentifier) { return id }
                if let id = Self.elementIdentifier(in: current, at: screenPoint, depth: 0) { return id }
                view = current.superview
            }
            // The topmost window that took the touch decides; lower windows are covered.
            return nil
        }
        return nil
    }

    /// The identifier of the deepest visible subview of `view` under `point` (in `view`
    /// coordinates), following the front-most subview at each level.
    static func identifiedDescendant(of view: UIView, at point: CGPoint, depth: Int) -> String? {
        guard depth < maxElementDepth else { return nil }
        for subview in view.subviews.reversed() where !subview.isHidden && subview.alpha > 0.01 {
            let local = view.convert(point, to: subview)
            guard subview.bounds.contains(local) else { continue }
            if let nested = identifiedDescendant(of: subview, at: local, depth: depth + 1) { return nested }
            // The front-most view under the point covers its siblings behind it.
            return nonEmpty(subview.accessibilityIdentifier)
        }
        return nil
    }

    /// The identifier of the smallest accessibility element under `screenPoint` among the
    /// container's elements (SwiftUI hosting views expose identifiers only this way).
    static func elementIdentifier(in container: NSObject, at screenPoint: CGPoint, depth: Int) -> String? {
        guard depth < maxElementDepth else { return nil }
        var best: (id: String, area: CGFloat)?
        for element in accessibilityChildren(of: container) {
            let frame = screenFrame(of: element, in: container)
            guard frame.contains(screenPoint) else { continue }
            let area = frame.width * frame.height
            if let id = nonEmpty((element as? UIAccessibilityIdentification)?.accessibilityIdentifier),
               area < (best?.area ?? .infinity) {
                best = (id, area)
            }
            if let nested = elementIdentifier(in: element, at: screenPoint, depth: depth + 1) {
                // A nested element is inside its parent, so it is at least as specific.
                return nested
            }
        }
        return best?.id
    }

    /// An element's frame in screen coordinates. Elements positioned in their container's
    /// space are converted from it, which also works while the window is off screen.
    private static func screenFrame(of element: NSObject, in container: NSObject) -> CGRect {
        if let view = element as? UIView {
            return UIAccessibility.convertToScreenCoordinates(view.bounds, in: view)
        }
        if let item = element as? UIAccessibilityElement, !item.accessibilityFrameInContainerSpace.isEmpty,
           let containerView = (item.accessibilityContainer as? UIView) ?? (container as? UIView) {
            return UIAccessibility.convertToScreenCoordinates(item.accessibilityFrameInContainerSpace, in: containerView)
        }
        return element.accessibilityFrame
    }

    /// The accessibility children a container exposes, without forcing UIKit subviews in
    /// (those are reached by the superview walk).
    private static func accessibilityChildren(of container: NSObject) -> [NSObject] {
        if let elements = container.accessibilityElements as? [NSObject], !elements.isEmpty {
            return elements
        }
        let count = container.accessibilityElementCount()
        guard count > 0, count != NSNotFound else { return [] }
        return (0..<min(count, 500)).compactMap { container.accessibilityElement(at: $0) as? NSObject }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}
