import Foundation

/// A photo and edit the Looks previews show, and whether the photo is still downloading. The
/// previews are made without the edit's look, so a recipe that differs only in its look is the
/// same target, and without its film or an Exposure metered for the film, as choosing a LUT
/// removes them (#456).
public struct LookPreviewTarget: Equatable, Sendable {
    public var url: URL
    public private(set) var recipe: EditRecipe
    /// A photo still downloading usually can't be read yet, so the end of its download is a new
    /// target and the previews are made again.
    public var isDownloading: Bool

    public init(url: URL, recipe: EditRecipe, isDownloading: Bool = false) {
        self.url = url
        // As choosing a LUT leaves the photo: without the film or an Exposure metered for it (#456).
        self.recipe = recipe.withoutFilmForLook
        self.isDownloading = isDownloading
    }
}

/// The target the Looks or Film previews were last made for, so they're made once for each target
/// and made again after a render that failed.
public struct PreviewRecord<Target: Equatable & Sendable>: Sendable {
    public private(set) var target: Target?

    public init() {}

    /// Whether previews of `target` need to be made, recording it as made when they do.
    public mutating func begin(_ target: Target, force: Bool = false) -> Bool {
        guard force || self.target != target else { return false }
        self.target = target
        return true
    }

    /// Forgets `target` after its render failed, so the next request for it makes the previews.
    /// A later target that has replaced it is kept.
    public mutating func failed(_ target: Target) {
        if self.target == target { self.target = nil }
    }
}

public typealias LookPreviewRecord = PreviewRecord<LookPreviewTarget>
