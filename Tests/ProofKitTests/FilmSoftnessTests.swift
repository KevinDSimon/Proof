import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// The film's Softness (#564): its emulsion scatter as an amount of its own, apart from the halo,
/// scaled by Character with grain and halation.
struct FilmSoftnessTests {
    @Test("A film saved without Softness keeps its scatter tied to Halation, up to 100, and saves without it")
    func missingSoftnessMigration() throws {
        let old = #"{"formatVersion": 3, "processVersion": 10, "film": {"stock": "kodak_gold_200", "version": "0.3.4", "grain": 100, "halation": 60}}"#
        let opened = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        var film = try #require(opened.film)
        #expect(film.softness == nil)
        #expect(film.effectiveSoftness == 60)
        #expect(film.renderedAmounts == (1, 0.6, 0.6))
        film.halation = 150
        #expect(film.effectiveSoftness == 100)
        #expect(film.renderedAmounts == (1, 1.5, 1))
        film.character = 50
        #expect(film.renderedAmounts == (0.5, 0.75, 0.75))
        #expect(opened.processVersion == 10)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any]
        #expect((saved?["film"] as? [String: Any])?.keys.contains("softness") == false)
    }

    @Test("A film saved without Softness renders as one whose Softness follows its Halation")
    func missingSoftnessRendersAsBefore() {
        let image = FilmStageTests.image(FilmStageTests.colors)
        for halation in [0.0, 40, 100, 180] {
            var old = Film(.kodakGold200, grain: 0, halation: halation)
            old.softness = nil
            Self.expectSame(FilmStage.apply(old, to: image),
                            FilmStage.apply(Film(.kodakGold200, grain: 0, halation: halation, softness: min(halation, 100)), to: image))
        }
    }

    @Test("Softness is saved as film.softness, starts at 100 and survives a round trip")
    func roundTrip() throws {
        #expect(Film(.kodakPortra400).softness == 100)
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400, softness: 30)
        let saved = try JSONEncoder().encode(recipe)
        #expect((try JSONSerialization.jsonObject(with: saved) as? [String: Any])
            .flatMap { $0["film"] as? [String: Any] }?["softness"] as? Double == 30)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: saved) == recipe)
    }

    @Test("Character scales Softness with grain and halation, and Softness is held to 0–100")
    func characterScales() {
        var film = Film(.kodakPortra400, grain: 100, halation: 100, softness: 80)
        film.character = 50
        #expect(film.renderedAmounts == (0.5, 0.5, 0.4))
        film.character = 0
        #expect(film.renderedAmounts == (0, 0, 0))
        film.character = nil
        film.softness = 250
        #expect(film.renderedAmounts.softness == 1)
        // A film saved before its own amounts forms no scatter either.
        #expect(Film(.kodakPortra400, grain: nil, halation: nil, softness: 100).renderedAmounts == (0, 0, 0))
    }

    @Test("Softness alone spreads light beside a bright area without a halo; Halation alone forms the halo without the spread")
    func softnessApartFromHalo() throws {
        let data = try FilmEffectsTests.data(.kodakGold200)
        let size = 101, center = 50, radius = 6
        let span = data.logExposure.max - data.logExposure.min
        func code(_ e: Float) -> Float { (log10(e) - data.logExposure.min) / span }
        func exposure(_ c: Float) -> Float { pow(10, c * span + data.logExposure.min) }
        let input = FilmEffectsTests.image(width: size, height: size) { x, y in
            SIMD3(repeating: code(hypot(Double(x - center), Double(y - center)) <= Double(radius) ? 50 : 0.18))
        }
        // Red, which takes the most halation. Two pixels past the light's edge, in the scatter's
        // reach, and 30 out, past it but inside the halo's.
        func red(amount: Float, scatter: Float, x: Int) -> Float {
            let output = FilmHalation.apply(data, amount: amount, scatter: scatter, to: input, micrometersPerPixel: 5)
            return exposure(FilmEffectsTests.pixels(output)[center * size + x].x)
        }
        let near = center + radius + 2, far = center + 30
        #expect(red(amount: 0, scatter: 1, x: near) > 0.18 * 1.5)
        #expect(abs(red(amount: 0, scatter: 1, x: far) / 0.18 - 1) < 0.005)
        #expect(red(amount: 1, scatter: 0, x: far) > 0.18 * 1.05)
    }

    @Test("Choosing another stock and switching to Black & White keep Softness; a film without it takes its Halation's")
    func carriesOver() {
        let current = Film(.kodakPortra400, grain: 40, halation: 120, softness: 30)
        #expect(Film.choosing(.kodakGold200, after: current).softness == 30)
        var old = Film(.kodakPortra400, halation: 70)
        old.softness = nil
        #expect(Film.choosing(.kodakGold200, after: old).softness == 70)
        #expect(Film.choosing(.kodakGold200, after: nil).softness == 100)
        #expect(Film.choosing(.kodakGold200, after: Film(.kodakPortra400, grain: nil, halation: nil, softness: nil)).softness == 100)

        var recipe = EditRecipe()
        recipe.film = current
        recipe.setBlackAndWhite(true)
        #expect(recipe.film?.softness == 30)
        recipe.setBlackAndWhite(false)
        #expect(recipe.film?.stock == .kodakPortra400)
        #expect(recipe.film?.softness == 30)
    }

    @Test("Film previews take the current film's Softness")
    func previews() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra160, softness: 20)
        let target = FilmPreviewTarget(url: URL(fileURLWithPath: "/photo.dng"), recipe: recipe)
        #expect(target.recipe(for: .kodakGold200).film?.softness == 20)
    }

    @Test("Copy Settings' Film item copies Softness with the film")
    func copiesWithFilm() {
        var source = EditRecipe()
        source.film = Film(.kodakGold200, softness: 45)
        #expect(EditRecipe().pasting(CopiedSettings(from: source, items: [.film])).film?.softness == 45)
    }

    @Test("The iPhone Effects sheet shows Softness after the film's Halation, and its Reset sets it back to 100")
    func phoneSlider() {
        var recipe = EditRecipe()
        #expect(!PhoneToolSection.effects.sliders(in: recipe, range: .red).contains(.filmSoftness))
        recipe.film = Film(.kodakPortra400)
        #expect(PhoneToolSection.effects.sliders(in: recipe, range: .red).prefix(3) == [.filmGrain, .filmHalation, .filmSoftness])
        PhoneAdjustment.filmSoftness.set(40, in: &recipe)
        #expect(recipe.film?.softness == 40)
        #expect(PhoneAdjustment.filmSoftness.group == .film)
        PhoneAdjustment.filmSoftness.reset(in: &recipe)
        #expect(recipe.film?.softness == 100)
    }

    @Test("History names a Softness change with its value")
    func changeLabel() {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        var changed = recipe
        changed.film?.softness = 35
        #expect(changed.changeLabel(from: recipe) == "Film Softness 35%")
    }

    private static func expectSame(_ a: CIImage, _ b: CIImage) {
        for (x, y) in zip(FilmStageTests.linear(a), FilmStageTests.linear(b)) {
            for c in 0..<3 { #expect(abs(x[c] - y[c]) < 1e-4, "\(x) vs \(y)") }
        }
    }
}
