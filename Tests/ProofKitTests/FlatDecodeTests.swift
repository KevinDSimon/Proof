import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// A photo with a film is decoded without the decoder's tone curve, from process version 7 (#435).
struct FlatDecodeTests {
    @Test("A film decodes without the tone curve from process version 7, and a photo without one keeps it")
    func decodesFlat() {
        var recipe = EditRecipe(film: Film(.kodakPortra400))
        #expect(recipe.processVersion == 7 && recipe.decodesFlat)
        recipe.processVersion = 6
        #expect(!recipe.decodesFlat)
        #expect(!EditRecipe().decodesFlat)
        // A film switched off renders as none.
        var off = EditRecipe(film: Film(.kodakPortra400))
        off.switchedOff.insert(.film)
        #expect(!off.rendered.decodesFlat)
    }

    @Test("A film saved at process version 6 keeps it, and keeps the tone curve")
    func savedFilmKeepsVersion() throws {
        let saved = #"{"formatVersion": 3, "processVersion": 6, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(saved.utf8))
        #expect(recipe.processVersion == 6 && recipe.film?.stock == .kodakPortra400)
        #expect(!recipe.decodesFlat)
    }

    @Test("Choosing a film for a photo without one brings its edit to the current version; another stock for a saved film keeps it")
    func choosingUpgrades() {
        var plain = EditRecipe()
        plain.processVersion = 5
        plain.basic.contrast = 20
        plain.chooseFilm(.kodakGold200)
        #expect(plain.processVersion == EditRecipe.currentProcessVersion && plain.decodesFlat)
        #expect(plain.basic.contrast == 20 && plain.film?.stock == .kodakGold200)

        var filmed = EditRecipe(film: Film(.kodakPortra400, grain: 40))
        filmed.processVersion = 6
        filmed.chooseFilm(.kodakEktar100)
        #expect(filmed.processVersion == 6 && filmed.film?.stock == .kodakEktar100 && filmed.film?.grain == 40)
        filmed.chooseFilm(nil)
        #expect(filmed.processVersion == 6 && filmed.film == nil)
    }

    @Test("A film pasted on a photo without one brings it to the current version, as choosing it would")
    func pastingUpgrades() {
        let source = EditRecipe(film: Film(.kodakGold200))
        var target = EditRecipe()
        target.processVersion = 6
        let pasted = target.pasting(CopiedSettings(from: source, items: [.film]))
        #expect(pasted.processVersion == EditRecipe.currentProcessVersion && pasted.film == source.film)
    }

    @Test("Stock previews render with the version choosing the stock would give, and None's with the photo's own")
    func previewVersions() {
        let url = URL(fileURLWithPath: "/photo.dng")
        var plain = EditRecipe()
        plain.processVersion = 6
        let fresh = FilmPreviewTarget(url: url, recipe: plain)
        #expect(fresh.recipe(for: .kodakPortra400).processVersion == EditRecipe.currentProcessVersion)
        #expect(fresh.recipe(for: nil).processVersion == 6)
        #expect(fresh.meteringRecipe.decodesFlat)

        var filmed = EditRecipe(film: Film(.kodakPortra400))
        filmed.processVersion = 6
        let saved = FilmPreviewTarget(url: url, recipe: filmed)
        #expect(saved.recipe(for: .kodakEktar100).processVersion == 6)
    }

    @Test("Flat tone is zero, and the decoded detail keeps the camera's tone")
    func detailCarriesTone() {
        let tone = DecoderTone(boost: 1, boostShadow: 0.9, shadowBias: 5, localToneMap: 0)
        var camera = CameraDetail(sharpness: 1, luminanceNoiseReduction: 0, detail: 0, colorNoiseReduction: 0.5)
        camera.tone = tone
        #expect(DetailAdjustments().decoded(camera: camera).tone == tone)
        #expect(DecoderTone.flat == DecoderTone(boost: 0, boostShadow: 0, shadowBias: 0, localToneMap: 0))
    }

    /// Runs only with `PROOF_SAMPLE_DNG`, like the other tests of real photos.
    @Test("A photo without a film renders the same after one with a film, on the reused decoder", .enabled(if: sampleDNG != nil))
    func reusedDecoderRestoresCurve() async throws {
        let url = try #require(sampleDNG)
        let size = CGSize(width: 256, height: 256)
        func pixels(_ renderer: RAWRenderer, _ recipe: EditRecipe) async throws -> [UInt8] {
            let photo = try await renderer.render(fitting: size, recipe: recipe)
            let image = try #require(CIImage(mtlTexture: photo.texture, options: [.colorSpace: RAWRenderer.colorSpace]))
            let cg = try #require(CIContext().createCGImage(image, from: image.extent))
            return Array(try #require(cg.dataProvider?.data) as Data)
        }
        let fresh = try RAWRenderer()
        try await fresh.open(url)
        let plain = try await pixels(fresh, EditRecipe())

        let reused = try RAWRenderer()
        try await reused.open(url)
        let filmed = try await pixels(reused, EditRecipe(film: Film(.kodakPortra400)))
        let after = try await pixels(reused, EditRecipe())
        #expect(after == plain)
        #expect(filmed != plain)
    }

    /// The Half Dome photo of #435: decoded flat, Center-weighted Auto meters about a stop up, as
    /// Negs does (+1.03 EV), instead of the 0.14 the tone curve left.
    @Test("With a film, Auto meters the photo as decoded without the tone curve", .enabled(if: sampleDNG != nil))
    func metersFlat() async throws {
        let url = try #require(sampleDNG)
        let renderer = try RAWRenderer()
        try await renderer.open(url)
        let withFilm = try await renderer.meteredExposure(recipe: EditRecipe(film: Film(.kodakPortra400)), metering: .centerWeighted)
        let withoutFilm = try await renderer.meteredExposure(recipe: EditRecipe(), metering: .centerWeighted)
        print("Center-weighted with film \(withFilm), without \(withoutFilm)")
        #expect(withFilm > withoutFilm + 0.5)
    }
}
