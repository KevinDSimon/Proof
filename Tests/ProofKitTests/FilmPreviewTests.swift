import CoreGraphics
import Foundation
import Testing
@testable import ProofKit

struct FilmPreviewTests {
    @Test("Choosing a stock keeps the grain and halation amounts set for the last one")
    func choosingStock() {
        #expect(Film.choosing(.kodakPortra400, after: nil) == Film(.kodakPortra400).scanningWhereItCan())
        let xtra = Film(.fujifilmXtra400, grain: 40, halation: 120)
        #expect(Film.choosing(.kodakGold200, after: xtra) == Film(.kodakGold200, grain: 40, halation: 120).scanningWhereItCan())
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
        #expect(target.recipe(for: .kodakGold200).film == Film(.kodakGold200, grain: 30, halation: 100).scanningWhereItCan())

        var other = recipe
        other.film = Film.choosing(.kodakEktar100, after: recipe.film)
        #expect(FilmPreviewTarget(url: url, recipe: other) == target)
        other.film?.grain = 0
        #expect(FilmPreviewTarget(url: url, recipe: other) != target)
    }

    @Test("iPhone editing opens on Looks for a photo with no edits, a film or a LUT, and on Fine-tune for one edited without either")
    func openingSegment() {
        #expect(InspectorSegment.opening(for: EditRecipe()) == .looks)
        var edited = EditRecipe()
        edited.basic.contrast = 20
        #expect(InspectorSegment.opening(for: edited) == .fineTune)
        var filmed = edited
        filmed.film = Film(.kodakPortra400)
        #expect(InspectorSegment.opening(for: filmed) == .looks)
        var graded = edited
        graded.look = Look(lut: "Teal.cube")
        #expect(InspectorSegment.opening(for: graded) == .looks)
        #expect(PhoneTool.opening(for: graded) == .looks)
        #expect(PhoneTool.opening(for: edited) == .light)
        // The crop a camera saved in the file isn't an edit.
        var camera = EditRecipe()
        camera.crop = Crop(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        #expect(InspectorSegment.opening(for: camera, unedited: camera) == .looks)
        #expect(InspectorSegment.opening(for: camera) == .fineTune)
    }

    @Test("A photo has a film or a LUT: choosing one removes the other")
    func filmOrLook() {
        var recipe = EditRecipe()
        recipe.look = Look(lut: "Teal.cube", strength: 0.6)
        recipe.chooseFilm(.kodakPortra400)
        #expect(recipe.film?.stock == .kodakPortra400)
        #expect(recipe.look == nil)
        recipe.chooseLook("Warm/Amber.cube")
        #expect(recipe.film == nil)
        #expect(recipe.look == Look(lut: "Warm/Amber.cube", strength: 1))
        // Another LUT keeps the strength set for the last one.
        recipe.look?.strength = 0.4
        recipe.chooseLook("Teal.cube")
        #expect(recipe.look == Look(lut: "Teal.cube", strength: 0.4))
        // None removes the film and leaves the look.
        recipe.chooseFilm(nil)
        #expect(recipe.look?.lut == "Teal.cube")
    }

    @Test("Leaving a film for a LUT or None turns off the Exposure Auto metered for it, and keeps one set by hand")
    func leavingFilmExposure() {
        var metered = EditRecipe()
        metered.chooseFilm(.kodakPortra400)
        metered.basic.setMetered(1.4, by: .default)
        var toLook = metered
        toLook.chooseLook("Portra 400.cube")
        #expect(toLook.basic.exposure == 0 && toLook.basic.metering == nil)
        var toNone = metered
        toNone.chooseFilm(nil)
        #expect(toNone.basic.exposure == 0 && toNone.basic.metering == nil)
        // Another stock keeps Auto, which meters for it.
        var toStock = metered
        toStock.chooseFilm(.kodakGold200)
        #expect(toStock.basic.metering == .default)

        var byHand = EditRecipe()
        byHand.chooseFilm(.kodakPortra400)
        byHand.basic.exposure = 0.7
        byHand.chooseLook("Portra 400.cube")
        #expect(byHand.basic.exposure == 0.7)
        // Without a film, Auto turned on by the person stays when a LUT is chosen.
        var auto = EditRecipe()
        auto.basic.setMetered(0.5, by: .default)
        auto.chooseLook("Teal.cube")
        #expect(auto.basic.metering == .default && auto.basic.exposure == 0.5)
    }

    @Test("An edit saved with both a film and a LUT keeps both until one is chosen")
    func savedFilmAndLook() throws {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakGold200)
        recipe.look = Look(lut: "Teal.cube")
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(decoded.film == recipe.film)
        #expect(decoded.look == recipe.look)
    }

    @Test("The Looks card offers no LUT for a new edit, and shows a saved LUT's name and Strength until it's removed")
    func savedLUTOnly() {
        var recipe = EditRecipe()
        #expect(!recipe.offersLook)
        recipe.chooseFilm(.kodakPortra400)
        #expect(!recipe.offersLook)

        var saved = EditRecipe()
        saved.look = Look(lut: "Redlamp/Base Warm.cube", strength: 0.6)
        #expect(saved.offersLook)
        #expect(saved.look?.name == "Base Warm")
        #expect(saved.look?.strength == 0.6)
        // As the card's Remove LUT does.
        saved.look = nil
        #expect(!saved.offersLook)
    }

    @Test("Choosing a film for an edit saved with a LUT removes the LUT")
    func filmRemovesSavedLUT() {
        var recipe = EditRecipe()
        recipe.look = Look(lut: "Teal.cube", strength: 0.6)
        recipe.chooseFilm(.kodakGold200)
        #expect(!recipe.offersLook)
    }

    @Test("Exposure on the iPhone Film sheet and under Light is one value, Basic's")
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
        #expect(FilmStock.Group.blackAndWhite.stocks == [.kodakTriX400, .ilfordHP5Plus, .ilfordDelta3200, .fujifilmAcros100II, .ilfordFP4Plus,
                                                           .kodakTMax100, .kodakTMax400, .kodakTMaxP3200])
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
        // Exposure set by hand still meters the stocks, since a film decodes darker (#447); None
        // keeps it.
        let exposed = FilmPreviewTarget(url: url, recipe: .exposure(0.3))
        #expect(exposed.metersStocks)
        #expect(exposed.recipe(for: .kodakPortra400, metered: 0.6).basic.exposure == 0.6)
        #expect(exposed.recipe(for: nil, metered: 0.6).basic.exposure == 0.3)
        // A film already chosen at Exposure 0 meters the stocks (#437); at an Exposure the person
        // set, they show that Exposure, as choosing one keeps it.
        let filmedAtZero = FilmPreviewTarget(url: url, recipe: EditRecipe(film: Film(.kodakGold200)))
        #expect(filmedAtZero.metersStocks)
        var filmedRecipe = EditRecipe(film: Film(.kodakGold200))
        filmedRecipe.basic.exposure = 0.3
        let filmed = FilmPreviewTarget(url: url, recipe: filmedRecipe)
        #expect(!filmed.metersStocks)
        #expect(filmed.recipe(for: .kodakPortra400, metered: 0.6).basic.exposure == 0.3)
        // With Auto on, every preview shows the metered Exposure the photo already has.
        var autoRecipe = EditRecipe(film: Film(.kodakGold200))
        autoRecipe.basic.setMetered(0.4, by: .centerWeighted)
        let auto = FilmPreviewTarget(url: url, recipe: autoRecipe)
        #expect(!auto.metersStocks)
        #expect(auto.recipe(for: .kodakPortra400, metered: 0.6).basic.exposure == 0.4)
    }

    @Test("Previews at two exposures each match a thumbnail rendered on its own")
    func previewsAtTwoExposures() async throws {
        let url = ExposureMeteringTests.sampleJPEG
        let renderer = try RAWRenderer()
        let target = FilmPreviewTarget(url: url, recipe: EditRecipe())
        let stocks: [FilmStock?] = [nil, .kodakPortra400]
        let recipes = stocks.map { target.recipe(for: $0, metered: 1) }
        // The batch keeps None's decode as a half-float bitmap. The simulator's software GPU
        // rounds it a few levels differently in a handful of pixels, where a real GPU matches exactly.
        #if targetEnvironment(simulator)
        let tolerance = 5
        #else
        let tolerance = 2
        #endif
        let previews = try await renderer.thumbnails(of: url, recipes: recipes, maxPixelSize: 120)
        for (recipe, preview) in zip(recipes, previews) {
            let single = try await renderer.thumbnail(of: url, recipe: recipe, maxPixelSize: 120)
            let a = Array(try #require(preview.dataProvider?.data) as Data)
            let b = Array(try #require(single.dataProvider?.data) as Data)
            #expect(a.count == b.count)
            #expect(zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= tolerance })
        }
    }

    @Test("Previews of the open photo match a photo not open, and stay right as its kept decodes are reused (#556)")
    func previewsOfOpenPhoto() async throws {
        let url = ExposureMeteringTests.sampleJPEG
        let stocks: [FilmStock?] = [nil, .kodakPortra400, .ilfordHP5Plus]
        func recipes(contrast: Double, exposure: Double) -> [EditRecipe] {
            var recipe = EditRecipe()
            recipe.basic.contrast = contrast
            let target = FilmPreviewTarget(url: url, recipe: recipe)
            return stocks.map { target.recipe(for: $0, metered: exposure) }
        }
        func pixels(_ images: [CGImage]) throws -> [[UInt8]] {
            try images.map { Array(try #require($0.dataProvider?.data) as Data) }
        }
        let open = try RAWRenderer()
        try await open.open(url)
        // The open photo's are made first, then with only Contrast changed, which reuses the kept
        // decodes, then with another Exposure, which decodes again; each against a renderer that
        // has no photo open and decodes the file afresh.
        for (contrast, exposure) in [(0.0, 1.0), (30, 1), (30, -0.5)] {
            let fresh = try RAWRenderer()
            let shared = try await open.thumbnails(of: url, recipes: recipes(contrast: contrast, exposure: exposure), maxPixelSize: 120)
            let alone = try await fresh.thumbnails(of: url, recipes: recipes(contrast: contrast, exposure: exposure), maxPixelSize: 120)
            #expect(try pixels(shared) == pixels(alone))
        }
    }

    @Test("A stock's preview leaves out the photo's LUT and None's keeps it, as choosing them would (#456)")
    func filmPreviewsFollowChoosing() {
        var recipe = EditRecipe()
        recipe.look = Look(lut: "Teal.cube", strength: 0.6)
        let target = FilmPreviewTarget(url: URL(fileURLWithPath: "/photo.dng"), recipe: recipe)
        var chosen = recipe
        chosen.chooseFilm(.kodakPortra400)
        #expect(target.recipe(for: .kodakPortra400).look == chosen.look)
        #expect(target.recipe(for: .kodakPortra400).look == nil)
        #expect(target.recipe(for: nil).look == recipe.look)
        #expect(target.look == recipe.look)
    }

    @Test("The LUT previews show the photo without its film or the Exposure metered for it, as choosing a LUT leaves it (#456)")
    func lookPreviewsFollowChoosing() {
        var recipe = EditRecipe()
        recipe.chooseFilm(.kodakPortra400)
        recipe.basic.setMetered(0.8, by: .default)
        recipe.basic.contrast = 15
        let target = LookPreviewTarget(url: URL(fileURLWithPath: "/photo.dng"), recipe: recipe)
        var chosen = recipe
        chosen.chooseLook("Teal.cube")
        chosen.look = nil
        #expect(target.recipe == chosen)
        #expect(target.recipe.film == nil && target.recipe.basic.exposure == 0 && target.recipe.basic.contrast == 15)
        // An Exposure set by hand stays, as it does when a LUT is chosen.
        recipe.basic.exposure = 0.5
        #expect(LookPreviewTarget(url: URL(fileURLWithPath: "/photo.dng"), recipe: recipe).recipe.basic.exposure == 0.5)
    }

    @Test("The stocks' previews meter what choosing a stock would, so its Exposure can be taken (#553)")
    func previewMetersAsChoosing() {
        var recipe = EditRecipe()
        recipe.basic.setTemperature(4800)
        recipe.basic.contrast = 20
        recipe.crop = Crop(x: 0.1, y: 0.1, width: 0.6, height: 0.6)
        recipe.switchedOff = [.film]
        let target = FilmPreviewTarget(url: URL(fileURLWithPath: "/photo.dng"), recipe: recipe)
        for stock in [FilmStock.kodakGold200, .ilfordHP5Plus] {
            var chosen = recipe
            chosen.chooseFilm(stock)
            chosen.switchedOff.remove(.film)
            #expect(RAWRenderer.meteringInput(of: target.meteringRecipe) == RAWRenderer.meteringInput(of: chosen))
        }
        // Another white balance reaches the film differently, so the previews' Exposure doesn't fit.
        var warmer = recipe
        warmer.basic.setTemperature(6500)
        warmer.chooseFilm(.kodakGold200)
        warmer.switchedOff.remove(.film)
        #expect(RAWRenderer.meteringInput(of: target.meteringRecipe) != RAWRenderer.meteringInput(of: warmer))
        // Without the film the photo isn't decoded flat, so it meters differently too.
        #expect(RAWRenderer.meteringInput(of: target.meteringRecipe) != RAWRenderer.meteringInput(of: recipe))
    }

    @Test("On a real photo, the previews' metered Exposure is the one choosing a stock meters (#553)",
          .enabled(if: sampleDNG != nil))
    func previewMeteringOnRealPhoto() async throws {
        let url = try #require(sampleDNG)
        let renderer = try RAWRenderer()
        try await renderer.open(url)
        let recipe = EditRecipe()
        let target = FilmPreviewTarget(url: url, recipe: recipe)
        let previewed = try await renderer.meteredExposure(recipe: target.meteringRecipe, metering: .default)
        var chosen = recipe
        chosen.chooseFilm(.fujifilmC200)
        #expect(try await renderer.meteredExposure(recipe: chosen, metering: .default) == previewed)
    }
}
