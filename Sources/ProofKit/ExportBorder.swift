import CoreGraphics
import Foundation

/// A border added around the photo at export, as Lightroom's Border options add one (#498). The
/// photo keeps the size the export settings give it and the canvas grows around it, so an export
/// for Instagram matches one from Lightroom at the same Thickness. Not part of the edit.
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

    public static let thicknessRange = 1...25

    public var isOn: Bool
    public var shape: Shape
    /// From 1 to 25, as Lightroom's slider. Each step is 0.5% of the photo's long edge.
    public var thickness: Int
    public var color: Color

    public init(isOn: Bool = false, shape: Shape = .square, thickness: Int = 8, color: Color = .white) {
        self.isOn = isOn
        self.shape = shape
        self.thickness = thickness
        self.color = color
    }

    public static let none = ExportBorder()

    /// The border on the tight edges, in pixels, of a photo whose long edge is `longEdge`.
    /// Rounded down: Lightroom's Thickness 8 export of a 2048-pixel photo has 81 pixels, not 82.
    public func width(forLongEdge longEdge: Int) -> Int {
        let thickness = min(max(thickness, Self.thicknessRange.lowerBound), Self.thicknessRange.upperBound)
        return thickness * longEdge / 200
    }

    /// The canvas for a photo of `photo` pixels and where the photo's top-left corner sits in it,
    /// both in whole pixels. Off leaves the photo as it is.
    public func layout(for photo: CGSize) -> (canvas: CGSize, photoOrigin: CGPoint) {
        let width = Int(photo.width), height = Int(photo.height)
        guard isOn, width > 0, height > 0 else { return (photo, .zero) }
        let border = self.width(forLongEdge: max(width, height))
        var canvasWidth = width + 2 * border, canvasHeight = height + 2 * border
        if let ratio = shape.aspectRatio {
            if Double(canvasWidth) / Double(canvasHeight) > ratio {
                canvasHeight = max(Int((Double(canvasWidth) / ratio).rounded()), canvasHeight)
            } else {
                canvasWidth = max(Int((Double(canvasHeight) * ratio).rounded()), canvasWidth)
            }
        }
        return (CGSize(width: canvasWidth, height: canvasHeight),
                CGPoint(x: (canvasWidth - width) / 2, y: (canvasHeight - height) / 2))
    }
}
