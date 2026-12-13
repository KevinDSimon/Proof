import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// The film's Character (#488): one control that scales its own grain and halation together.
struct FilmCharacterTests {
    @Test("A film saved without Character opens at 100, renders as before and saves without it")
    func missingCharacterMigration() throws {
        let old = #"{"formatVersion": 3, "processVersion": 8, "film": {"stock": "kodak_gold_200", "version": "0.3.4", "grain": 60, "halation": 120}}"#
        let opened = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        let film = try #require(opened.film)
        #expect(film.character == nil)
        #expect(film.renderedCharacter == 100)
        #expect(film.renderedAmounts == (0.6, 1.2, 1))
        #expect(opened.processVersion == 8)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any]
        #expect((saved?["film"] as? [String: Any])?.keys.contains("character") == false)
    }

    @Test("Character is saved as film.character and survives a round trip")
    func roundTrip() throws {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        recipe.film?.character = 70
        let saved = try JSONEncoder().encode(recipe)
        #expect((try JSONSerialization.jsonObject(with: saved) as? [String: Any])
            .flatMap { $0["film"] as? [String: Any] }?["character"] as? Double == 70)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: saved) == recipe)
    }

    @Test("Character scales the grain and halation amounts together, and holds each to the amount range")
    func scalesAmounts() {
        var film = Film(.kodakPortra400, grain: 150, halation: 80)
        film.character = 50
        #expect(film.renderedAmounts == (0.75, 0.4, 0.5))
        film.character = 0
        #expect(film.renderedAmounts == (0, 0, 0))
        // Outside 0–100, Character renders as the nearer end.
        film.character = 300
        #expect(film.renderedCharacter == 100)
        #expect(film.renderedAmounts == (1.5, 0.8, 1))
        film.character = -20
        #expect(film.renderedAmounts == (0, 0, 0))
        // A film saved before its own amounts has none to scale.
        var old = Film(.kodakPortra400, grain: nil, halation: nil)
        old.character = 50
        #expect(old.renderedAmounts == (0, 0, 0))
    }

    @Test("A film at half Character renders as one with half its grain and halation; at 0, as one with none")
    func rendersScaledAmounts() {
        let image = FilmStageTests.image(FilmStageTests.colors)
        var half = Film(.kodakPortra400, grain: 100, halation: 140)
        half.character = 50
        Self.expectSame(FilmStage.apply(half, to: image),
                        FilmStage.apply(Film(.kodakPortra400, grain: 50, halation: 70, softness: 50), to: image))
        // The film's color and tone stay at 0.
        var none = half
        none.character = 0
        Self.expectSame(FilmStage.apply(none, to: image),
                        FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0, softness: 0), to: image))
    }

    @Test("Choosing another stock and switching to Black & White and back keep Character")
    func carriesOver() {
        var current = Film(.kodakPortra400, grain: 40, halation: 120)
        current.character = 60
        #expect(Film.choosing(.kodakGold200, after: current).character == 60)

        var recipe = EditRecipe()
        recipe.film = current
        recipe.setBlackAndWhite(true)
        #expect(recipe.film?.stock.group == .blackAndWhite)
        #expect(recipe.film?.character == 60)
        recipe.setBlackAndWhite(false)
        #expect(recipe.film?.stock == .kodakPortra400)
        #expect(recipe.film?.character == 60)
    }

    @Test("Film previews show each stock at Character 100")
    func previewsAtFullCharacter() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra160, grain: 30, halation: 100)
        recipe.film?.character = 20
        let target = FilmPreviewTarget(url: URL(fileURLWithPath: "/photo.dng"), recipe: recipe)
        #expect(target.recipe(for: .kodakGold200).film?.character == nil)
        #expect(target.recipe(for: .kodakGold200).film?.grain == 30)
    }

    @Test("Copy Settings' Film item copies Character with the film")
    func copiesWithFilm() {
        var source = EditRecipe()
        source.film = Film(.kodakGold200)
        source.film?.character = 35
        #expect(EditRecipe().pasting(CopiedSettings(from: source, items: [.film])).film?.character == 35)
    }

    @Test("The Looks card offers Character only for a film that forms its own grain or halation")
    func offered() {
        var recipe = EditRecipe()
        #expect(!recipe.offersFilmCharacter)
        recipe.film = Film(.kodakPortra400)
        #expect(recipe.offersFilmCharacter)
        recipe.film = Film(.kodakPortra400, grain: nil, halation: nil)
        #expect(!recipe.offersFilmCharacter)
    }

    @Test("History names a Character change with its value")
    func changeLabel() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        var changed = recipe
        changed.film?.character = 70
        #expect(changed.changeLabel(from: recipe) == "Film Character 70%")
        changed.film?.character = nil
        #expect(changed.changeLabel(from: recipe) == "Edit")
    }

    private static func expectSame(_ a: CIImage, _ b: CIImage) {
        for (x, y) in zip(FilmStageTests.linear(a), FilmStageTests.linear(b)) {
            for c in 0..<3 { #expect(abs(x[c] - y[c]) < 1e-4, "\(x) vs \(y)") }
        }
    }
}
