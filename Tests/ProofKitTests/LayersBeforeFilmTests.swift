import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// With a film, from process version 12, each layer's Exposure and White Balance act on the light
/// before the film, and luminance and color ranges measure that light (#567, decision 0093).
struct LayersBeforeFilmTests {
    @Test("Layers' Exposure and White Balance go before the film only with a film, from process version 12")
    func onlyWithFilmFromVersion12() {
        var recipe = EditRecipe(film: Film(.kodakPortra400))
        #expect(recipe.processVersion == EditRecipe.currentProcessVersion && recipe.layersLightSceneBeforeFilm)
        recipe.processVersion = 11
        #expect(!recipe.layersLightSceneBeforeFilm && recipe.lightsSceneBeforeFilm)
        #expect(!EditRecipe().layersLightSceneBeforeFilm)
    }

    @Test("A film edit saved at process version 11 keeps its version, so its layers stay on the print")
    func savedFilmEditKeepsLayersOnPrint() throws {
        let old = #"{"formatVersion": 3, "processVersion": 11, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}}"#
        var recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.processVersion == 11 && !recipe.layersLightSceneBeforeFilm)
        recipe.chooseFilm(.kodakGold200)
        let reopened = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(reopened.processVersion == 11)
    }

    @Test("Choosing a film for a photo without one brings its layers before the film")
    func choosingFilmMovesToCurrent() throws {
        let old = #"{"formatVersion": 3, "processVersion": 11}"#
        var recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        recipe.chooseFilm(.kodakPortra160)
        #expect(recipe.processVersion == EditRecipe.currentProcessVersion && recipe.layersLightSceneBeforeFilm)
    }

    @Test("The light pass takes Exposure, Temperature and Tint, and the print pass the rest")
    func splitsAdjustments() {
        var adjustments = LocalAdjustments()
        adjustments.exposure = 0.5
        adjustments.temperature = 20
        adjustments.tint = -10
        adjustments.shadows = 30
        adjustments.highlights = -20
        adjustments.dehaze = 10
        adjustments.saturation = 15
        let light = adjustments.part(.light), print = adjustments.part(.print)
        #expect(light.exposure == 0.5 && light.temperature == 20 && light.tint == -10)
        #expect(light.shadows == 0 && light.highlights == 0 && light.dehaze == 0 && light.saturation == 0)
        #expect(print.exposure == 0 && print.temperature == 0 && print.tint == 0)
        #expect(print.shadows == 30 && print.highlights == -20 && print.dehaze == 10 && print.saturation == 15)
        #expect(adjustments.part(.all) == adjustments)
    }

    @Test("A luminance range measures the reference it is given, not the image it changes")
    func rangeMeasuresReference() {
        let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        func patch(_ v: Double) -> CIImage {
            CIImage(color: CIColor(red: v, green: v, blue: v, colorSpace: space)!).cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        var lighter = LocalAdjustments()
        lighter.exposure = 1
        let layers = [Layer(name: "Bright", mask: Mask(.luminance(LuminanceRangeMask(lower: 70, upper: 100, smoothness: 0))),
                            adjustments: lighter)]
        func value(_ image: CIImage) -> Float { FilmStageTests.linear(image.cropped(to: CGRect(x: 0, y: 16, width: 32, height: 1)))[16].y }
        let dark = patch(0.02)
        #expect(abs(value(MaskStage.apply(layers, to: dark)) - 0.02) < 0.001)
        #expect(abs(value(MaskStage.apply(layers, to: dark, measuring: patch(2))) - 0.04) < 0.001)
        // Exposure is left out of the print pass, so it changes nothing there.
        #expect(abs(value(MaskStage.apply(layers, to: dark, measuring: patch(2), part: .print)) - 0.02) < 0.001)
    }

    /// Runs only with `PROOF_SAMPLE_DNG`, like the other tests of real photos.
    @Test("Process versions 11 and 12 render alike where nothing moves", .enabled(if: sampleDNG != nil))
    func unchangedWhereNothingMoves() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        func pixels(_ recipe: EditRecipe) async throws -> [UInt8] {
            let photo = try await renderer.render(fitting: CGSize(width: 256, height: 256), recipe: recipe)
            let image = try #require(CIImage(mtlTexture: photo.texture, options: [.colorSpace: RAWRenderer.colorSpace]))
            let cg = try #require(CIContext().createCGImage(image, from: image.extent))
            return Array(try #require(cg.dataProvider?.data) as Data)
        }
        func versions(_ recipe: EditRecipe) async throws -> ([UInt8], [UInt8]) {
            var old = recipe, new = recipe
            old.processVersion = 11
            new.processVersion = 12
            return (try await pixels(old), try await pixels(new))
        }
        let sky = Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.45))))
        var darker = LocalAdjustments()
        darker.exposure = -0.7
        // Without a film, a layer renders as it did.
        var plain = EditRecipe()
        plain.layers = [Layer(name: "Sky", mask: sky, adjustments: darker)]
        let (plainOld, plainNew) = try await versions(plain)
        #expect(plainOld == plainNew)
        // With a film and no layers, nothing moves.
        let (filmOld, filmNew) = try await versions(EditRecipe(film: Film(.kodakPortra400)))
        #expect(filmOld == filmNew)
        // A layer's Shadows stays on the print.
        var shadows = LocalAdjustments()
        shadows.shadows = 40
        var toned = EditRecipe(film: Film(.kodakPortra400))
        toned.layers = [Layer(name: "Sky", mask: sky, adjustments: shadows)]
        let (tonedOld, tonedNew) = try await versions(toned)
        #expect(tonedOld == tonedNew)
        // A layer's Exposure moves before the film.
        var exposed = EditRecipe(film: Film(.kodakPortra400))
        exposed.layers = [Layer(name: "Sky", mask: sky, adjustments: darker)]
        let (exposedOld, exposedNew) = try await versions(exposed)
        #expect(exposedOld != exposedNew)
    }
}
