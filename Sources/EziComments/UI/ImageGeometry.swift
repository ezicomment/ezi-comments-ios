import CoreGraphics

/// A point as fractions of the screenshot (0...1 on both axes).
struct Fraction: Codable, Equatable, Sendable {
    var x: Double
    var y: Double

    static let center = Fraction(x: 0.5, y: 0.5)

    var clamped: Fraction {
        Fraction(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }
}

/// Maps between the frozen canvas on screen and fractions of the screenshot. The
/// screenshot is drawn at the host window's frame, scaled only by the reviewer's zoom (and
/// by the tablet side panel while it is open), panned inside that frame, then translated
/// (never scaled) to keep an anchor above the keyboard or a card. Anchors are always
/// stored as fractions, so a pin placed while zoomed stores the point it visibly covers.
struct ImageGeometry: Equatable, Sendable {
    static let minZoom: CGFloat = 1
    static let maxZoom: CGFloat = 4

    /// The host window's frame in the review window, in points.
    var frame: CGRect
    /// The reviewer's zoom, 1x to 4x.
    var zoom: CGFloat = 1
    /// Where the zoomed screenshot's top-leading corner sits relative to ``frame``; within
    /// `size - size * zoom ... 0`, so the screenshot always covers the frame.
    var pan: CGPoint = .zero
    /// Translate-only offset (keyboard, thread card).
    var shift: CGSize = .zero
    /// Scale of the whole canvas while the tablet list panel is open, around ``fitOrigin``.
    var fit: CGFloat = 1
    var fitOrigin: CGPoint = .zero

    var size: CGSize { frame.size }
    /// On-screen points per screenshot point.
    var displayScale: CGFloat { zoom * fit }
    var isZoomed: Bool { zoom > Self.minZoom + 0.001 }

    /// The on-screen point of a fraction of the screenshot.
    func viewPoint(_ fraction: Fraction) -> CGPoint {
        let local = CGPoint(
            x: CGFloat(fraction.x) * size.width * zoom + pan.x,
            y: CGFloat(fraction.y) * size.height * zoom + pan.y
        )
        return CGPoint(
            x: frame.minX + local.x * fit + fitOrigin.x + shift.width,
            y: frame.minY + local.y * fit + fitOrigin.y + shift.height
        )
    }

    /// The fraction of the screenshot under an on-screen point; values outside 0...1 mean
    /// the point is beside the screenshot.
    func fraction(at point: CGPoint) -> Fraction {
        guard size.width > 0, size.height > 0, displayScale > 0 else { return .center }
        let localX = ((point.x - frame.minX - shift.width - fitOrigin.x) / fit - pan.x) / zoom
        let localY = ((point.y - frame.minY - shift.height - fitOrigin.y) / fit - pan.y) / zoom
        return Fraction(x: Double(localX / size.width), y: Double(localY / size.height))
    }

    /// The on-screen rectangle of a region given as fractions.
    func viewRect(_ region: RegionRect) -> CGRect {
        let origin = viewPoint(Fraction(x: region.fx, y: region.fy))
        let end = viewPoint(Fraction(x: region.fx + region.fw, y: region.fy + region.fh))
        return CGRect(x: origin.x, y: origin.y, width: end.x - origin.x, height: end.y - origin.y)
    }

    /// The window frame on screen: scaled only by the side-panel fit and translated, never
    /// zoomed; the zoomed screenshot is clipped to it.
    var canvasRect: CGRect {
        CGRect(
            x: frame.minX + fitOrigin.x + shift.width,
            y: frame.minY + fitOrigin.y + shift.height,
            width: size.width * fit,
            height: size.height * fit
        )
    }

    /// The screenshot's on-screen rectangle.
    var imageRect: CGRect {
        viewRect(RegionRect(fx: 0, fy: 0, fw: 1, fh: 1))
    }

    /// The part of the screenshot visible inside the frame, as fractions.
    var visibleFractions: CGRect {
        guard zoom > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(x: -pan.x / (size.width * zoom), y: -pan.y / (size.height * zoom), width: 1 / zoom, height: 1 / zoom)
    }

    /// The fraction at the centre of what the reviewer sees.
    var visibleCenter: Fraction {
        let visible = visibleFractions
        return Fraction(x: Double(visible.midX), y: Double(visible.midY))
    }

    /// Keeps the pan inside the bounds where the zoomed screenshot covers the frame.
    func clampedPan(_ proposed: CGPoint) -> CGPoint {
        let minX = size.width - size.width * zoom
        let minY = size.height - size.height * zoom
        return CGPoint(x: min(max(proposed.x, minX), 0), y: min(max(proposed.y, minY), 0))
    }

    /// Zooms to `newZoom` (clamped to 1x...4x) keeping the screenshot point under
    /// `anchor` (on screen) where it is.
    func zoomed(to newZoom: CGFloat, around anchor: CGPoint) -> ImageGeometry {
        let target = min(max(newZoom, Self.minZoom), Self.maxZoom)
        let focus = fraction(at: anchor)
        var next = self
        next.zoom = target
        // Solve viewPoint(focus) == anchor for the pan, then clamp.
        let localX = (anchor.x - frame.minX - shift.width - fitOrigin.x) / fit
        let localY = (anchor.y - frame.minY - shift.height - fitOrigin.y) / fit
        next.pan = next.clampedPan(CGPoint(
            x: localX - CGFloat(focus.x) * size.width * target,
            y: localY - CGFloat(focus.y) * size.height * target
        ))
        return next
    }

    /// Zooms to `newZoom` (clamped) with the screenshot point `focus` placed under the
    /// on-screen point `point`: a pinch keeps the point between the fingers under them while
    /// they move.
    func zoomed(to newZoom: CGFloat, keeping focus: Fraction, at point: CGPoint) -> ImageGeometry {
        var next = self
        next.zoom = min(max(newZoom, Self.minZoom), Self.maxZoom)
        let localX = (point.x - frame.minX - shift.width - fitOrigin.x) / fit
        let localY = (point.y - frame.minY - shift.height - fitOrigin.y) / fit
        next.pan = next.clampedPan(CGPoint(
            x: localX - CGFloat(focus.x) * size.width * next.zoom,
            y: localY - CGFloat(focus.y) * size.height * next.zoom
        ))
        return next
    }

    /// Pans by an on-screen translation.
    func panned(by delta: CGSize) -> ImageGeometry {
        var next = self
        next.pan = clampedPan(CGPoint(x: pan.x + delta.width / fit, y: pan.y + delta.height / fit))
        return next
    }

    /// Pans so `fraction` sits at the centre of the frame (as far as the bounds allow).
    func centered(on fraction: Fraction) -> ImageGeometry {
        var next = self
        next.pan = clampedPan(CGPoint(
            x: size.width / 2 - CGFloat(fraction.x) * size.width * zoom,
            y: size.height / 2 - CGFloat(fraction.y) * size.height * zoom
        ))
        return next
    }

    /// Back to 1x with no pan.
    func reset() -> ImageGeometry {
        var next = self
        next.zoom = Self.minZoom
        next.pan = .zero
        return next
    }

    // MARK: Translate-only pans

    /// The vertical translation (zero or negative) that keeps an anchor `clearance` above a
    /// bar whose top edge is at `barTop`, without pushing the anchor's top (the pin glyph
    /// stands `pinHeight` above the anchor) under `topLimit`. Both edges are measured with no
    /// shift applied.
    static func shiftToClear(
        anchorTop: CGFloat,
        anchorBottom: CGFloat,
        barTop: CGFloat,
        topLimit: CGFloat,
        clearance: CGFloat = Metrics.anchorClearance,
        pinHeight: CGFloat = Metrics.pinSize
    ) -> CGFloat {
        let needed = (barTop - clearance) - anchorBottom
        guard needed < 0 else { return 0 }
        let mostAllowed = (topLimit + pinHeight) - anchorTop
        return min(0, max(needed, mostAllowed))
    }

    /// The vertical translation (zero or negative) that centres a point between `top` and
    /// `bottom`, used while a thread card covers the lower part of the screen.
    static func shiftToCenter(pointY: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        guard pointY > bottom - Metrics.anchorClearance else { return 0 }
        return min(0, (top + bottom) / 2 - pointY)
    }
}

// MARK: - Off-screen pins

enum EdgeSide: String, CaseIterable, Sendable {
    case top, bottom, left, right

    var phrase: String {
        switch self {
        case .top: return "above"
        case .bottom: return "below"
        case .left: return "to the left"
        case .right: return "to the right"
        }
    }
}

/// One indicator for the pins folded on one edge while zoomed.
struct EdgeIndicator: Equatable, Sendable {
    let side: EdgeSide
    /// The folded pins, by thread id.
    let threadIds: [String]
    /// Where the indicator sits on screen (its centre).
    let position: CGPoint
    /// The fraction to pan to: the centroid of the folded pins.
    let target: Fraction
}

enum EdgeIndicators {
    /// Folds the pins whose glyph leaves `visible` into one indicator per edge; a pin
    /// belongs to the edge it overflows most. `pins` are anchors (the glyph's bottom-leading
    /// corner) by thread id.
    static func fold(
        pins: [(id: String, fraction: Fraction)],
        geometry: ImageGeometry,
        visible: CGRect
    ) -> [EdgeIndicator] {
        var groups: [EdgeSide: [(String, Fraction, CGPoint)]] = [:]
        for pin in pins {
            let anchor = geometry.viewPoint(pin.fraction)
            let glyph = CGRect(x: anchor.x - 2, y: anchor.y - Metrics.pinSize + 2, width: Metrics.pinSize, height: Metrics.pinSize)
            let overflow: [(EdgeSide, CGFloat)] = [
                (.left, visible.minX - glyph.minX),
                (.right, glyph.maxX - visible.maxX),
                (.top, visible.minY - glyph.minY),
                (.bottom, glyph.maxY - visible.maxY),
            ]
            guard let worst = overflow.max(by: { $0.1 < $1.1 }), worst.1 > 0 else { continue }
            groups[worst.0, default: []].append((pin.id, pin.fraction, CGPoint(x: glyph.midX, y: glyph.midY)))
        }
        return EdgeSide.allCases.compactMap { side in
            guard let members = groups[side], !members.isEmpty else { return nil }
            let count = CGFloat(members.count)
            let meanX = members.map(\.2.x).reduce(0, +) / count
            let meanY = members.map(\.2.y).reduce(0, +) / count
            let inset: CGFloat = 26
            let position: CGPoint
            switch side {
            case .left: position = CGPoint(x: visible.minX + inset, y: clamp(meanY, visible.minY + 20, visible.maxY - 20))
            case .right: position = CGPoint(x: visible.maxX - inset, y: clamp(meanY, visible.minY + 20, visible.maxY - 20))
            case .top: position = CGPoint(x: clamp(meanX, visible.minX + inset, visible.maxX - inset), y: visible.minY + 16)
            case .bottom: position = CGPoint(x: clamp(meanX, visible.minX + inset, visible.maxX - inset), y: visible.maxY - 16)
            }
            let target = Fraction(
                x: members.map(\.1.x).reduce(0, +) / Double(members.count),
                y: members.map(\.1.y).reduce(0, +) / Double(members.count)
            )
            return EdgeIndicator(side: side, threadIds: members.map(\.0), position: position, target: target)
        }
    }

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        guard low <= high else { return (low + high) / 2 }
        return min(max(value, low), high)
    }
}

// MARK: - Regular-width popovers

/// Where a popover sits relative to its anchor on a regular-width window.
struct PopoverPlacement: Equatable, Sendable {
    enum Side: Equatable, Sendable { case below, above, docked }

    let side: Side
    let frame: CGRect
    /// Translate-only canvas pan that keeps the anchor visible (docked placement).
    let canvasShift: CGFloat

    /// Below the anchor when it fits above the keyboard, else above it while the anchor
    /// itself is above the keyboard, else docked to the keyboard (centred, at most 560 pt
    /// wide, at most 45 % of the visible height) with the canvas panned so the anchor stays
    /// visible.
    static func place(
        anchor: CGRect,
        size: CGSize,
        bounds: CGRect,
        topLimit: CGFloat,
        bottomLimit: CGFloat,
        gap: CGFloat = CGFloat(EziTokens.Spacing.s3),
        margin: CGFloat = CGFloat(EziTokens.Spacing.s4)
    ) -> PopoverPlacement {
        let x = min(max(anchor.midX - size.width / 2, bounds.minX + margin), bounds.maxX - margin - size.width)
        if anchor.maxY + gap + size.height <= bottomLimit {
            return PopoverPlacement(side: .below, frame: CGRect(x: x, y: anchor.maxY + gap, width: size.width, height: size.height), canvasShift: 0)
        }
        let glyphTop = anchor.minY - Metrics.pinSize
        if anchor.maxY <= bottomLimit, glyphTop - gap - size.height >= topLimit {
            return PopoverPlacement(side: .above, frame: CGRect(x: x, y: glyphTop - gap - size.height, width: size.width, height: size.height), canvasShift: 0)
        }
        let width = min(Metrics.dockedPopoverMaxWidth, bounds.width - 2 * margin)
        let height = min(size.height, (bottomLimit - bounds.minY) * 0.45)
        let frame = CGRect(x: bounds.midX - width / 2, y: bottomLimit - gap - height, width: width, height: height)
        let shift = ImageGeometry.shiftToClear(
            anchorTop: anchor.minY, anchorBottom: anchor.maxY, barTop: frame.minY, topLimit: topLimit
        )
        return PopoverPlacement(side: .docked, frame: frame, canvasShift: shift)
    }
}
