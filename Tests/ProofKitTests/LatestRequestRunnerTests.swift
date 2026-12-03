import Foundation
import Testing
@testable import ProofKit

@MainActor
struct LatestRequestRunnerTests {
    @Test("Requests made while work runs wait, and only the latest of them runs after it")
    func coalescesToLatest() async {
        let runner = LatestRequestRunner<Int>()
        var ran: [Int] = []
        await runner.run(1) { request in
            ran.append(request)
            if request == 1 {
                // As the person steps through two more stocks while the first meters.
                await runner.run(2) { _ in false }
                await runner.run(3) { _ in false }
            }
            return false
        }
        #expect(ran == [1, 3])
        #expect(!runner.isRunning)
    }

    @Test("Work whose result was dropped runs again for its request, a limited number of times")
    func retriesDropped() async {
        let runner = LatestRequestRunner<Int>(maximumRetries: 2)
        var runs = 0
        await runner.run(1) { _ in
            runs += 1
            return runs < 2
        }
        #expect(runs == 2)
        runs = 0
        await runner.run(1) { _ in
            runs += 1
            return true
        }
        #expect(runs == 3)
    }

    @Test("Stepping through stocks while Auto meters ends with the Exposure metered for the last stock")
    func steppingStocksMetersLast() async {
        var recipe = EditRecipe()
        let runner = LatestRequestRunner<Metering>()
        // Stands in for metering: each stock meters to its own value, and the person chooses
        // another stock while the first is metering.
        let metered: [FilmStock: Double] = [.kodakPortra400: 0.3, .kodakGold200: 0.5, .kodakEktar100: 0.7]
        var chosenWhileMetering = [FilmStock.kodakGold200, .kodakEktar100]
        recipe.film = Film.choosing(.kodakPortra400, after: nil)
        await runner.run(.default) { metering in
            let measured = recipe
            if !chosenWhileMetering.isEmpty {
                recipe.film = Film.choosing(chosenWhileMetering.removeFirst(), after: recipe.film)
            }
            let stops = metered[measured.film!.stock]!
            if !recipe.setMetered(stops, by: metering, measuredFor: measured) {
                return recipe.metersAgain(afterDropping: measured)
            }
            return false
        }
        #expect(recipe.film?.stock == .kodakEktar100)
        #expect(recipe.basic.exposure == 0.7)
        #expect(recipe.basic.metering == .default)
    }

    @Test("A dropped result meters again only when another stock waits at the Exposure it measured from")
    func metersAgainOnlyForAnotherStock() {
        var measured = EditRecipe()
        measured.film = Film.choosing(.kodakPortra400, after: nil)
        var another = measured
        another.film = Film.choosing(.kodakGold200, after: measured.film)
        #expect(another.metersAgain(afterDropping: measured))
        // Undo back to no film, or the person's own Exposure, keeps what the person did.
        #expect(!EditRecipe().metersAgain(afterDropping: measured))
        var moved = another
        moved.basic.exposure = 1
        #expect(!moved.metersAgain(afterDropping: measured))
        #expect(!measured.metersAgain(afterDropping: measured))
    }
}
