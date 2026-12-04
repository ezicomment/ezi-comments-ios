import SwiftUI
import UIKit

extension EziTokens.ColorPair {
    /// The token as a dynamic colour that follows the reviewer's light or dark appearance.
    var uiColor: UIColor {
        let pair = self
        return UIColor { traits in
            UIColor(argb: traits.userInterfaceStyle == .dark ? pair.dark : pair.light)
        }
    }
}

extension Color {
    /// A token colour that follows the reviewer's light or dark appearance.
    init(_ pair: EziTokens.ColorPair) {
        self.init(pair.uiColor)
    }
}

/// Shorthands for the token colours the review UI uses.
enum Palette {
    static let bg = Color(EziTokens.Colors.bg)
    static let surface = Color(EziTokens.Colors.surface)
    static let surfaceHover = Color(EziTokens.Colors.surfaceHover)
    static let surfaceSunken = Color(EziTokens.Colors.surfaceSunken)
    static let border = Color(EziTokens.Colors.border)
    static let borderStrong = Color(EziTokens.Colors.borderStrong)
    static let borderField = Color(EziTokens.Colors.borderField)
    static let text = Color(EziTokens.Colors.text)
    static let textMuted = Color(EziTokens.Colors.textMuted)
    static let textSubtle = Color(EziTokens.Colors.textSubtle)
    static let textDisabled = Color(EziTokens.Colors.textDisabled)
    static let accent = Color(EziTokens.Colors.accent)
    static let accentSoft = Color(EziTokens.Colors.accentSoft)
    static let accentText = Color(EziTokens.Colors.accentText)
    static let onAccent = Color(EziTokens.Colors.onAccent)
    static let focusRing = Color(EziTokens.Colors.focusRing)
    static let success = Color(EziTokens.Colors.success)
    static let successSoft = Color(EziTokens.Colors.successSoft)
    static let danger = Color(EziTokens.Colors.danger)
    static let dangerSoft = Color(EziTokens.Colors.dangerSoft)
    static let info = Color(EziTokens.Colors.info)
    static let infoSoft = Color(EziTokens.Colors.infoSoft)
    static let scrim = Color(EziTokens.Colors.scrim)
    static let inverseSurface = Color(EziTokens.Colors.inverseSurface)
    static let inverseText = Color(EziTokens.Colors.inverseText)
    static let pinOpen = Color(EziTokens.Colors.pinOpen)
    static let pinResolved = Color(EziTokens.Colors.pinResolved)
    static let pinRing = Color(EziTokens.Colors.pinRing)
    static let onPin = Color(EziTokens.Colors.onPin)
    static let capsuleBorder = Color(EziTokens.Colors.capsuleBorder)
    static let capsuleShadow = Color(EziTokens.Colors.capsuleShadow)
}

/// Layout constants of the review UI, all derived from the token scales.
enum Metrics {
    /// Minimum touch target (Apple HIG 44 pt).
    static let tap = CGFloat(EziTokens.ControlHeight.base)
    static let pinSize = CGFloat(EziTokens.Pin.size)
    static let pinBorder = CGFloat(EziTokens.Pin.borderWidth)
    static let fieldRadius = CGFloat(EziTokens.Spacing.s5)
    static let sheetRadius = CGFloat(EziTokens.Spacing.s5) + CGFloat(EziTokens.Spacing.s1) / 2
    static let popoverRadius = CGFloat(EziTokens.Radius.xl) + CGFloat(EziTokens.Spacing.s1)
    static let toastRadius = CGFloat(EziTokens.Spacing.s4)
    static let capsuleMaxWidth: CGFloat = 460
    static let capsuleHeight: CGFloat = 56
    static let popoverWidth: CGFloat = 380
    static let dockedPopoverMaxWidth: CGFloat = 560
    static let sidePanelWidth: CGFloat = 400
    /// The draft pin or region stays this far above the composer bar while typing.
    static let anchorClearance = CGFloat(EziTokens.Spacing.s4)
    /// A drag at least this wide and tall draws a region; anything smaller is a tap.
    static let regionThreshold: CGFloat = 12
    static let loupeCompact: CGFloat = 116
    static let loupeRegular: CGFloat = 132
    /// Distance from the finger to the loupe centre's lower edge, clear of the draft pin.
    static let loupeLift: CGFloat = 58
    static let handleSize = CGFloat(EziTokens.Spacing.s3)
    static let selectedHandleSize = CGFloat(EziTokens.Spacing.s5)
    static let cardHeightFraction: CGFloat = 0.4
    static let listHeightFraction: CGFloat = 0.52
    static let largeTextBarFraction: CGFloat = 0.4
    /// The collapsed capsule: the mark alone in a round button of the touch size.
    static let collapsedMarkSize = CGFloat(EziTokens.ControlHeight.base)
    /// Space the capsule keeps from the sides of the safe area.
    static let capsuleSideMargin: CGFloat = 10
    /// Space the capsule keeps from the top of the safe area.
    static let capsuleTopMargin: CGFloat = 6
    /// Space the capsule keeps from the bottom of the safe area.
    static let capsuleBottomMargin = CGFloat(EziTokens.Spacing.s3)
    /// Space the capsule keeps above the keyboard and a docked bar or sheet.
    static let capsuleLiftGap = CGFloat(EziTokens.Spacing.s2)
    /// Below this width (and beside the tablet side panel) the capsule uses its narrow labels.
    static let narrowCapsuleWidth: CGFloat = 400
    /// The capsule's 1 pt edge and soft shadow (CSS blur, so half of it is the shadow radius).
    static let capsuleBorderWidth = CGFloat(EziTokens.Capsule.borderWidth)
    static let capsuleShadowRadius = CGFloat(EziTokens.Capsule.shadowBlur) / 2
    static let capsuleShadowY = CGFloat(EziTokens.Capsule.shadowOffsetY)
}

extension View {
    /// The soft shadow of floating overlays (capsule, sheets, popovers, toasts).
    func overlayShadow() -> some View {
        shadow(color: Color.black.opacity(0.16), radius: 12, x: 0, y: 4)
    }

    /// The token shadow of the capsule, the collapsed mark and the launcher; `lifted` (while
    /// dragged) doubles its reach so the control reads as picked up.
    func chromeShadow(lifted: Bool = false) -> some View {
        let reach: CGFloat = lifted ? 2 : 1
        return shadow(color: Palette.capsuleShadow, radius: Metrics.capsuleShadowRadius * reach, x: 0, y: Metrics.capsuleShadowY * reach)
    }

    /// The shadow under pins, handles and edge indicators.
    func pinShadow() -> some View {
        shadow(color: Color.black.opacity(0.25), radius: 2, x: 0, y: 1)
    }

    /// Hover feedback for pointer and trackpad users on iPad.
    func pointerHover() -> some View {
        hoverEffect(.highlight)
    }
}

/// The Ezi Comments mark drawn in a 28 x 28 unit square: an accent tile with a speech bubble
/// and two lines. Shared by the SwiftUI mark and the UIKit launcher.
enum BrandMarkArtwork {
    static let unit: CGFloat = 28

    static var tile: CGPath {
        CGPath(roundedRect: CGRect(x: 0, y: 0, width: 28, height: 28), cornerWidth: 8, cornerHeight: 8, transform: nil)
    }

    static var bubble: CGPath {
        let bubble = CGMutablePath()
        bubble.move(to: CGPoint(x: 8.5, y: 8))
        bubble.addLine(to: CGPoint(x: 19.5, y: 8))
        bubble.addQuadCurve(to: CGPoint(x: 22, y: 10.5), control: CGPoint(x: 22, y: 8))
        bubble.addLine(to: CGPoint(x: 22, y: 16.5))
        bubble.addQuadCurve(to: CGPoint(x: 19.5, y: 19), control: CGPoint(x: 22, y: 19))
        bubble.addLine(to: CGPoint(x: 14, y: 19))
        bubble.addLine(to: CGPoint(x: 10.4, y: 21.8))
        bubble.addQuadCurve(to: CGPoint(x: 9.4, y: 21.3), control: CGPoint(x: 9.4, y: 22.2))
        bubble.addLine(to: CGPoint(x: 9.4, y: 19))
        bubble.addLine(to: CGPoint(x: 8.5, y: 19))
        bubble.addQuadCurve(to: CGPoint(x: 6, y: 16.5), control: CGPoint(x: 6, y: 19))
        bubble.addLine(to: CGPoint(x: 6, y: 10.5))
        bubble.addQuadCurve(to: CGPoint(x: 8.5, y: 8), control: CGPoint(x: 6, y: 8))
        bubble.closeSubpath()
        return bubble
    }

    static var lines: CGPath {
        let lines = CGMutablePath()
        lines.addRoundedRect(in: CGRect(x: 9.5, y: 11.4, width: 9, height: 1.6), cornerWidth: 0.8, cornerHeight: 0.8)
        lines.addRoundedRect(in: CGRect(x: 9.5, y: 14.4, width: 5.5, height: 1.6), cornerWidth: 0.8, cornerHeight: 0.8)
        return lines
    }

    /// The mark as an image of `size` points for one appearance (the launcher's face).
    static func image(size: CGFloat, dark: Bool) -> UIImage {
        let accent = UIColor(argb: dark ? EziTokens.Colors.accent.dark : EziTokens.Colors.accent.light)
        let onAccent = UIColor(argb: dark ? EziTokens.Colors.onAccent.dark : EziTokens.Colors.onAccent.light)
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { renderer in
            let context = renderer.cgContext
            context.scaleBy(x: size / unit, y: size / unit)
            context.addPath(tile)
            context.setFillColor(accent.cgColor)
            context.fillPath()
            context.addPath(bubble)
            context.setFillColor(onAccent.cgColor)
            context.fillPath()
            context.addPath(lines)
            context.setFillColor(accent.withAlphaComponent(0.85).cgColor)
            context.fillPath()
        }
    }
}

/// The Ezi Comments mark: an accent tile with a speech bubble.
struct BrandMark: View {
    var size: CGFloat = 28

    var body: some View {
        Canvas { context, canvasSize in
            let scale = canvasSize.width / BrandMarkArtwork.unit
            context.scaleBy(x: scale, y: scale)
            context.fill(Path(BrandMarkArtwork.tile), with: .color(Palette.accent))
            context.fill(Path(BrandMarkArtwork.bubble), with: .color(Palette.onAccent))
            context.fill(Path(BrandMarkArtwork.lines), with: .color(Palette.accent.opacity(0.85)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The pin outline: a rounded square with a sharp bottom-leading corner on the anchor point,
/// as on the web widget.
struct PinShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.width / 2
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.minY + radius), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.minY + radius), radius: radius,
                    startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), radius: radius,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: rect.minX + 2, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
