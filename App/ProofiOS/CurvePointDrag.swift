import ProofUI
import SwiftUI
import UIKit

/// A pan that starts only when the finger first touched a point on the tone curve (#504). Anywhere
/// else on the graph it fails at once, so the scroll view around it scrolls.
struct CurvePointDrag: UIGestureRecognizerRepresentable {
    let actions: CurvePointDragActions

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.actions = actions
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed:
            actions.changed(context.coordinator.start, context.converter.localLocation)
        case .ended, .cancelled, .failed:
            actions.ended()
        default:
            break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(actions: actions, converter: converter)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var actions: CurvePointDragActions
        let converter: CoordinateSpaceConverter
        /// Where the finger first touched, in the graph's coordinates.
        private(set) var start = CGPoint.zero

        init(actions: CurvePointDragActions, converter: CoordinateSpaceConverter) {
            self.actions = actions
            self.converter = converter
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let location = converter.localLocation, moved = pan.translation(in: pan.view)
            start = CGPoint(x: location.x - moved.x, y: location.y - moved.y)
            return actions.startsOnPoint(start)
        }

        /// The panel's scroll, and a sheet's own drag, wait for this one to fail.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}
