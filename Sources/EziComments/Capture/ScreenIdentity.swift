import SwiftUI
import UIKit

/// Resolves the screen id threads are filed under. A host id is scoped to the screen it was
/// set on: a UIKit id applies only while its view controller is the top one and is dropped
/// once that view controller's view leaves the window; a SwiftUI `.eziScreen` id lives from
/// appear to disappear and applies only inside the top view controller. Without a host id the
/// top view controller's class name is used, so a stale id is never filed on another screen.
@MainActor
final class ScreenIdentity {
    static let maxLength = 200

    private struct ControllerEntry {
        weak var controller: UIViewController?
        let id: String
        /// Set once the view controller's view was seen in a window, so an id set in
        /// `viewDidLoad` is not dropped before its screen first appears.
        var hasAppeared: Bool
    }

    private struct SwiftUIEntry {
        let token: UUID
        let id: String
        weak var marker: UIView?
    }

    private var controllerEntries: [ObjectIdentifier: ControllerEntry] = [:]
    private var swiftUIEntries: [SwiftUIEntry] = []

    // MARK: Validation

    /// The id with control characters and surrounding whitespace removed, or nil when it is
    /// empty or longer than the server's 200 characters.
    static func validated(_ id: String) -> String? {
        let cleaned = cleanDeviceText(id)
        guard !cleaned.isEmpty, cleaned.count <= maxLength else { return nil }
        return cleaned
    }

    // MARK: Host ids

    /// Binds `id` to `controller`. Returns false when the id is not a valid screen id.
    @discardableResult
    func setScreen(_ id: String, for controller: UIViewController) -> Bool {
        guard let valid = Self.validated(id) else { return false }
        controllerEntries[ObjectIdentifier(controller)] = ControllerEntry(
            controller: controller, id: valid, hasAppeared: controller.viewIfLoaded?.window != nil
        )
        return true
    }

    /// Binds `id` to the top view controller of `window`. Returns false when the id is
    /// invalid or there is no view controller to bind it to.
    @discardableResult
    func setScreen(_ id: String, inWindow window: UIWindow?) -> Bool {
        guard let window, let top = Self.topViewController(of: window) else { return false }
        return setScreen(id, for: top)
    }

    /// Records a SwiftUI screen id; `marker` sits behind the screen's content.
    func appear(token: UUID, id: String, marker: UIView?) {
        guard let valid = Self.validated(id) else { return }
        swiftUIEntries.removeAll { $0.token == token }
        swiftUIEntries.append(SwiftUIEntry(token: token, id: valid, marker: marker))
    }

    func disappear(token: UUID) {
        swiftUIEntries.removeAll { $0.token == token }
    }

    // MARK: Resolution

    /// The id for `window`: the host id of its top view controller, else the latest SwiftUI
    /// id shown inside that view controller, else the view controller's class name.
    func resolve(in window: UIWindow) -> String {
        pruneDisappeared()
        guard let top = Self.topViewController(of: window) else { return Self.fallbackId(for: nil) }
        if let entry = controllerEntries[ObjectIdentifier(top)], entry.controller === top {
            return entry.id
        }
        if let topView = top.viewIfLoaded,
           let entry = swiftUIEntries.last(where: { entry in
               guard let marker = entry.marker, marker.window === window else { return false }
               return marker.isDescendant(of: topView)
           }) {
            return entry.id
        }
        return Self.fallbackId(for: top)
    }

    /// Drops ids of deallocated view controllers and of those whose view left the window.
    private func pruneDisappeared() {
        controllerEntries = controllerEntries.compactMapValues { entry in
            guard let controller = entry.controller else { return nil }
            let isInWindow = controller.viewIfLoaded?.window != nil
            if entry.hasAppeared, !isInWindow { return nil }
            var updated = entry
            updated.hasAppeared = entry.hasAppeared || isInWindow
            return updated
        }
        swiftUIEntries.removeAll { $0.marker == nil }
    }

    // MARK: Fallback

    /// The class name without generic parameters (`UIHostingController<…>` becomes
    /// `UIHostingController`), or `UnknownScreen` without a view controller.
    static func fallbackId(for controller: UIViewController?) -> String {
        guard let controller else { return "UnknownScreen" }
        let name = String(describing: type(of: controller))
        let base = name.split(separator: "<", maxSplits: 1).first.map(String.init) ?? name
        return validated(base) ?? "UnknownScreen"
    }

    /// Walks from the window's root through presented, navigation, tab and child containers
    /// to the view controller the reviewer sees.
    static func topViewController(of window: UIWindow) -> UIViewController? {
        guard var current = window.rootViewController else { return nil }
        // Bounded: a malformed hierarchy can never loop forever.
        for _ in 0..<64 {
            if let presented = current.presentedViewController, !presented.isBeingDismissed {
                current = presented
            } else if let navigation = current as? UINavigationController, let top = navigation.topViewController {
                current = top
            } else if let tabs = current as? UITabBarController, let selected = tabs.selectedViewController {
                current = selected
            } else if let child = current.children.last(where: { child in
                guard let view = child.viewIfLoaded else { return false }
                return view.window != nil && !view.isHidden
            }) {
                current = child
            } else {
                break
            }
        }
        return current
    }
}

/// Reports a SwiftUI screen id from appear to disappear.
struct ScreenIdModifier: ViewModifier {
    let id: String
    @State private var token = UUID()
    @State private var marker: FrameMarkerView?

    func body(content: Content) -> some View {
        content
            .background(MarkerReader(marker: $marker).allowsHitTesting(false).accessibilityHidden(true))
            .onAppear { EziRuntime.screens.appear(token: token, id: id, marker: marker) }
            .onChange(of: id) { newId in EziRuntime.screens.appear(token: token, id: newId, marker: marker) }
            .onChange(of: marker) { newMarker in EziRuntime.screens.appear(token: token, id: id, marker: newMarker) }
            .onDisappear { EziRuntime.screens.disappear(token: token) }
    }

    private struct MarkerReader: UIViewRepresentable {
        @Binding var marker: FrameMarkerView?

        func makeUIView(context: Context) -> FrameMarkerView {
            let view = FrameMarkerView(frame: .zero)
            let binding = $marker
            DispatchQueue.main.async { binding.wrappedValue = view }
            return view
        }

        func updateUIView(_ uiView: FrameMarkerView, context: Context) {}
    }
}

public extension View {
    /// Names this screen for ezi-comments threads while it is shown, for example
    /// `.eziScreen("checkout")`. Without it the top view controller's class name is used.
    func eziScreen(_ id: String) -> some View {
        modifier(ScreenIdModifier(id: id))
    }
}
