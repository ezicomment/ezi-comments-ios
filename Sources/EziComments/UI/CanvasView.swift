import SwiftUI
import UIKit

/// Where the canvas chrome sits in the review window.
struct CanvasLayout: Equatable {
    var bounds: CGRect
    /// The lowest point the capsule covers; pins and translations stay below it.
    var topLimit: CGFloat
    /// The top of whatever covers the bottom (composer, sheet, keyboard).
    var bottomLimit: CGFloat
    var isRegular: Bool
    var displayCornerRadius: CGFloat

    var visible: CGRect {
        CGRect(x: bounds.minX, y: topLimit, width: bounds.width, height: max(0, bottomLimit - topLimit))
    }
}

/// The frozen screenshot with its pins, the draft, the loupe and the off-screen indicators.
/// Only the screenshot scales with the zoom; pins, handles and the loupe keep their size.
struct CanvasView: View {
    @ObservedObject var model: ReviewModel
    let render: ImageGeometry
    let layout: CanvasLayout
    let isEditing: Bool
    let onGeometryChange: (ImageGeometry) -> Void
    let onOpenThread: (String) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            screenshot
            gestureSurface
            existingRegion
            draftLayer
            touchDot
            pins
            edgeIndicators
            loupe
            tooltip
        }
        .frame(width: layout.bounds.width, height: layout.bounds.height, alignment: .topLeading)
    }

    // MARK: Screenshot

    private var canvasRect: CGRect { render.canvasRect }

    @ViewBuilder
    private var screenshot: some View {
        let frame = canvasRect
        let image = render.imageRect
        ZStack(alignment: .topLeading) {
            if let capture = model.session.capture {
                Image(uiImage: capture.image)
                    .resizable()
                    .interpolation(render.displayScale > 1.01 ? .high : .medium)
                    .frame(width: image.width, height: image.height)
                    .offset(x: image.minX - frame.minX, y: image.minY - frame.minY)
            } else {
                BlankCanvas(isPrivate: model.session.skipReason == .hostDeclined)
                    .frame(width: frame.width, height: frame.height)
            }
        }
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: render.fit < 0.999 ? 14 : 0, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Palette.borderStrong, lineWidth: render.fit < 0.999 ? 1 : 0)
        )
        .offset(x: frame.minX, y: frame.minY)
        .accessibilityHidden(true)
    }

    // MARK: Gestures and the canvas accessibility element

    private var gestureSurface: some View {
        CanvasGestureSurface(commentMode: model.commentMode, handlers: handlers)
            .frame(width: layout.bounds.width, height: layout.bounds.height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(Strings.canvasLabel(model.session.screenId, model.visibleThreads.count)))
            .accessibilityHint(Text(Strings.canvasHint))
            .accessibilityIdentifier("ezi.canvas")
            .accessibilityAction(named: Text(Strings.actionAddCentre)) { model.addAtCentre() }
            .accessibilityAction(named: Text(Strings.actionWholeScreen)) { model.selectWholeScreen() }
            .accessibilityAction(named: Text(Strings.actionShowList)) { model.openList() }
            .accessibilityAction(named: Text(Strings.actionZoomIn)) { withAnimation { model.zoom(by: 1.5) } }
            .accessibilityAction(named: Text(Strings.actionZoomOut)) { withAnimation { model.zoom(by: 1 / 1.5) } }
    }

    private var handlers: CanvasGestureHandlers {
        let render = render
        let model = model
        return CanvasGestureHandlers(
            geometry: { render },
            target: { point in Self.target(at: point, model: model, render: render) },
            placementChanged: { tracker in
                if model.toast == .modeHint { model.dismissToast() }
                guard !isEditing else { return }
                let current = render.fraction(at: tracker.current)
                switch tracker.target {
                case .canvas where tracker.drawsRegion:
                    model.touch = CanvasTouch(
                        point: current,
                        drawing: RegionMath.region(from: render.fraction(at: tracker.start), to: current)
                    )
                case .canvas:
                    model.touch = CanvasTouch(point: render.fraction(at: tracker.start))
                case .draftPin:
                    if tracker.isDragging { model.moveDraft(to: current) }
                    model.touch = CanvasTouch(point: current)
                case let .handle(corner):
                    if tracker.isDragging { model.moveCorner(corner, to: current) }
                    model.touch = CanvasTouch(point: current)
                }
            },
            placementEnded: { outcome in
                model.touch = nil
                switch outcome {
                case let .tap(point): model.tap(at: render.fraction(at: point))
                case let .region(from, to):
                    if isEditing { model.focusedField = nil; return }
                    model.drawRegion(from: render.fraction(at: from), to: render.fraction(at: to))
                case let .moveDraft(to): model.moveDraft(to: render.fraction(at: to))
                case let .moveCorner(corner, to): model.moveCorner(corner, to: render.fraction(at: to))
                case let .selectCorner(corner): model.selectCorner(corner)
                }
            },
            placementCancelled: { model.touch = nil },
            tapOutsideMode: { _ in
                if model.focusedField != nil {
                    model.focusedField = nil
                } else if model.openThreadId != nil {
                    model.closeThread()
                } else if model.listOpen, !layout.isRegular {
                    model.closeList()
                }
            },
            geometryChanged: { next in
                var stored = model.geometry
                stored.zoom = next.zoom
                stored.pan = next.pan
                onGeometryChange(stored)
            },
            hover: { point in
                guard model.commentMode, let point else {
                    if model.touch?.isPointer == true { model.touch = nil }
                    return
                }
                let fraction = render.fraction(at: point)
                guard (0...1).contains(fraction.x), (0...1).contains(fraction.y) else {
                    model.touch = nil
                    return
                }
                model.touch = CanvasTouch(point: fraction, isPointer: true)
            }
        )
    }

    /// What a touch-down at `point` grabs: a handle of the draft region, the draft pin, or the canvas.
    static func target(at point: CGPoint, model: ReviewModel, render: ImageGeometry) -> PlacementTracker.Target {
        guard let draft = model.draft else { return .canvas }
        let reach = Metrics.tap / 2
        if let region = draft.region {
            for corner in Corner.allCases where corner != .topLeading {
                let handle = render.viewPoint(corner.point(of: region))
                if hypot(handle.x - point.x, handle.y - point.y) <= reach { return .handle(corner) }
            }
        }
        let anchor = render.viewPoint(draft.point)
        let glyph = CGRect(x: anchor.x - 2, y: anchor.y - Metrics.pinSize + 2, width: Metrics.pinSize, height: Metrics.pinSize)
        if glyph.insetBy(dx: -(Metrics.tap - Metrics.pinSize) / 2, dy: -(Metrics.tap - Metrics.pinSize) / 2).contains(point) {
            return .draftPin
        }
        if let region = draft.region {
            let corner = render.viewPoint(Corner.topLeading.point(of: region))
            if hypot(corner.x - point.x, corner.y - point.y) <= reach { return .handle(.topLeading) }
        }
        return .canvas
    }

    // MARK: Regions and the draft

    @ViewBuilder
    private var existingRegion: some View {
        if let id = model.openThreadId,
           let thread = model.visibleThreads.first(where: { $0.id == id }),
           let region = thread.screenAnchor.region {
            RegionBox(rect: render.viewRect(region), dashed: false)
        }
    }

    @ViewBuilder
    private var draftLayer: some View {
        if let drawing = model.touch?.drawing {
            let rect = render.viewRect(drawing)
            RegionBox(rect: rect, dashed: true)
            SizeBadge(text: sizeText(drawing))
                .position(x: rect.maxX - 30, y: rect.maxY + 15)
            DraftPinView(anchor: render.viewPoint(Fraction(x: drawing.fx, y: drawing.fy)))
        } else if model.draft == nil, let touch = model.touch, !touch.isPointer {
            // Finger down on empty canvas: the pin it will place follows the touch.
            DraftPinView(anchor: render.viewPoint(touch.point))
        } else if let draft = model.draft {
            if let region = draft.region {
                let rect = render.viewRect(region)
                RegionBox(rect: rect, dashed: false)
                if showsHandles {
                    ForEach(Corner.allCases, id: \.self) { corner in
                        HandleView(selected: model.selectedCorner == corner)
                            .position(render.viewPoint(corner.point(of: region)))
                            .accessibilityHidden(true)
                    }
                }
                if model.touch != nil, !model.touch!.isPointer {
                    SizeBadge(text: sizeText(region)).position(x: rect.maxX - 30, y: rect.maxY + 15)
                }
            }
            DraftPinView(anchor: render.viewPoint(draft.point))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(Strings.pinDraft))
                .accessibilityValue(Text(Strings.fractionValue(draft.point)))
                .accessibilityIdentifier("ezi.draftPin")
                .accessibilityAction(named: Text(Strings.actionMoveUp)) { model.nudge(.up) }
                .accessibilityAction(named: Text(Strings.actionMoveDown)) { model.nudge(.down) }
                .accessibilityAction(named: Text(Strings.actionMoveLeft)) { model.nudge(.left) }
                .accessibilityAction(named: Text(Strings.actionMoveRight)) { model.nudge(.right) }
                .modifier(RegionActions(model: model, enabled: draft.region != nil))
        }
    }

    private var showsHandles: Bool {
        model.commentMode && !isEditing && model.barStep == .comment
    }

    private func sizeText(_ region: RegionRect) -> String {
        "\(Int((region.fw * render.size.width).rounded())) × \(Int((region.fh * render.size.height).rounded()))"
    }

    @ViewBuilder
    private var touchDot: some View {
        if let touch = model.touch, !touch.isPointer {
            Circle()
                .fill(Color.gray.opacity(0.35))
                .overlay(Circle().stroke(Color.white.opacity(0.7), lineWidth: 2))
                .frame(width: Metrics.tap, height: Metrics.tap)
                .position(render.viewPoint(touch.point))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Pins

    private var folded: [EdgeIndicator] {
        guard render.isZoomed else { return [] }
        return EdgeIndicators.fold(
            pins: model.visibleThreads.map { ($0.id, $0.anchorFraction) },
            geometry: render,
            visible: layout.visible
        )
    }

    @ViewBuilder
    private var pins: some View {
        let hidden = Set(folded.flatMap(\.threadIds))
        let count = model.visibleThreads.count
        ForEach(model.visibleThreads.filter { !hidden.contains($0.id) }, id: \.id) { thread in
            let number = model.number(of: thread.id) ?? 0
            let anchor = render.viewPoint(thread.anchorFraction)
            let resolved = thread.status == .resolved
            Button {
                onOpenThread(thread.id)
            } label: {
                PinGlyph(
                    style: resolved ? .resolved : .open,
                    number: number,
                    active: model.openThreadId == thread.id,
                    hovered: model.hoveredThreadId == thread.id,
                    upload: model.uploads[thread.id]
                )
                .frame(width: Metrics.tap, height: Metrics.tap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(x: anchor.x - 2 + Metrics.pinSize / 2, y: anchor.y + 2 - Metrics.pinSize / 2)
            .onHover { inside in
                if inside { model.hoveredThreadId = thread.id } else if model.hoveredThreadId == thread.id { model.hoveredThreadId = nil }
            }
            .accessibilityLabel(Text(Strings.pinLabel(number, Strings.authorLabel(thread.createdBy), resolved: resolved, replies: max(0, thread.commentCount - 1))))
            .accessibilityIdentifier("ezi.pin.\(number)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: Text(Strings.actionOpen)) { onOpenThread(thread.id) }
            .accessibilityAction(named: Text(Strings.actionNext)) {
                if let next = model.neighbour(of: thread.id, offset: 1) { onOpenThread(next) }
            }
            .accessibilityAction(named: Text(Strings.actionPrevious)) {
                if let previous = model.neighbour(of: thread.id, offset: -1) { onOpenThread(previous) }
            }
            .accessibilitySortPriority(Double(count - number))
        }
    }

    @ViewBuilder
    private var edgeIndicators: some View {
        ForEach(folded, id: \.side) { indicator in
            Button {
                withAnimation(.easeInOut(duration: 0.3)) { model.center(on: indicator.target) }
            } label: {
                EdgeIndicatorLabel(side: indicator.side, count: indicator.threadIds.count)
                    .frame(minWidth: Metrics.tap, minHeight: Metrics.tap)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .position(indicator.position)
            .accessibilityLabel(Text(Strings.offscreenLabel(indicator.threadIds.count, indicator.side)))
            .accessibilityIdentifier("ezi.edge.\(indicator.side.rawValue)")
        }
    }

    // MARK: Loupe and tooltip

    @ViewBuilder
    private var loupe: some View {
        if let touch = model.touch, let capture = model.session.capture {
            let diameter = layout.isRegular ? Metrics.loupeRegular : Metrics.loupeCompact
            let finger = render.viewPoint(touch.point)
            let center = Self.loupeCenter(finger: finger, diameter: diameter, layout: layout, isPointer: touch.isPointer)
            LoupeView(
                image: capture.image,
                imageSize: render.size,
                scale: render.displayScale * 2,
                focus: touch.point,
                region: touch.drawing ?? model.draft?.region,
                diameter: diameter
            )
            .position(center)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Above the finger (clear of the draft pin), moved below it near the top, kept on screen.
    static func loupeCenter(finger: CGPoint, diameter: CGFloat, layout: CanvasLayout, isPointer: Bool) -> CGPoint {
        let lift = isPointer ? diameter / 2 + 24 : Metrics.loupeLift + diameter / 2
        var y = finger.y - lift
        if y - diameter / 2 < layout.topLimit { y = finger.y + lift }
        let x = min(max(finger.x + (isPointer ? 0 : diameter * 0.35), layout.bounds.minX + diameter / 2 + 8), layout.bounds.maxX - diameter / 2 - 8)
        return CGPoint(x: x, y: y)
    }

    @ViewBuilder
    private var tooltip: some View {
        if let id = model.hoveredThreadId, let thread = model.visibleThreads.first(where: { $0.id == id }) {
            let anchor = render.viewPoint(thread.anchorFraction)
            (Text(Strings.authorLabel(thread.createdBy)).fontWeight(thread.createdBy.deleted ? .medium : .semibold) + Text(" · " + (thread.rootComment?.text ?? "")))
                .font(.footnote)
                .foregroundColor(Palette.inverseText)
                .lineLimit(2)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: 280, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.inverseSurface))
                .overlayShadow()
                .fixedSize(horizontal: false, vertical: true)
                .position(x: min(max(anchor.x + 140, 150), layout.bounds.maxX - 150), y: anchor.y + 30)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Pieces

/// Applies the Grow and Shrink actions only to a region draft.
private struct RegionActions: ViewModifier {
    let model: ReviewModel
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: Text(Strings.actionGrow)) { model.resizeRegion(grow: true) }
                .accessibilityAction(named: Text(Strings.actionShrink)) { model.resizeRegion(grow: false) }
        } else {
            content
        }
    }
}

/// The web widget's teardrop pin with a 44 pt hit area around it.
struct PinGlyph: View {
    enum Style { case open, resolved, draft }

    let style: Style
    var number: Int?
    var active = false
    var hovered = false
    var upload: UploadState?

    var body: some View {
        ZStack {
            if active || hovered {
                PinShape()
                    .fill(Palette.pinOpen.opacity(active ? 0.35 : 0.22))
                    .frame(width: Metrics.pinSize + (active ? 8 : 12), height: Metrics.pinSize + (active ? 8 : 12))
            }
            if upload == .uploading {
                UploadRing().frame(width: Metrics.pinSize + 14, height: Metrics.pinSize + 14)
            }
            PinShape()
                .fill(fill)
                .overlay(PinShape().stroke(border, lineWidth: style == .draft ? 2.5 : Metrics.pinBorder))
                .frame(width: Metrics.pinSize, height: Metrics.pinSize)
                .pinShadow()
            content
            if style == .resolved {
                Badge(symbol: "checkmark", color: Palette.pinResolved, size: 15)
                    .offset(x: Metrics.pinSize / 2 + 1, y: -Metrics.pinSize / 2 - 1)
            }
            if upload == .failed {
                Badge(symbol: "exclamationmark", color: Palette.danger, size: 18)
                    .offset(x: Metrics.pinSize / 2 + 2, y: -Metrics.pinSize / 2 - 2)
            }
        }
        .scaleEffect(hovered ? 1.14 : 1, anchor: .bottomLeading)
        .frame(width: Metrics.pinSize, height: Metrics.pinSize)
    }

    @ViewBuilder
    private var content: some View {
        switch style {
        case .draft:
            Circle().fill(Palette.pinOpen).frame(width: 8, height: 8)
        case .open, .resolved:
            Text(number.map(String.init) ?? "")
                .font(.system(size: EziTokens.Pin.fontSize, weight: .semibold))
                .monospacedDigit()
                .foregroundColor(style == .open ? Palette.onPin : Palette.textMuted)
        }
    }

    private var fill: Color {
        style == .open ? Palette.pinOpen : Palette.surface
    }

    private var border: Color {
        switch style {
        case .open: return Palette.pinRing
        case .resolved: return Palette.pinResolved
        case .draft: return Palette.pinOpen
        }
    }
}

private struct Badge: View {
    let symbol: String
    let color: Color
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.6, weight: .heavy))
            .foregroundColor(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(color))
            .overlay(Circle().stroke(Palette.pinRing, lineWidth: 1.5))
    }
}

/// The screenshot upload in progress: a turning arc around the pin.
private struct UploadRing: View {
    @State private var turning = false

    var body: some View {
        ZStack {
            Circle().stroke(Palette.accent.opacity(0.18), lineWidth: 3)
            Circle()
                .trim(from: 0, to: 0.62)
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(turning ? 360 : 0))
                .animation(.linear(duration: 1.2).repeatForever(autoreverses: false), value: turning)
        }
        .onAppear { turning = true }
        .accessibilityLabel(Text(Strings.uploadProgress))
    }
}

/// The draft pin: outlined, with a dot, at its anchor.
struct DraftPinView: View {
    let anchor: CGPoint

    var body: some View {
        PinGlyph(style: .draft, active: true)
            .frame(width: Metrics.tap, height: Metrics.tap)
            .position(x: anchor.x - 2 + Metrics.pinSize / 2, y: anchor.y + 2 - Metrics.pinSize / 2)
            .allowsHitTesting(false)
    }
}

/// A region outline with the white ring that separates it from any host colour.
struct RegionBox: View {
    let rect: CGRect
    let dashed: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Palette.pinOpen.opacity(0.07))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.pinRing, lineWidth: 4))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Palette.pinOpen, style: StrokeStyle(lineWidth: 2, dash: dashed ? [6, 4] : []))
            )
            .frame(width: max(rect.width, 1), height: max(rect.height, 1))
            .position(x: rect.midX, y: rect.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct HandleView: View {
    let selected: Bool

    var body: some View {
        Circle()
            .fill(selected ? Palette.pinOpen : Palette.pinRing)
            .overlay(Circle().stroke(Palette.pinOpen, lineWidth: 2))
            .frame(width: selected ? Metrics.selectedHandleSize : Metrics.handleSize,
                   height: selected ? Metrics.selectedHandleSize : Metrics.handleSize)
            .background(Circle().fill(Palette.pinOpen.opacity(selected ? 0.28 : 0)).frame(width: 32, height: 32))
            .pinShadow()
            .allowsHitTesting(false)
    }
}

private struct SizeBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundColor(Palette.onPin)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 4).fill(Palette.pinOpen))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.pinRing, lineWidth: 1))
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct EdgeIndicatorLabel: View {
    let side: EdgeSide
    let count: Int

    var body: some View {
        HStack(spacing: 2) {
            if side != .right { chevron }
            Text("\(count)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
            if side == .right { chevron }
        }
        .foregroundColor(Palette.onPin)
        .padding(.horizontal, 8)
        .frame(minWidth: 40, minHeight: 28)
        .background(Capsule().fill(Palette.pinOpen))
        .overlay(Capsule().stroke(Palette.pinRing, lineWidth: Metrics.pinBorder))
        .pinShadow()
    }

    private var chevron: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 11, weight: .bold))
            .rotationEffect(.degrees(side == .left ? 90 : side == .right ? -90 : side == .top ? 180 : 0))
    }
}

/// A 2x magnifier of the screenshot (never the pins) with a crosshair on the exact point.
private struct LoupeView: View {
    let image: UIImage
    let imageSize: CGSize
    let scale: CGFloat
    let focus: Fraction
    let region: RegionRect?
    let diameter: CGFloat

    var body: some View {
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        let originX = diameter / 2 - CGFloat(focus.x) * width
        let originY = diameter / 2 - CGFloat(focus.y) * height
        ZStack(alignment: .topLeading) {
            Palette.surface
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: height)
                .offset(x: originX, y: originY)
            if let region {
                Rectangle()
                    .stroke(Palette.pinOpen, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .frame(width: CGFloat(region.fw) * width, height: CGFloat(region.fh) * height)
                    .offset(x: originX + CGFloat(region.fx) * width, y: originY + CGFloat(region.fy) * height)
            }
            Crosshair()
                .frame(width: 20, height: 20)
                .offset(x: diameter / 2 - 10, y: diameter / 2 - 10)
        }
        .frame(width: diameter, height: diameter, alignment: .topLeading)
        .clipShape(Circle())
        .overlay(Circle().stroke(Palette.surface, lineWidth: 3))
        .overlay(Circle().stroke(Palette.borderStrong, lineWidth: 0.5).padding(-1.5))
        .overlayShadow()
    }
}

private struct Crosshair: View {
    var body: some View {
        ZStack {
            Rectangle().fill(Palette.accent).frame(width: 2)
            Rectangle().fill(Palette.accent).frame(height: 2)
        }
        .shadow(color: Palette.surface, radius: 1)
    }
}

/// The neutral canvas of the window's size when there is no screenshot.
private struct BlankCanvas: View {
    let isPrivate: Bool

    var body: some View {
        ZStack {
            Palette.surface
            Stripes().stroke(Palette.border.opacity(0.45), lineWidth: 1)
            VStack(spacing: CGFloat(EziTokens.Spacing.s3)) {
                Image(systemName: isPrivate ? "eye.slash" : "photo")
                    .font(.system(size: 30))
                    .foregroundColor(Palette.textSubtle)
                Text(isPrivate ? Strings.skippedCanvas : Strings.noCapture)
                    .font(.subheadline)
                    .foregroundColor(Palette.textMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }
            .padding(CGFloat(EziTokens.Spacing.s6))
        }
    }
}

private struct Stripes: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = -rect.height
        while x < rect.width {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 11
        }
        return path
    }
}

/// The 2 pt accent hairline that frames the window in comment mode (no tint).
struct ModeBorder: View {
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(Palette.accent, lineWidth: 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
