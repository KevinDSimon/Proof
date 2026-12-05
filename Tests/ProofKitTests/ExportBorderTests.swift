import CoreGraphics
import Foundation
import Testing
@testable import ProofKit

struct ExportBorderTests {
    private let landscape = CGSize(width: 2048, height: 1365)
    private let portrait = CGSize(width: 1365, height: 2048)

    @Test("Thickness 8 on 1:1 matches Lightroom's export: 81 pixels each side of the long edge, photo centered")
    func thicknessEightSquare() {
        let layout = ExportBorder(isOn: true, shape: .square, thickness: 8).layout(for: landscape)
        #expect(layout.canvas == CGSize(width: 2210, height: 2210))
        #expect(layout.photoOrigin == CGPoint(x: 81, y: 422))
    }

    @Test("Thickness 25 gives a 256-pixel border on the long edge, as Lightroom's export")
    func thicknessTwentyFive() {
        let layout = ExportBorder(isOn: true, shape: .square, thickness: 25).layout(for: landscape)
        #expect(layout.canvas == CGSize(width: 2560, height: 2560), "\(layout.canvas)")
        #expect(layout.photoOrigin.x == 256)
    }

    @Test("A border switched off leaves the photo as it is")
    func off() {
        let layout = ExportBorder(isOn: false, shape: .square, thickness: 25).layout(for: landscape)
        #expect(layout.canvas == landscape)
        #expect(layout.photoOrigin == .zero)
    }

    @Test("Even puts the same border on all four sides")
    func even() {
        let layout = ExportBorder(isOn: true, shape: .even, thickness: 8).layout(for: portrait)
        #expect(layout.canvas == CGSize(width: 1365 + 162, height: 2048 + 162))
        #expect(layout.photoOrigin == CGPoint(x: 81, y: 81))
    }

    @Test("Each shape gives a canvas of that shape with the border on the tight edges",
          arguments: ExportBorder.Shape.allCases.filter { $0 != .even })
    func shapes(shape: ExportBorder.Shape) throws {
        let ratio = try #require(shape.aspectRatio)
        let border = ExportBorder(isOn: true, shape: shape, thickness: 8)
        for photo in [landscape, portrait] {
            let (canvas, origin) = border.layout(for: photo)
            #expect(abs(canvas.width / canvas.height - ratio) < 1 / min(canvas.width, canvas.height))
            // At least the border on every side, and exactly it on the two tight edges.
            #expect(min(origin.x, origin.y) == 81)
            #expect(origin.x >= 81 && origin.y >= 81)
            #expect(abs(canvas.width - photo.width - 2 * origin.x) <= 1)
            #expect(abs(canvas.height - photo.height - 2 * origin.y) <= 1)
        }
    }

    @Test("Settings saved before the border existed read back with no border")
    func decodesSettingsWithoutBorder() throws {
        let saved = try JSONEncoder().encode(ExportSettings(format: .heic, colorSpace: .displayP3))
        var object = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
        object["border"] = nil
        let old = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(ExportSettings.self, from: old) == ExportSettings(format: .heic, colorSpace: .displayP3))
    }

    @Test("A border reads back with the settings")
    func roundTrip() throws {
        let settings = ExportSettings(border: ExportBorder(isOn: true, shape: .fourByFive, thickness: 12, color: .black))
        #expect(try JSONDecoder().decode(ExportSettings.self, from: JSONEncoder().encode(settings)) == settings)
    }

    @Test("An export with a border fills the canvas around the photo at its export size", .enabled(if: sampleDNG != nil))
    func rendersBorder() async throws {
        let url = try #require(sampleDNG)
        let plain = ExportSettings(size: .longEdge, longEdge: 300)
        var bordered = plain
        bordered.border = ExportBorder(isOn: true, shape: .square, thickness: 25)
        let photo = try await RAWRenderer().export(url, recipe: EditRecipe(), lut: nil, settings: plain)
        let image = try await RAWRenderer().export(url, recipe: EditRecipe(), lut: nil, settings: bordered)
        let (canvas, origin) = bordered.border.layout(for: CGSize(width: photo.width, height: photo.height))
        #expect(CGSize(width: image.width, height: image.height) == canvas)

        let data = try #require(image.dataProvider?.data as Data?)
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            let start = y * image.bytesPerRow + x * 4
            return Array(data[start..<start + 3])
        }
        #expect(pixel(0, 0) == [255, 255, 255])
        #expect(pixel(image.width - 1, image.height - 1) == [255, 255, 255])
        // The photo's own pixels sit at its origin, unchanged.
        let photoData = try #require(photo.dataProvider?.data as Data?)
        let row = Int(origin.y) + photo.height / 2, column = Int(origin.x)
        let photoStart = (photo.height / 2) * photo.bytesPerRow
        let start = row * image.bytesPerRow + column * 4
        #expect(Array(data[start..<start + photo.width * 4]) == Array(photoData[photoStart..<photoStart + photo.width * 4]))
    }
}
