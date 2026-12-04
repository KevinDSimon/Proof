import CoreImage
import Foundation
import Testing
@testable import ProofKit

struct SharpeningTests {
    static let camera = DetailTests.camera

    static func film(_ recipe: EditRecipe = EditRecipe()) -> EditRecipe {
        var recipe = recipe
        recipe.chooseFilm(.kodakPortra400)
        return recipe
    }

    @Test("With a film, the default is Negs' scanner sharpening: 0.7 of 0.7 pixels on a 12 MP render")
    func filmDefault() throws {
        let sharpening = try #require(Sharpening.of(Self.film(), camera: Self.camera, decodeScale: 0.45, photoLongEdge: 4243))
        #expect(abs(sharpening.amount - 0.7) < 1e-6)
        #expect(abs(sharpening.sigmaPixels - 0.7) < 0.005)
        // Sized on the film: twice the pixels, twice the sigma, at the same amount.
        let full = try #require(Sharpening.of(Self.film(), camera: Self.camera, decodeScale: 0.9, photoLongEdge: 8486))
        #expect(abs(full.sigmaPixels - 2 * sharpening.sigmaPixels) < 1e-4 && full.amount == sharpening.amount)
        #expect(Self.film().shownDetail(camera: Self.camera).sharpening == 50)
    }

    @Test("Without a film, the default is the camera's sharpness, sized on the photo's own pixels")
    func photoDefault() throws {
        let camera = CameraDetail(sharpness: 0.8, luminanceNoiseReduction: 0, detail: 0, colorNoiseReduction: 0)
        let full = try #require(Sharpening.of(EditRecipe(), camera: camera, decodeScale: 1, photoLongEdge: 9504))
        #expect(abs(full.amount - 0.8) < 1e-6 && abs(full.sigmaPixels - 1.2) < 1e-6)
        let quarter = try #require(Sharpening.of(EditRecipe(), camera: camera, decodeScale: 0.25, photoLongEdge: 2376))
        #expect(quarter.amount == full.amount && abs(quarter.sigmaPixels - 0.3) < 1e-6)
        #expect(EditRecipe().shownDetail(camera: camera).sharpening == 40)
    }

    @Test("The slider sets the amount: 0 is none, 100 twice the default, values outside clamped")
    func sliderMapping() throws {
        func amount(_ value: Double, film: Bool) throws -> Float {
            var recipe = film ? Self.film() : EditRecipe()
            recipe.detail.sharpening = value
            return try #require(Sharpening.of(recipe, camera: Self.camera, decodeScale: 1, photoLongEdge: 9504)).amount
        }
        #expect(try amount(0, film: true) == 0 && amount(0, film: false) == 0)
        #expect(try abs(amount(100, film: true) - 1.4) < 1e-6 && abs(amount(100, film: false) - 2) < 1e-6)
        #expect(try amount(150, film: true) == amount(100, film: true) && amount(-5, film: false) == 0)
        var set = Self.film()
        set.detail.sharpening = 30
        #expect(set.shownDetail(camera: Self.camera).sharpening == 30)
    }

    @Test("A file saved at process version 7 keeps the decoder's sharpening, with or without a film")
    func migration() throws {
        for json in [#"{"formatVersion": 3, "processVersion": 7, "detail": {"sharpening": 70}}"#,
                     #"{"formatVersion": 3, "processVersion": 7, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}}"#] {
            let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
            #expect(recipe.processVersion == 7 && !recipe.sharpensItself)
            #expect(Sharpening.of(recipe, camera: Self.camera, decodeScale: 1, photoLongEdge: 9504) == nil)
            // The decoder sharpens by the slider as it always did, and the slider shows the camera's.
            #expect(recipe.detail.decoded(camera: Self.camera).sharpness == (recipe.detail.sharpening ?? 50) / 50)
            #expect(recipe.shownDetail(camera: Self.camera).sharpening == recipe.detail.sharpening ?? 50)
            let resaved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
            #expect(resaved?["processVersion"] as? Int == 7)
        }
        #expect(EditRecipe().processVersion == 8 && EditRecipe().sharpensItself)
        // Choosing a film for an edit without one brings it to the current version.
        var old = try JSONDecoder().decode(EditRecipe.self, from: Data(#"{"formatVersion": 3, "processVersion": 7}"#.utf8))
        old.chooseFilm(.kodakPortra400)
        #expect(old.sharpensItself)
    }

    @Test("The unsharp mask raises an edge's contrast and keeps flat areas and the light's total")
    func sharpensEdge() throws {
        let edge = Self.edge(width: 64, height: 16, at: 32, blur: 1.5)
        let sharpened = Sharpening(amount: 0.7, sigmaPixels: 1.6).apply(to: edge)
        let before = Self.row(edge, y: 8), after = Self.row(sharpened, y: 8)
        // Flat far from the edge, and the total over the row kept within rounding.
        #expect(abs(after[4] - before[4]) < 1e-4 && abs(after[60] - before[60]) < 1e-4)
        #expect(abs(after.reduce(0, +) - before.reduce(0, +)) < 1e-2)
        // Darker just below the edge and brighter just above.
        #expect(after[30] < before[30] - 0.01 && after[34] > before[34] + 0.01)
        // Never below 0, where the light was 0 or more.
        #expect(after.allSatisfy { $0 >= 0 })
        #expect(Sharpening(amount: 0, sigmaPixels: 1.6).apply(to: edge) === edge)
    }

    /// The canvas renders the photo smaller than the export; shrinking the export to the canvas's
    /// size should then give the canvas. A synthetic photo of fine edges, sharpened at full size
    /// and shrunk, against the same shrunk first and sharpened with the sigma scaled down: the
    /// sharpening raises fine contrast by nearly the same share in both.
    @Test("Sharpening a smaller render matches shrinking the sharpened full size")
    func matchesAcrossSizes() throws {
        let full = Self.bars(width: 768, height: 64, period: 9, blur: 1.2)
        let sharpening = Sharpening(amount: 1, sigmaPixels: 1.6)
        for shrink in [2.0, 4.0] {
            let small = Self.shrunk(full, by: shrink)
            let export = Self.contrast(Self.shrunk(sharpening.apply(to: full), by: shrink)) / Self.contrast(small)
            let canvas = Self.contrast(Sharpening(amount: 1, sigmaPixels: 1.6 / Float(shrink)).apply(to: small)) / Self.contrast(small)
            print("Sharpening bars shrunk ×\(shrink): canvas gain \(canvas), export gain \(export)")
            #expect(export > 1.05, "×\(shrink): export gain \(export)")
            #expect(abs(canvas - export) < (export - 1) / 4, "×\(shrink): canvas gain \(canvas), export gain \(export)")
        }
    }

    /// On the sample photo: a region at the canvas's scales against the same region at full size,
    /// shrunk. What the sharpening adds to fine contrast is compared, as a share of the render
    /// without it, so the decoder's own way of shrinking doesn't count. Before process version 8
    /// Apple's decoder didn't sharpen at half size or below, so the canvas showed none of it; from
    /// 8 the canvas shows the export's to within a third, with a film and without. The film's
    /// grain is left out, since its random pattern differs between sizes.
    @Test("The canvas's sharpness matches the export's shrunk to its size", .enabled(if: sampleDNG != nil))
    func canvasMatchesExport() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        let region = CGRect(x: 0.45, y: 0.42, width: 0.06, height: 0.09)
        var film = Self.film()
        film.film?.grain = 0
        var old = EditRecipe(profile: .apple)
        old.processVersion = 7
        for (name, recipe) in [("no film", EditRecipe()), ("film", film), ("version 7", old)] {
            var none = recipe
            none.detail.sharpening = 0
            let export = try Self.linear(await renderer.render(region: region, scale: 1, recipe: recipe))
            let exportNone = try Self.linear(await renderer.render(region: region, scale: 1, recipe: none))
            for scale in [0.5, 0.25] {
                let canvas = try Self.linear(await renderer.render(region: region, scale: scale, recipe: recipe))
                let canvasNone = try Self.linear(await renderer.render(region: region, scale: scale, recipe: none))
                func shrunk(_ image: CIImage) -> Double {
                    let scaled = image.transformed(by: CGAffineTransform(scaleX: canvas.extent.width / image.extent.width,
                                                                         y: canvas.extent.height / image.extent.height),
                                                   highQualityDownsample: true)
                    return Self.contrast(scaled.cropped(to: canvas.extent))
                }
                let exportGain = shrunk(export) / shrunk(exportNone)
                let canvasGain = Self.contrast(canvas) / Self.contrast(canvasNone)
                print("Sharpening \(name) at \(scale): canvas gain \(canvasGain), export gain \(exportGain)")
                #expect(exportGain > 1.1, "\(name) at \(scale): export gain \(exportGain)")
                if recipe.sharpensItself {
                    #expect(abs(canvasGain - exportGain) < (exportGain - 1) / 3,
                            "\(name) at \(scale): canvas gain \(canvasGain), export gain \(exportGain)")
                } else {
                    #expect(canvasGain == 1, "\(name) at \(scale): canvas gain \(canvasGain)")
                }
            }
        }
    }

    // MARK: - Helpers

    /// A vertical edge from 0.05 to 0.6 in linear light at `at`, softened by a Gaussian of `blur`.
    static func edge(width: Int, height: Int, at: Int, blur: Double) -> CIImage {
        image(width: width, height: height) { x, _ in
            0.05 + 0.55 * 0.5 * (1 + erf((Double(x) + 0.5 - Double(at)) / (blur * 2.0.squareRoot())))
        }
    }

    /// Vertical bars `period` pixels apart, softened by a Gaussian of `blur`.
    static func bars(width: Int, height: Int, period: Int, blur: Double) -> CIImage {
        image(width: width, height: height) { x, _ in
            var value = 0.0
            for bar in stride(from: 0, through: width, by: period) {
                let d = Double(x) + 0.5 - Double(bar)
                value += exp(-d * d / (2 * blur * blur))
            }
            return 0.1 + 0.3 * min(value, 1)
        }
    }

    static func image(width: Int, height: Int, value: (Int, Int) -> Double) -> CIImage {
        var floats = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let v = Float(value(x, y))
                floats[(y * width + x) * 4] = v
                floats[(y * width + x) * 4 + 1] = v
                floats[(y * width + x) * 4 + 2] = v
            }
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: data, bytesPerRow: width * 16, size: CGSize(width: width, height: height),
                       format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
    }

    static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])

    static func floats(_ image: CIImage) -> (values: [Float], width: Int, height: Int) {
        let extent = image.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        var floats = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &floats, rowBytes: width * 16, bounds: extent, format: .RGBAf,
                       colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        return (floats, width, height)
    }

    static func row(_ image: CIImage, y: Int) -> [Float] {
        let (values, width, _) = floats(image)
        return (0..<width).map { values[(y * width + $0) * 4 + 1] }
    }

    static func shrunk(_ image: CIImage, by factor: Double) -> CIImage {
        let scaled = image.transformed(by: CGAffineTransform(scaleX: 1 / factor, y: 1 / factor), highQualityDownsample: true)
        return scaled.cropped(to: scaled.extent.insetBy(dx: 1, dy: 1).integral)
    }

    /// The root mean square Laplacian of green, 4 pixels in from the edges: how much contrast sits
    /// in single-pixel detail.
    static func contrast(_ image: CIImage) -> Double {
        let (values, width, height) = floats(image)
        func green(_ x: Int, _ y: Int) -> Double { Double(values[(y * width + x) * 4 + 1]) }
        var sum = 0.0, count = 0
        for y in 4..<(height - 4) {
            for x in 4..<(width - 4) {
                let laplacian = 4 * green(x, y) - green(x - 1, y) - green(x + 1, y) - green(x, y - 1) - green(x, y + 1)
                sum += laplacian * laplacian
                count += 1
            }
        }
        return (sum / Double(count)).squareRoot()
    }

    static func linear(_ photo: RenderedPhoto) throws -> CIImage {
        let image = try #require(CIImage(mtlTexture: photo.texture, options: [.colorSpace: RAWRenderer.colorSpace]))
        // Copied out, so the next render can't reuse the texture underneath it.
        let (values, width, height) = floats(image)
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: data, bytesPerRow: width * 16, size: CGSize(width: width, height: height),
                       format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
    }
}
