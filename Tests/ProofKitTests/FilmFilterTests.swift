import CoreImage
import Foundation
import simd
import Testing
@testable import ProofKit

struct FilmFilterTests {
    private typealias Stage = FilmStageTests

    private static func encoded(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }

    // MARK: Recipe

    @Test("A film saved before color filters reads with none, keeps its process version and is saved without one")
    func migratesWithoutFilter() throws {
        let old = #"{"formatVersion": 3, "processVersion": 6, "film": {"stock": "ilford_hp5_plus", "version": "28bf883", "grain": 100, "halation": 100}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        let film = try #require(recipe.film)
        #expect(film.filter == nil)
        #expect(recipe.processVersion == 6)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let savedFilm = try #require(written?["film"] as? [String: Any])
        #expect(savedFilm["filter"] == nil)
        // It renders as it did: through the same tables as a film made without a filter.
        let image = Stage.image(Stage.colors)
        #expect(Stage.linear(FilmStage.apply(film, to: image)) == Stage.linear(FilmStage.apply(Film(.ilfordHP5Plus), to: image)))
    }

    @Test("A filter is saved in the film by spektrafilm's key for the glass")
    func savesFilter() throws {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakTriX400, filter: .red)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let film = try #require(written?["film"] as? [String: Any])
        #expect(film["filter"] as? String == "hoya_r1")
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe)) == recipe)
        #expect(FilmFilter.all.map(\.rawValue) == ["hoya_x1", "hoya_x0", "hoya_y2", "hoya_ya3", "hoya_r1"])
        #expect(FilmFilter.all.map(\.name) == ["Green", "Yellow-green", "Yellow", "Orange", "Red"])
    }

    @Test("A filter this Proof doesn't know is kept and renders as no filter, as does a filter on a color stock")
    func unknownFilter() throws {
        let file = #"{"formatVersion": 3, "processVersion": 6, "film": {"stock": "ilford_hp5_plus", "version": "28bf883", "filter": "wratten_47"}}"#
        let film = try #require(try JSONDecoder().decode(EditRecipe.self, from: Data(file.utf8)).film)
        #expect(film.filter == FilmFilter(rawValue: "wratten_47") && film.filter?.name == "wratten_47")
        #expect(film.renderedFilter == nil)
        let image = Stage.image(Stage.colors)
        var open = film
        open.filter = nil
        #expect(Stage.linear(FilmStage.apply(film, to: image)) == Stage.linear(FilmStage.apply(open, to: image)))

        let color = Film(.kodakPortra400, grain: 0, halation: 0, softness: 0, filter: .red)
        #expect(!color.takesFilters && color.renderedFilter == nil)
        #expect(Stage.linear(FilmStage.apply(color, to: image))
                == Stage.linear(FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0, softness: 0), to: image)))
    }

    // MARK: Render

    @Test("Every black-and-white stock has an expose table for each filter, and no other stock does")
    func tablesLoad() throws {
        for stock in FilmStock.all {
            for filter in FilmFilter.all {
                let film = Film(stock)
                let table = FilmTables.filteredExpose(for: film, filter: filter)
                #expect((table != nil) == film.takesFilters, "\(stock.rawValue) \(filter.rawValue)")
                #expect(table == nil || table?.size == 33)
            }
        }
    }

    @Test("A red filter darkens a blue sky and lightens reds, a green filter lightens foliage, and middle gray stays where it was")
    func filtersShiftColors() throws {
        let sky: [Float] = [0.05, 0.1, 0.3], foliage: [Float] = [0.05, 0.2, 0.05], red: [Float] = [0.3, 0.05, 0.03]
        let gray: [Float] = [0.18, 0.18, 0.18]
        let image = Stage.image([sky, foliage, red, gray])
        for stock in FilmStock.Group.blackAndWhite.stocks {
            // All through the split tables, which print within about 1 of 255 of the single table.
            func render(_ filter: FilmFilter?) -> [Float] {
                Stage.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0.0001, softness: 0, filter: filter), to: image)).map { Self.encoded($0.y) }
            }
            let open = render(nil), redFilter = render(.red), greenFilter = render(.green)
            #expect(redFilter[0] < open[0] - 0.05, "\(stock.rawValue) sky: \(open[0]) → \(redFilter[0])")
            #expect(redFilter[2] > open[2] + 0.05, "\(stock.rawValue) red: \(open[2]) → \(redFilter[2])")
            #expect(greenFilter[1] > open[1] + 0.03, "\(stock.rawValue) foliage: \(open[1]) → \(greenFilter[1])")
            for filter in FilmFilter.all {
                let filtered = render(filter)
                // The exposure opens up by the filter factor, so middle gray prints as without the filter,
                // within what the 33-point expose table adds where a strong filter bends it between colors.
                #expect(abs(filtered[3] - open[3]) * 255 < 3, "\(stock.rawValue) \(filter.rawValue): \(open[3]) → \(filtered[3])")
            }
        }
    }

    @Test("A filtered black-and-white film still prints every color as a gray, and grays from shadow to highlight as without it")
    func filteredPrintsGray() throws {
        let image = Stage.image(Stage.colors)
        let grays = Stage.image([0.01, 0.045, 0.18, 0.72, 2].map { [$0, $0, $0] })
        for stock in FilmStock.Group.blackAndWhite.stocks {
            let open = Stage.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0, softness: 0), to: grays))
            for filter in FilmFilter.all {
                let film = Film(stock, grain: 0, halation: 0, softness: 0, filter: filter)
                for pixel in Stage.linear(FilmStage.apply(film, to: image)) {
                    let channels = [Self.encoded(pixel.x), Self.encoded(pixel.y), Self.encoded(pixel.z)]
                    #expect((channels.max()! - channels.min()!) * 255 < 1, "\(stock.rawValue) \(filter.rawValue): \(channels)")
                }
                for (a, b) in zip(open, Stage.linear(FilmStage.apply(film, to: grays))) {
                    #expect(abs(Self.encoded(a.y) - Self.encoded(b.y)) * 255 < 3, "\(stock.rawValue) \(filter.rawValue): \(a) vs \(b)")
                }
            }
        }
    }

    @Test("The Curve card's film line is the same with a filter, which leaves grays as they were")
    func responseIgnoresFilter() {
        let open = FilmResponse.points(for: Film(.ilfordDelta3200), exposure: 0.5)
        #expect(!open.isEmpty)
        #expect(FilmResponse.points(for: Film(.ilfordDelta3200, filter: .orange), exposure: 0.5) == open)
    }

    // MARK: Choosing and pasting

    @Test("Choosing another black-and-white stock keeps the filter; a color or slide stock drops it")
    func choosingKeepsFilter() {
        let current = Film(.kodakTriX400, grain: 60, filter: .yellow)
        #expect(Film.choosing(.ilfordHP5Plus, after: current).filter == .yellow)
        #expect(Film.choosing(.kodakPortra400, after: current).filter == nil)
        #expect(Film.choosing(.kodakPortra400, after: current).grain == 60)
        #expect(Film.choosing(.fujifilmVelvia50, after: current).filter == nil)
        #expect(Film(.ilfordDelta3200).takesFilters && !Film(.kodakVision3_250D).takesFilters)
    }

    @Test("Film previews show the black-and-white stocks with the chosen filter and the color stocks without")
    func previewsTakeFilter() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakTriX400, filter: .orange)
        let target = FilmPreviewTarget(url: URL(fileURLWithPath: "/tmp/a.dng"), recipe: recipe)
        #expect(target.recipe(for: .ilfordHP5Plus).film?.filter == .orange)
        #expect(target.recipe(for: .kodakGold200).film?.filter == nil)
        // Another filter is a new target, so the previews are made again with it.
        var other = recipe
        other.film?.filter = .red
        #expect(FilmPreviewTarget(url: target.url, recipe: other) != target)
        // Another stock is not.
        other.film = Film(.ilfordHP5Plus, filter: .orange)
        #expect(FilmPreviewTarget(url: target.url, recipe: other) == target)
    }

    @Test("Paste Settings copies the filter with the film")
    func copiesFilter() {
        var source = EditRecipe()
        source.film = Film(.fujifilmAcros100II, filter: .green)
        let pasted = EditRecipe().pasting(CopiedSettings(from: source, items: [.film]))
        #expect(pasted.film?.filter == .green)
    }
}
