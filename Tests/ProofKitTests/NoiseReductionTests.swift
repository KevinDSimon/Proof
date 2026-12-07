import CoreImage
import Foundation
import Testing
@testable import ProofKit

struct NoiseReductionTests {
    @Test("An edit saved at process version 9 keeps the decoder's noise reduction")
    func migratesEarlierEdit() throws {
        let json = #"{"formatVersion": 3, "processVersion": 9, "detail": {"noiseReduction": 40}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.processVersion == 9 && !recipe.reducesNoiseItself)
        #expect(NoiseReduction.of(recipe, camera: DetailTests.camera, decodeScale: 1) == nil)
        #expect(recipe.detail.decoded(camera: DetailTests.camera).luminanceNoiseReduction == 0.4)
    }

    @Test("Its radius follows the render's scale, and a render too small to show it skips it")
    func sigmasFollowScale() {
        var reduction = NoiseReduction(luminance: 1, detail: 0, color: 1, scale: 1)
        #expect(reduction.sigmas == (NoiseReduction.luminanceSigma, NoiseReduction.colorSigma))
        reduction.scale = 0.5
        #expect(reduction.sigmas == (NoiseReduction.luminanceSigma * pow(0.5, NoiseReduction.luminanceShrink), NoiseReduction.colorSigma / 2))
        reduction.scale = 0.05
        #expect(reduction.sigmas.luminance == 0)
        reduction.luminance = 0
        reduction.color = 0
        #expect(reduction.sigmas == (0, 0))
    }

    /// The canvas renders the photo smaller than the export, so how far noise reduction moves a
    /// small render has to be how far it moves the full one, shrunk to that size. With the
    /// amounts at 100, on the sample at the canvas's scales.
    @Test("The canvas's noise reduction matches the export's shrunk to its size", .enabled(if: sampleDNG != nil))
    func canvasMatchesExport() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        let region = CGRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1)
        var recipe = EditRecipe(), none = EditRecipe()
        recipe.detail = DetailAdjustments(sharpening: 0, noiseReduction: 100, noiseReductionDetail: 0, colorNoiseReduction: 100)
        none.detail = DetailAdjustments(sharpening: 0, noiseReduction: 0, noiseReductionDetail: 0, colorNoiseReduction: 0)
        let export = try SharpeningTests.linear(await renderer.render(region: region, scale: 1, recipe: recipe))
        let exportNone = try SharpeningTests.linear(await renderer.render(region: region, scale: 1, recipe: none))
        for scale in [0.5, 0.25] as [CGFloat] {
            let canvas = try SharpeningTests.linear(await renderer.render(region: region, scale: scale, recipe: recipe))
            let canvasNone = try SharpeningTests.linear(await renderer.render(region: region, scale: scale, recipe: none))
            func shrunk(_ image: CIImage) -> CIImage {
                image.transformed(by: CGAffineTransform(scaleX: canvas.extent.width / image.extent.width,
                                                        y: canvas.extent.height / image.extent.height),
                                  highQualityDownsample: true).cropped(to: canvas.extent)
            }
            let exported = Self.change(shrunk(export), shrunk(exportNone))
            let shown = Self.change(canvas, canvasNone)
            print("Noise reduction at \(scale): canvas change \(shown), export change \(exported)")
            #expect(abs(shown.luminance - exported.luminance) < exported.luminance / 4, "at \(scale): \(shown) against \(exported)")
            #expect(abs(shown.color - exported.color) < exported.color / 4, "at \(scale): \(shown) against \(exported)")
        }
    }

    /// The root-mean-square change in brightness and in color between two renders, as square
    /// roots of linear light.
    private static func change(_ a: CIImage, _ b: CIImage) -> (luminance: Double, color: Double) {
        func values(_ image: CIImage) -> [Float] {
            let rect = image.extent.integral.insetBy(dx: 2, dy: 2)
            var values = [Float](repeating: 0, count: Int(rect.width) * Int(rect.height) * 4)
            CIContext().render(image, toBitmap: &values, rowBytes: Int(rect.width) * 16, bounds: rect, format: .RGBAf,
                               colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
            return values
        }
        let first = values(a), second = values(b)
        var luminance = 0.0, color = 0.0
        for i in stride(from: 0, to: min(first.count, second.count), by: 4) {
            let u = (0..<3).map { Double(max(first[i + $0], 0)).squareRoot() }
            let v = (0..<3).map { Double(max(second[i + $0], 0)).squareRoot() }
            let y = (u[0] + 2 * u[1] + u[2]) / 4, z = (v[0] + 2 * v[1] + v[2]) / 4
            luminance += (y - z) * (y - z)
            for k in 0..<3 { color += pow((u[k] - y) - (v[k] - z), 2) / 3 }
        }
        let count = Double(min(first.count, second.count) / 4)
        return ((luminance / count).squareRoot(), (color / count).squareRoot())
    }
}
