import CoreGraphics
import Foundation

/// Masks with their own adjustments, applied to the parts of the photo the masks cover. Layers
/// apply in order, each to the result of the one before. See docs/decisions/0040-masks.md and
/// docs/decisions/0064-range-masks.md.
public struct Layer: Codable, Equatable, Sendable {
    public var name: String
    public var isEnabled: Bool
    /// Never empty. Each mask after the first adds to, takes away from or narrows the masks
    /// before it, by its `operation`.
    public var masks: [Mask]
    public var adjustments: LocalAdjustments

    /// Saved as `mask`, the first, and `addedMasks`, the rest, so a Proof from before masks were
    /// combined still reads the first.
    private enum CodingKeys: String, CodingKey {
        case name, isEnabled, mask, addedMasks, adjustments
    }

    public init(name: String, isEnabled: Bool = true, masks: [Mask], adjustments: LocalAdjustments = LocalAdjustments()) {
        self.name = name
        self.isEnabled = isEnabled
        self.masks = masks.isEmpty ? [Mask(.brush(BrushMask()))] : masks
        self.adjustments = adjustments
    }

    public init(name: String, isEnabled: Bool = true, mask: Mask, adjustments: LocalAdjustments = LocalAdjustments()) {
        self.init(name: name, isEnabled: isEnabled, masks: [mask], adjustments: adjustments)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Mask"
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        // No version of Proof wrote a layer before masks, so one without a mask or adjustments
        // is hand-made; it covers nothing and changes nothing, as layers rendered then.
        let first = try c.decodeIfPresent(Mask.self, forKey: .mask) ?? Mask(.brush(BrushMask()))
        masks = [first] + (try c.decodeIfPresent([Mask].self, forKey: .addedMasks) ?? [])
        adjustments = try c.decodeIfPresent(LocalAdjustments.self, forKey: .adjustments) ?? LocalAdjustments()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(masks[0], forKey: .mask)
        // Written even when empty, as `operation` is even when it adds: the sidecar keeps fields
        // that aren't written, so a mask taken away would come back.
        try c.encode(Array(masks.dropFirst()), forKey: .addedMasks)
        try c.encode(adjustments, forKey: .adjustments)
    }

    /// Where the layer's limits start, after the masks they limit; the first mask is never one.
    /// A mask added to the layer goes here, so the limits apply to it too.
    public var limitsStart: Int {
        masks.indices.dropFirst().first { masks[$0].isLimit } ?? masks.count
    }

    /// The masks the layer is made of, before its limits.
    public var parts: ArraySlice<Mask> { masks[..<limitsStart] }

    /// The layer's luminance or color limit, by its place in `masks`.
    public func limit(_ kind: Mask.Kind) -> Int? {
        masks.indices[limitsStart...].first { masks[$0].kind == kind }
    }
}

/// Where a layer applies: weights from 0, untouched, to 1, fully adjusted. Positions are from 0
/// to 1 on each axis, from the top left, of the whole photo after spot removal and before the
/// crop, as spots' are, so a mask stays on what it covers when the crop changes.
public struct Mask: Codable, Equatable, Sendable {
    public enum Shape: Equatable, Sendable {
        case linear(LinearMask)
        case radial(RadialMask)
        case brush(BrushMask)
        case subject(SubjectMask)
        case luminance(LuminanceRangeMask)
        case color(ColorRangeMask)
        /// A kind of mask from a newer Proof, by its type. It covers nothing here, so the layer
        /// changes nothing rather than applying to the wrong part of the photo, and its type is
        /// written back as it was, with the fields the newer Proof keeps for it.
        case unknown(String)
    }

    /// How a mask after a layer's first combines with the masks before it. The first mask's is
    /// kept but has no effect.
    public enum Operation: String, Codable, CaseIterable, Sendable {
        /// Covers what either covers.
        case add
        /// Takes this mask away from the ones before.
        case subtract
        /// Covers only what both cover, such as a gradient limited to the bright parts.
        case intersect

        public var title: String {
            switch self {
            case .add: "Add"
            case .subtract: "Subtract"
            case .intersect: "Intersect"
            }
        }
    }

    public var shape: Shape
    /// Applies the layer where the mask doesn't, and not where it does.
    public var isInverted: Bool
    public var operation: Operation
    /// Hidden, the mask is left out of its layer, as though it weren't there.
    public var isEnabled: Bool

    public init(_ shape: Shape, isInverted: Bool = false, operation: Operation = .add, isEnabled: Bool = true) {
        self.shape = shape
        self.isInverted = isInverted
        self.operation = operation
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case type, isInverted, operation, isEnabled, linear, radial, brush, subject, luminance, color
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isInverted = try c.decodeIfPresent(Bool.self, forKey: .isInverted) ?? false
        // An operation from a newer Proof adds, so the mask still shows.
        operation = (try? c.decodeIfPresent(Operation.self, forKey: .operation)) ?? .add
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        let type = try c.decodeIfPresent(String.self, forKey: .type)
        switch type {
        case "linear": shape = .linear(try c.decode(LinearMask.self, forKey: .linear))
        case "radial": shape = .radial(try c.decode(RadialMask.self, forKey: .radial))
        case "brush": shape = .brush(try c.decode(BrushMask.self, forKey: .brush))
        case "subject": shape = .subject(try c.decode(SubjectMask.self, forKey: .subject))
        case "luminance": shape = .luminance(try c.decode(LuminanceRangeMask.self, forKey: .luminance))
        case "color": shape = .color(try c.decode(ColorRangeMask.self, forKey: .color))
        default: shape = .unknown(type ?? "")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isInverted, forKey: .isInverted)
        try c.encode(operation, forKey: .operation)
        // Written even when shown, as `operation` is, so a sidecar doesn't keep it hidden.
        try c.encode(isEnabled, forKey: .isEnabled)
        switch shape {
        case let .linear(gradient):
            try c.encode("linear", forKey: .type)
            try c.encode(gradient, forKey: .linear)
        case let .radial(gradient):
            try c.encode("radial", forKey: .type)
            try c.encode(gradient, forKey: .radial)
        case let .brush(brush):
            try c.encode("brush", forKey: .type)
            try c.encode(brush, forKey: .brush)
        case let .subject(subject):
            try c.encode("subject", forKey: .type)
            try c.encode(subject, forKey: .subject)
        case let .luminance(range):
            try c.encode("luminance", forKey: .type)
            try c.encode(range, forKey: .luminance)
        case let .color(range):
            try c.encode("color", forKey: .type)
            try c.encode(range, forKey: .color)
        case let .unknown(type):
            try c.encode(type, forKey: .type)
        }
    }

    /// The kind of mask, for names and menus; `nil` for one from a newer Proof.
    public var kind: Kind? {
        switch shape {
        case .linear: .linear
        case .radial: .radial
        case .brush: .brush
        case .subject: .subject
        case .luminance: .luminance
        case .color: .color
        case .unknown: nil
        }
    }

    /// A luminance or color range that limits the whole layer, as the Range Mask card sets: intersected,
    /// after the layer's other masks.
    public var isLimit: Bool {
        operation == .intersect && (kind == .luminance || kind == .color)
    }

    public enum Kind: String, CaseIterable, Sendable {
        case linear, radial, brush, subject, luminance, color

        public var title: String {
            switch self {
            case .linear: "Linear Gradient"
            case .radial: "Radial Gradient"
            case .brush: "Brush"
            case .subject: "Subject"
            case .luminance: "Luminance Range"
            case .color: "Color Range"
            }
        }
    }
}

/// Full effect on the start's side of the line through `start`, fading to none at the line
/// through `end`; both lines are square to the line from start to end.
public struct LinearMask: Codable, Equatable, Sendable {
    public var startX: Double
    public var startY: Double
    public var endX: Double
    public var endY: Double

    public init(start: CGPoint, end: CGPoint) {
        startX = start.x
        startY = start.y
        endX = end.x
        endY = end.y
    }

    public var start: CGPoint {
        get { CGPoint(x: startX, y: startY) }
        set { startX = newValue.x; startY = newValue.y }
    }

    public var end: CGPoint {
        get { CGPoint(x: endX, y: endY) }
        set { endX = newValue.x; endY = newValue.y }
    }
}

/// Full effect inside an ellipse, fading out toward its edge by `feather`.
public struct RadialMask: Codable, Equatable, Sendable {
    public var centerX: Double
    public var centerY: Double
    /// Half the ellipse's width and height before it is turned, as fractions of the photo's long
    /// edge, so a circle stays round on a photo of any shape.
    public var radiusX: Double
    public var radiusY: Double
    /// Degrees clockwise.
    public var angle: Double
    /// 0 is a hard edge; 100 fades from the center out.
    public var feather: Double

    public static let radiusRange = 0.005...2.0
    public static let featherRange = 0.0...100.0
    public static let defaultFeather = 50.0

    public init(center: CGPoint, radiusX: Double, radiusY: Double, angle: Double = 0,
                feather: Double = RadialMask.defaultFeather) {
        centerX = center.x
        centerY = center.y
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.angle = angle
        self.feather = feather
    }

    public var center: CGPoint {
        get { CGPoint(x: centerX, y: centerY) }
        set { centerX = newValue.x; centerY = newValue.y }
    }
}

/// Painted strokes. Each adds to the mask, or with `erases`, takes away from it.
public struct BrushMask: Codable, Equatable, Hashable, Sendable {
    public var strokes: [BrushStroke]

    public init(strokes: [BrushStroke] = []) {
        self.strokes = strokes
    }
}

public struct BrushStroke: Codable, Equatable, Hashable, Sendable {
    /// The pointer's path, as x and y pairs in a flat list, which keeps long strokes short in the file.
    public var points: [Double]
    /// The brush's radius as a fraction of the photo's long edge.
    public var radius: Double
    /// 0 is a hard edge; 100 fades from the center out.
    public var feather: Double
    /// How much one stroke adds, from 0 to 100. Going over a stroke again adds more.
    public var flow: Double
    public var erases: Bool

    public static let radiusRange = 0.001...0.25
    public static let featherRange = 0.0...100.0
    public static let flowRange = 0.0...100.0
    public static let defaultRadius = 0.03
    public static let defaultFeather = 50.0
    public static let defaultFlow = 100.0

    public init(points: [CGPoint] = [], radius: Double = BrushStroke.defaultRadius,
                feather: Double = BrushStroke.defaultFeather, flow: Double = BrushStroke.defaultFlow, erases: Bool = false) {
        self.points = points.flatMap { [$0.x, $0.y] }
        self.radius = radius
        self.feather = feather
        self.flow = flow
        self.erases = erases
    }

    private enum CodingKeys: String, CodingKey {
        case points, radius, feather, flow, erases
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        points = try c.decodeIfPresent([Double].self, forKey: .points) ?? []
        radius = try c.decodeIfPresent(Double.self, forKey: .radius) ?? Self.defaultRadius
        feather = try c.decodeIfPresent(Double.self, forKey: .feather) ?? Self.defaultFeather
        flow = try c.decodeIfPresent(Double.self, forKey: .flow) ?? Self.defaultFlow
        erases = try c.decodeIfPresent(Bool.self, forKey: .erases) ?? false
    }

    public var path: [CGPoint] {
        stride(from: 0, to: points.count - 1, by: 2).map { CGPoint(x: points[$0], y: points[$0 + 1]) }
    }

    public mutating func append(_ point: CGPoint) {
        points += [point.x, point.y]
    }
}

/// The photo's main subject, as Vision found it when the mask was made. The mask itself is
/// kept, not found again at each render, so the edit renders the same when Vision changes.
public struct SubjectMask: Codable, Equatable, Sendable {
    /// A grayscale PNG of the whole photo, white where the subject is, at most
    /// `SubjectMask.maxPixelSize` on its long edge.
    public var png: Data

    public static let maxPixelSize = 1536

    public init(png: Data) {
        self.png = png
    }
}

/// The parts of the photo within a range of lightness, as the photo is when the layers start:
/// after the global tone, before any layer. Lightness is perceptual, from 0, black, to 100,
/// white, so the range's steps look even.
public struct LuminanceRangeMask: Codable, Equatable, Sendable {
    public var lower: Double
    public var upper: Double
    /// How far past the range the mask fades out: 0 is a hard edge, 100 fades over a quarter of
    /// the way from black to white.
    public var smoothness: Double

    public static let range = 0.0...100.0
    public static let smoothnessRange = 0.0...100.0
    public static let defaultSmoothness = 50.0

    /// The brighter half by default, such as a sky.
    public init(lower: Double = 50, upper: Double = 100, smoothness: Double = LuminanceRangeMask.defaultSmoothness) {
        self.lower = lower
        self.upper = upper
        self.smoothness = smoothness
    }

    private enum CodingKeys: String, CodingKey {
        case lower, upper, smoothness
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lower = try c.decodeIfPresent(Double.self, forKey: .lower) ?? 0
        upper = try c.decodeIfPresent(Double.self, forKey: .upper) ?? 100
        smoothness = try c.decodeIfPresent(Double.self, forKey: .smoothness) ?? Self.defaultSmoothness
    }
}

/// The parts of the photo close in color to colors picked from it, measured, as a luminance
/// range is, on the photo as it is when the layers start. Covers nothing until a color is picked.
public struct ColorRangeMask: Codable, Equatable, Sendable {
    public var samples: [ColorSample]
    /// How far from the picked colors the mask reaches, from 0, only those colors, to 100, colors
    /// well apart from them.
    public var refine: Double

    public static let maxSamples = 5
    public static let refineRange = 0.0...100.0
    public static let defaultRefine = 50.0

    public init(samples: [ColorSample] = [], refine: Double = ColorRangeMask.defaultRefine) {
        self.samples = samples
        self.refine = refine
    }

    private enum CodingKeys: String, CodingKey {
        case samples, refine
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        samples = try c.decodeIfPresent([ColorSample].self, forKey: .samples) ?? []
        refine = try c.decodeIfPresent(Double.self, forKey: .refine) ?? Self.defaultRefine
    }
}

/// A color picked from the photo, in linear sRGB, which may reach past 0 and 1, and where it was
/// picked, from 0 to 1 of the uncropped photo from the top left, where the Masks tool marks it.
/// The color is kept rather than read again from the point, so moving the crop or a spot over it
/// doesn't change the mask.
public struct ColorSample: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var x: Double
    public var y: Double

    public init(red: Double, green: Double, blue: Double, at point: CGPoint) {
        self.red = red
        self.green = green
        self.blue = blue
        x = point.x
        y = point.y
    }

    public var point: CGPoint { CGPoint(x: x, y: y) }
}

/// A layer's adjustments. Each runs from −100 to +100 but exposure, in stops from −4 to +4, and
/// all are 0 by default. They act like the global sliders of the same name, on the photo as
/// those have left it. Temperature and tint shift the color warmer (positive) or cooler, and
/// toward magenta (positive) or green, without changing brightness.
public struct LocalAdjustments: Codable, Equatable, Sendable {
    public var temperature: Double = 0
    public var tint: Double = 0
    public var exposure: Double = 0
    public var contrast: Double = 0
    public var highlights: Double = 0
    public var shadows: Double = 0
    public var whites: Double = 0
    public var blacks: Double = 0
    public var texture: Double = 0
    public var clarity: Double = 0
    public var dehaze: Double = 0
    public var saturation: Double = 0

    public static let range = -100.0...100.0
    public static let exposureRange = -4.0...4.0

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case temperature, tint, exposure, contrast, highlights, shadows, whites, blacks, texture, clarity, dehaze, saturation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys) throws -> Double { try c.decodeIfPresent(Double.self, forKey: key) ?? 0 }
        temperature = try value(.temperature)
        tint = try value(.tint)
        exposure = try value(.exposure)
        contrast = try value(.contrast)
        highlights = try value(.highlights)
        shadows = try value(.shadows)
        whites = try value(.whites)
        blacks = try value(.blacks)
        texture = try value(.texture)
        clarity = try value(.clarity)
        dehaze = try value(.dehaze)
        saturation = try value(.saturation)
    }

    public var isNeutral: Bool { self == LocalAdjustments() }
}
