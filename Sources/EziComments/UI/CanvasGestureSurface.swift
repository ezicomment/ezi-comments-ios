import SwiftUI
import UIKit

/// What the canvas gestures report, in review-window points.
struct CanvasGestureHandlers {
    /// The current on-screen mapping (zoom, pan, keyboard translation, side panel scale).
    var geometry: () -> ImageGeometry
    /// What lies under a touch-down point in comment mode: empty canvas, the draft pin or a handle.
    var target: (CGPoint) -> PlacementTracker.Target
    var placementChanged: (PlacementTracker) -> Void
    var placementEnded: (PlacementTracker.Outcome) -> Void
    var placementCancelled: () -> Void
    /// A tap on the canvas with comment mode off (hides the keyboard, closes the card).
    var tapOutsideMode: (CGPoint) -> Void
    /// The new zoom and pan; the caller stores them.
    var geometryChanged: (ImageGeometry) -> Void
    /// A hovering pointer or pencil (nil when it leaves).
    var hover: (CGPoint?) -> Void
}

/// The canvas gestures, in UIKit so the finger count decides: with comment mode on one
/// finger places or drags and two fingers pan; with it off one finger pans. Pinch zooms
/// 1x to 4x around the fingers in both modes. No double-tap: it would delay the tap that
/// places a pin.
struct CanvasGestureSurface: UIViewRepresentable {
    var commentMode: Bool
    var handlers: CanvasGestureHandlers

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        context.coordinator.install(on: view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.handlers = handlers
        context.coordinator.commentMode = commentMode
    }

    func makeCoordinator() -> Coordinator { Coordinator(handlers: handlers) }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var handlers: CanvasGestureHandlers
        var commentMode = false {
            didSet { updateEnabled() }
        }

        private let place = UILongPressGestureRecognizer()
        private let tapOff = UITapGestureRecognizer()
        private let panOne = UIPanGestureRecognizer()
        private let panTwo = UIPanGestureRecognizer()
        private let pinch = UIPinchGestureRecognizer()
        private let hover = UIHoverGestureRecognizer()

        private var tracker: PlacementTracker?
        private var pinchStart: (zoom: CGFloat, focus: Fraction)?
        private var lastPan: CGPoint = .zero

        init(handlers: CanvasGestureHandlers) {
            self.handlers = handlers
        }

        func install(on view: UIView) {
            place.minimumPressDuration = 0
            place.allowableMovement = .greatestFiniteMagnitude
            place.numberOfTouchesRequired = 1
            place.addTarget(self, action: #selector(handlePlace(_:)))

            tapOff.addTarget(self, action: #selector(handleTapOff(_:)))

            panOne.minimumNumberOfTouches = 1
            panOne.maximumNumberOfTouches = 1
            panOne.allowedScrollTypesMask = .continuous
            panOne.addTarget(self, action: #selector(handlePan(_:)))

            panTwo.minimumNumberOfTouches = 2
            panTwo.maximumNumberOfTouches = 2
            panTwo.allowedScrollTypesMask = .continuous
            panTwo.addTarget(self, action: #selector(handlePan(_:)))

            pinch.addTarget(self, action: #selector(handlePinch(_:)))
            hover.addTarget(self, action: #selector(handleHover(_:)))

            for recognizer in [place, tapOff, panOne, panTwo, pinch, hover] as [UIGestureRecognizer] {
                recognizer.delegate = self
                view.addGestureRecognizer(recognizer)
            }
            updateEnabled()
        }

        private func updateEnabled() {
            place.isEnabled = commentMode
            tapOff.isEnabled = !commentMode
            panOne.isEnabled = !commentMode
            panTwo.isEnabled = commentMode
            if !commentMode, tracker != nil {
                tracker = nil
                handlers.placementCancelled()
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc private func handlePlace(_ recognizer: UILongPressGestureRecognizer) {
            let point = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began:
                guard pinchStart == nil else { return }
                let started = PlacementTracker(start: point, target: handlers.target(point))
                tracker = started
                handlers.placementChanged(started)
            case .changed:
                guard var current = tracker else { return }
                current.move(to: point)
                tracker = current
                handlers.placementChanged(current)
            case .ended:
                guard var current = tracker else { return }
                current.move(to: point)
                tracker = nil
                handlers.placementEnded(current.finish())
            case .cancelled, .failed:
                guard tracker != nil else { return }
                tracker = nil
                handlers.placementCancelled()
            default:
                break
            }
        }

        @objc private func handleTapOff(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            handlers.tapOutsideMode(recognizer.location(in: recognizer.view))
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            // While pinching, the pinch keeps the point between the fingers under them.
            guard pinchStart == nil else {
                lastPan = recognizer.translation(in: recognizer.view)
                return
            }
            switch recognizer.state {
            case .began:
                lastPan = .zero
            case .changed:
                let translation = recognizer.translation(in: recognizer.view)
                let delta = CGSize(width: translation.x - lastPan.x, height: translation.y - lastPan.y)
                lastPan = translation
                handlers.geometryChanged(handlers.geometry().panned(by: delta))
            default:
                lastPan = .zero
            }
        }

        @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            let point = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began:
                if tracker != nil {
                    tracker = nil
                    handlers.placementCancelled()
                    place.isEnabled = false
                    place.isEnabled = commentMode
                }
                let geometry = handlers.geometry()
                pinchStart = (geometry.zoom, geometry.fraction(at: point))
            case .changed:
                guard let start = pinchStart else { return }
                let geometry = handlers.geometry()
                handlers.geometryChanged(geometry.zoomed(to: start.zoom * recognizer.scale, keeping: start.focus, at: point))
            default:
                pinchStart = nil
            }
        }

        @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                handlers.hover(recognizer.location(in: recognizer.view))
            default:
                handlers.hover(nil)
            }
        }
    }
}
