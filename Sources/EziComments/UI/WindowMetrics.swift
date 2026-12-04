import SwiftUI
import UIKit

/// The review window's safe area and the part of it the soft keyboard covers. The keyboard
/// is read from UIKit, so a docked keyboard lifts the bar, while a floating or split iPad
/// keyboard and a hardware keyboard (no soft keyboard) leave the layout unchanged.
@MainActor
final class WindowMetrics: ObservableObject {
    @Published private(set) var safeArea: UIEdgeInsets = .zero
    /// Points the docked keyboard covers at the bottom of the window.
    @Published private(set) var keyboardOverlap: CGFloat = 0
    /// The keyboard's animation length, so the bar and canvas move with it.
    private(set) var keyboardDuration: TimeInterval = 0.25

    weak var window: UIWindow?
    private var observers: [NSObjectProtocol] = []

    init(center: NotificationCenter = .default) {
        let frameChange = center.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main
        ) { [weak self] note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
            MainActor.assumeIsolated { self?.keyboardChanged(screenFrame: frame, duration: duration) }
        }
        let hide = center.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main
        ) { [weak self] note in
            let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
            MainActor.assumeIsolated { self?.keyboardChanged(screenFrame: nil, duration: duration) }
        }
        observers = [frameChange, hide]
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    func setSafeArea(_ insets: UIEdgeInsets) {
        if insets != safeArea { safeArea = insets }
    }

    private func keyboardChanged(screenFrame: CGRect?, duration: Double?) {
        if let duration, duration > 0 { keyboardDuration = duration }
        let overlap = screenFrame.flatMap { frame in window.map { Self.overlap(keyboard: frame, in: $0) } } ?? 0
        guard overlap != keyboardOverlap else { return }
        withAnimation(.easeOut(duration: keyboardDuration)) { keyboardOverlap = overlap }
    }

    /// The docked keyboard's height inside `window`; zero for a floating or undocked keyboard.
    static func overlap(keyboard screenFrame: CGRect, in window: UIWindow) -> CGFloat {
        guard !screenFrame.isEmpty else { return 0 }
        let coordinateSpace = window.windowScene?.screen.coordinateSpace ?? UIScreen.main.coordinateSpace
        let frame = coordinateSpace.convert(screenFrame, to: window)
        return overlap(keyboard: frame, bounds: window.bounds)
    }

    /// The overlap of a keyboard frame given in window coordinates: only a keyboard that
    /// reaches the window's bottom edge is docked.
    static func overlap(keyboard frame: CGRect, bounds: CGRect) -> CGFloat {
        guard frame.maxY >= bounds.maxY - 1, frame.minY < bounds.maxY,
              frame.maxX > bounds.minX, frame.minX < bounds.maxX
        else { return 0 }
        return max(0, bounds.maxY - frame.minY)
    }
}

/// Hosts the review UI and reports the window's safe area, which SwiftUI would otherwise
/// mix with the keyboard.
final class ReviewHostingController: UIHostingController<AnyView> {
    let metrics: WindowMetrics

    init(rootView: AnyView, metrics: WindowMetrics) {
        self.metrics = metrics
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        metrics.setSafeArea(view.safeAreaInsets)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        metrics.setSafeArea(view.safeAreaInsets)
    }
}

// MARK: - Measuring

extension View {
    /// Reports the view's rendered size when it appears and whenever it changes.
    func readSize(_ onChange: @escaping (CGSize) -> Void) -> some View {
        background(GeometryReader { proxy in
            Color.clear
                .onAppear { onChange(proxy.size) }
                .onChange(of: proxy.size) { onChange($0) }
        })
    }
}

// MARK: - Sign-in fields

/// A UIKit text field for the sign-in steps, so the keyboard type, content type and
/// one-time-code autofill are set exactly (and tested) on the field the keyboard serves.
struct SignInTextField: UIViewRepresentable {
    enum Kind {
        case email
        case oneTimeCode
    }

    let kind: Kind
    let text: String
    let placeholder: String
    let accessibilityLabel: String
    let accessibilityIdentifier: String
    let isFocused: Bool
    let onChange: (String) -> Void
    let onFocusChange: (Bool) -> Void
    let onSubmit: () -> Void

    /// Applies the keyboard settings of `kind`.
    static func configure(_ field: UITextField, kind: Kind) {
        switch kind {
        case .email:
            field.keyboardType = .emailAddress
            field.textContentType = .username
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            field.returnKeyType = .send
        case .oneTimeCode:
            field.keyboardType = .numberPad
            field.textContentType = .oneTimeCode
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            // The six cells draw the digits; the field itself stays invisible.
            field.textColor = .clear
            field.tintColor = .clear
        }
        field.smartInsertDeleteType = .no
    }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        Self.configure(field, kind: kind)
        field.delegate = context.coordinator
        field.font = UIFont.preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.textColor = kind == .email ? Palette.uiText : .clear
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.placeholder = placeholder
        field.accessibilityLabel = accessibilityLabel
        field.accessibilityIdentifier = accessibilityIdentifier
        if isFocused, !field.isFirstResponder {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        } else if !isFocused, field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SignInTextField

        init(_ parent: SignInTextField) {
            self.parent = parent
        }

        @objc func changed(_ field: UITextField) {
            parent.onChange(field.text ?? "")
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            parent.onFocusChange(true)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            parent.onFocusChange(false)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}

extension Palette {
    static let uiText = EziTokens.Colors.text.uiColor
}
