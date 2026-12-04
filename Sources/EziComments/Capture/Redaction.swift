import SwiftUI
import UIKit

/// Views the host asked to mask in screenshots. Held weakly, so a view leaves the list when
/// it is deallocated; the host never has to unregister a view it throws away.
@MainActor
final class RedactionRegistry {
    private let views = NSHashTable<UIView>.weakObjects()

    func add(_ view: UIView) {
        views.add(view)
    }

    func remove(_ view: UIView) {
        views.remove(view)
    }

    var registeredViews: [UIView] {
        views.allObjects
    }

    /// The frames, in `reference` coordinates, of registered views that sit in one of
    /// `windows`. Hidden views are still masked: masking too much never leaks content.
    func rects(in windows: [UIWindow], reference: UIWindow) -> [CGRect] {
        registeredViews.compactMap { view in
            guard let window = view.window, windows.contains(where: { $0 === window }) else { return nil }
            let rect = view.convert(view.bounds, to: reference)
            return rect.isEmpty || rect.isNull ? nil : rect
        }
    }
}

/// A transparent UIKit view placed behind SwiftUI content, so the content's frame in its
/// window is known to UIKit code (redaction and screen scoping).
final class FrameMarkerView: UIView {
    var onWindowChange: ((FrameMarkerView) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onWindowChange?(self)
    }
}

/// Registers its marker view for masking while it exists.
struct RedactionMarker: UIViewRepresentable {
    func makeUIView(context: Context) -> FrameMarkerView {
        let view = FrameMarkerView(frame: .zero)
        EziRuntime.redactions.add(view)
        return view
    }

    func updateUIView(_ uiView: FrameMarkerView, context: Context) {}

    static func dismantleUIView(_ uiView: FrameMarkerView, coordinator: ()) {
        EziRuntime.redactions.remove(uiView)
    }
}

public extension View {
    /// Masks this view with an opaque block in ezi-comments screenshots, for balances,
    /// personal data and anything else reviewers must not see.
    func eziRedacted() -> some View {
        background(RedactionMarker().allowsHitTesting(false).accessibilityHidden(true))
    }
}
