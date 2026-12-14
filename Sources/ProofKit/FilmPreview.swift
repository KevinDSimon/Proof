import Foundation

extension Film {
    /// The film after choosing `stock` in place of `current` (#388). The grain, halation and
    /// softness amounts and Character set for the last stock stay, and so do a color filter and the color stock to return
    /// to while the stock takes them (decisions 0074 and 0079).
    public static func choosing(_ stock: FilmStock, after current: Film?) -> Film {
        var film = Film(stock, grain: current?.grain ?? 100, halation: current?.halation ?? 100,
                        softness: current?.effectiveSoftness ?? 100)
        film.character = current?.character
        if film.takesFilters {
            film.filter = current?.filter
            film.colorStock = current?.colorStock
        }
        return film.scanningWhereItCan()
    }
}

extension EditRecipe {
    /// Whether the Looks card shows Character (#488): while the film forms its own grain or
    /// halation, which Character scales. A film saved at process version 3 has neither.
    public var offersFilmCharacter: Bool {
        film.map { $0.formsGrain || $0.formsHalation } ?? false
    }

    /// Whether the photo is decoded without the decoder's tone curve (`DecoderTone`): with a film,
    /// from process version 7 (#435).
    var decodesFlat: Bool {
        film != nil && processVersion >= 7
    }

    /// The process version the edit takes when `stock` is chosen in place of its film. Choosing a
    /// film for a photo without one brings its edit to the current version, so the film gets the
    /// current decode and sharpening. Without a film, versions before 8 render alike; 8's own
    /// sharpening matches the decoder's at full size (decision 0075). A film already chosen keeps
    /// the version it renders with.
    public func processVersion(choosing stock: FilmStock?) -> Int {
        film == nil && stock != nil ? Self.currentProcessVersion : processVersion
    }

    /// Chooses `stock` in place of the film, `nil` for none (`Film.choosing`). A stock removes the
    /// look: a film and a LUT are both starting looks, and one on the other grades the photo twice (#443).
    public mutating func chooseFilm(_ stock: FilmStock?) {
        if stock == nil { dropFilmExposure() }
        processVersion = processVersion(choosing: stock)
        film = stock.map { Film.choosing($0, after: film) }
        if stock != nil { look = nil }
    }

    /// Chooses the LUT at `path` in the LUT library as the look, keeping the strength set for the
    /// last one, and removes the film (#443).
    public mutating func chooseLook(_ path: String) {
        dropFilmExposure()
        look = Look(lut: path, strength: look?.strength ?? 1)
        film = nil
    }

    /// The photo as choosing a LUT leaves it, before the LUT: without the film, and without an
    /// Exposure Auto metered for the film. The LUT previews show this (#456).
    public var withoutFilmForLook: EditRecipe {
        var recipe = self
        recipe.dropFilmExposure()
        recipe.film = nil
        recipe.look = nil
        return recipe
    }

    /// Before the film is removed: an Exposure Auto metered for it puts the photo's middle tones
    /// at the film's middle gray, from the decode without the tone curve (#435), and without the
    /// film it would brighten or darken the photo instead. So Auto goes off and Exposure back to
    /// 0, as switching Auto off does. An Exposure the person set stays.
    private mutating func dropFilmExposure() {
        guard film != nil, basic.metering != nil else { return }
        basic.exposure = 0
    }
}

/// The photo in Edit as the Film previews show it: its edit without the film, and the film settings
/// each stock's preview takes from the current film when it is chosen. Not its Character: each stock
/// shows at Character 100, so the previews compare stocks evenly (#488).
public struct FilmPreviewTarget: Equatable, Sendable {
    public var url: URL
    public private(set) var recipe: EditRecipe
    /// What a stock's preview takes from the current film: its amounts and filter. Not the stock,
    /// so choosing another one doesn't make the previews again.
    private var grain: Double?
    private var halation: Double?
    private var softness: Double?
    private var filter: FilmFilter?
    /// The photo's LUT, which None's preview keeps and the stocks' leave out, as choosing a stock
    /// removes it (#456).
    public private(set) var look: Look?
    /// The process version a stock's preview renders with, as choosing it would set it.
    private var filmProcessVersion: Int
    /// A photo still downloading usually can't be read yet, so the end of its download is a new
    /// target and the previews are made again.
    public var isDownloading: Bool
    /// The stocks to preview, besides None: every one on iPhone, the shown group's on the Mac and
    /// iPad, so the other groups' previews aren't made until they're shown.
    public var stocks: [FilmStock]
    /// Choosing a stock would turn Auto exposure on, so the stocks' previews show the photo at the
    /// metered Exposure, as choosing one would, and None's at its own (decision 0068).
    public private(set) var metersStocks: Bool

    public init(url: URL, recipe: EditRecipe, isDownloading: Bool = false, stocks: [FilmStock] = FilmStock.all) {
        self.url = url
        self.stocks = stocks
        var recipe = recipe
        metersStocks = recipe.metersOnChoosingFilm
        grain = recipe.film?.grain
        halation = recipe.film?.halation
        softness = recipe.film?.effectiveSoftness
        filter = recipe.film?.filter
        look = recipe.look
        recipe.look = nil
        filmProcessVersion = recipe.processVersion(choosing: stocks.first ?? .kodakPortra400)
        recipe.film = nil
        // The previews show each stock, so the film's switch doesn't hide them.
        recipe.switchedOff.remove(.film)
        self.recipe = recipe
        self.isDownloading = isDownloading
    }

    /// The recipe Auto meters for the stocks' previews: a stock's, so the photo is decoded as a
    /// film takes it (#435). The patterns other than Camera don't depend on which stock.
    public var meteringRecipe: EditRecipe {
        recipe(for: stocks.first ?? .kodakPortra400)
    }

    /// The recipe of `stock`'s preview, or of None's for `nil`. `metered` is the Exposure Auto
    /// meters for the photo, which a stock's preview takes when `metersStocks`. None keeps the
    /// photo's LUT; a stock doesn't, as choosing it removes the LUT.
    public func recipe(for stock: FilmStock?, metered: Double? = nil) -> EditRecipe {
        var recipe = recipe
        if stock == nil { recipe.look = look }
        recipe.film = stock.map { stock in
            var film = Film(stock, grain: grain ?? 100, halation: halation ?? 100, softness: softness ?? 100)
            if film.takesFilters { film.filter = filter }
            return film.scanningWhereItCan()
        }
        if stock != nil { recipe.processVersion = filmProcessVersion }
        if stock != nil, metersStocks, let metered { recipe.basic.setMetered(metered, by: .default) }
        return recipe
    }
}

/// Where editing opens on iPhone (decision 0067): the Looks sheet, or Light. The Mac
/// and iPad inspector has no segments since #443.
public enum InspectorSegment: String, CaseIterable, Sendable {
    case looks, fineTune

    public var title: String {
        switch self {
        case .looks: "Looks"
        case .fineTune: "Fine-tune"
        }
    }

    /// Where editing opens for a photo whose edit is `recipe`: Looks for a photo with no edits, a
    /// film or a LUT, and Fine-tune for one edited without either. `unedited` is the photo's edit
    /// before any change, such as the crop its camera saved.
    public static func opening(for recipe: EditRecipe, unedited: EditRecipe = EditRecipe()) -> InspectorSegment {
        recipe.film != nil || recipe.look != nil || recipe == unedited || recipe.isNeutral ? .looks : .fineTune
    }

    /// The setting Exposure changes: one value, in Basic on the Mac and under Light on iPhone.
    public static var exposure: WritableKeyPath<EditRecipe, Double> & Sendable { \.basic.exposure }
}

public typealias FilmPreviewRecord = PreviewRecord<FilmPreviewTarget>
