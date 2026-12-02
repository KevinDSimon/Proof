import CoreGraphics
import Foundation
import Testing
@testable import ProofKit

struct FilmPreviewTests {
    @Test("Choosing a stock keeps the grain and halation amounts set for the last one")
    func choosingStock() {
        #expect(Film.choosing(.kodakPortra400, after: nil) == Film(.kodakPortra400))
        let xtra = Film(.fujifilmXtra400, grain: 40, halation: 120)
        #expect(Film.choosing(.kodakGold200, after: xtra) == Film(.kodakGold200, grain: 40, halation: 120))
        // An edit saved before the film's own grain gets it.
        #expect(Film.choosing(.kodakEktar100, after: Film(.kodakPortra400, grain: nil, halation: nil)).grain == 100)
    }

    @Test("Film previews show the edit without its film, and choosing another stock keeps them")
    func previewTarget() {
        let url = URL(fileURLWithPath: "/photo.dng")
        var recipe = EditRecipe()
        recipe.basic.exposure = 0.5
        recipe.film = Film(.kodakPortra160, grain: 30, halation: 100)
        recipe.switchedOff = [.film]
        let target = FilmPreviewTarget(url: url, recipe: recipe)
        #expect(target.recipe.film == nil)
        #expect(target.recipe.switchedOff.isEmpty)
        #expect(target.recipe.basic.exposure == 0.5)
        #expect(target.recipe(for: nil).film == nil)
        #expect(target.recipe(for: .kodakGold200).film == Film(.kodakGold200, grain: 30, halation: 100))

        var other = recipe
        other.film = Film.choosing(.kodakEktar100, after: recipe.film)
        #expect(FilmPreviewTarget(url: url, recipe: other) == target)
        other.film?.grain = 0
        #expect(FilmPreviewTarget(url: url, recipe: other) != target)
    }

    /// Runs only with `PROOF_SAMPLE_DNG`, like the other tests of real photos.
    @Test("Film previews decoded once match thumbnails rendered one at a time", .enabled(if: sampleDNG != nil))
    func previewsMatchThumbnails() async throws {
        let url = try #require(sampleDNG)
        let renderer = try RAWRenderer()
        let target = FilmPreviewTarget(url: url, recipe: .exposure(0.3))
        let stocks: [FilmStock?] = [nil, .kodakPortra400, .fujifilmXtra400]
        let previews = try await renderer.thumbnails(of: url, recipes: stocks.map(target.recipe(for:)), maxPixelSize: 160)
        for (stock, preview) in zip(stocks, previews) {
            let single = try await renderer.thumbnail(of: url, recipe: target.recipe(for: stock), maxPixelSize: 160)
            #expect(preview.width == single.width && preview.height == single.height)
            let a = Array(try #require(preview.dataProvider?.data) as Data)
            let b = Array(try #require(single.dataProvider?.data) as Data)
            #expect(zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "\(stock?.rawValue ?? "none")")
        }
    }
}
