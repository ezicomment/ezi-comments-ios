import SwiftUI
import UIKit

// MARK: - Floating chrome

/// What the floating container gives the capsule or the collapsed mark it places: whether a
/// finger is dragging it, the drag itself, and the VoiceOver alternatives to dragging.
@MainActor
struct ChromeDrag {
    var dragging = false
    var changed: (CGSize) -> Void = { _ in }
    /// The drop, with the final translation (the last touch can move after the last change).
    var ended: (CGSize) -> Void = { _ in }
    var moveToTop: () -> Void = {}
    var moveToBottom: () -> Void = {}

    /// The handle's drag. The global space keeps the translation steady while the control
    /// moves under the finger.
    var gesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { changed($0.translation) }
            .onEnded { ended($0.translation) }
    }
}

/// The narrow-window label rules of the capsule: below 400 pt (and beside the tablet side
/// panel) the product name hides, the screen id truncates first, signed out the pill reads
/// "Sign in", and the Comment toggle drops its icon. Comment, Done and Collapse never truncate.
enum CapsuleLabels {
    static func isNarrow(canvasWidth: CGFloat, sidePanelOpen: Bool) -> Bool {
        sidePanelOpen || canvasWidth < Metrics.narrowCapsuleWidth
    }

    static func showsProductName(narrow: Bool) -> Bool { !narrow }
    static func signInTitle(narrow: Bool) -> String { narrow ? Strings.capsuleSignInShort : Strings.capsuleSignIn }
    static func showsModeIcon(narrow: Bool) -> Bool { !narrow }
}

/// The six-dot grip at the leading end of the capsule's handle.
struct GripDots: View {
    var body: some View {
        Canvas { context, _ in
            for column in [1.2, 4.8] {
                for row in [2.0, 7.0, 12.0] {
                    context.fill(Path(ellipseIn: CGRect(x: column - 1.2, y: row - 1.2, width: 2.4, height: 2.4)),
                                 with: .color(Palette.textSubtle))
                }
            }
        }
        .frame(width: 6, height: 14)
        .accessibilityHidden(true)
    }
}

// MARK: - Capsule

/// The only persistent chrome: the handle (grip, Ezi Comments mark and screen id) that drags
/// it, the comment count (or "Sign in to see comments", or the 1x chip while zoomed), the
/// Comment mode toggle, Done and Collapse.
struct CapsuleBar: View {
    @ObservedObject var model: ReviewModel
    let narrow: Bool
    /// Phones (compact width): the icon-only capsule.
    var compact = false
    var drag = ChromeDrag()

    var body: some View {
        HStack(spacing: 2) {
            if compact {
                compactHandle
                if model.isZoomed || model.listLoad == .failed || model.auth == .checking { status }
                compactModeToggle
                collapseButton
                compactDoneButton
            } else {
                handle
                status
                modeToggle
                doneButton
                collapseButton
            }
        }
        .padding(.leading, compact ? 6 : narrow ? 8 : 10)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .frame(minHeight: Metrics.capsuleHeight)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(Palette.surface.opacity(0.82)))
        )
        .overlay(Capsule().strokeBorder(Palette.capsuleBorder, lineWidth: Metrics.capsuleBorderWidth))
        .contentShape(Capsule())
        .chromeShadow(lifted: drag.dragging)
        .scaleEffect(drag.dragging ? 1.03 : 1)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ezi.capsule")
    }

    /// Grip, mark and screen id: the only part that drags the capsule, so the buttons keep
    /// their single tap.
    private var handle: some View {
        HStack(spacing: 7) {
            GripDots()
            BrandMark(size: 28)
            VStack(alignment: .leading, spacing: 0) {
                if CapsuleLabels.showsProductName(narrow: narrow) {
                    Text(Strings.brandName)
                        .font(.system(size: 11))
                        .foregroundColor(Palette.textMuted)
                        .lineLimit(1)
                }
                Text(model.session.screenId)
                    .font(.system(.footnote, design: .monospaced).weight(.semibold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.tap, alignment: .leading)
        .layoutPriority(-1)
        .contentShape(Rectangle())
        .gesture(drag.gesture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Strings.capsuleLabel(model.session.screenId)))
        .accessibilityHint(Text(Strings.capsuleHandleHint))
        .accessibilityAction(named: Text(Strings.actionMoveTop)) { drag.moveToTop() }
        .accessibilityAction(named: Text(Strings.actionMoveBottom)) { drag.moveToBottom() }
        .accessibilityAction(named: Text(Strings.capsuleCollapse)) { model.setCapsuleCollapsed(true) }
        .accessibilityIdentifier("ezi.capsule.handle")
        .accessibilityShowsLargeContentViewer {
            Text(model.session.screenId)
        }
    }

    // MARK: Compact (icon-only) capsule

    /// The phone handle: grip and the mark with the count badge. The mark opens the list
    /// (signed out, the in-bar sign-in); a drag from the grip or the mark moves the capsule.
    private var compactHandle: some View {
        HStack(spacing: 0) {
            GripDots()
                .frame(width: 14, height: Metrics.tap)
                .contentShape(Rectangle())
                .gesture(drag.gesture)
            BrandMark(size: 28)
                .overlay(alignment: .topTrailing) { CapsuleBadge(count: markCount) }
                .frame(width: Metrics.tap, height: Metrics.tap)
                .contentShape(Rectangle())
                .gesture(drag.gesture.exclusively(before: TapGesture().onEnded { markTapped() }))
                .pointerHover()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(markLabel))
                .accessibilityHint(Text(Strings.capsuleHandleHint))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { markTapped() }
                .accessibilityAction(named: Text(Strings.actionMoveTop)) { drag.moveToTop() }
                .accessibilityAction(named: Text(Strings.actionMoveBottom)) { drag.moveToBottom() }
                .accessibilityAction(named: Text(Strings.capsuleCollapse)) { model.setCapsuleCollapsed(true) }
                .accessibilityIdentifier(model.auth.isSignedIn ? "ezi.capsule.count" : "ezi.capsule.signIn")
                .accessibilityShowsLargeContentViewer { Label(markLabel, systemImage: "bubble.left") }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ezi.capsule.handle")
    }

    /// The badge: the comment count signed in, a lock signed out, none while checking.
    private var markCount: CapsuleBadge.Content? {
        switch model.auth {
        case .signedIn: return .count(model.threads.count)
        case .signedOut: return .locked
        case .checking: return nil
        }
    }

    private var markLabel: String {
        model.auth.isSignedIn ? Strings.capsuleMarkLabel(model.threads.count) : Strings.capsuleSignIn
    }

    private func markTapped() {
        if model.auth.isSignedIn {
            model.openList()
        } else if model.auth == .signedOut {
            model.startSignIn(reauth: false)
        }
    }

    private var compactModeToggle: some View {
        let on = model.commentMode
        return Button {
            model.setCommentMode(!on)
        } label: {
            Image(systemName: on ? "plus.bubble.fill" : "plus.bubble")
                .font(.body.weight(.semibold))
                .foregroundColor(on ? Palette.onAccent : Palette.accentText)
                .frame(width: Metrics.tap, height: Metrics.tap)
                .background(Circle().fill(on ? Palette.accent : Palette.accentSoft))
        }
        .buttonStyle(.plain)
        .pointerHover()
        .accessibilityLabel(Text(Strings.capsuleModeLabel))
        .accessibilityValue(Text(on ? "On" : "Off"))
        .accessibilityHint(Text(Strings.capsuleModeHint))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Label(Strings.capsuleModeLabel, systemImage: "plus.bubble") }
        .accessibilityIdentifier("ezi.capsule.mode")
    }

    private var compactDoneButton: some View {
        Button {
            model.requestClose()
        } label: {
            Image(systemName: "xmark")
                .font(.body.weight(.semibold))
                .foregroundColor(Palette.text)
                .frame(width: Metrics.tap, height: Metrics.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerHover()
        .accessibilityLabel(Text(Strings.done))
        .accessibilityHint(Text("Closes the review and returns to the app"))
        .accessibilityShowsLargeContentViewer { Label(Strings.done, systemImage: "xmark") }
        .accessibilityIdentifier("ezi.capsule.done")
        .discardDialog(model)
    }

    private var collapseButton: some View {
        Button {
            model.setCapsuleCollapsed(true)
        } label: {
            Image(systemName: "arrow.up.right.and.arrow.down.left")
                .font(.footnote.weight(.semibold))
                .foregroundColor(Palette.textMuted)
                .frame(width: Metrics.tap, height: Metrics.tap)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerHover()
        .accessibilityLabel(Text(Strings.capsuleCollapse))
        .accessibilityShowsLargeContentViewer {
            Label(Strings.capsuleCollapse, systemImage: "arrow.up.right.and.arrow.down.left")
        }
        .accessibilityIdentifier("ezi.capsule.collapse")
    }

    @ViewBuilder
    private var status: some View {
        if model.isZoomed {
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { model.resetZoom() }
            } label: {
                Text(Strings.zoomReset)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundColor(Palette.accentText)
                    .padding(.horizontal, 10)
                    .frame(minWidth: Metrics.tap, minHeight: Metrics.tap)
                    .background(Capsule().fill(Palette.accentSoft))
            }
            .buttonStyle(.plain)
            .pointerHover()
            .accessibilityLabel(Text(Strings.zoomResetLabel(model.geometry.zoom)))
            .accessibilityIdentifier("ezi.capsule.zoomReset")
        } else if model.auth == .signedOut, model.listLoad != .failed {
            Button {
                model.startSignIn(reauth: false)
            } label: {
                Text(CapsuleLabels.signInTitle(narrow: narrow))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.accentText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(narrow ? 1 : 2)
                    .fixedSize(horizontal: narrow, vertical: true)
                    .frame(maxWidth: narrow ? nil : 86, alignment: .leading)
                    .padding(.horizontal, narrow ? 8 : 9)
                    .frame(minHeight: Metrics.tap)
                    .background(Capsule().fill(Palette.accentSoft))
            }
            .buttonStyle(.plain)
            .pointerHover()
            .accessibilityLabel(Text(Strings.capsuleSignIn))
            .accessibilityHint(Text(Strings.capsuleSignInHint))
            .accessibilityIdentifier("ezi.capsule.signIn")
        } else if model.listLoad == .failed {
            Button {
                Task { await model.start() }
            } label: {
                Image(systemName: "wifi.slash")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(Palette.danger)
                    .frame(minWidth: Metrics.tap, minHeight: Metrics.tap)
                    .background(Capsule().fill(Palette.surfaceSunken))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(Strings.listErrorTitle))
            .accessibilityHint(Text(Strings.retry))
            .accessibilityIdentifier("ezi.capsule.offline")
        } else if model.auth == .checking {
            ProgressView()
                .frame(minWidth: Metrics.tap, minHeight: Metrics.tap)
                .accessibilityLabel(Text(Strings.listLoading))
        } else {
            Button {
                model.openList()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "bubble.left")
                        .font(.footnote.weight(.semibold))
                    Text("\(model.threads.count)")
                        .monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Palette.text)
                .padding(.horizontal, 8)
                .frame(minWidth: Metrics.tap, minHeight: Metrics.tap)
                .background(Capsule().fill(Palette.surfaceSunken))
            }
            .buttonStyle(.plain)
            .pointerHover()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(Strings.capsuleCountLabel(model.threads.count)))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("ezi.capsule.count")
        }
    }

    private var modeToggle: some View {
        let on = model.commentMode
        return Button {
            model.setCommentMode(!on)
        } label: {
            HStack(spacing: 6) {
                if CapsuleLabels.showsModeIcon(narrow: narrow) {
                    Image(systemName: "plus.bubble")
                        .font(.footnote.weight(.semibold))
                }
                Text(Strings.capsuleMode)
                    .fixedSize()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(on ? Palette.onAccent : Palette.text)
            .lineLimit(1)
            .padding(.horizontal, narrow ? 8 : 10)
            .frame(minWidth: Metrics.tap, minHeight: Metrics.tap)
            .background(Capsule().fill(on ? Palette.accent : Palette.surfaceSunken))
        }
        .buttonStyle(.plain)
        .pointerHover()
        .accessibilityValue(Text(on ? "On" : "Off"))
        .accessibilityHint(Text(Strings.capsuleModeHint))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("ezi.capsule.mode")
    }

    private var doneButton: some View {
        Button {
            model.requestClose()
        } label: {
            Text(Strings.done)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Palette.accentText)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, narrow ? 6 : 8)
                .frame(minWidth: Metrics.tap, minHeight: Metrics.tap)
        }
        .buttonStyle(.plain)
        .pointerHover()
        .accessibilityHint(Text("Closes the review and returns to the app"))
        .accessibilityIdentifier("ezi.capsule.done")
        .discardDialog(model)
    }
}

private extension View {
    /// "Discard comment?" when Done is tapped with unsent text.
    func discardDialog(_ model: ReviewModel) -> some View {
        modifier(DiscardDialog(model: model))
    }
}

private struct DiscardDialog: ViewModifier {
    @ObservedObject var model: ReviewModel

    func body(content: Content) -> some View {
        content.confirmationDialog(
            Text(Strings.discardTitle),
            isPresented: $model.confirmingDiscard,
            titleVisibility: .visible
        ) {
            Button(Strings.discardConfirm, role: .destructive) { model.discardAndClose() }
            Button(Strings.discardKeep, role: .cancel) {}
        } message: {
            Text(Strings.discardBody)
        }
    }
}

/// The badge on the mark: the comment count, or a small lock while signed out.
struct CapsuleBadge: View {
    enum Content: Equatable {
        case count(Int)
        case locked
    }

    let count: Content?

    var body: some View {
        if let count {
            Group {
                switch count {
                case let .count(value):
                    Text("\(value)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                case .locked:
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .foregroundColor(Palette.onAccent)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 20)
            .background(Capsule().fill(Palette.accent))
            .background(Capsule().fill(Palette.surface).padding(-2))
            .offset(x: 6, y: -6)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Collapsed capsule

/// The collapsed capsule: the mark alone in a round 44 pt button with the comment count as a
/// badge (none while signed out). A tap expands it; it drags like the capsule and keeps its
/// own position.
struct CollapsedMark: View {
    @ObservedObject var model: ReviewModel
    var drag = ChromeDrag()

    private var count: Int? { model.auth.isSignedIn ? model.threads.count : nil }

    var body: some View {
        BrandMark(size: 28)
            .frame(width: Metrics.collapsedMarkSize, height: Metrics.collapsedMarkSize)
            .background(
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().fill(Palette.surface.opacity(0.82)))
            )
            .overlay(Circle().strokeBorder(Palette.capsuleBorder, lineWidth: Metrics.capsuleBorderWidth))
            .overlay(alignment: .topTrailing) { badge }
            .contentShape(Circle())
            .chromeShadow(lifted: drag.dragging)
            .scaleEffect(drag.dragging ? 1.03 : 1)
            .gesture(drag.gesture.exclusively(before: TapGesture().onEnded { expand() }))
            .pointerHover()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(Strings.capsuleCollapsedLabel(count)))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { expand() }
            .accessibilityAction(named: Text(Strings.actionMoveTop)) { drag.moveToTop() }
            .accessibilityAction(named: Text(Strings.actionMoveBottom)) { drag.moveToBottom() }
            .accessibilityAction(named: Text(Strings.capsuleExpand)) { expand() }
            .accessibilityIdentifier("ezi.capsule.expand")
    }

    private var badge: some View {
        CapsuleBadge(count: count.map { .count($0) })
    }

    private func expand() {
        model.setCapsuleCollapsed(false)
    }
}

// MARK: - Toast

/// Bottom-centre messages; announced through the model as they appear.
struct ToastView: View {
    @ObservedObject var model: ReviewModel
    let toast: ReviewToast

    var body: some View {
        HStack(spacing: 10) {
            switch toast {
            case .modeHint:
                Image(systemName: "hand.tap")
                Text(Strings.modeHint).fontWeight(.medium)
            case .cornerSelected:
                Text(Strings.cornerSelected).fontWeight(.medium)
            case .posted:
                Image(systemName: "checkmark.circle")
                Text(Strings.posted)
            case let .uploadFailed(threadId):
                Image(systemName: "exclamationmark.circle")
                Text(Strings.uploadFailed)
                action(Strings.retry, id: "ezi.toast.retry") { Task { await model.retryUpload(threadId: threadId) } }
            case .listFailed:
                Image(systemName: "wifi.slash")
                VStack(alignment: .leading, spacing: 2) {
                    Text(Strings.listErrorTitle).fontWeight(.semibold)
                    Text(Strings.listErrorBody)
                }
                action(Strings.retry, id: "ezi.toast.retry") { Task { await model.start() } }
            case .signOutFailed:
                Image(systemName: "rectangle.portrait.and.arrow.right")
                Text(Strings.signOutFailed)
            }
        }
        .font(.subheadline)
        .foregroundColor(Palette.inverseText)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, isPill ? 18 : 16)
        .padding(.vertical, isPill ? 10 : 12)
        .background(
            RoundedRectangle(cornerRadius: isPill ? 999 : Metrics.toastRadius, style: .continuous)
                .fill(Palette.inverseSurface)
        )
        .overlayShadow()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ezi.toast")
    }

    private var isPill: Bool { toast == .modeHint || toast == .cornerSelected }

    private func action(_ title: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .fontWeight(.semibold)
                .foregroundColor(Palette.accentSoft)
                .padding(.horizontal, 6)
                .frame(minHeight: Metrics.tap)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: - Notes, chips, avatars

/// A calm notice inside the bar, the popover or the card.
struct NoteView<Actions: View>: View {
    enum Tone { case neutral, info, danger }

    let tone: Tone
    let symbol: String
    var title: String?
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundColor(iconColor)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let title {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(Palette.text)
                }
                Text(message)
                    .font(.footnote)
                    .foregroundColor(Palette.textMuted)
                actions()
                    .padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(background))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ezi.note")
    }

    private var background: Color {
        switch tone {
        case .neutral: return Palette.surfaceSunken
        case .info: return Palette.infoSoft
        case .danger: return Palette.dangerSoft
        }
    }

    private var iconColor: Color {
        switch tone {
        case .neutral: return Palette.textMuted
        case .info: return Palette.info
        case .danger: return Palette.danger
        }
    }
}

extension NoteView where Actions == EmptyView {
    init(tone: Tone, symbol: String, title: String? = nil, message: String) {
        self.init(tone: tone, symbol: symbol, title: title, message: message, actions: { EmptyView() })
    }
}

struct StatusChip: View {
    let resolved: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle().frame(width: 6, height: 6)
            Text(resolved ? Strings.statusResolved : Strings.statusOpen)
        }
        .font(.caption.weight(.medium))
        .foregroundColor(resolved ? Palette.textMuted : Palette.success)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Capsule().fill(resolved ? Palette.surfaceSunken : Palette.successSoft))
        .fixedSize()
    }
}

/// The small pin shown in the card header and the list rows.
struct PinMini: View {
    let number: Int?
    let resolved: Bool
    var draft = false

    var body: some View {
        ZStack {
            PinShape()
                .fill(resolved || draft ? Palette.surface : Palette.pinOpen)
                .overlay(PinShape().stroke(draft ? Palette.pinOpen : resolved ? Palette.pinResolved : .clear, lineWidth: draft ? 2.5 : 2))
            if draft {
                Circle().fill(Palette.pinOpen).frame(width: 8, height: 8)
            } else {
                Text(number.map(String.init) ?? "")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(resolved ? Palette.textMuted : Palette.onPin)
            }
        }
        .frame(width: 26, height: 26)
        .accessibilityHidden(true)
    }
}

/// Initials in a tinted circle; the tint is chosen from the name so a person keeps a colour.
/// A deleted account gets the struck-through person glyph instead, with no initials or tint.
struct AvatarView: View {
    let name: String
    var size: CGFloat = 28
    var deleted = false

    var body: some View {
        if deleted {
            DeletedAvatarView(size: size)
        } else {
            initialsAvatar
        }
    }

    private var initialsAvatar: some View {
        let tint = Self.tint(for: name)
        return Text(Self.initials(name))
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(tint.text)
            .frame(width: size, height: size)
            .background(Circle().fill(tint.background))
            .accessibilityHidden(true)
    }

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace }).prefix(2)
        let letters = words.compactMap(\.first).map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "?" : letters
    }

    static func tint(for name: String) -> (background: Color, text: Color) {
        let tints: [(Color, Color)] = [
            (Palette.accentSoft, Palette.accentText),
            (Palette.successSoft, Palette.success),
            (Palette.infoSoft, Palette.info),
        ]
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return tints[sum % tints.count]
    }
}

/// A deleted account's avatar: a neutral circle with the `person` symbol and one diagonal
/// stroke (with a gap in the surface colour). Decorative: "Deleted user" beside it is what
/// VoiceOver reads. The stroke runs top-left to bottom-right, as in the web glyph.
struct DeletedAvatarView: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            Circle().fill(Palette.surfaceSunken)
            Circle().strokeBorder(Palette.borderStrong, lineWidth: 1)
            Image(systemName: "person")
                .font(.system(size: size * 0.46, weight: .regular))
                .foregroundColor(Palette.textMuted)
            strike.stroke(Palette.surfaceSunken, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
            strike.stroke(Palette.textMuted, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// The 24-unit glyph fills 72% of the circle; the stroke runs from (3, 3) to (21, 21).
    private var strike: Path {
        let unit = size * 0.72 / 24
        let inset = size * 0.14
        var path = Path()
        path.move(to: CGPoint(x: inset + 3 * unit, y: inset + 3 * unit))
        path.addLine(to: CGPoint(x: inset + 21 * unit, y: inset + 21 * unit))
        return path
    }
}

/// An author's name: the display name in semibold, or "Deleted user" muted at medium weight
/// (never struck through) for a deleted account.
struct AuthorNameText: View {
    let author: Author
    var font: Font = .subheadline

    var body: some View {
        HStack(spacing: 6) {
            Text(author.displayName)
                .font(font.weight(author.deleted ? .medium : .semibold))
                .foregroundColor(author.deleted ? Palette.textMuted : Palette.text)
                .lineLimit(1)
            if author.isFormerMember {
                FormerMemberPill()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Strings.authorLabel(author)))
    }
}

extension Author {
    /// True when they left the workspace and still have an account (a deleted account shows no pill).
    var isFormerMember: Bool { formerMember && !deleted }
}

/// The neutral "Former member" pill after a name: 20 pt tall, hairline border, sunken surface.
/// The name truncates before the pill does.
struct FormerMemberPill: View {
    var body: some View {
        Text(Strings.formerMember)
            .font(.caption2.weight(.medium))
            .foregroundColor(Palette.textMuted)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(minHeight: 20)
            .background(Capsule().fill(Palette.surfaceSunken))
            .overlay(Capsule().strokeBorder(Palette.border, lineWidth: 1))
            .fixedSize()
            .layoutPriority(1)
            .accessibilityIdentifier("ezi.former-member")
    }
}

/// A line the service wrote (the approval reset): no avatar, centred between two hairlines, the
/// reset arrow, the text and the time, all muted. VoiceOver reads it as one piece of text.
struct EventLineView: View {
    let text: String
    let time: String

    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Palette.border).frame(height: 1).frame(minWidth: 16)
            HStack(spacing: 6) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.caption2)
                    .accessibilityHidden(true)
                Text(text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text(time)
                    .foregroundColor(Palette.textSubtle)
                    .lineLimit(1)
                    .fixedSize()
            }
            .font(.caption)
            .foregroundColor(Palette.textMuted)
            .frame(maxWidth: 300)
            // The text takes the width it needs first; the hairlines share what is left.
            .layoutPriority(1)
            Rectangle().fill(Palette.border).frame(height: 1).frame(minWidth: 16)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ezi.event-line")
    }
}

/// A comment an admin hid, as a reviewer sees it: a locked row with the eye-off icon and
/// "Hidden by an admin". Reviewers are not members, so there is no text, attachment or Reveal.
struct HiddenCommentRow: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "eye.slash")
                .font(.caption)
                .accessibilityHidden(true)
            Text(Strings.hiddenByAdmin)
                .font(.footnote)
            Spacer(minLength: 0)
        }
        .foregroundColor(Palette.textMuted)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: Metrics.tap, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.borderStrong, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ezi.hidden-row")
    }
}

/// The service's approval reset line. A kind a newer server adds renders as an ordinary comment.
let systemKindApprovalReset = "approval_reset"

// MARK: - Buttons and fields

struct PrimaryButtonStyle: ButtonStyle {
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundColor(enabled ? Palette.onAccent : Palette.textDisabled)
            .padding(.horizontal, 16)
            .frame(minWidth: 64, minHeight: Metrics.tap)
            .background(Capsule().fill(enabled ? Palette.accent : Palette.surfaceSunken))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }
}

/// The rounded field outline: accent border plus one soft ring when focused.
struct FieldChrome: ViewModifier {
    let focused: Bool
    var invalid = false
    var radius: CGFloat = Metrics.fieldRadius

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.surface))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(invalid ? Palette.danger : focused ? Palette.accent : Palette.borderField, lineWidth: 1)
            )
            .background(
                RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                    .fill(Palette.focusRing.opacity(focused ? 0.3 : 0))
                    .padding(-3)
            )
    }
}

// MARK: - Popover

/// A popover card anchored to a pin on regular-width windows, with its arrow on the pin.
struct PopoverCard<Content: View>: View {
    let placement: PopoverPlacement
    let arrowX: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(14)
            .frame(width: placement.frame.width, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Metrics.popoverRadius, style: .continuous)
                    .fill(Palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Metrics.popoverRadius, style: .continuous)
                    .stroke(Palette.borderStrong, lineWidth: 0.5)
            )
            .overlay(alignment: placement.side == .above ? .bottomLeading : .topLeading) {
                if placement.side != .docked {
                    Rectangle()
                        .fill(Palette.surface)
                        .frame(width: 16, height: 16)
                        .rotationEffect(.degrees(45))
                        .offset(x: min(max(arrowX - placement.frame.minX - 8, 16), placement.frame.width - 32),
                                y: placement.side == .above ? 8 : -8)
                }
            }
            .overlayShadow()
    }
}

// MARK: - Time

enum TimeLabel {
    static func date(_ iso: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        for parser in [fractional, plain] {
            if let date = parser.date(from: iso) { return date }
        }
        return nil
    }

    /// "09:12" today, "Yesterday", the weekday within a week, else the short date.
    static func short(_ iso: String, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date = date(iso) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.setLocalizedDateFormatFromTemplate("HH:mm")
            return formatter.string(from: date)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7, days >= 0 {
            formatter.setLocalizedDateFormatFromTemplate("EEE")
            return formatter.string(from: date)
        }
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: date)
    }
}
