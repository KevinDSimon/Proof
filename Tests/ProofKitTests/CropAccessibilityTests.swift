import CoreGraphics
import Testing
@testable import ProofKit

struct CropAccessibilityTests {
    static let photo = CGSize(width: 6000, height: 4000)

    @Test("VoiceOver reads the rectangle's size and place on the photo")
    func spokenDescription() {
        #expect(CropFrame.whole(Self.photo).spokenDescription == "100% wide, 100% tall, centered")
        let offCenter = CropFrame(center: CGPoint(x: 2000, y: 2600), size: CGSize(width: 4800, height: 2800), angle: 0,
                                  imageSize: Self.photo)
        #expect(offCenter.spokenDescription == "80% wide, 70% tall, left of center and below center")
    }

    @Test("Swiping down shrinks the rectangle around its center, keeping a locked ratio, and up grows it back")
    func resizing() {
        let whole = CropFrame.whole(Self.photo)
        let smaller = whole.resized(steps: -1, aspect: AspectRatio(3, 2))
        #expect(abs(smaller.size.width - 5700) < 1 && abs(smaller.size.height - 3800) < 1)
        #expect(abs(smaller.center.x - 3000) < 1 && abs(smaller.center.y - 2000) < 1)
        let back = smaller.resized(steps: 1, aspect: AspectRatio(3, 2))
        #expect(abs(back.size.width - 6000) < 1 && abs(back.size.height - 4000) < 1)
        // It can't grow past the photo.
        let grown = whole.resized(steps: 1, aspect: nil)
        #expect(abs(grown.size.width - 6000) < 1 && abs(grown.size.height - 4000) < 1)
    }

    @Test("Move and edge actions step a twentieth of the photo and stop at its edges")
    func movingAndEdges() {
        let frame = CropFrame(center: CGPoint(x: 3000, y: 2000), size: CGSize(width: 3000, height: 2000), angle: 0,
                              imageSize: Self.photo)
        #expect(abs(frame.stepped(dx: 1, dy: 0).center.x - 3300) < 1)
        #expect(abs(frame.stepped(dx: 0, dy: -1).center.y - 1800) < 1)
        let pulledIn = frame.steppingEdge(.top, outward: false, aspect: nil)
        #expect(abs(pulledIn.size.height - 1800) < 1 && abs(pulledIn.center.y - 2100) < 1)
        let extended = frame.steppingEdge(.right, outward: true, aspect: nil)
        #expect(abs(extended.size.width - 3300) < 1 && abs(extended.center.x - 3150) < 1)
        // Moved far right, it stops at the photo's edge.
        let far = frame.stepped(dx: 40, dy: 0)
        #expect(abs(far.center.x + far.size.width / 2 - 6000) < 1)
    }
}
