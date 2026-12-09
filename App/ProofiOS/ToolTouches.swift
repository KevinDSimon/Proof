import UIKit
import SwiftUI

/// What a touch on a tool drawn on the photo does, in the tool's points.
enum ToolTouch {
    /// One finger or the Pencil, which landed at the first point, is at the second.
    case moved(CGPoint, CGPoint)
    /// One finger or the Pencil, which landed at the first point, lifted at the second.
    case ended(CGPoint, CGPoint)
    /// A second finger landed while one finger was using the tool: what that finger did is
    /// taken back, and the two zoom and pan.
    case cancelled
    /// A hovering Pencil or the pointer is here, or `nil` once it leaves.
    case hover(CGPoint?)
    /// Two fingers pinched by this factor around this point.
    case zoom(Double, CGPoint)
    /// Two fingers moved by this much.
    case pan(CGVector)
    case zoomEnded
}

/// UIKit's recognizers, which count fingers, where SwiftUI's drag doesn't: one finger or the
/// Pencil uses the tool, such as placing and painting spots or drawing guides, and two zoom and
/// pan, as on the canvas the tool covers.
struct ToolTouches: UIViewRepresentable {
    /// A second finger takes back a finger's drag and zooms (`ToolTouch.cancelled`), for a tool
    /// that can undo what a drag did. Otherwise, once a finger is using the tool, a second one
    /// doesn't zoom.
    var secondFingerZooms = false
    let onTouch: (ToolTouch) -> Void

    func makeUIView(context: Context) -> ToolTouchView { ToolTouchView() }

    func updateUIView(_ view: ToolTouchView, context: Context) {
        view.onTouch = onTouch
        view.secondFingerZooms = secondFingerZooms
    }
}

final class ToolTouchView: UIView, UIGestureRecognizerDelegate {
    var onTouch: (ToolTouch) -> Void = { _ in }
    var secondFingerZooms = false

    private let tap = UITapGestureRecognizer()
    private let drag = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let twoFingerPan = UIPanGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    /// Where the drag landed.
    private var dragStart: CGPoint?
    /// The drag is the Pencil's, which a resting hand doesn't stop.
    private var dragIsPencil = false
    /// The pinch's center when last seen, so moving the fingers pans as they zoom, as in Photos.
    private var pinchCenter: CGPoint?

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        tap.addTarget(self, action: #selector(tapped))
        drag.maximumNumberOfTouches = 1
        drag.addTarget(self, action: #selector(dragged))
        pinch.addTarget(self, action: #selector(pinched))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.addTarget(self, action: #selector(twoFingerPanned))
        hover.addTarget(self, action: #selector(hovered))
        for recognizer in [tap, drag, pinch, twoFingerPan, hover] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let location = tap.location(in: self)
        onTouch(.moved(location, location))
        onTouch(.ended(location, location))
    }

    /// Where the latest touch landed. The drag begins only once the touch has moved, and by then
    /// its translation no longer reaches back to where it landed, so a press beside a small
    /// target, such as a mask's handle, would be taken from a point past its reach.
    private var landed: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if let touch = touches.first, (event?.allTouches?.count ?? 1) == 1 {
            landed = touch.location(in: self)
            dragIsPencil = touch.type == .pencil
        }
    }

    @objc private func dragged(_ drag: UIPanGestureRecognizer) {
        let location = drag.location(in: self)
        switch drag.state {
        case .began:
            let moved = drag.translation(in: self)
            let start = landed ?? CGPoint(x: location.x - moved.x, y: location.y - moved.y)
            dragStart = start
            onTouch(.moved(start, location))
        case .changed:
            if let dragStart { onTouch(.moved(dragStart, location)) }
        case .cancelled:
            if dragStart != nil { onTouch(.cancelled) }
            dragStart = nil
        default:
            if let dragStart { onTouch(.ended(dragStart, location)) }
            dragStart = nil
        }
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        let center = pinch.location(in: self)
        switch pinch.state {
        case .began:
            pinchCenter = center
        case .changed:
            if let last = pinchCenter { onTouch(.pan(CGVector(dx: center.x - last.x, dy: center.y - last.y))) }
            onTouch(.zoom(pinch.scale, center))
            pinch.scale = 1
            pinchCenter = center
        default:
            pinchCenter = nil
            onTouch(.zoomEnded)
        }
    }

    @objc private func twoFingerPanned(_ pan: UIPanGestureRecognizer) {
        guard pinchCenter == nil else { return }
        let moved = pan.translation(in: self)
        onTouch(.pan(CGVector(dx: moved.x, dy: moved.y)))
        pan.setTranslation(.zero, in: self)
    }

    @objc private func hovered(_ hover: UIHoverGestureRecognizer) {
        switch hover.state {
        case .began, .changed: onTouch(.hover(hover.location(in: self)))
        default: onTouch(.hover(nil))
        }
    }

    // A pinch whose first finger lands a moment early doesn't use the tool: the finger often
    // moves far enough to start a drag before the second lands, so the second finger takes the
    // drag back and zooms. The Pencil's drag keeps going, so a hand resting beside it doesn't
    // undo a stroke.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === drag || recognizer === tap { return recognizer.numberOfTouches <= 1 && pinchCenter == nil }
        if recognizer === pinch || recognizer === twoFingerPan {
            guard dragStart != nil else { return true }
            guard secondFingerZooms, !dragIsPencil else { return false }
            // Disabling ends the drag as cancelled, which takes back what it did.
            drag.isEnabled = false
            drag.isEnabled = true
            return true
        }
        return true
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let twoFingers: [UIGestureRecognizer] = [pinch, twoFingerPan]
        if twoFingers.contains(where: { $0 === recognizer }) && twoFingers.contains(where: { $0 === other }) { return true }
        // So a second finger can still zoom once the first has started a drag.
        if secondFingerZooms, (recognizer === drag && twoFingers.contains(where: { $0 === other }))
            || (other === drag && twoFingers.contains(where: { $0 === recognizer })) { return true }
        return recognizer === hover || other === hover
    }
}
