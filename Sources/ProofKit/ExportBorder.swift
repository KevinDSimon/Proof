import CoreGraphics
import Foundation

/// A border added around the photo at export, as Lightroom's Border options add one (#498). The
/// photo keeps the size the export settings give it and the canvas grows around it, so an export
/// for Instagram matches one from Lightroom at the same Thickness. On a paper size the canvas is
/// the paper instead, and the margins are the paper's margins (#595). Not part of the edit.
public struct ExportBorder: Codable, Hashable, Sendable {
    /// The canvas's shape. The edges where the photo fits tightest get the Thickness border, and
    /// the other two are filled out to reach the shape. Lightroom's Original, no border, is the switch.
    public enum Shape: String, Codable, CaseIterable, Sendable {
        case even
        case square = "1:1"
        case twoByThree = "2:3"
        case threeByTwo = "3:2"
        case fourByFive = "4:5"
        case threeByFour = "3:4"

        public var title: String {
            switch self {
            case .even: "Even"
            default: rawValue
            }
        }

        /// Width over height, for the shapes that have one.
        var aspectRatio: Double? {
            switch self {
            case .even: nil
            case .square: 1
            case .twoByThree: 2.0 / 3
            case .threeByTwo: 3.0 / 2
            case .fourByFive: 4.0 / 5
            case .threeByFour: 3.0 / 4
            }
        }
    }

    /// sRGB components from 0 to 1. White and black stay pure in every export color space.
    public struct Color: Codable, Hashable, Sendable {
        public var red: Double
        public var green: Double
        public var blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        public static let white = Color(red: 1, green: 1, blue: 1)
        public static let black = Color(red: 0, green: 0, blue: 0)

        public var cgColor: CGColor {
            func clamped(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
            return CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                           components: [clamped(red), clamped(green), clamped(blue), 1])!
        }
    }

    /// One value for each side of the photo.
    public struct Margins: Codable, Hashable, Sendable {
        public var top: Double
        public var bottom: Double
        public var left: Double
        public var right: Double

        public init(top: Double, bottom: Double, left: Double, right: Double) {
            self.top = top
            self.bottom = bottom
            self.left = left
            self.right = right
        }

        public init(all value: Double) {
            self.init(top: value, bottom: value, left: value, right: value)
        }
    }

    /// Where the photo sits on the exported canvas, in whole pixels, from its top-left corner.
    public struct Layout: Equatable, Sendable {
        public var canvas: CGSize
        /// The part of the canvas the photo covers.
        public var photo: CGRect
        /// The whole photo's size once scaled. Larger than `photo` only when a photo within
        /// `paperSnap` of the paper's shape fills it, trimmed evenly at two sides.
        public var photoSize: CGSize

        public init(canvas: CGSize, photo: CGRect, photoSize: CGSize? = nil) {
            self.canvas = canvas
            self.photo = photo
            self.photoSize = photoSize ?? photo.size
        }
    }

    /// How far a photo's shape can be from the paper's, as a share of a side, and still fill the
    /// paper rather than leave white slivers. Cameras' 3:2 sensors are a few pixels off 3:2, such as
    /// a Leica M11's 9504 × 6320, which left 2-pixel lines on 4×6 paper.
    public static let paperSnap = 0.01

    public static let thicknessRange = 1...25
    /// A separate margin can be 0, so a side can go without one.
    public static let marginStepsRange = 0...25

    public var isOn: Bool
    public var shape: Shape
    /// From 1 to 25, as Lightroom's slider. Each step is 0.5% of the photo's long edge, or of the
    /// paper's long edge on paper. Every side gets it unless `separateMargins` is on.
    public var thickness: Int
    public var color: Color
    /// Each side has its own margin: `marginSteps` for a size in pixels, `marginInches` for a
    /// print size or paper.
    public var separateMargins: Bool
    /// In Thickness steps, so a post for Instagram keeps Lightroom's rule.
    public var marginSteps: Margins
    public var marginInches: Margins

    public init(isOn: Bool = false, shape: Shape = .square, thickness: Int = 8, color: Color = .white,
                separateMargins: Bool = false, marginSteps: Margins = Margins(all: 8),
                marginInches: Margins = Margins(all: 0.25)) {
        self.isOn = isOn
        self.shape = shape
        self.thickness = thickness
        self.color = color
        self.separateMargins = separateMargins
        self.marginSteps = marginSteps
        self.marginInches = marginInches
    }

    private enum CodingKeys: String, CodingKey {
        case isOn, shape, thickness, color, separateMargins, marginSteps, marginInches
    }

    /// A border saved before #595 reads with equal margins.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ExportBorder()
        isOn = try c.decode(Bool.self, forKey: .isOn)
        shape = try c.decode(Shape.self, forKey: .shape)
        thickness = try c.decode(Int.self, forKey: .thickness)
        color = try c.decode(Color.self, forKey: .color)
        separateMargins = try c.decodeIfPresent(Bool.self, forKey: .separateMargins) ?? defaults.separateMargins
        marginSteps = try c.decodeIfPresent(Margins.self, forKey: .marginSteps) ?? defaults.marginSteps
        marginInches = try c.decodeIfPresent(Margins.self, forKey: .marginInches) ?? defaults.marginInches
    }

    public static let none = ExportBorder()

    /// The border on the tight edges, in pixels, of a photo whose long edge is `longEdge`.
    /// Rounded down: Lightroom's Thickness 8 export of a 2048-pixel photo has 81 pixels, not 82.
    public func width(forLongEdge longEdge: Int) -> Int {
        let thickness = min(max(thickness, Self.thicknessRange.lowerBound), Self.thicknessRange.upperBound)
        return thickness * longEdge / 200
    }

    /// The canvas for a photo of `photo` pixels, and where the photo sits in it and at what size. On paper of `paperInches`, short side then long, only the photo's shape
    /// counts: the canvas is the paper at `resolution`, turned to the photo, and the photo is scaled
    /// to fit inside the margins, or the whole paper with the border off, and fills it when it is
    /// within `paperSnap` of its shape; the border's ratio doesn't apply.
    /// With `physicalMargins`, separate margins are `marginInches` at `resolution`; otherwise they
    /// are `marginSteps`. Off and not on paper leaves the photo as it is.
    public func layout(for photo: CGSize, resolution: Double = 300, physicalMargins: Bool = false,
                       paperInches: (short: Double, long: Double)? = nil) -> Layout {
        let width = Int(photo.width), height = Int(photo.height)
        guard isOn || paperInches != nil, width > 0, height > 0 else {
            return Layout(canvas: photo, photo: CGRect(origin: .zero, size: photo))
        }
        let paper = paperInches.map { inches -> (width: Int, height: Int) in
            let short = max(Int((inches.short * resolution).rounded()), 1)
            let long = max(Int((inches.long * resolution).rounded()), 1)
            return width > height ? (long, short) : (short, long)
        }
        let longEdge = paper.map { max($0.width, $0.height) } ?? max(width, height)
        let inInches = physicalMargins || paper != nil

        let top: Int, bottom: Int, left: Int, right: Int
        if !isOn {
            (top, bottom, left, right) = (0, 0, 0, 0)
        } else if separateMargins {
            let margins = inInches ? marginInches : marginSteps
            func pixels(_ value: Double) -> Int {
                guard value.isFinite, value > 0 else { return 0 }
                if inInches { return Int((value * resolution).rounded()) }
                return min(Int(value.rounded()), Self.marginStepsRange.upperBound) * longEdge / 200
            }
            (top, bottom, left, right) = (pixels(margins.top), pixels(margins.bottom), pixels(margins.left), pixels(margins.right))
        } else {
            let border = self.width(forLongEdge: longEdge)
            (top, bottom, left, right) = (border, border, border, border)
        }
        let canvas: CGSize, photoRect: CGRect
        if let paper {
            let areaWidth = max(paper.width - left - right, 1), areaHeight = max(paper.height - top - bottom, 1)
            let fit = min(Double(areaWidth) / Double(width), Double(areaHeight) / Double(height))
            let fill = max(Double(areaWidth) / Double(width), Double(areaHeight) / Double(height))
            canvas = CGSize(width: paper.width, height: paper.height)
            if fill / fit <= 1 + Self.paperSnap {
                // Nearly the paper's shape: it fills the area, the overflow trimmed evenly.
                let scaledWidth = max(Int((Double(width) * fill).rounded()), areaWidth)
                let scaledHeight = max(Int((Double(height) * fill).rounded()), areaHeight)
                return Layout(canvas: canvas, photo: CGRect(x: left, y: top, width: areaWidth, height: areaHeight),
                              photoSize: CGSize(width: scaledWidth, height: scaledHeight))
            }
            let fittedWidth = min(max(Int((Double(width) * fit).rounded()), 1), areaWidth)
            let fittedHeight = min(max(Int((Double(height) * fit).rounded()), 1), areaHeight)
            photoRect = CGRect(x: left + (areaWidth - fittedWidth) / 2, y: top + (areaHeight - fittedHeight) / 2,
                               width: fittedWidth, height: fittedHeight)
        } else {
            let marginsWidth = width + left + right, marginsHeight = height + top + bottom
            var canvasWidth = marginsWidth, canvasHeight = marginsHeight
            if let ratio = shape.aspectRatio {
                if Double(canvasWidth) / Double(canvasHeight) > ratio {
                    canvasHeight = max(Int((Double(canvasWidth) / ratio).rounded()), canvasHeight)
                } else {
                    canvasWidth = max(Int((Double(canvasHeight) * ratio).rounded()), canvasWidth)
                }
            }
            // The fill that reaches the shape is split between the two sides that need it.
            canvas = CGSize(width: canvasWidth, height: canvasHeight)
            photoRect = CGRect(x: left + (canvasWidth - marginsWidth) / 2, y: top + (canvasHeight - marginsHeight) / 2,
                               width: width, height: height)
        }
        return Layout(canvas: canvas, photo: photoRect)
    }
}
