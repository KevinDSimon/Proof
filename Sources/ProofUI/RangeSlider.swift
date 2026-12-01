import SwiftUI

/// A range in the inspector, as Lightroom's luminance range: its name and its two ends on one
/// line, such as "68/100", and a track below with a thumb for each end. SwiftUI has no slider
/// with two thumbs. The part of the track outside the range is dimmed, so the colors along it
/// show what the range covers. Double-clicking or double-tapping the name resets it.
public struct RangeSlider: View {
    let title: String
    @Binding var lower: Double
    @Binding var upper: Double
    let bounds: ClosedRange<Double>
    /// What VoiceOver swipes and arrow keys step by.
    let step: Double
    /// Colors along the track from left to right.
    var track: [Color] = []
    let reset: () -> Void
    /// Called with `true` when a drag starts and `false` when it ends.
    var isAdjusting: (Bool) -> Void = { _ in }

    public init(title: String, lower: Binding<Double>, upper: Binding<Double>, bounds: ClosedRange<Double>,
                step: Double = 1, track: [Color] = [], reset: @escaping () -> Void,
                isAdjusting: @escaping (Bool) -> Void = { _ in }) {
        self.title = title
        self._lower = lower
        self._upper = upper
        self.bounds = bounds
        self.step = step
        self.track = track
        self.reset = reset
        self.isAdjusting = isAdjusting
    }

    private enum End { case lower, upper }

    /// The end being dragged, picked when the drag starts.
    @State private var dragging: End?
    private let thumbSize: CGFloat = 14

    public var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .inspectorLabelStyle()
                    .onTapGesture(count: 2, perform: reset)
                    .help("Double-click to reset")
                Spacer()
                Text("\(formatted(lower))/\(formatted(upper))")
                    .monospacedDigit()
                    .accessibilityHidden(true)
            }
            GeometryReader { geometry in
                let width = max(geometry.size.width - thumbSize, 1)
                let low = position(lower) * width
                let high = position(upper) * width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(track.isEmpty ? AnyShapeStyle(Color.sliderFill)
                              : AnyShapeStyle(LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing)))
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                        .frame(height: 4)
                        .padding(.horizontal, thumbSize / 2)
                    // Outside the range, dimmed.
                    Rectangle().fill(.black.opacity(0.6))
                        .frame(width: low, height: 6)
                        .offset(x: thumbSize / 2)
                    Rectangle().fill(.black.opacity(0.6))
                        .frame(width: max(width - high, 0), height: 6)
                        .offset(x: thumbSize / 2 + high)
                    thumb(.lower).offset(x: low)
                    thumb(.upper).offset(x: high)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let x = min(max((drag.location.x - thumbSize / 2) / width, 0), 1)
                            if dragging == nil {
                                // The nearer end; between two thumbs on top of each other, the
                                // one the drag heads toward.
                                let toLow = abs(drag.location.x - thumbSize / 2 - low)
                                let toHigh = abs(drag.location.x - thumbSize / 2 - high)
                                dragging = toLow < toHigh || (toLow == toHigh && x * width < low) ? .lower : .upper
                                isAdjusting(true)
                            }
                            set(dragging!, value(at: x))
                        }
                        .onEnded { _ in
                            dragging = nil
                            isAdjusting(false)
                        })
            }
            .frame(height: 18)
        }
        .contextMenu { Button("Reset \(title)", action: reset) }
    }

    private func thumb(_ end: End) -> some View {
        let value = end == .lower ? lower : upper
        let name = end == .lower ? "\(title) start" : "\(title) end"
        return Circle()
            .fill(.white)
            .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
            .frame(width: thumbSize, height: thumbSize)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(formatted(value))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: set(end, value + step)
                case .decrement: set(end, value - step)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Reset", reset)
    }

    /// Sets one end, rounded to a step, held in bounds and kept from passing the other end.
    private func set(_ end: End, _ newValue: Double) {
        let rounded = min(max((newValue / step).rounded() * step, bounds.lowerBound), bounds.upperBound)
        switch end {
        case .lower:
            let kept = min(rounded, upper)
            if kept != lower { lower = kept }
        case .upper:
            let kept = max(rounded, lower)
            if kept != upper { upper = kept }
        }
    }

    private func position(_ value: Double) -> Double {
        (value - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound)
    }

    private func value(at position: Double) -> Double {
        bounds.lowerBound + position * (bounds.upperBound - bounds.lowerBound)
    }

    private func formatted(_ number: Double) -> String {
        String(format: "%.0f", number.rounded() + 0)
    }
}
