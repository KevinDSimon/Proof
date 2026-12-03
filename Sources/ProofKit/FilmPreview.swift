import Foundation

extension Film {
    /// The film after choosing `stock` in place of `current` (#388). The grain and halation
    /// amounts set for the last stock stay, and so does a color filter while the stock takes one
    /// (decision 0074).
    public static func choosing(_ stock: FilmStock, after current: Film?) -> Film {
        var film = Film(stock, grain: current?.grain ?? 100, halation: current?.halation ?? 100)
        if film.takesFilters { film.filter = current?.filter }
        return film
    }
}

/// The photo in Edit as the Film previews show it: its edit without the film, and the film settings
/// each stock's preview takes from the current film when it is chosen.
public struct FilmPreviewTarget: Equatable, Sendable {
    public var url: URL
    public private(set) var recipe: EditRecipe
    /// What a stock's preview takes from the current film: its amounts and filter. Not the stock,
    /// so choosing another one doesn't make the previews again.
    private var grain: Double?
    private var halation: Double?
    private var filter: FilmFilter?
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
        filter = recipe.film?.filter
        recipe.film = nil
        // The previews show each stock, so the film's switch doesn't hide them.
        recipe.switchedOff.remove(.film)
        self.recipe = recipe
        self.isDownloading = isDownloading
    }

    /// The recipe of `stock`'s preview, or of None's for `nil`. `metered` is the Exposure Auto
    /// meters for the photo, which a stock's preview takes when `metersStocks`.
    public func recipe(for stock: FilmStock?, metered: Double? = nil) -> EditRecipe {
        var recipe = recipe
        recipe.film = stock.map { stock in
            var film = Film(stock, grain: grain ?? 100, halation: halation ?? 100)
            if film.takesFilters { film.filter = filter }
            return film
        }
        if stock != nil, metersStocks, let metered { recipe.basic.setMetered(metered, by: .default) }
        return recipe
    }
}

/// The two parts of the Mac and iPad inspector (decision 0067): Film, with the stock picker,
/// Exposure and the film's own grain and halation, and Fine-tune, with every other card.
public enum InspectorSegment: String, CaseIterable, Sendable {
    case film, fineTune

    public var title: String {
        switch self {
        case .film: "Film"
        case .fineTune: "Fine-tune"
        }
    }

    /// The segment the inspector opens on for a photo whose edit is `recipe`: Film for a photo with
    /// no edits or with a film, and Fine-tune for one edited without a film. `unedited` is the
    /// photo's edit before any change, such as the crop its camera saved.
    public static func opening(for recipe: EditRecipe, unedited: EditRecipe = EditRecipe()) -> InspectorSegment {
        recipe.film != nil || recipe == unedited || recipe.isNeutral ? .film : .fineTune
    }

    /// The setting Exposure changes, in either segment: one value, shown in both.
    public static var exposure: WritableKeyPath<EditRecipe, Double> & Sendable { \.basic.exposure }
}

public typealias FilmPreviewRecord = PreviewRecord<FilmPreviewTarget>
