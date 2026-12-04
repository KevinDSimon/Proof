import CoreGraphics
import Foundation
import Testing
@testable import ProofKit

struct ThumbnailEdgeTests {
    @Test("A rect in part pixels keeps the whole pixels two inside its edges")
    func opaqueRectTrimsPartPixels() {
        let rect = RAWRenderer.opaqueRect(of: CGRect(x: 0, y: -0.4, width: 512, height: 340.8))
        #expect(rect == CGRect(x: 2, y: 2, width: 508, height: 336))
    }

    @Test("A rect too small to trim is left whole")
    func opaqueRectKeepsTinyRects() {
        #expect(RAWRenderer.opaqueRect(of: CGRect(x: 0, y: 0, width: 3, height: 3)) == CGRect(x: 0, y: 0, width: 3, height: 3))
    }

    /// Partly transparent edge pixels showed as a light rim once the thumbnail was saved as JPEG
    /// and enlarged on the canvas while the photo opened (#473).
    @Test("A thumbnail's edge pixels are opaque and as bright as the pixels inside them, with and without a film",
          .enabled(if: sampleDNG != nil))
    func thumbnailEdgesMatchInside() async throws {
        let renderer = try RAWRenderer()
        for film in [nil, FilmStock.kodakPortra800] {
            var recipe = EditRecipe()
            recipe.chooseFilm(film)
            let image = try await renderer.thumbnail(of: try #require(sampleDNG), recipe: recipe, maxPixelSize: 512)
            let width = image.width, height = image.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let context = try #require(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            func pixel(_ x: Int, _ y: Int) -> [Int] { (0..<4).map { Int(pixels[(y * width + x) * 4 + $0]) } }
            // Each edge's middle pixel against the one three pixels in.
            for (edge, inside) in [((0, height / 2), (3, height / 2)), ((width - 1, height / 2), (width - 4, height / 2)),
                                   ((width / 2, 0), (width / 2, 3)), ((width / 2, height - 1), (width / 2, height - 4))] {
                let outer = pixel(edge.0, edge.1), inner = pixel(inside.0, inside.1)
                #expect(outer[3] == 255)
                #expect(zip(outer.prefix(3), inner.prefix(3)).allSatisfy { abs($0 - $1) <= 8 }, "\(film?.rawValue ?? "none") \(outer) \(inner)")
            }
        }
    }
}
