import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// With a film, from process version 11, Highlights, Shadows and Dehaze act on the light before
/// the film rather than on the print (#566, decision 0092).
struct SceneBeforeFilmTests {
    @Test("Highlights, Shadows and Dehaze go before the film only with a film, from process version 11")
    func onlyWithFilmFromVersion11() {
        var recipe = EditRecipe(film: Film(.kodakPortra400))
        #expect(recipe.processVersion >= 11 && recipe.lightsSceneBeforeFilm)
        recipe.processVersion = 10
        #expect(!recipe.lightsSceneBeforeFilm)
        #expect(!EditRecipe().lightsSceneBeforeFilm)
    }

    @Test("A film edit saved at process version 10 keeps its version, so it keeps the earlier order")
    func savedFilmEditKeepsOrder() throws {
        let old = #"{"formatVersion": 3, "processVersion": 10, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}, "basic": {"shadows": 40}}"#
        var recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.processVersion == 10 && !recipe.lightsSceneBeforeFilm)
        recipe.chooseFilm(.kodakGold200)
        #expect(recipe.processVersion == 10)
        let reopened = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(reopened.processVersion == 10)
    }

    @Test("Choosing a film for a photo without one brings it to the new order")
    func choosingFilmMovesToCurrent() throws {
        let old = #"{"formatVersion": 3, "processVersion": 10, "basic": {"shadows": 40}}"#
        var recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        recipe.chooseFilm(.kodakPortra160)
        #expect(recipe.processVersion == EditRecipe.currentProcessVersion && recipe.lightsSceneBeforeFilm)
    }

    @Test("Before the film, Highlights acts 1.75 times as strongly, and Shadows as it does after")
    func highlightStrength() {
        // Three stops over middle gray, where Highlights acts fully: -50 takes 0.75 stops off.
        let bright = CIImage(color: CIColor(red: 1.44, green: 1.44, blue: 1.44, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 32, height: 32))
        func stops(_ image: CIImage) -> Float { log2(FilmStageTests.linear(image.cropped(to: CGRect(x: 0, y: 16, width: 32, height: 1)))[16].y / 1.44) }
        let after = stops(HighlightsShadows.apply(to: bright, highlights: -50, shadows: 0))
        let before = stops(HighlightsShadows.apply(to: bright, highlights: -50, shadows: 0,
                                                   highlightStrength: HighlightsShadows.beforeFilm))
        #expect(abs(after + 0.75) < 0.01)
        #expect(abs(before + 0.75 * 1.75) < 0.01)
        let lifted = stops(HighlightsShadows.apply(to: bright, highlights: 0, shadows: 60,
                                                   highlightStrength: HighlightsShadows.beforeFilm))
        #expect(lifted == stops(HighlightsShadows.apply(to: bright, highlights: 0, shadows: 60)))
    }

    /// Runs only with `PROOF_SAMPLE_DNG`, like the other tests of real photos.
    @Test("Without a film, and with the sliders at 0, process versions 10 and 11 render alike", .enabled(if: sampleDNG != nil))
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
            old.processVersion = 10
            new.processVersion = 11
            return (try await pixels(old), try await pixels(new))
        }
        var plain = EditRecipe()
        plain.basic.highlights = -60
        plain.basic.shadows = 40
        plain.basic.dehaze = 30
        let (plainOld, plainNew) = try await versions(plain)
        #expect(plainOld == plainNew)
        let (filmOld, filmNew) = try await versions(EditRecipe(film: Film(.kodakPortra400)))
        #expect(filmOld == filmNew)
        var lit = EditRecipe(film: Film(.kodakPortra400))
        lit.basic.shadows = 40
        let (litOld, litNew) = try await versions(lit)
        #expect(litOld != litNew)
    }
}
