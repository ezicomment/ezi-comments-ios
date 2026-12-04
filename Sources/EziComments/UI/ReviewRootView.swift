import SwiftUI
import UIKit

/// The review UI over the frozen canvas. Compact width (phones, Split View, Slide Over):
/// a composer bar docked above the keyboard and nonmodal sheets. Regular width: popovers
/// anchored to the pin and the list as a side panel on demand. The canvas only ever
/// translates to keep the pin visible; it scales only while the tablet list panel is open.
struct ReviewRootView: View {
    @ObservedObject var model: ReviewModel
    @ObservedObject var metrics: WindowMetrics
    @ObservedObject var placement: ChromePlacement
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: ReviewField?
    @State private var barHeight: CGFloat = 0
    @State private var barContentHeight: CGFloat = 0
    @State private var popoverSize = CGSize(width: Metrics.popoverWidth, height: 120)
    @State private var capsuleHeight: CGFloat = Metrics.capsuleHeight
    /// The icon-only phone capsule's measured width.
    @State private var compactCapsuleWidth: CGFloat = 216
    /// The capsule's (or the collapsed mark's) top-left corner while a finger drags it.
    @State private var chromeDrag: CGPoint?
    @State private var chromeDragStart: CGPoint?

    init(model: ReviewModel, metrics: WindowMetrics, placement: ChromePlacement? = nil) {
        self.model = model
        self.metrics = metrics
        self.placement = placement ?? model.placement
    }

    var body: some View {
        GeometryReader { proxy in
            screen(size: proxy.size)
        }
        .ignoresSafeArea()
        .onChange(of: focus) { field in
            if let field {
                if model.focusedField != field { model.focusedField = field }
            } else if model.focusedField == .comment || model.focusedField == .reply {
                model.focusedField = nil
            }
        }
        .onChange(of: model.focusedField) { field in
            let wanted: ReviewField? = (field == .comment || field == .reply) ? field : nil
            if focus != wanted { focus = wanted }
        }
        .onAppear {
            if model.focusedField == .comment || model.focusedField == .reply {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focus = model.focusedField }
            }
        }
    }

    // MARK: Layout

    private struct Frame {
        let size: CGSize
        let regular: Bool
        let safe: UIEdgeInsets
        let keyboard: CGFloat
        /// Top of the content below the capsule: the capsule's lower edge while it sits in the
        /// upper half, the top of the safe area while it sits in the lower half.
        let topLimit: CGFloat
        /// Bottom of the visible content: above the bar, sheet or keyboard, and above the
        /// capsule while it sits in the lower half.
        let contentBottom: CGFloat
        let panelOpen: Bool
        let usableWidth: CGFloat
        let sheetOpen: Bool
        let barOpen: Bool
        let bottomCover: CGFloat
        let sheetHeight: CGFloat
        /// Where the capsule or its collapsed mark may float, and where it sits.
        let chromeArea: FloatArea
        let chromeFraction: CGPoint
        let chromeFloor: CGFloat
        let chromeRect: CGRect
        let chromeOnTop: Bool
        let narrow: Bool
    }

    /// The capsule floats where the reviewer left it, as fractions of the safe area beside
    /// the tablet side panel, clamped on every layout. In the upper half it keeps its band at
    /// the top as in its default place: panels, cards and pin clearance stay below it. In the
    /// lower half the top is free, it rises above the keyboard and the docked bar or sheet
    /// (its stored fraction is kept, so it returns when they close), and the visible area,
    /// pin clearance, popovers and toasts end above it.
    private func frame(size: CGSize) -> Frame {
        let regular = sizeClass == .regular
        let safe = metrics.safeArea
        let keyboard = metrics.keyboardOverlap
        let panelOpen = regular && model.listOpen
        let usableWidth = panelOpen ? size.width - Metrics.sidePanelWidth : size.width
        let sheetOpen = !regular && (model.openThreadId != nil || model.listOpen)
        let barOpen = !regular && model.isBarVisible && !sheetOpen

        let bounds = CGRect(
            x: safe.left + Metrics.capsuleSideMargin,
            y: safe.top + Metrics.capsuleTopMargin,
            width: max(0, usableWidth - (panelOpen ? 0 : safe.right) - safe.left - 2 * Metrics.capsuleSideMargin),
            height: max(0, size.height - safe.bottom - Metrics.capsuleBottomMargin - safe.top - Metrics.capsuleTopMargin)
        )
        let collapsed = placement.collapsed
        let chromeSize = collapsed
            ? CGSize(width: Metrics.collapsedMarkSize, height: Metrics.collapsedMarkSize)
            : CGSize(
                width: min(bounds.width, regular ? Metrics.capsuleMaxWidth : compactCapsuleWidth),
                height: capsuleHeight
            )
        let area = FloatArea(bounds: bounds, size: chromeSize)
        let fraction = collapsed ? placement.mark : placement.capsule
        let onTop = fraction.y <= 0.5
        let bandBottom = onTop ? area.placed(fraction).y + chromeSize.height : bounds.minY + chromeSize.height

        let sheet = sheetOpen ? sheetHeight(size: size, keyboard: keyboard, below: bandBottom + Metrics.capsuleLiftGap) : 0
        let sheetCover = sheet + (keyboard > 0 ? 0 : safe.bottom)
        let cover: CGFloat = barOpen ? barHeight + keyboard : sheetOpen ? sheetCover + keyboard : max(keyboard, safe.bottom)
        let floor = size.height - cover - Metrics.capsuleLiftGap
        let rect = CGRect(origin: area.placed(fraction, floor: floor), size: chromeSize)
        let topLimit = onTop ? rect.maxY + 4 : safe.top + 4
        let contentBottom = onTop ? size.height - cover : min(size.height - cover, rect.minY - 4)
        return Frame(
            size: size, regular: regular, safe: safe, keyboard: keyboard, topLimit: topLimit,
            contentBottom: contentBottom, panelOpen: panelOpen, usableWidth: usableWidth,
            sheetOpen: sheetOpen, barOpen: barOpen, bottomCover: cover, sheetHeight: sheet,
            chromeArea: area, chromeFraction: fraction, chromeFloor: floor, chromeRect: rect, chromeOnTop: onTop,
            narrow: CapsuleLabels.isNarrow(canvasWidth: usableWidth, sidePanelOpen: panelOpen)
        )
    }

    /// The phone sheet's height without the home indicator area: a share of the window, never
    /// above `below` (under a capsule in the upper half, or one capsule band from the top).
    private func sheetHeight(size: CGSize, keyboard: CGFloat, below top: CGFloat) -> CGFloat {
        let fraction = model.listOpen ? Metrics.listHeightFraction : Metrics.cardHeightFraction
        let wanted = size.height * fraction
        let available = min(
            size.height - keyboard - metrics.safeArea.top - 80,
            size.height - keyboard - top - (keyboard > 0 ? 0 : metrics.safeArea.bottom)
        )
        return max(160, min(wanted, available))
    }

    private var cornerRadius: CGFloat {
        if UIDevice.current.userInterfaceIdiom == .pad { return 18 }
        return metrics.safeArea.bottom > 0 ? 50 : 0
    }

    @ViewBuilder
    private func screen(size: CGSize) -> some View {
        let f = frame(size: size)
        let base = baseGeometry(f)
        let popover = popoverPlacement(f, geometry: base)
        let render = shifted(base, f, popover: popover)
        let layout = CanvasLayout(
            bounds: CGRect(origin: .zero, size: size),
            topLimit: f.topLimit,
            bottomLimit: f.contentBottom,
            isRegular: f.regular,
            displayCornerRadius: cornerRadius
        )
        ZStack(alignment: .topLeading) {
            (f.panelOpen ? Palette.surfaceSunken : Color.clear)
                .frame(width: size.width, height: size.height)
            CanvasView(
                model: model,
                render: render,
                layout: layout,
                isEditing: model.focusedField != nil,
                onGeometryChange: { model.geometry = $0 },
                onOpenThread: { id in Task { await model.openThread(id, keepList: f.regular) } }
            )
            .animation(.easeOut(duration: metrics.keyboardDuration), value: render.shift)
            if render.shift.height < -0.5 {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Palette.surface.opacity(0.6))
                    .frame(width: size.width, height: f.safe.top)
                    .accessibilityHidden(true)
            }
            if model.commentMode {
                ModeBorder(cornerRadius: cornerRadius)
                    .frame(width: size.width, height: size.height)
            }
            capsule(f)
            if f.regular {
                regularOverlays(f, render: render, placement: popover)
            } else {
                compactOverlays(f)
            }
            toast(f)
            shortcuts
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func baseGeometry(_ f: Frame) -> ImageGeometry {
        var geometry = model.geometry
        if geometry.frame.isEmpty { geometry.frame = CGRect(origin: .zero, size: f.size) }
        guard f.panelOpen else { return geometry }
        let availableHeight = f.size.height - f.topLimit - 24
        let fit = min(1, (f.usableWidth - 32) / geometry.frame.width, availableHeight / geometry.frame.height)
        geometry.fit = max(0.2, fit)
        let targetX = (f.usableWidth - geometry.frame.width * geometry.fit) / 2
        let targetY = f.topLimit + (availableHeight - geometry.frame.height * geometry.fit) / 2
        geometry.fitOrigin = CGPoint(x: targetX - geometry.frame.minX, y: targetY - geometry.frame.minY)
        return geometry
    }

    /// Translate-only pan: keeps the draft 16 pt above the composer while typing or signing
    /// in, centres an open pin above the phone card, or follows a docked tablet popover.
    private func shifted(_ geometry: ImageGeometry, _ f: Frame, popover: PopoverPlacement?) -> ImageGeometry {
        var result = geometry
        let barTop = f.contentBottom
        if f.regular {
            result.shift = CGSize(width: 0, height: popover?.canvasShift ?? 0)
        } else if f.sheetOpen, let id = model.openThreadId, let thread = model.visibleThreads.first(where: { $0.id == id }) {
            let anchor = geometry.viewPoint(thread.anchorFraction)
            result.shift = CGSize(width: 0, height: ImageGeometry.shiftToCenter(pointY: anchor.y, top: f.topLimit + Metrics.pinSize, bottom: barTop))
        } else if f.barOpen, model.touch == nil, let draft = model.draft,
                  model.focusedField != nil || model.barStep != .comment {
            let anchor = geometry.viewPoint(draft.point)
            let bottom = draft.region.map { geometry.viewRect($0).maxY } ?? anchor.y
            result.shift = CGSize(width: 0, height: ImageGeometry.shiftToClear(
                anchorTop: anchor.y, anchorBottom: bottom, barTop: barTop, topLimit: f.topLimit
            ))
        }
        return result
    }

    // MARK: Capsule

    private func capsule(_ f: Frame) -> some View {
        let origin = chromeDrag ?? f.chromeRect.origin
        let size = f.chromeArea.size
        let drag = ChromeDrag(
            dragging: chromeDrag != nil || model.showsCapsuleLifted,
            changed: { translation in
                let start = chromeDragStart ?? f.chromeRect.origin
                if chromeDragStart == nil { chromeDragStart = start }
                chromeDrag = dragged(f, from: start, by: translation)
            },
            ended: { translation in
                let start = chromeDragStart
                chromeDrag = nil
                chromeDragStart = nil
                guard let start else { return }
                let dropped = dragged(f, from: start, by: translation)
                moveCapsule(f, to: f.chromeArea.fraction(of: dropped, previous: f.chromeFraction))
            },
            moveToTop: { moveCapsule(f, to: CGPoint(x: f.chromeFraction.x, y: 0)) },
            moveToBottom: { moveCapsule(f, to: CGPoint(x: f.chromeFraction.x, y: 1)) }
        )
        return Group {
            if placement.collapsed {
                CollapsedMark(model: model, drag: drag)
            } else {
                if f.regular {
                    CapsuleBar(model: model, narrow: f.narrow, drag: drag)
                        .frame(width: size.width)
                        .readSize { capsuleHeight = max(Metrics.capsuleHeight, $0.height) }
                } else {
                    CapsuleBar(model: model, narrow: true, compact: true, drag: drag)
                        .fixedSize()
                        .readSize { measured in
                            capsuleHeight = max(Metrics.capsuleHeight, measured.height)
                            compactCapsuleWidth = measured.width
                        }
                }
            }
        }
        .position(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
        .animation(chromeDrag == nil ? .easeOut(duration: metrics.keyboardDuration) : nil, value: origin)
    }

    private func dragged(_ f: Frame, from start: CGPoint, by translation: CGSize) -> CGPoint {
        f.chromeArea.clamp(CGPoint(x: start.x + translation.width, y: start.y + translation.height), floor: f.chromeFloor)
    }

    private func moveCapsule(_ f: Frame, to fraction: CGPoint) {
        model.moveCapsule(to: fraction, region: f.chromeArea.regionName(fraction))
    }

    // MARK: Compact

    @ViewBuilder
    private func compactOverlays(_ f: Frame) -> some View {
        if f.sheetOpen {
            sheet(f)
        } else if f.barOpen {
            composerBar(f)
        }
    }

    private func composerBar(_ f: Frame) -> some View {
        let content = ComposerContent(model: model, focus: $focus, showsShortcut: false)
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 8)
        let maxHeight = (f.size.height - f.keyboard) * Metrics.largeTextBarFraction
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                if typeSize.isAccessibilitySize {
                    ScrollView {
                        content.readSize { barContentHeight = $0.height }
                    }
                    .frame(height: min(max(barContentHeight, Metrics.tap), maxHeight))
                } else {
                    content
                }
                Color.clear.frame(height: f.keyboard > 0 ? 0 : f.safe.bottom)
            }
            .frame(maxWidth: .infinity)
            .background(
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Palette.surface.opacity(0.88))
            )
            .overlay(alignment: .top) {
                Rectangle().fill(Palette.borderStrong).frame(height: 0.5)
            }
            .readSize { barHeight = $0.height }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ezi.composer")
        }
        .padding(.bottom, f.keyboard)
        .frame(width: f.size.width, height: f.size.height)
    }

    private func sheet(_ f: Frame) -> some View {
        let height = f.sheetHeight
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 0) {
                Capsule()
                    .fill(Palette.borderStrong)
                    .frame(width: 36, height: 5)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity, minHeight: 20)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                        guard value.translation.height > 50 else { return }
                        if model.focusedField != nil {
                            model.focusedField = nil
                        } else {
                            model.closeThread()
                            model.closeList()
                        }
                    })
                    .accessibilityHidden(true)
                Group {
                    if model.listOpen {
                        ThreadListContent(model: model, isPanel: false)
                    } else if let id = model.openThreadId, let thread = model.visibleThreads.first(where: { $0.id == id }) {
                        ThreadCardContent(model: model, thread: thread, focus: $focus, maxBodyHeight: max(60, height - 150))
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                        Spacer(minLength: 0)
                    }
                }
                Color.clear.frame(height: f.keyboard > 0 ? 0 : f.safe.bottom)
            }
            .frame(width: f.size.width, height: height + (f.keyboard > 0 ? 0 : f.safe.bottom), alignment: .top)
            .background(
                UnevenTopRoundedRectangle(radius: Metrics.sheetRadius)
                    .fill(Palette.surface)
                    .overlay(UnevenTopRoundedRectangle(radius: Metrics.sheetRadius).stroke(Palette.borderStrong, lineWidth: 0.5))
                    .overlayShadow()
            )
        }
        .padding(.bottom, f.keyboard)
        .frame(width: f.size.width, height: f.size.height)
    }

    // MARK: Regular

    /// The anchor of the regular-width popover: the draft, the open pin, or the capsule.
    private func popoverAnchor(_ f: Frame, geometry: ImageGeometry) -> CGRect? {
        guard f.regular else { return nil }
        if model.isBarVisible {
            if let draft = model.draft {
                if let region = draft.region { return pinColumn(geometry.viewRect(region)) }
                let point = geometry.viewPoint(draft.point)
                return CGRect(x: point.x - 2, y: point.y, width: Metrics.pinSize, height: 0)
            }
            let capsule = f.chromeRect
            return CGRect(x: capsule.midX, y: capsule.minY + Metrics.pinSize, width: 0, height: max(0, capsule.height - Metrics.pinSize))
        }
        if let id = model.openThreadId, let thread = model.visibleThreads.first(where: { $0.id == id }) {
            if let region = thread.screenAnchor.region, model.listOpen == false { return pinColumn(geometry.viewRect(region)) }
            let point = geometry.viewPoint(thread.anchorFraction)
            return CGRect(x: point.x - 2, y: point.y, width: Metrics.pinSize, height: 0)
        }
        return nil
    }

    /// A region's popover lines up with its pin at the top-left corner, as a point's does,
    /// while still clearing the region's full height.
    private func pinColumn(_ region: CGRect) -> CGRect {
        CGRect(x: region.minX - 2, y: region.minY, width: Metrics.pinSize, height: region.height)
    }

    private func popoverPlacement(_ f: Frame, geometry: ImageGeometry) -> PopoverPlacement? {
        guard let anchor = popoverAnchor(f, geometry: geometry) else { return nil }
        let width = min(Metrics.popoverWidth, f.usableWidth - 32)
        var bottomLimit = f.size.height - max(f.keyboard, f.safe.bottom) - 8
        // A popover anchored to a pin ends above a capsule in the lower half; the sign-in
        // popover anchored to the capsule itself may sit on either side of it.
        if !f.chromeOnTop, model.draft != nil || !model.isBarVisible {
            bottomLimit = min(bottomLimit, f.chromeRect.minY - 8)
        }
        return PopoverPlacement.place(
            anchor: anchor,
            size: CGSize(width: width, height: popoverSize.height),
            bounds: CGRect(x: 0, y: 0, width: f.usableWidth, height: f.size.height),
            topLimit: f.topLimit,
            bottomLimit: bottomLimit
        )
    }

    @ViewBuilder
    private func regularOverlays(_ f: Frame, render: ImageGeometry, placement: PopoverPlacement?) -> some View {
        if f.panelOpen {
            ThreadListContent(model: model, isPanel: true)
                .padding(.top, f.safe.top)
                .padding(.bottom, max(f.safe.bottom, f.keyboard))
                .frame(width: Metrics.sidePanelWidth, height: f.size.height)
                .background(Palette.surface)
                .overlay(alignment: .leading) { Rectangle().fill(Palette.border).frame(width: 1) }
                .offset(x: f.size.width - Metrics.sidePanelWidth)
                .transition(.move(edge: .trailing))
        }
        if let placement, let anchor = popoverAnchor(f, geometry: render) {
            let shifted = PopoverPlacement(
                side: placement.side,
                frame: placement.frame,
                canvasShift: placement.canvasShift
            )
            PopoverCard(placement: shifted, arrowX: anchor.minX + 14) {
                if model.isBarVisible {
                    ComposerContent(model: model, focus: $focus, showsShortcut: f.keyboard < 120 && model.focusedField == .comment)
                } else if let id = model.openThreadId, let thread = model.visibleThreads.first(where: { $0.id == id }) {
                    ThreadCardContent(model: model, thread: thread, focus: $focus, maxBodyHeight: 280)
                }
            }
            .readSize { size in
                if abs(size.height - popoverSize.height) > 0.5 { popoverSize = size }
            }
            .offset(x: shifted.frame.minX, y: shifted.side == .docked ? shifted.frame.maxY - popoverSize.height : shifted.frame.minY)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(model.isBarVisible ? "ezi.composer" : "ezi.cardPopover")
        }
    }

    // MARK: Toast and shortcuts

    @ViewBuilder
    private func toast(_ f: Frame) -> some View {
        if let toast = model.toast {
            ToastView(model: model, toast: toast)
                .frame(maxWidth: min(f.usableWidth - 32, 440))
                .readSize { _ in }
                .position(x: f.usableWidth / 2, y: f.contentBottom - 16 - 28)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: model.toast)
        }
    }

    /// Hardware keyboard: Escape closes the top layer, Cmd + and - zoom, Cmd 0 resets.
    private var shortcuts: some View {
        ZStack {
            Button("") { model.escape() }.keyboardShortcut(.escape, modifiers: [])
            Button("") { withAnimation { model.zoom(by: 1.5) } }.keyboardShortcut("=", modifiers: .command)
            Button("") { withAnimation { model.zoom(by: 1.5) } }.keyboardShortcut("+", modifiers: .command)
            Button("") { withAnimation { model.zoom(by: 1 / 1.5) } }.keyboardShortcut("-", modifiers: .command)
            Button("") { withAnimation { model.resetZoom() } }.keyboardShortcut("0", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// A rectangle with rounded top corners (iOS 16 has no UnevenRoundedRectangle).
struct UnevenTopRoundedRectangle: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: [.topLeft, .topRight],
            cornerRadii: CGSize(width: radius, height: radius)
        ).cgPath)
    }
}
