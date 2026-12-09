import CoreGraphics
import Foundation
import Testing
@testable import ProofKit

struct HorizonTests {
    @Test("A line drawn level or upright needs no correction")
    func levelLine() throws {
        #expect(try #require(Horizon.correction(from: CGPoint(x: 10, y: 50), to: CGPoint(x: 200, y: 50))) == 0)
        #expect(try #require(Horizon.correction(from: CGPoint(x: 200, y: 50), to: CGPoint(x: 10, y: 50))) == 0)
        #expect(try #require(Horizon.correction(from: CGPoint(x: 40, y: 10), to: CGPoint(x: 40, y: 300))) == 0)
    }

    @Test("A line falling to the right is leveled by turning the photo counterclockwise")
    func fallingLine() throws {
        // On screen, with y downward: 5° below level toward the right.
        let radians = 5 * Double.pi / 180
        let end = CGPoint(x: 100 * cos(radians), y: 100 * sin(radians))
        let correction = try #require(Horizon.correction(from: .zero, to: end))
        #expect(abs(correction - -5) < 1e-9)
        // Drawn the other way along the same line, the correction is the same.
        let reversed = try #require(Horizon.correction(from: end, to: .zero))
        #expect(abs(reversed - -5) < 1e-9)
    }

    @Test("A line closer to vertical is made upright rather than level")
    func nearlyUprightLine() throws {
        // Leaning 3° clockwise from upright: down the screen and slightly left.
        let radians = 93 * Double.pi / 180
        let end = CGPoint(x: 100 * cos(radians), y: 100 * sin(radians))
        let correction = try #require(Horizon.correction(from: .zero, to: end))
        #expect(abs(correction - -3) < 1e-9)
    }

    @Test("Points too close together give no angle")
    func shortLine() {
        #expect(Horizon.correction(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5.5, y: 5)) == nil)
        #expect(Horizon.correction(from: .zero, to: CGPoint(x: 8, y: 2), minimumLength: 10) == nil)
    }

    @Test("A kept level line maps between the screen and the photo as the photo turns")
    func levelLineRoundTrip() {
        let shown = CGPoint(x: 120, y: -45)
        let point = LevelLine.photoPoint(of: shown, scale: 0.25, angle: 7)
        let back = LevelLine.shownPoint(of: point, scale: 0.25, angle: 7)
        #expect(abs(back.x - shown.x) < 1e-9 && abs(back.y - shown.y) < 1e-9)
    }

    @Test("A level line drawn on a straightened photo gives the angle that levels it")
    func levelLineOnStraightenedPhoto() throws {
        // The photo is already turned 4°; a line drawn level on screen needs no further change.
        let line = LevelLine(shownFrom: CGPoint(x: -100, y: 10), to: CGPoint(x: 100, y: 10), scale: 0.5, angle: 4)
        #expect(abs(try #require(line.straightenAngle) - 4) < 1e-9)
    }

    @Test("Moving a whole kept level line keeps its angle and follows the pointer on screen")
    func movingWholeLevelLine() throws {
        let line = LevelLine(shownFrom: CGPoint(x: -100, y: 0), to: CGPoint(x: 100, y: 0), scale: 0.5, angle: 6)
        let moved = line.moved(by: CGVector(dx: 0, dy: 30), scale: 0.5, angle: 6)
        #expect(abs(try #require(moved.straightenAngle) - 6) < 1e-9)
        let start = LevelLine.shownPoint(of: moved.start, scale: 0.5, angle: 6)
        #expect(abs(start.x - -100) < 1e-9 && abs(start.y - 30) < 1e-9)
    }

    @Test("Moving an end of a kept level line changes the angle by the turn it makes")
    func movingLevelLineEnd() throws {
        // Drawn level on an upright photo, then its right end dragged 3° down around its left end.
        let line = LevelLine(shownFrom: CGPoint(x: -100, y: 0), to: CGPoint(x: 100, y: 0), scale: 0.5, angle: 0)
        #expect(try #require(line.straightenAngle) == 0)
        let radians = 3 * Double.pi / 180
        let dragged = CGPoint(x: -100 + 200 * cos(radians), y: 200 * sin(radians))
        let moved = line.moving(isStart: false, to: dragged, scale: 0.5, angle: 0)
        #expect(abs(try #require(moved.straightenAngle) - -3) < 1e-9)
        #expect(moved.start == line.start)
        // On screen, the moved line is level once the photo is straightened by that angle.
        let start = LevelLine.shownPoint(of: moved.start, scale: 0.5, angle: -3)
        let end = LevelLine.shownPoint(of: moved.end, scale: 0.5, angle: -3)
        #expect(abs(start.y - end.y) < 1e-9)
    }

    @Test("Dragging outside a corner turns the photo the way the pointer goes around the center")
    func cornerTurn() {
        let center = CGPoint(x: 100, y: 100)
        // From the right of the center to straight below it: a quarter turn clockwise on screen.
        #expect(abs(Horizon.turn(around: center, from: CGPoint(x: 200, y: 100), to: CGPoint(x: 100, y: 200)) - 90) < 1e-9)
        // Down a little from the top right corner: a small clockwise turn.
        let small = Horizon.turn(around: center, from: CGPoint(x: 200, y: 0), to: CGPoint(x: 200, y: 10))
        #expect(small > 0 && small < 10)
        // Across the left side, where the angle wraps, the turn stays small.
        let wrapped = Horizon.turn(around: center, from: CGPoint(x: 0, y: 101), to: CGPoint(x: 0, y: 99))
        #expect(abs(wrapped - 1.1459) < 1e-3)
    }

    @Test("Vision levels a landscape whose horizon is tilted by a known angle", arguments: [6.0, -4.0])
    func detectedHorizon(tilt: Double) async throws {
        let image = try #require(Self.landscape(tilt: tilt))
        let correction = try #require(try await Horizon.correction(in: image))
        // Rising to the right is a counterclockwise tilt, leveled by turning clockwise.
        #expect(abs(correction - tilt) < 1)
    }

    @Test("Without a horizon, Vision gives no correction")
    func noHorizon() async throws {
        let image = try #require(Self.plain())
        #expect(try await Horizon.correction(in: image) == nil)
    }

    @Test("Auto levels a building by its edges, and leaves out the lean of its sides when the camera was tilted up")
    func straightenToBuilding() throws {
        let size = PerspectiveTransformTests.size
        let turned = PerspectiveTransformTests.building(seenThrough: PerspectiveTransform(rotate: 3, constrainCrop: false))
        #expect(abs(try #require(Upright.straightenAngle(segments: turned, size: size)) - 3) < 0.1)
        // Seen from below and turned a little: the sides lean in, which straightening can't fix.
        let fromBelow = PerspectiveTransformTests.building(seenThrough: PerspectiveTransform(vertical: -35, rotate: -2,
                                                                                            constrainCrop: false))
        #expect(abs(try #require(Upright.straightenAngle(segments: fromBelow, size: size)) - -2) < 0.2)
    }

    @Test("Auto leaves a photo alone when its only edges are a few slanted ones, such as a mountain's")
    func ridgeEdgesSayNothing() {
        let size = CGSize(width: 1024, height: 683)
        // Two stretches of a ridge, sloping 8° and 13° different ways, and a rock edge that happens
        // to lean as far as the first: two edges agreeing by chance don't turn the photo.
        let ridge = [LineSegment(start: SIMD2(80, 300), end: SIMD2(400, 255)),
                     LineSegment(start: SIMD2(520, 240), end: SIMD2(900, 328)),
                     LineSegment(start: SIMD2(610, 330), end: SIMD2(626, 450))]
        #expect(Upright.straightenAngle(segments: ridge, size: size) == nil)
        #expect(Upright.straightenAngle(segments: [], size: size) == nil)
    }

    @Test("Vision's horizon counts only when a straight edge runs along it")
    func visionHorizonNeedsAnEdge() {
        // Vision's +8.9° on a level Half Dome photo, whose ridge has no straight edge at that angle.
        let ridge = [LineSegment(start: SIMD2(80, 300), end: SIMD2(400, 226))]
        #expect(Horizon.borneOut(8.9, by: ridge) == nil)
        // A shore that runs 4° off level bears out a horizon 4° off.
        let shore = [LineSegment(start: SIMD2(0, 400), end: SIMD2(300, 400 + 300 * tan(4 * .pi / 180)))]
        #expect(Horizon.borneOut(-4, by: shore) == -4)
    }

    @Test("A level photo of a mountain with no horizon stays level")
    func levelMountain() async throws {
        let image = try #require(Self.mountain())
        let correction = try await Horizon.correction(in: image)
        #expect(correction == nil || abs(correction ?? 0) < 0.5)
    }

    /// A gray mountain against the sky, its ridge rising and falling in slanted stretches,
    /// with no level line anywhere.
    static func mountain(size: CGSize = CGSize(width: 1024, height: 683)) -> CGImage? {
        guard let context = bitmap(size) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.55, green: 0.72, blue: 0.92, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(gray: 0.35, alpha: 1))
        // Core Graphics has y upward.
        let ridge: [CGPoint] = [CGPoint(x: 0, y: 260), CGPoint(x: 260, y: 400), CGPoint(x: 430, y: 560),
                                CGPoint(x: 520, y: 600), CGPoint(x: 560, y: 470), CGPoint(x: 760, y: 380),
                                CGPoint(x: 1024, y: 330)]
        context.move(to: CGPoint(x: 0, y: 0))
        for point in ridge { context.addLine(to: point) }
        context.addLine(to: CGPoint(x: size.width, y: 0))
        context.closePath()
        context.fillPath()
        return context.makeImage()
    }

    /// Sky above ground, divided by a straight horizon through the center tilted `tilt` degrees
    /// counterclockwise.
    static func landscape(tilt: Double, size: CGSize = CGSize(width: 1200, height: 800)) -> CGImage? {
        guard let context = bitmap(size) else { return nil }
        // Core Graphics has y upward, so a positive slope rises to the right on screen.
        context.setFillColor(CGColor(srgbRed: 0.55, green: 0.72, blue: 0.92, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let slope = tan(tilt * .pi / 180)
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let reach = size.width
        context.setFillColor(CGColor(srgbRed: 0.22, green: 0.28, blue: 0.16, alpha: 1))
        context.move(to: CGPoint(x: middle.x - reach, y: middle.y - reach * slope))
        context.addLine(to: CGPoint(x: middle.x + reach, y: middle.y + reach * slope))
        context.addLine(to: CGPoint(x: middle.x + reach, y: -size.height))
        context.addLine(to: CGPoint(x: middle.x - reach, y: -size.height))
        context.closePath()
        context.fillPath()
        return context.makeImage()
    }

    static func plain(size: CGSize = CGSize(width: 1200, height: 800)) -> CGImage? {
        guard let context = bitmap(size) else { return nil }
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        return context.makeImage()
    }

    private static func bitmap(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
