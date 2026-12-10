import CoreGraphics
@testable import ProofUI
import SwiftUI
import Testing

@MainActor
struct SpotOutlineTests {
    /// How far `point` is from the nearest segment of `line`.
    private func distance(from point: CGPoint, to line: [CGPoint]) -> Double {
        zip(line, line.dropFirst()).map { a, b in
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            let t = lengthSquared > 0 ? min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared, 0), 1) : 0
            return hypot(point.x - (a.x + t * dx), point.y - (a.y + t * dy))
        }.min() ?? .infinity
    }

    @Test("A stroke's outline at a tight turn has no edge inside the stroke (#550)")
    func tightTurnHasNoInnerEdges() {
        // A quick hairpin, as a finger paints it: points a few points apart, turning sharply.
        let line = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0), CGPoint(x: 40, y: 2), CGPoint(x: 46, y: 8),
                    CGPoint(x: 44, y: 14), CGPoint(x: 36, y: 16), CGPoint(x: 18, y: 15), CGPoint(x: 4, y: 18)]
        let radius = 8.0
        var inside: [CGPoint] = []
        SpotLayout.area(along: line, radius: radius).forEach { element in
            switch element {
            case let .move(to: p), let .line(to: p): inside.append(p)
            case let .quadCurve(to: p, control: _): inside.append(p)
            case let .curve(to: p, control1: _, control2: _): inside.append(p)
            case .closeSubpath: break
            }
        }
        inside.removeAll { distance(from: $0, to: line) > radius - 1 }
        #expect(inside.isEmpty)
    }
}
