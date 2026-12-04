import UIKit

/// The optional floating launcher: the Ezi Comments mark tile as a 44 pt button in its own
/// window. The reviewer drags it anywhere inside the safe area; it stays where it is dropped
/// (no snapping), its place is remembered per project as fractions of the safe area, and it
/// rises above the soft keyboard while that is open. Touches outside the button fall through
/// to the host, and the window never becomes key, so the host's keyboard focus is untouched.
/// The runtime hides it before every capture, so it never appears in a screenshot.
@MainActor
final class LauncherWindow: EziWindow, UIGestureRecognizerDelegate {
    static let buttonSize = CGFloat(EziTokens.ControlHeight.base)
    static let windowLevel = UIWindow.Level.alert
    /// Distance kept from the safe area edges.
    static let margin = CGFloat(EziTokens.Spacing.s4)
    /// Distance kept above the soft keyboard.
    static let keyboardGap = CGFloat(EziTokens.Spacing.s2)

    let button = LauncherButton(type: .custom)
    private(set) var placement: ChromePlacement
    private let onTap: @MainActor () -> Void
    private let announce: @MainActor (String) -> Void
    /// The button's top-left corner while it is dragged.
    private var dragOrigin: CGPoint?
    private var dragStart: CGPoint = .zero
    /// Where the finger went down, so the button follows it from there (the pan's own
    /// translation leaves out the first few points of movement).
    private var touchDown: CGPoint?
    /// Points the docked soft keyboard covers at the bottom of this window.
    private(set) var keyboardOverlap: CGFloat = 0

    init(
        windowScene: UIWindowScene,
        placement: ChromePlacement,
        notificationCenter: NotificationCenter = .default,
        announce: @escaping @MainActor (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) },
        onTap: @escaping @MainActor () -> Void
    ) {
        self.placement = placement
        self.onTap = onTap
        self.announce = announce
        super.init(windowScene: windowScene)
        windowLevel = Self.windowLevel
        backgroundColor = .clear
        configureButton()
        // Selector observers are removed when the window goes away.
        notificationCenter.addObserver(
            self, selector: #selector(keyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil
        )
        notificationCenter.addObserver(
            self, selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil
        )
        isHidden = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var canBecomeKey: Bool { false }

    /// Only the button takes touches; everything else reaches the host window below.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !button.isHidden && button.frame.contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeButton()
    }

    /// Shows the launcher at another placement (the state gallery uses an in-memory one).
    func use(_ placement: ChromePlacement) {
        self.placement = placement
        setNeedsLayout()
    }

    // MARK: Placement

    /// The safe area less the margin, where the button may sit.
    var area: FloatArea {
        let bounds = bounds.inset(by: safeAreaInsets).insetBy(dx: Self.margin, dy: Self.margin)
        return FloatArea(bounds: bounds, size: CGSize(width: Self.buttonSize, height: Self.buttonSize))
    }

    /// The button's lowest edge: above the keyboard while it is open.
    var floor: CGFloat {
        keyboardOverlap > 0 ? bounds.maxY - keyboardOverlap - Self.keyboardGap : .infinity
    }

    private func placeButton() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let origin = dragOrigin ?? area.placed(placement.launcher, floor: floor)
        button.frame = CGRect(origin: origin, size: CGSize(width: Self.buttonSize, height: Self.buttonSize))
    }

    private func move(to fraction: CGPoint) {
        placement.moveLauncher(fraction)
        setNeedsLayout()
        layoutIfNeeded()
        announce(Strings.moveAnnounce(area.regionName(placement.launcher)))
    }

    // MARK: Button

    private func configureButton() {
        button.bounds.size = CGSize(width: Self.buttonSize, height: Self.buttonSize)
        button.accessibilityLabel = "Review this screen"
        button.accessibilityHint = "Opens ezi-comments to comment on this screen"
        button.accessibilityIdentifier = "ezi-comments.launcher"
        button.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: Strings.actionMoveTop) { [weak self] _ in
                guard let self else { return false }
                move(to: CGPoint(x: placement.launcher.x, y: 0))
                return true
            },
            UIAccessibilityCustomAction(name: Strings.actionMoveBottom) { [weak self] _ in
                guard let self else { return false }
                move(to: CGPoint(x: placement.launcher.x, y: 1))
                return true
            },
        ]
        button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.delegate = self
        button.addGestureRecognizer(pan)
        button.isPointerInteractionEnabled = true
        addSubview(button)
    }

    @objc private func tapped() {
        onTap()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touchDown = touch.location(in: self)
        return true
    }

    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            dragStart = button.frame.origin
            dragOrigin = dragStart
            button.isLifted = true
        case .changed:
            dragOrigin = draggedOrigin(gesture)
            placeButton()
        case .ended, .cancelled, .failed:
            button.isLifted = false
            guard dragOrigin != nil else { return }
            // The last touch can move after the last change; drop where the finger lifted.
            let dropped = draggedOrigin(gesture)
            dragOrigin = nil
            move(to: area.fraction(of: dropped, previous: placement.launcher))
        default:
            break
        }
    }

    private func draggedOrigin(_ gesture: UIPanGestureRecognizer) -> CGPoint {
        let location = gesture.location(in: self)
        let start = touchDown ?? location
        return area.clamp(CGPoint(x: dragStart.x + location.x - start.x, y: dragStart.y + location.y - start.y), floor: floor)
    }

    /// Drops the button at `origin` as a finished drag would (unit tests drive this).
    func drop(at origin: CGPoint) {
        move(to: area.fraction(of: area.clamp(origin, floor: floor), previous: placement.launcher))
    }

    // MARK: Keyboard

    @objc private func keyboardWillChangeFrame(_ note: Notification) {
        let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        keyboardChanged(screenFrame: frame, duration: Self.duration(note))
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        keyboardChanged(screenFrame: nil, duration: Self.duration(note))
    }

    private static func duration(_ note: Notification) -> TimeInterval {
        note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
    }

    /// Lifts the button above a docked keyboard (a floating or hardware keyboard leaves it in
    /// place) and returns it to its stored place when the keyboard closes.
    func keyboardChanged(screenFrame: CGRect?, duration: TimeInterval = 0) {
        let overlap = screenFrame.map { WindowMetrics.overlap(keyboard: $0, in: self) } ?? 0
        guard overlap != keyboardOverlap else { return }
        keyboardOverlap = overlap
        guard duration > 0 else {
            placeButton()
            return
        }
        UIView.animate(withDuration: duration) { self.placeButton() }
    }
}

/// The launcher's face: the Ezi Comments mark tile with the token edge (`capsuleBorder`) and
/// soft shadow (`capsuleShadow`), redrawn when the appearance changes.
final class LauncherButton: UIButton {
    /// Doubles the shadow while the reviewer drags the button.
    var isLifted = false {
        didSet { applyShadow() }
    }

    /// The mark tile; an image view rather than the button image, so a press does not dim it.
    let face = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        face.isUserInteractionEnabled = false
        addSubview(face)
        layer.cornerRadius = LauncherWindow.buttonSize * 8 / BrandMarkArtwork.unit
        layer.cornerCurve = .circular
        layer.borderWidth = CGFloat(EziTokens.Capsule.borderWidth)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        face.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.userInterfaceStyle != previousTraitCollection?.userInterfaceStyle {
            applyAppearance()
        }
    }

    var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    private func applyAppearance() {
        face.image = BrandMarkArtwork.image(size: LauncherWindow.buttonSize, dark: isDark)
        layer.borderColor = UIColor(argb: isDark ? EziTokens.Colors.capsuleBorder.dark : EziTokens.Colors.capsuleBorder.light).cgColor
        applyShadow()
    }

    private func applyShadow() {
        let reach: CGFloat = isLifted ? 2 : 1
        layer.shadowColor = UIColor(argb: isDark ? EziTokens.Colors.capsuleShadow.dark : EziTokens.Colors.capsuleShadow.light).cgColor
        layer.shadowOpacity = 1
        layer.shadowRadius = CGFloat(EziTokens.Capsule.shadowBlur) / 2 * reach
        layer.shadowOffset = CGSize(width: 0, height: CGFloat(EziTokens.Capsule.shadowOffsetY) * reach)
    }
}
