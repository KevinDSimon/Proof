import CoreGraphics
import Foundation

/// How photos are exported: the file format, the size, the color space, whether the location
/// is left out and the border. One set of settings, remembered between exports, takes the place of presets
/// (decision 0031).
public struct ExportSettings: Codable, Equatable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable {
        case jpeg, heic, tiff

        public var title: String {
            switch self {
            case .jpeg: "JPEG"
            case .heic: "HEIC"
            case .tiff: "TIFF"
            }
        }

        public var fileExtension: String {
            switch self {
            case .jpeg: "jpg"
            case .heic: "heic"
            case .tiff: "tif"
            }
        }

        /// The uniform type identifier ImageIO writes the format by.
        public var typeIdentifier: String {
            switch self {
            case .jpeg: "public.jpeg"
            case .heic: "public.heic"
            case .tiff: "public.tiff"
            }
        }

        /// JPEG and HEIC are compressed with a quality setting. TIFF is written uncompressed at
        /// 16 bits per channel, which is what printing asks for.
        public var hasQuality: Bool { self != .tiff }
        public var bitsPerChannel: Int { self == .tiff ? 16 : 8 }
    }

    /// Original and Long Edge size the photo; Print is a paper size, the whole print, with the
    /// photo fitted to it and the border's margins as the paper's (#595).
    public enum Size: String, Codable, CaseIterable, Sendable {
        case original, longEdge, print

        public var title: String {
            switch self {
            case .original: "Original"
            case .longEdge: "Long Edge"
            case .print: "Print"
            }
        }
    }

    public enum Paper: String, Codable, CaseIterable, Sendable {
        case fourBySix = "4x6"
        case fiveBySeven = "5x7"

        public var title: String {
            switch self {
            case .fourBySix: "4 × 6 in"
            case .fiveBySeven: "5 × 7 in"
            }
        }

        /// The paper's short and long sides, in inches.
        public var inches: (short: Double, long: Double) {
            switch self {
            case .fourBySix: (4, 6)
            case .fiveBySeven: (5, 7)
            }
        }
    }

    public enum Unit: String, Codable, CaseIterable, Sendable {
        case pixels, inches, centimeters

        public var title: String {
            switch self {
            case .pixels: "px"
            case .inches: "in"
            case .centimeters: "cm"
            }
        }

        /// Print sizes need a resolution to become pixels.
        public var isPrintSize: Bool { self != .pixels }
    }

    public enum ColorSpace: String, Codable, CaseIterable, Sendable {
        case sRGB, displayP3, adobeRGB

        public var title: String {
            switch self {
            case .sRGB: "sRGB"
            case .displayP3: "Display P3"
            case .adobeRGB: "Adobe RGB"
            }
        }

        public var cgColorSpace: CGColorSpace {
            switch self {
            case .sRGB: CGColorSpace(name: CGColorSpace.sRGB)!
            case .displayP3: CGColorSpace(name: CGColorSpace.displayP3)!
            case .adobeRGB: CGColorSpace(name: CGColorSpace.adobeRGB1998)!
            }
        }
    }

    public var format: Format
    /// From 0 to 1, for JPEG and HEIC.
    public var quality: Double
    public var size: Size
    /// The paper, used while `size` is `print`.
    public var paper: Paper
    /// The long edge's length in `unit`, used while `size` is `longEdge`.
    public var longEdge: Double
    public var unit: Unit
    /// Pixels per inch. Turns a print size into pixels, and is written into every file so that it
    /// prints at the size it was exported for.
    public var resolution: Double
    public var colorSpace: ColorSpace
    /// Leaves out the GPS position and the location fields of the description.
    public var removesLocation: Bool
    /// Added around the photo, which keeps the size above (#498); on paper, the paper's margins (#595).
    public var border: ExportBorder

    public init(format: Format = .jpeg, quality: Double = 0.85, size: Size = .original, paper: Paper = .fourBySix,
                longEdge: Double = 2048,
                unit: Unit = .pixels, resolution: Double = 300, colorSpace: ColorSpace = .sRGB,
                removesLocation: Bool = false, border: ExportBorder = .none) {
        self.format = format
        self.quality = quality
        self.size = size
        self.paper = paper
        self.longEdge = longEdge
        self.unit = unit
        self.resolution = resolution
        self.colorSpace = colorSpace
        self.removesLocation = removesLocation
        self.border = border
    }

    /// Settings remembered or saved with a destination before the border existed read as no border.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(Format.self, forKey: .format)
        quality = try c.decode(Double.self, forKey: .quality)
        size = try c.decode(Size.self, forKey: .size)
        paper = try c.decodeIfPresent(Paper.self, forKey: .paper) ?? .fourBySix
        longEdge = try c.decode(Double.self, forKey: .longEdge)
        unit = try c.decode(Unit.self, forKey: .unit)
        resolution = try c.decode(Double.self, forKey: .resolution)
        colorSpace = try c.decode(ColorSpace.self, forKey: .colorSpace)
        removesLocation = try c.decode(Bool.self, forKey: .removesLocation)
        border = try c.decodeIfPresent(ExportBorder.self, forKey: .border) ?? .none
    }

    /// The long edge in pixels, or `nil` for the original size. Never below 1.
    public var longEdgePixels: Int? {
        guard size == .longEdge else { return nil }
        let pixels = switch unit {
        case .pixels: longEdge
        case .inches: longEdge * resolution
        case .centimeters: longEdge / 2.54 * resolution
        }
        return max(Int(pixels.rounded()), 1)
    }

    /// The exported size of a photo whose cropped size at full resolution is `photoSize`: scaled
    /// down so its long edge is `longEdgePixels`, never up, in whole pixels. The border adds to it.
    public func outputSize(for photoSize: CGSize) -> CGSize {
        let long = max(photoSize.width, photoSize.height)
        guard let target = longEdgePixels, long > 0, CGFloat(target) < long else { return photoSize }
        let scale = CGFloat(target) / long
        return CGSize(width: max((photoSize.width * scale).rounded(), 1), height: max((photoSize.height * scale).rounded(), 1))
    }

    /// The size is a print, whose paper sets the whole canvas.
    public var isOnPaper: Bool { size == .print }

    /// Separate margins are lengths, not Thickness steps: on paper, and for a print size.
    public var hasPhysicalMargins: Bool { isOnPaper || (size == .longEdge && unit.isPrintSize) }

    /// The unit lengths on paper are shown in: centimeters when the size is in them, else inches.
    public var lengthUnit: Unit { unit == .centimeters ? .centimeters : .inches }

    /// The exported canvas for a photo whose cropped size at full resolution is `photoSize`: the
    /// photo at `outputSize`, or fitted to the paper, with the border.
    public func layout(for photoSize: CGSize) -> ExportBorder.Layout {
        border.layout(for: isOnPaper ? photoSize : outputSize(for: photoSize), resolution: resolution,
                      physicalMargins: hasPhysicalMargins, paperInches: isOnPaper ? paper.inches : nil)
    }

    /// What fills the canvas around the photo: the border's color, or white paper without a border.
    public var canvasColor: ExportBorder.Color { border.isOn ? border.color : .white }
}

public extension ExportSettings {
    /// Whether the size can be exported: any size for Original, and a long edge, and a resolution
    /// for a print size, above 0. On paper the paper sets the size, and the resolution must be above 0.
    var isValid: Bool {
        if isOnPaper { return resolution > 0 }
        return size == .original || (longEdge > 0 && (!unit.isPrintSize || resolution > 0))
    }

    /// The key the settings of the last export without a destination are kept under, as JSON.
    static let rememberedKey = "exportSettings"

    /// The settings of the last export without a destination, or the defaults before the first.
    static func remembered(in defaults: UserDefaults = .standard) -> ExportSettings {
        defaults.data(forKey: rememberedKey).flatMap { try? JSONDecoder().decode(ExportSettings.self, from: $0) }
            ?? ExportSettings()
    }

    /// Keeps these settings for the next export without a destination.
    func remember(in defaults: UserDefaults = .standard) {
        defaults.set((try? JSONEncoder().encode(self)) ?? Data(), forKey: Self.rememberedKey)
    }
}
