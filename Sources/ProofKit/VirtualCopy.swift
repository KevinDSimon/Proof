import Foundation

/// A second edit of a photo, kept in the photo's `.proof` sidecar beside the original's, with its
/// own name, rating and flag (#137, decision 0091). The original file is never copied.
public struct VirtualCopy: Equatable, Sendable, Identifiable {
    /// Tells the copy apart from the photo's other copies; it never changes.
    public var id: String
    /// The name given with Rename Copy, or `nil` to name it after its edit (`displayName(place:)`).
    public var name: String?
    /// Stars from 0 to 5.
    public var rating: Int
    public var flag: PhotoMetadata.Flag
    public var recipe: EditRecipe

    public init(id: String = VirtualCopy.newID(), name: String? = nil, rating: Int = 0,
                flag: PhotoMetadata.Flag = .unflagged, recipe: EditRecipe) {
        self.id = id
        self.name = name
        self.rating = rating
        self.flag = flag
        self.recipe = recipe
    }

    /// An `id` no other copy is likely to have, short enough to read in the file.
    public static func newID() -> String { String(UUID().uuidString.prefix(8)) }

    /// The rating and flag as the grid and the filters read a photo's. A copy has no label.
    public var metadata: PhotoMetadata {
        get { PhotoMetadata(rating: rating, flag: flag) }
        set {
            rating = newValue.rating
            flag = newValue.flag
        }
    }

    /// The name shown and exported: the one it was given, else its film's stock, else "Copy 2"
    /// for the first copy, "Copy 3" for the second and so on. `place` is its index among the photo's copies.
    public func displayName(place: Int) -> String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        if let film = recipe.film { return film.stock.name }
        return "Copy \(place + 2)"
    }
}

extension VirtualCopy: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, rating, flag, recipe
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        rating = min(max(try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0, 0), 5)
        flag = (try? c.decodeIfPresent(String.self, forKey: .flag)).flatMap(PhotoMetadata.Flag.init(rawValue:)) ?? .unflagged
        recipe = try c.decodeIfPresent(EditRecipe.self, forKey: .recipe) ?? EditRecipe()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        // Written as `null` so the file shows the name is generated.
        try c.encode(name, forKey: .name)
        try c.encode(rating, forKey: .rating)
        try c.encode(flag.rawValue, forKey: .flag)
        try c.encode(recipe, forKey: .recipe)
    }
}
