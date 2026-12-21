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
        #expect(layout.photo == CGRect(x: 81, y: 422, width: 2048, height: 1365))
    }

    @Test("Thickness 25 gives a 256-pixel border on the long edge, as Lightroom's export")
    func thicknessTwentyFive() {
        let layout = ExportBorder(isOn: true, shape: .square, thickness: 25).layout(for: landscape)
        #expect(layout.canvas == CGSize(width: 2560, height: 2560), "\(layout.canvas)")
        #expect(layout.photo.minX == 256)
    }

    @Test("A border switched off leaves the photo as it is")
    func off() {
        let layout = ExportBorder(isOn: false, shape: .square, thickness: 25).layout(for: landscape)
        #expect(layout.canvas == landscape)
        #expect(layout.photo == CGRect(origin: .zero, size: landscape))
    }

    @Test("Even puts the same border on all four sides")
    func even() {
        let layout = ExportBorder(isOn: true, shape: .even, thickness: 8).layout(for: portrait)
        #expect(layout.canvas == CGSize(width: 1365 + 162, height: 2048 + 162))
        #expect(layout.photo.origin == CGPoint(x: 81, y: 81))
    }

    @Test("Each shape gives a canvas of that shape with the border on the tight edges",
          arguments: ExportBorder.Shape.allCases.filter { $0 != .even })
    func shapes(shape: ExportBorder.Shape) throws {
        let ratio = try #require(shape.aspectRatio)
        let border = ExportBorder(isOn: true, shape: shape, thickness: 8)
        for photo in [landscape, portrait] {
            let layout = border.layout(for: photo)
            let canvas = layout.canvas, origin = layout.photo.origin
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
        let layout = bordered.border.layout(for: CGSize(width: photo.width, height: photo.height))
        let canvas = layout.canvas, origin = layout.photo.origin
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

    // MARK: Separate margins (#595)

    @Test("A border saved before separate margins reads with equal margins")
    func decodesBorderWithoutMarginsOrCaption() throws {
        let old = #"{"isOn":true,"shape":"4:5","thickness":12,"color":{"red":0,"green":0,"blue":0}}"#
        let border = try JSONDecoder().decode(ExportBorder.self, from: Data(old.utf8))
        #expect(border == ExportBorder(isOn: true, shape: .fourByFive, thickness: 12, color: .black))
        #expect(!border.separateMargins)
        #expect(border.layout(for: landscape) == ExportBorder(isOn: true, shape: .fourByFive, thickness: 12).layout(for: landscape))
    }

    @Test("Separate margins in Thickness steps give each side its own width, 0.5% of the long edge a step")
    func separateMarginsInSteps() {
        let border = ExportBorder(isOn: true, shape: .even, separateMargins: true,
                                  marginSteps: .init(top: 2, bottom: 10, left: 0, right: 25))
        let layout = border.layout(for: landscape)
        // 2048 × 0.5% = 10.24 pixels a step, rounded down per side.
        let (top, bottom, left, right) = (20, 102, 0, 256)
        #expect(layout.photo == CGRect(x: left, y: top, width: 2048, height: 1365))
        #expect(layout.canvas == CGSize(width: 2048 + left + right, height: 1365 + top + bottom))
    }

    @Test("Separate margins for a print size are lengths at the export resolution, each side its own")
    func separateMarginsInInches() {
        let border = ExportBorder(isOn: true, shape: .even, separateMargins: true,
                                  marginInches: .init(top: 0.25, bottom: 1, left: 0.5, right: 0.1))
        let layout = border.layout(for: landscape, resolution: 300, physicalMargins: true)
        let canvas = layout.canvas, photo = layout.photo
        #expect(photo.minY == 75)
        #expect(canvas.height - photo.maxY == 300)
        #expect(photo.minX == 150)
        #expect(canvas.width - photo.maxX == 30)
        #expect(photo.size == landscape)
    }

    @Test("With a shape, the fill that reaches it goes on top of separate margins, split between the two sides")
    func shapeFillOverSeparateMargins() {
        let border = ExportBorder(isOn: true, shape: .square, separateMargins: true,
                                  marginSteps: .init(top: 0, bottom: 10, left: 4, right: 8))
        let layout = border.layout(for: landscape)
        let (top, bottom, left, right) = (0, 102, 40, 81)
        let width = 2048 + left + right
        #expect(layout.canvas == CGSize(width: width, height: width))
        let fill = width - (1365 + top + bottom)
        #expect(layout.photo.minX == CGFloat(left))
        #expect(layout.photo.minY == CGFloat(top + fill / 2))
    }

    // MARK: Paper (#595)

    @Test("4×6 and 5×7 paper at 300 ppi give canvases of exactly the paper, turned to the photo",
          arguments: [(ExportSettings.Paper.fourBySix, 1200, 1800), (.fiveBySeven, 1500, 2100)])
    func paperCanvas(paper: ExportSettings.Paper, short: Int, long: Int) {
        var settings = ExportSettings(size: .print, paper: paper, resolution: 300)
        // A 4:5 photo, which isn't the paper's shape, so the fit is checked on both sides.
        settings.border = ExportBorder(isOn: true, shape: .square, separateMargins: true, marginInches: .init(all: 0.25))
        for (photo, canvas) in [(CGSize(width: 5000, height: 4000), CGSize(width: long, height: short)),
                                (CGSize(width: 4000, height: 5000), CGSize(width: short, height: long))] {
            let layout = settings.layout(for: photo)
            #expect(layout.canvas == canvas)
            // The photo keeps its shape and fits inside the 75-pixel margins, touching them on its tight sides.
            let p = layout.photo
            #expect(p.minX >= 75 && p.minY >= 75 && canvas.width - p.maxX >= 75 && canvas.height - p.maxY >= 75)
            #expect(min(p.minX, p.minY) == 75)
            #expect(abs(p.width / p.height - photo.width / photo.height) < 0.01)
        }
    }

    @Test("Thickness on paper is a share of the paper's long edge, and the border's ratio doesn't apply")
    func paperThickness() {
        var settings = ExportSettings(size: .print, paper: .fourBySix, resolution: 300)
        settings.border = ExportBorder(isOn: true, shape: .square, thickness: 8)
        #expect(settings.isOnPaper && settings.isValid)
        let layout = settings.layout(for: CGSize(width: 6000, height: 4000))
        #expect(layout.canvas == CGSize(width: 1800, height: 1200))
        // Thickness 8 is 4% of 1800 pixels on every side; the 3:2 photo fills the inside's height and is centered.
        #expect(layout.photo == CGRect(x: 108, y: 72, width: 1584, height: 1056))
    }

    @Test("Paper without a border fits the photo to the whole paper, on white")
    func paperWithoutBorder() {
        var settings = ExportSettings(size: .print, paper: .fiveBySeven, resolution: 300)
        settings.border.color = .black
        let layout = settings.layout(for: CGSize(width: 6000, height: 4000))
        #expect(layout.canvas == CGSize(width: 2100, height: 1500))
        #expect(layout.photo == CGRect(x: 0, y: 50, width: 2100, height: 1400))
        #expect(settings.canvasColor == .white)
    }

    @Test("A photo within 1% of the paper's shape fills it, trimmed evenly, rather than leaving slivers")
    func paperSnap() {
        let settings = ExportSettings(size: .print, paper: .fourBySix, resolution: 300)
        // A Leica M11's frame, 1.504:1, on 3:2 paper.
        let layout = settings.layout(for: CGSize(width: 9504, height: 6320))
        #expect(layout.canvas == CGSize(width: 1800, height: 1200))
        #expect(layout.photo == CGRect(x: 0, y: 0, width: 1800, height: 1200))
        #expect(layout.photoSize == CGSize(width: 1805, height: 1200))
        // 4:5 is far from 2:3, so it fits with white and nothing trimmed.
        let far = settings.layout(for: CGSize(width: 4000, height: 5000))
        #expect(far.photoSize == far.photo.size && far.photo.height == 1500)
    }

    @Test("Size settings saved before paper sizes read as they were")
    func decodesSizeWithoutPaper() throws {
        let saved = try JSONEncoder().encode(ExportSettings(size: .longEdge, longEdge: 1080))
        var object = try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])
        object["paper"] = nil
        let old = try JSONDecoder().decode(ExportSettings.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.size == .longEdge && old.paper == .fourBySix)
        #expect(!ExportSettings(size: .original).isOnPaper)
    }

    @Test("A print is exactly the paper, with the border's color around the photo", .enabled(if: sampleDNG != nil))
    func rendersPrint() async throws {
        let url = try #require(sampleDNG)
        var settings = ExportSettings(size: .print, paper: .fourBySix, resolution: 100)
        settings.border = ExportBorder(isOn: true, thickness: 4, color: .black)
        let image = try await RAWRenderer().export(url, recipe: EditRecipe(), lut: nil, settings: settings)
        #expect([image.width, image.height].sorted() == [400, 600])
        // Without a border the sample, a few pixels off 3:2, fills the paper with no white edge.
        settings.border.isOn = false
        let filled = try await RAWRenderer().export(url, recipe: EditRecipe(), lut: nil, settings: settings)
        #expect([filled.width, filled.height].sorted() == [400, 600])
        let filledData = try #require(filled.dataProvider?.data as Data?)
        #expect(Array(filledData[0..<3]) != [255, 255, 255])
        let layout = settings.layout(for: CGSize(width: image.width, height: image.height))
        #expect(layout.canvas == CGSize(width: image.width, height: image.height))
        let data = try #require(image.dataProvider?.data as Data?)
        #expect(Array(data[0..<3]) == [0, 0, 0])
    }
}
