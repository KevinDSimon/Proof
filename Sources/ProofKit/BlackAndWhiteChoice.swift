import Foundation

extension FilmStock {
    /// The black-and-white stock closest in speed, which Black & White switches a color, cine or
    /// slide stock to, so the grain stays about the same (decision 0079): Acros 100 II up to ISO
    /// 200, Tri-X 400 from 250 to 500, Delta 3200 from 800. A black-and-white stock is its own.
    public var nearestBlackAndWhite: FilmStock {
        if group == .blackAndWhite { return self }
        switch self {
        case .kodakEktar100, .kodakPortra160, .kodakGold200, .fujifilmC200, .kodakVision3_50D,
             .fujifilmVelvia50, .fujifilmProvia100F, .kodakEktachrome100, .kodakKodachrome64:
            return .fujifilmAcros100II
        case .kodakPortra800, .cinestill800T:
            return .ilfordDelta3200
        default:
            return .kodakTriX400
        }
    }
}

extension EditRecipe {
    /// Whether the Color | Black & White switch reads Black & White: the Treatment, or a
    /// black-and-white stock (decision 0079).
    public var isBlackAndWhite: Bool { film?.takesFilters == true || blackAndWhite.isOn }

    /// Whether the Black & White swatches set the stock's glass, `film.filter`, rather than the mix.
    private var filtersFilm: Bool { film?.takesFilters == true }

    /// The filter the Black & White swatches mark, `nil` for None: the stock's glass, or the mix's
    /// filter without a black-and-white stock.
    public var blackAndWhiteFilter: FilmFilter? {
        filtersFilm ? film?.filter : blackAndWhite.filter?.filmFilter
    }

    /// Whether the mix is one of the person's own, which no swatch matches. Its Red, Green and Blue
    /// sliders still show then, so it can be changed or reset; new edits only choose swatches.
    public var hasCustomBlackAndWhiteMix: Bool {
        !filtersFilm && blackAndWhite.isOn && blackAndWhite.filter == nil
    }

    /// Chooses the filter for the Black & White swatches, `nil` for None.
    public mutating func chooseBlackAndWhiteFilter(_ filter: FilmFilter?) {
        if filtersFilm {
            film?.filter = filter
        } else {
            blackAndWhite.choose(BlackAndWhite.Filter(filter))
        }
    }

    /// Sets the Color | Black & White switch (decision 0079). Without a film it is the Treatment. A
    /// color, cine or slide stock switches to the black-and-white stock closest in speed, saving
    /// the stock to return to; Color returns to it, or removes the film when none was saved. The
    /// filter, grain, halation, softness and Character carry over either way. A color film with the Treatment on, which
    /// only older edits have, turns the Treatment off.
    public mutating func setBlackAndWhite(_ isOn: Bool) {
        guard isOn != isBlackAndWhite else { return }
        if isOn {
            if let current = film {
                var bw = Film(current.stock.nearestBlackAndWhite, grain: current.grain,
                              halation: current.halation, softness: current.effectiveSoftness, filter: current.filter)
                bw.colorStock = current.stock
                bw.character = current.character
                film = bw.scanningWhereItCan()
            } else {
                blackAndWhite.isOn = true
            }
            return
        }
        blackAndWhite.isOn = false
        guard let current = film, current.takesFilters else { return }
        if let colorStock = current.colorStock {
            // The filter stays on the color stock, unrendered, so it carries over next time.
            film = Film(colorStock, grain: current.grain, halation: current.halation,
                        softness: current.effectiveSoftness, filter: current.filter).scanningWhereItCan()
            film?.character = current.character
        } else {
            chooseFilm(nil)
        }
    }
}
