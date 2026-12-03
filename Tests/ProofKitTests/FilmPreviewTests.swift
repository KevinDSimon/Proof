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

    @Test("The inspector opens on Film for a photo with no edits or with a film, and on Fine-tune for one edited without a film")
    func openingSegment() {
        #expect(InspectorSegment.opening(for: EditRecipe()) == .film)
        var edited = EditRecipe()
        edited.basic.contrast = 20
        #expect(InspectorSegment.opening(for: edited) == .fineTune)
        var filmed = edited
        filmed.film = Film(.kodakPortra400)
        #expect(InspectorSegment.opening(for: filmed) == .film)
        // The crop a camera saved in the file isn't an edit.
        var camera = EditRecipe()
        camera.crop = Crop(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        #expect(InspectorSegment.opening(for: camera, unedited: camera) == .film)
        #expect(InspectorSegment.opening(for: camera) == .fineTune)
    }

    @Test("Exposure in the Film and Fine-tune segments is one value, Basic's")
    func exposureInBothSegments() {
        var recipe = EditRecipe()
        recipe[keyPath: InspectorSegment.exposure] = 0.7
        #expect(recipe.basic.exposure == 0.7)
        recipe.basic.exposure = -1.2
        #expect(recipe[keyPath: InspectorSegment.exposure] == -1.2)
    }

    @Test("The film picker previews only the shown group, and every group it shows has stocks")
    func previewsOfShownGroup() {
        #expect(FilmStock.Group.shown.allSatisfy { !$0.stocks.isEmpty })
        #expect(FilmStock.Group.shown.flatMap(\.stocks).sorted { $0.rawValue < $1.rawValue }
                    == FilmStock.all.sorted { $0.rawValue < $1.rawValue })
        let url = URL(fileURLWithPath: "/photo.dng")
        let color = FilmPreviewTarget(url: url, recipe: EditRecipe(), stocks: FilmStock.Group.color.stocks)
        #expect(color.stocks.allSatisfy { $0.group == .color })
        // Another group is another set of previews to make.
        #expect(FilmPreviewTarget(url: url, recipe: EditRecipe(), stocks: [.kodakPortra400]) != color)
    }

    @Test("Vision3 and CineStill 800T are the Cine group, the slide films the Slide group and the black-and-white stocks the Black & White group, so the picker shows Color, Cine, Slide and Black & White")
    func groups() {
        #expect(FilmStock.Group.cine.stocks == [.kodakVision3_50D, .kodakVision3_250D, .kodakVision3_500T, .cinestill800T])
        #expect(FilmStock.Group.slide.stocks == [.fujifilmVelvia50, .fujifilmProvia100F, .kodakEktachrome100, .kodakKodachrome64])
        #expect(FilmStock.Group.blackAndWhite.stocks == [.kodakTriX400, .ilfordHP5Plus, .ilfordDelta3200, .fujifilmAcros100II])
        #expect(FilmStock.Group.color.stocks.count == 9)
        #expect(FilmStock.Group.shown == [.color, .cine, .slide, .blackAndWhite])
        #expect(Set(FilmStock.all.map(\.name)).count == FilmStock.all.count)
        #expect(!FilmStock.all.contains { $0.name == $0.rawValue })
    }

    /// Runs only with `PROOF_SAMPLE_DNG`, like the other tests of real photos.
    @Test("Film previews decoded once match thumbnails rendered one at a time", .enabled(if: sampleDNG != nil))
    func previewsMatchThumbnails() async throws {
        let url = try #require(sampleDNG)
        let renderer = try RAWRenderer()
        let target = FilmPreviewTarget(url: url, recipe: .exposure(0.3))
        let stocks: [FilmStock?] = [nil, .kodakPortra400, .fujifilmXtra400]
        let previews = try await renderer.thumbnails(of: url, recipes: stocks.map { target.recipe(for: $0) }, maxPixelSize: 160)
        for (stock, preview) in zip(stocks, previews) {
            let single = try await renderer.thumbnail(of: url, recipe: target.recipe(for: stock), maxPixelSize: 160)
            #expect(preview.width == single.width && preview.height == single.height)
            let a = Array(try #require(preview.dataProvider?.data) as Data)
            let b = Array(try #require(single.dataProvider?.data) as Data)
            #expect(zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "\(stock?.rawValue ?? "none")")
        }
    }

    @Test("Stock previews show the metered Exposure when choosing a stock would meter, and None its own")
    func previewsAtMeteredExposure() {
        let url = URL(fileURLWithPath: "/photo.dng")
        let fresh = FilmPreviewTarget(url: url, recipe: EditRecipe())
        #expect(fresh.metersStocks)
        #expect(fresh.recipe(for: .kodakPortra400, metered: 0.6).basic.exposure == 0.6)
        #expect(fresh.recipe(for: .kodakPortra400, metered: 0.6).basic.metering == .centerWeighted)
        #expect(fresh.recipe(for: nil, metered: 0.6).basic.exposure == 0)
        // Exposure set by hand, or a film already chosen, is what every preview shows.
        let exposed = FilmPreviewTarget(url: url, recipe: .exposure(0.3))
        #expect(!exposed.metersStocks)
        #expect(exposed.recipe(for: .kodakPortra400, metered: 0.6).basic.exposure == 0.3)
        let filmed = FilmPreviewTarget(url: url, recipe: EditRecipe(film: Film(.kodakGold200)))
        #expect(!filmed.metersStocks)
        #expect(!EditRecipe(film: Film(.kodakGold200)).metersOnChoosingFilm)
    }

    @Test("Previews at two exposures each match a thumbnail rendered on its own")
    func previewsAtTwoExposures() async throws {
        let url = ExposureMeteringTests.sampleJPEG
        let renderer = try RAWRenderer()
        let target = FilmPreviewTarget(url: url, recipe: EditRecipe())
        let stocks: [FilmStock?] = [nil, .kodakPortra400]
        let recipes = stocks.map { target.recipe(for: $0, metered: 1) }
        let previews = try await renderer.thumbnails(of: url, recipes: recipes, maxPixelSize: 120)
        for (recipe, preview) in zip(recipes, previews) {
            let single = try await renderer.thumbnail(of: url, recipe: recipe, maxPixelSize: 120)
            let a = Array(try #require(preview.dataProvider?.data) as Data)
            let b = Array(try #require(single.dataProvider?.data) as Data)
            #expect(a.count == b.count)
            #expect(zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 2 })
        }
    }
}
