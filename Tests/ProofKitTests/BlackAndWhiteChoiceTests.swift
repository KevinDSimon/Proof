import Foundation
import Testing
@testable import ProofKit

struct BlackAndWhiteChoiceTests {
    @Test("Each color, cine and slide stock switches to the black-and-white stock closest in speed")
    func nearestStock() {
        let acros: [FilmStock] = [.kodakEktar100, .kodakPortra160, .kodakGold200, .fujifilmC200, .kodakVision3_50D,
                                  .fujifilmVelvia50, .fujifilmProvia100F, .kodakEktachrome100, .kodakKodachrome64]
        let triX: [FilmStock] = [.kodakPortra400, .fujifilmXtra400, .kodakUltramax400, .fujifilmPro400H,
                                 .kodakVision3_250D, .kodakVision3_500T]
        let delta: [FilmStock] = [.kodakPortra800, .cinestill800T]
        #expect(acros.allSatisfy { $0.nearestBlackAndWhite == .fujifilmAcros100II })
        #expect(triX.allSatisfy { $0.nearestBlackAndWhite == .kodakTriX400 })
        #expect(delta.allSatisfy { $0.nearestBlackAndWhite == .ilfordDelta3200 })
        // Every stock this Proof offers is listed above, or is black and white and stays itself.
        let listed = Set(acros + triX + delta)
        for stock in FilmStock.all where !listed.contains(stock) {
            #expect(stock.group == .blackAndWhite && stock.nearestBlackAndWhite == stock)
        }
    }

    @Test("Without a film the switch is the Treatment, and the swatches set the mix")
    func withoutFilm() {
        var recipe = EditRecipe()
        #expect(!recipe.isBlackAndWhite)
        recipe.setBlackAndWhite(true)
        #expect(recipe.blackAndWhite.isOn && recipe.film == nil)
        #expect(recipe.blackAndWhiteFilter == nil && !recipe.hasCustomBlackAndWhiteMix)
        recipe.chooseBlackAndWhiteFilter(.yellowGreen)
        #expect(recipe.blackAndWhiteFilter == .yellowGreen)
        #expect(recipe.blackAndWhite.filter == .yellowGreen)
        recipe.chooseBlackAndWhiteFilter(nil)
        #expect(recipe.blackAndWhite.filter == BlackAndWhite.Filter.none)
        recipe.setBlackAndWhite(false)
        #expect(!recipe.isBlackAndWhite)
    }

    @Test("Every swatch has a mix, and a mix of the person's own marks none")
    func mixForEverySwatch() {
        for filter in FilmFilter.all {
            #expect(BlackAndWhite.Filter(filter).filmFilter == filter)
        }
        #expect(BlackAndWhite.Filter(FilmFilter(rawValue: "wratten_47")) == BlackAndWhite.Filter.none)
        var recipe = EditRecipe()
        recipe.blackAndWhite = BlackAndWhite(isOn: true, red: 25, green: -10)
        #expect(recipe.hasCustomBlackAndWhiteMix)
        recipe.chooseBlackAndWhiteFilter(.red)
        #expect(!recipe.hasCustomBlackAndWhiteMix && recipe.blackAndWhiteFilter == .red)
    }

    @Test("A black-and-white stock reads Black & White, and the swatches set its glass")
    func blackAndWhiteStock() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakTriX400)
        #expect(recipe.isBlackAndWhite && !recipe.blackAndWhite.isOn)
        recipe.chooseBlackAndWhiteFilter(.orange)
        #expect(recipe.film?.filter == .orange)
        #expect(recipe.blackAndWhite.filter == BlackAndWhite.Filter.none)
        #expect(recipe.blackAndWhiteFilter == .orange)
    }

    @Test("Black & White on a color stock switches to the stock closest in speed, and Color returns to it")
    func colorStockRoundTrip() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400, grain: 40, halation: 70, filter: .red)
        recipe.setBlackAndWhite(true)
        #expect(recipe.film?.stock == .kodakTriX400)
        #expect(recipe.film?.colorStock == .kodakPortra400)
        #expect(recipe.film?.filter == .red)
        #expect(recipe.film?.grain == 40 && recipe.film?.halation == 70)
        #expect(!recipe.blackAndWhite.isOn)
        // Another black-and-white stock keeps the stock to return to.
        recipe.chooseFilm(.ilfordHP5Plus)
        #expect(recipe.film?.colorStock == .kodakPortra400)
        recipe.chooseBlackAndWhiteFilter(.green)
        recipe.setBlackAndWhite(false)
        #expect(recipe.film?.stock == .kodakPortra400)
        #expect(recipe.film?.colorStock == nil)
        // The filter stays, unrendered, and carries over the next time.
        recipe.setBlackAndWhite(true)
        #expect(recipe.film?.filter == .green)
        // A color stock chosen in the Look card forgets the stock to return to.
        recipe.chooseFilm(.kodakEktar100)
        #expect(recipe.film?.colorStock == nil)
    }

    @Test("Color on a black-and-white stock with no stock to return to removes the film")
    func colorWithoutSavedStock() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakTriX400)
        recipe.setBlackAndWhite(false)
        #expect(recipe.film == nil)
        #expect(!recipe.isBlackAndWhite)
    }

    @Test("A color film with the Treatment on, from an older edit, turns the Treatment off for Color")
    func olderColorFilmTreatment() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        recipe.blackAndWhite.isOn = true
        #expect(recipe.isBlackAndWhite)
        recipe.setBlackAndWhite(false)
        #expect(!recipe.blackAndWhite.isOn && recipe.film?.stock == .kodakPortra400)
    }

    @Test("A film saved before the color stock to return to reads with none and is saved without one")
    func migratesWithoutColorStock() throws {
        let old = #"{"formatVersion": 3, "processVersion": 8, "film": {"stock": "kodak_trix400_d76_8min", "version": "28bf883", "grain": 100, "halation": 100, "filter": "hoya_r1"}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        let film = try #require(recipe.film)
        #expect(film.colorStock == nil && film.filter == .red)
        #expect(recipe.processVersion == 8)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let savedFilm = try #require(written?["film"] as? [String: Any])
        #expect(savedFilm["colorStock"] == nil)
    }

    @Test("The color stock to return to is saved in the film by its stock key, and read back")
    func savesColorStock() throws {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        recipe.setBlackAndWhite(true)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let film = try #require(written?["film"] as? [String: Any])
        #expect(film["colorStock"] as? String == "kodak_portra_400")
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe)) == recipe)
    }
}
