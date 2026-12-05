import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// The film's Strength (#488): one control that scales its own grain and halation together.
struct FilmStrengthTests {
    @Test("A film saved without Strength opens at 100, renders as before and saves without it")
    func missingStrengthMigration() throws {
        let old = #"{"formatVersion": 3, "processVersion": 8, "film": {"stock": "kodak_gold_200", "version": "0.3.4", "grain": 60, "halation": 120}}"#
        let opened = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        let film = try #require(opened.film)
        #expect(film.strength == nil)
        #expect(film.renderedStrength == 100)
        #expect(film.renderedAmounts == (0.6, 1.2))
        #expect(opened.processVersion == 8)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any]
        #expect((saved?["film"] as? [String: Any])?.keys.contains("strength") == false)
    }

    @Test("Strength is saved as film.strength and survives a round trip")
    func roundTrip() throws {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        recipe.film?.strength = 70
        let saved = try JSONEncoder().encode(recipe)
        #expect((try JSONSerialization.jsonObject(with: saved) as? [String: Any])
            .flatMap { $0["film"] as? [String: Any] }?["strength"] as? Double == 70)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: saved) == recipe)
    }

    @Test("Strength scales the grain and halation amounts together, and holds each to the amount range")
    func scalesAmounts() {
        var film = Film(.kodakPortra400, grain: 150, halation: 80)
        film.strength = 50
        #expect(film.renderedAmounts == (0.75, 0.4))
        film.strength = 0
        #expect(film.renderedAmounts == (0, 0))
        // Outside 0–100, Strength renders as the nearer end.
        film.strength = 300
        #expect(film.renderedStrength == 100)
        #expect(film.renderedAmounts == (1.5, 0.8))
        film.strength = -20
        #expect(film.renderedAmounts == (0, 0))
        // A film saved before its own amounts has none to scale.
        var old = Film(.kodakPortra400, grain: nil, halation: nil)
        old.strength = 50
        #expect(old.renderedAmounts == (0, 0))
    }

    @Test("A film at half Strength renders as one with half its grain and halation; at 0, as one with none")
    func rendersScaledAmounts() {
        let image = FilmStageTests.image(FilmStageTests.colors)
        var half = Film(.kodakPortra400, grain: 100, halation: 140)
        half.strength = 50
        Self.expectSame(FilmStage.apply(half, to: image),
                        FilmStage.apply(Film(.kodakPortra400, grain: 50, halation: 70), to: image))
        // The film's color and tone stay at 0.
        var none = half
        none.strength = 0
        Self.expectSame(FilmStage.apply(none, to: image),
                        FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0), to: image))
    }

    @Test("Choosing another stock and switching to Black & White and back keep Strength")
    func carriesOver() {
        var current = Film(.kodakPortra400, grain: 40, halation: 120)
        current.strength = 60
        #expect(Film.choosing(.kodakGold200, after: current).strength == 60)

        var recipe = EditRecipe()
        recipe.film = current
        recipe.setBlackAndWhite(true)
        #expect(recipe.film?.stock.group == .blackAndWhite)
        #expect(recipe.film?.strength == 60)
        recipe.setBlackAndWhite(false)
        #expect(recipe.film?.stock == .kodakPortra400)
        #expect(recipe.film?.strength == 60)
    }

    @Test("Film previews show each stock at full Strength")
    func previewsAtFullStrength() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra160, grain: 30, halation: 100)
        recipe.film?.strength = 20
        let target = FilmPreviewTarget(url: URL(fileURLWithPath: "/photo.dng"), recipe: recipe)
        #expect(target.recipe(for: .kodakGold200).film?.strength == nil)
        #expect(target.recipe(for: .kodakGold200).film?.grain == 30)
    }

    @Test("Copy Settings' Film item copies Strength with the film")
    func copiesWithFilm() {
        var source = EditRecipe()
        source.film = Film(.kodakGold200)
        source.film?.strength = 35
        #expect(EditRecipe().pasting(CopiedSettings(from: source, items: [.film])).film?.strength == 35)
    }

    @Test("The Looks card offers Strength only for a film that forms its own grain or halation")
    func offered() {
        var recipe = EditRecipe()
        #expect(!recipe.offersFilmStrength)
        recipe.film = Film(.kodakPortra400)
        #expect(recipe.offersFilmStrength)
        recipe.film = Film(.kodakPortra400, grain: nil, halation: nil)
        #expect(!recipe.offersFilmStrength)
    }

    @Test("History names a Strength change with its value")
    func changeLabel() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        var changed = recipe
        changed.film?.strength = 70
        #expect(changed.changeLabel(from: recipe) == "Film Strength 70%")
        changed.film?.strength = nil
        #expect(changed.changeLabel(from: recipe) == "Edit")
    }

    private static func expectSame(_ a: CIImage, _ b: CIImage) {
        for (x, y) in zip(FilmStageTests.linear(a), FilmStageTests.linear(b)) {
            for c in 0..<3 { #expect(abs(x[c] - y[c]) < 1e-4, "\(x) vs \(y)") }
        }
    }
}
