import Foundation
import Testing
@testable import ProofKit

struct ExposureMeteringTests {
    /// A `size` × `size` field of `background` with a centered square of `subject`, `fraction` of
    /// the edge across.
    static func field(size: Int = 100, background: Double, subject: Double, fraction: Double = 0.2) -> [Double] {
        let low = Int(Double(size) * (0.5 - fraction / 2)), high = Int(Double(size) * (0.5 + fraction / 2))
        return (0..<size * size).map { i in
            let x = i % size, y = i / size
            return (low..<high).contains(x) && (low..<high).contains(y) ? subject : background
        }
    }

    @Test("An even field meters as its value with every pattern")
    func evenField() throws {
        let even = [Double](repeating: 0.3, count: 60 * 40)
        for metering in Metering.allCases where metering != .camera {
            let metered = try #require(metering.metered(even, width: 60, height: 40))
            #expect(abs(metered - 0.3) < 1e-9, "\(metering)")
        }
    }

    @Test("A bright subject in the middle counts most with Partial, then Center-weighted, then Matrix")
    func centerSubject() throws {
        let field = Self.field(background: 0.05, subject: 0.5, fraction: 0.4)
        let partial = try #require(Metering.partial.metered(field, width: 100, height: 100))
        let center = try #require(Metering.centerWeighted.metered(field, width: 100, height: 100))
        let matrix = try #require(Metering.matrix.metered(field, width: 100, height: 100))
        #expect(partial > center && center > matrix)
        // The partial circle, 15% of the edge in radius, sits inside the square, 40% of the edge across.
        #expect(abs(partial - 0.5) < 1e-9)
        #expect(matrix > 0.05)
    }

    @Test("Highlight-weighted leans toward the bright areas, wherever they are")
    func highlight() throws {
        // Bright in a corner, which the center patterns weigh least.
        let field = (0..<10_000).map { i in i % 100 < 10 && i / 100 < 10 ? 0.8 : 0.05 }
        let highlight = try #require(Metering.highlight.metered(field, width: 100, height: 100))
        let center = try #require(Metering.centerWeighted.metered(field, width: 100, height: 100))
        #expect(highlight > 0.5)
        #expect(center < 0.1)
    }

    @Test("Center-weighted places its pixels as Negs does, on a field worked out by hand")
    func centerWeightedKnownValue() throws {
        // On a 3 × 1 field the pixels sit at x = −0.5, −1/6 and 1/6 and y = −1/6 (Negs'
        // `norm_coord`), so the first counts far less than the other two.
        let metered = try #require(Metering.centerWeighted.metered([1, 2, 3], width: 3, height: 1))
        #expect(abs(metered - 2.454774) < 1e-6)
    }

    @Test("Exposure brings the metered value to middle gray, to a hundredth of a stop, within the slider")
    func exposure() {
        let gray = [SIMD3<Float>](repeating: [0.09, 0.09, 0.09], count: 400)
        #expect(Metering.centerWeighted.exposure(for: gray, width: 20, height: 20) == 1)
        let bright = [SIMD3<Float>](repeating: [0.72, 0.72, 0.72], count: 400)
        #expect(Metering.matrix.exposure(for: bright, width: 20, height: 20) == -2)
        // The channels are averaged, as Negs meters film raw.
        let red = [SIMD3<Float>](repeating: [0.54, 0, 0], count: 400)
        #expect(Metering.partial.exposure(for: red, width: 20, height: 20) == 0)
        let dim = [SIMD3<Float>](repeating: [0.0001, 0.0001, 0.0001], count: 400)
        #expect(Metering.centerWeighted.exposure(for: dim, width: 20, height: 20) == 5)
        let black = [SIMD3<Float>](repeating: .zero, count: 400)
        #expect(Metering.highlight.exposure(for: black, width: 20, height: 20) == 0)
    }

    @Test("Moving Exposure turns Auto off; only a metered value leaves it on")
    func exposureTurnsAutoOff() {
        var basic = BasicAdjustments()
        basic.setMetered(0.8, by: .partial)
        #expect(basic.metering == .partial && basic.exposure == 0.8)
        basic.exposure = 0.8
        #expect(basic.metering == nil)
        basic.setMetered(-0.4, by: .highlight)
        AutoAdjust.Tone(exposure: 0.5).apply(to: &basic)
        #expect(basic.metering == nil)
    }

    @Test("A file saved before Auto exposure has it off and renders as it did; the metering survives a round trip")
    func migratesWithoutMetering() throws {
        let old = #"{"formatVersion": 3, "processVersion": 5, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}, "basic": {"exposure": 0.7}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.basic.metering == nil)
        #expect(recipe.basic.exposure == 0.7)
        #expect(recipe.processVersion == 5)
        // Only the exposure renders, so the label doesn't change the render or need a new process version.
        var metered = recipe
        metered.basic.setMetered(0.7, by: .centerWeighted)
        #expect(metered.rendered.basic.exposure == recipe.rendered.basic.exposure)
        #expect(EditRecipe.currentProcessVersion == 10)

        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(metered)) as? [String: Any]
        let basic = try #require(written?["basic"] as? [String: Any])
        #expect(basic["metering"] as? String == "centerWeighted")
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(metered)) == metered)
        // Off is written as null, so saving over a sidecar that had a metering replaces it.
        let off = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        #expect((off?["basic"] as? [String: Any])?["metering"] is NSNull)
        // A metering a newer Proof adds reads as off and keeps its exposure.
        let newer = #"{"basic": {"exposure": 1.2, "metering": "spot"}}"#
        let read = try JSONDecoder().decode(EditRecipe.self, from: Data(newer.utf8))
        #expect(read.basic.metering == nil && read.basic.exposure == 1.2)
    }

    @Test("Copying Exposure to another photo copies its value with Auto off, since it was metered on the source")
    func copyTurnsAutoOff() {
        var source = EditRecipe()
        source.basic.setMetered(1.1, by: .matrix)
        let pasted = EditRecipe().pasting(CopiedSettings(from: source, items: [.exposure]))
        #expect(pasted.basic.exposure == 1.1)
        #expect(pasted.basic.metering == nil)
    }

    static let sampleJPEG = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Samples/sample.jpg")

    @Test("The committed JPEG meters to the values measured when the patterns were chosen, the same each time")
    func sampleJPEGExposure() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(Self.sampleJPEG)
        // From the survey in decision 0068; a software GPU may differ by a few hundredths.
        let expected: [Metering: Double] = [.centerWeighted: -0.03, .matrix: 0.05, .partial: 0.61, .highlight: -1.3]
        for (metering, stops) in expected {
            let metered = try await renderer.meteredExposure(recipe: EditRecipe(), metering: metering)
            #expect(abs(metered - stops) <= 0.05, "\(metering): \(metered)")
            #expect(try await renderer.meteredExposure(recipe: EditRecipe(), metering: metering) == metered)
        }
    }

    @Test("The metered exposure doesn't depend on the Exposure, tone or crop already set")
    func meteringIgnoresEdits() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(Self.sampleJPEG)
        let plain = try await renderer.meteredExposure(recipe: EditRecipe(), metering: .centerWeighted)
        var edited = EditRecipe()
        edited.basic.exposure = 2
        edited.basic.highlights = -60
        edited.crop = Crop(width: 0.4, height: 0.4)
        #expect(try await renderer.meteredExposure(recipe: edited, metering: .centerWeighted) == plain)
    }

    @Test("On a real photo, the patterns meter as they did when they were chosen", .enabled(if: sampleDNG != nil))
    func sampleDNGExposure() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        let expected: [Metering: Double] = [.centerWeighted: 0.14, .matrix: 0.22, .partial: 0.8, .highlight: -1.15]
        for (metering, stops) in expected {
            let metered = try await renderer.meteredExposure(recipe: EditRecipe(), metering: metering)
            print("Metered \(metering): \(metered)")
            #expect(abs(metered - stops) <= 0.05, "\(metering): \(metered)")
        }
    }

    /// Stands in for the selected photo's edit in `Library`: the recipe the controls change, and
    /// the history its steps are recorded in.
    @MainActor final class EditedPhoto {
        var recipe = EditRecipe()
        var history = EditHistory(EditRecipe())
        func commit() { history.record(recipe, label: "Film") }
    }

    @Test("Choosing a film and the Exposure metered for it are one Undo step, however long metering takes")
    @MainActor func filmAndSlowMeteringAreOneStep() async throws {
        let photo = EditedPhoto()
        let committer = StepCommitter(delay: .milliseconds(20))
        // As `Library.chooseFilm` does: the film is changed and its step scheduled, then metering
        // holds the step open.
        photo.recipe.film = Film.choosing(.kodakPortra400, after: nil)
        committer.schedule { photo.commit() }
        await committer.holding {
            // Metering takes many times the idle delay.
            try? await Task.sleep(for: .milliseconds(200))
            #expect(photo.history.steps.count == 1)
            photo.recipe.basic.setMetered(-0.67, by: .default)
            committer.schedule { photo.commit() }
        }
        #expect(photo.history.steps.count == 2)
        let undone = photo.history.undo()
        let restored = try #require(undone)
        #expect(restored.film == nil)
        #expect(restored.basic.exposure == 0)
        #expect(restored.basic.metering == nil)
    }

    @Test("Undo while the chosen film is metering drops the metered Exposure and keeps Redo")
    @MainActor func undoDuringMetering() async throws {
        let photo = EditedPhoto()
        let committer = StepCommitter(delay: .milliseconds(20))
        photo.recipe.film = Film.choosing(.kodakPortra400, after: nil)
        committer.schedule { photo.commit() }
        let measured = photo.recipe
        await committer.holding {
            try? await Task.sleep(for: .milliseconds(100))
            // As `Library.undoEdit` does: commit what's shown, then step back.
            photo.commit()
            if let undone = photo.history.undo() { photo.recipe = undone }
            try? await Task.sleep(for: .milliseconds(100))
            let applied = photo.recipe.setMetered(-0.67, by: .default, measuredFor: measured)
            #expect(!applied)
            committer.schedule { photo.commit() }
        }
        #expect(photo.recipe.film == nil)
        #expect(photo.recipe.basic.exposure == 0)
        #expect(photo.recipe.basic.metering == nil)
        #expect(photo.history.recipe == photo.recipe)
        #expect(photo.history.canRedo)
        let redone = photo.history.redo()
        #expect(redone?.film?.stock == .kodakPortra400)
    }

    @Test("A metered Exposure is dropped when the stock or Exposure changed while it metered, and kept otherwise")
    func meteredResultFitsOnlyWhatWasMetered() {
        var measured = EditRecipe()
        measured.film = Film.choosing(.kodakPortra400, after: nil)

        var same = measured
        same.film?.grain = 50
        let sameApplied = same.setMetered(-0.67, by: .default, measuredFor: measured)
        #expect(sameApplied)
        #expect(same.basic.exposure == -0.67 && same.basic.metering == .default)

        var otherStock = measured
        otherStock.film = Film.choosing(.kodakGold200, after: nil)
        let otherStockApplied = otherStock.setMetered(-0.67, by: .default, measuredFor: measured)
        #expect(!otherStockApplied)
        #expect(otherStock.basic.exposure == 0 && otherStock.basic.metering == nil)

        var noFilm = measured
        noFilm.film = nil
        let noFilmApplied = noFilm.setMetered(-0.67, by: .default, measuredFor: measured)
        #expect(!noFilmApplied)

        var ownExposure = measured
        ownExposure.basic.exposure = 0.5
        let ownExposureApplied = ownExposure.setMetered(-0.67, by: .default, measuredFor: measured)
        #expect(!ownExposureApplied)
        #expect(ownExposure.basic.exposure == 0.5)
    }

    @Test("A film whose metering fails is still its own Undo step")
    @MainActor func filmWithoutMeteringIsAStep() async throws {
        let photo = EditedPhoto()
        let committer = StepCommitter(delay: .milliseconds(20))
        photo.recipe.film = Film.choosing(.kodakPortra400, after: nil)
        committer.schedule { photo.commit() }
        await committer.holding { try? await Task.sleep(for: .milliseconds(100)) }
        #expect(photo.history.steps.count == 2)
        #expect(photo.history.recipe.film?.stock == .kodakPortra400)
    }
}
