import Testing
@testable import ProofKit

struct FilmResponseTests {
    @Test("A film's neutral response rises from left to right across the curve graph")
    func monotonic() {
        for stock in FilmStock.all {
            let points = FilmResponse.points(for: Film(stock), exposure: 0)
            #expect(points.count == 49)
            for (a, b) in zip(points, points.dropFirst()) {
                #expect(b.x > a.x)
                // Half-float tables can wobble by a fraction of an 8-bit step where the film is flat.
                #expect(b.y >= a.y - 0.001, "\(stock.name) falls at x \(b.x)")
            }
        }
    }

    @Test("The response spans −6 to +6 EV, from the print's shadows to its highlights, with middle gray near the middle")
    func ends() throws {
        for stock in FilmStock.all {
            let points = FilmResponse.points(for: Film(stock), exposure: 0)
            let first = try #require(points.first), last = try #require(points.last)
            #expect(first.x == 0 && last.x == 1)
            #expect(first.y < 0.2, "\(stock.name) at −6 EV: \(first.y)")
            #expect(last.y > 0.75 && last.y <= 1.01, "\(stock.name) at +6 EV: \(last.y)")
            let gray = points[points.count / 2]
            #expect(gray.x == 0.5)
            #expect((0.3...0.65).contains(gray.y), "\(stock.name) middle gray: \(gray.y)")
        }
    }

    @Test("Raising Exposure shifts the response left by as many stops")
    func exposureShifts() {
        let film = Film(.kodakPortra400)
        let base = FilmResponse.points(for: film, exposure: 0)
        let raised = FilmResponse.points(for: film, exposure: 1)
        let step = FilmResponse.stepsPerStop
        for i in 0..<(base.count - step) {
            #expect(abs(raised[i].y - base[i + step].y) < 1e-9)
        }
        #expect(raised[base.count / 2].y > base[base.count / 2].y + 0.05)
    }

    @Test("There's no response without a film or for a stock without tables")
    func emptyWithoutFilm() {
        #expect(FilmResponse.points(for: nil, exposure: 0).isEmpty)
        #expect(FilmResponse.points(for: Film(FilmStock(rawValue: "agfa_unknown_100")), exposure: 0).isEmpty)
    }
}
