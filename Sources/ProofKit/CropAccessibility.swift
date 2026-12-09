import CoreGraphics

/// The crop rectangle as VoiceOver reads and changes it (#87): one element whose value is its
/// size and place, a swipe up or down to grow or shrink it, and actions to move it and each edge.
/// The handles themselves are hidden from VoiceOver, since they can only be dragged.
extension CropFrame {
    /// How far one VoiceOver step moves the rectangle or an edge, as a share of the photo.
    public static let accessibilityStep = 0.05

    /// The rectangle's size and place, as VoiceOver reads it: "80% wide, 70% tall, centered", or
    /// "…, left of center and above center". Sizes are shares of the photo as turned.
    public var spokenDescription: String {
        guard imageSize.width > 0, imageSize.height > 0 else { return "" }
        let wide = Int((size.width / imageSize.width * 100).rounded())
        let tall = Int((size.height / imageSize.height * 100).rounded())
        // Within a hundredth of the middle reads as centered, so rounding doesn't say "left".
        let dx = center.x / imageSize.width - 0.5, dy = center.y / imageSize.height - 0.5
        var place: [String] = []
        if abs(dx) >= 0.01 { place.append(dx < 0 ? "left of center" : "right of center") }
        if abs(dy) >= 0.01 { place.append(dy < 0 ? "above center" : "below center") }
        return "\(wide)% wide, \(tall)% tall, " + (place.isEmpty ? "centered" : place.joined(separator: " and "))
    }

    /// The rectangle grown, or shrunk for a negative `steps`, around its center by
    /// `accessibilityStep` of the photo on each side per step, keeping `aspect` when there is one.
    public func resized(steps: Double, aspect: AspectRatio?) -> CropFrame {
        let d = CGVector(dx: steps * Self.accessibilityStep * imageSize.width / 2,
                         dy: steps * Self.accessibilityStep * imageSize.height / 2)
        return dragging(.topLeft, by: CGVector(dx: -d.dx, dy: -d.dy), aspect: aspect)
            .dragging(.bottomRight, by: d, aspect: aspect)
    }

    /// The rectangle moved by `steps` of `accessibilityStep` of the photo, right and down.
    public func stepped(dx: Double, dy: Double) -> CropFrame {
        moved(by: CGVector(dx: dx * Self.accessibilityStep * imageSize.width,
                           dy: dy * Self.accessibilityStep * imageSize.height))
    }

    /// The rectangle with the edge of `handle`, one of the four sides, moved one step outward,
    /// or inward when `outward` is false.
    public func steppingEdge(_ handle: CropHandle, outward: Bool, aspect: AspectRatio?) -> CropFrame {
        let sign = outward ? 1.0 : -1.0
        return dragging(handle, by: CGVector(dx: sign * Double(handle.horizontal) * Self.accessibilityStep * imageSize.width,
                                             dy: sign * Double(handle.vertical) * Self.accessibilityStep * imageSize.height),
                        aspect: aspect)
    }
}
