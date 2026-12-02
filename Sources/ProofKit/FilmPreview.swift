import Foundation

extension Film {
    /// The film after choosing `stock` in place of `current` (#388). The grain and halation
    /// amounts set for the last stock stay.
    public static func choosing(_ stock: FilmStock, after current: Film?) -> Film {
        Film(stock, grain: current?.grain ?? 100, halation: current?.halation ?? 100)
    }
}

/// The photo in Edit as the Film previews show it: its edit without the film, and the film settings
/// each stock's preview takes from the current film when it is chosen.
public struct FilmPreviewTarget: Equatable, Sendable {
    public var url: URL
    public private(set) var recipe: EditRecipe
    /// What a stock's preview takes from the current film: its amounts.
    private var grain: Double?
    private var halation: Double?
    /// A photo still downloading usually can't be read yet, so the end of its download is a new
    /// target and the previews are made again.
    public var isDownloading: Bool

    public init(url: URL, recipe: EditRecipe, isDownloading: Bool = false) {
        self.url = url
        var recipe = recipe
        grain = recipe.film?.grain
        halation = recipe.film?.halation
        recipe.film = nil
        // The previews show each stock, so the film's switch doesn't hide them.
        recipe.switchedOff.remove(.film)
        self.recipe = recipe
        self.isDownloading = isDownloading
    }

    /// The recipe of `stock`'s preview, or of None's for `nil`.
    public func recipe(for stock: FilmStock?) -> EditRecipe {
        var recipe = recipe
        recipe.film = stock.map { Film($0, grain: grain ?? 100, halation: halation ?? 100) }
        return recipe
    }
}

public typealias FilmPreviewRecord = PreviewRecord<FilmPreviewTarget>
