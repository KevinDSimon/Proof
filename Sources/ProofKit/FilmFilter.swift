import Foundation

/// A color filter on the lens for black-and-white film, saved in `Film.filter` (decision 0074). The
/// film's spectral sensitivity is multiplied by the glass's measured transmittance, and the
/// exposure opens up by the filter factor that puts middle gray back where it was, so each color
/// renders lighter or darker gray while neutrals stay. Each is Hoya's glass in spektrafilm's color
/// filter library, by spektrafilm's key for it, baked as one expose table per black-and-white
/// stock. A filter this Proof doesn't know, as a newer Proof may add, decodes and is kept, but
/// renders as no filter.
public struct FilmFilter: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var id: String { rawValue }

    public static let green = FilmFilter(rawValue: "hoya_x1")
    public static let yellowGreen = FilmFilter(rawValue: "hoya_x0")
    public static let yellow = FilmFilter(rawValue: "hoya_y2")
    /// Hoya sells YA3 as an orange filter, and Negs names it so; spektrafilm's label says deep yellow.
    public static let orange = FilmFilter(rawValue: "hoya_ya3")
    public static let red = FilmFilter(rawValue: "hoya_r1")

    /// The filters the inspector offers, by the color they pass, from green to red, as Negs orders them.
    public static let all: [FilmFilter] = [.green, .yellowGreen, .yellow, .orange, .red]

    /// The color photographers name the filter by, or its saved name for one this version doesn't know.
    public var name: String {
        switch self {
        case .green: "Green"
        case .yellowGreen: "Yellow-green"
        case .yellow: "Yellow"
        case .orange: "Orange"
        case .red: "Red"
        default: rawValue
        }
    }

    /// The glass, as Hoya sells it.
    public var glass: String? {
        switch self {
        case .green: "Hoya X1"
        case .yellowGreen: "Hoya X0"
        case .yellow: "Hoya Y2"
        case .orange: "Hoya YA3"
        case .red: "Hoya R1"
        default: nil
        }
    }

    /// One line on what the filter does to a black-and-white photo.
    public var summary: String {
        switch self {
        case .green: "Lightens foliage and darkens reds and the sky a little."
        case .yellowGreen: "Lightens foliage and darkens the sky a little."
        case .yellow: "Darkens a blue sky so clouds stand out, and lightens foliage."
        case .orange: "Darkens a blue sky and lightens skin and reds."
        case .red: "Turns a blue sky near black and brings out clouds. Foliage darkens."
        default: ""
        }
    }

    /// The glass's color on white paper in daylight, as sRGB from 0 to 1, for the swatches:
    /// D65 through the transmittance, so a deep red is darker than a yellow, worked out as Negs'
    /// `glass_srgb` does from the same curves.
    public var swatch: SIMD3<Double>? {
        let bytes: SIMD3<Double>? = switch self {
        case .green: SIMD3(77, 197, 63)
        case .yellowGreen: SIMD3(207, 236, 113)
        case .yellow: SIMD3(255, 255, 0)
        case .orange: SIMD3(255, 119, 0)
        case .red: SIMD3(207, 0, 36)
        default: nil
        }
        return bytes.map { $0 / 255 }
    }
}
