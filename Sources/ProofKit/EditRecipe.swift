import CoreImage
import Foundation

/// One photo's edit, saved as JSON in `<original file name>.proof` next to the original.
/// The layout is documented in docs/edit-format.md; change both together.
public struct EditRecipe: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 3
    /// 2 added `profile`. Edits saved at 1 were decoded with Core Image's default profile, so
    /// they read as `apple` and render as they did. 3 added `film`; edits saved before it have
    /// none and render as they did. 4 added the film's own grain and halation (decision 0066); a
    /// film saved before it has neither and renders as it did, with the Effects card's. 5 gives
    /// each stock its own grain; a film saved at 4 keeps the grain every stock shared. 6 blurs the
    /// stock's grain by each channel's own amount (#393); a film saved at 5 keeps one blur for all
    /// three channels. 7 decodes a photo with a film without the decoder's own tone curve (#435);
    /// a film saved at 6 keeps the curve. 8 sharpens with Proof's own unsharp mask, sized on the
    /// photo, in place of the decoder's (decision 0075); an edit saved at 7 keeps the decoder's.
    /// 9 heals each spot to a thin band beyond its edge (#494); an edit saved at 8 keeps matching
    /// to everything around it. 10 reduces noise with Proof's own filter, sized on the photo, in
    /// place of the decoder's (decision 0087); an edit saved at 9 keeps the decoder's.
    /// 11, with a film, applies Highlights, Shadows and Dehaze before the film (decision 0092);
    /// a film edit saved at 10 keeps them after it. 12, with a film, applies each layer's Exposure
    /// and White Balance before the film, by masks that measure the light (decision 0093); a film
    /// edit saved at 11 keeps its layers on the print. 13 forms less of the film's scatter at each
    /// Softness, a 30% share of what 12 formed (#576); a film edit saved at 12 keeps the full scatter.
    public static let currentProcessVersion = 13

    /// Whether Heal matches a spot to a thin band beyond its edge (`SpotRemoval.edgeBand`), from
    /// process version 9, rather than to everything around it out to a few radii.
    public static func healsFromEdge(_ processVersion: Int) -> Bool { processVersion >= 9 }

    /// Whether Highlights, Shadows and Dehaze act on the light before the film rather than on
    /// the print: with a film, from process version 11 (decision 0092).
    public var lightsSceneBeforeFilm: Bool { film != nil && processVersion >= 11 }
    /// Whether each layer's Exposure, Temperature and Tint act on the light before the film, and
    /// luminance and color ranges measure that light rather than the print: with a film, from
    /// process version 12 (decision 0093).
    public var layersLightSceneBeforeFilm: Bool { film != nil && processVersion >= 12 }

    public var formatVersion: Int
    public var processVersion: Int
    /// The color profile the photo is decoded with, where it offers a choice (see `CameraProfiles`).
    public var profile: CameraProfile
    /// The film stock and spektrafilm version the film stage simulates, `nil` for none (decision 0065).
    public var film: Film?
    public var basic: BasicAdjustments
    public var curve: ToneCurve
    public var selectiveColor: SelectiveColor
    public var blackAndWhite: BlackAndWhite
    public var detail: DetailAdjustments
    public var look: Look?
    public var vignette: VignetteAdjustments
    public var grain: GrainAdjustments
    public var halation: GlowAdjustments
    /// The diffusion filter on the lens, `nil` for none (decision 0073). While it has one, it
    /// replaces `bloom`, which is kept but doesn't render.
    public var diffusion: DiffusionFilter?
    public var bloom: GlowAdjustments
    public var lens: LensCorrections
    public var transform: PerspectiveTransform
    public var crop: Crop?
    public var spots: [Spot]
    public var layers: [Layer]
    /// The inspector cards switched off. Their adjustments are kept but don't render, on the
    /// canvas, in thumbnails or in export (decision 0046).
    public var switchedOff: Set<AdjustmentGroup> = []
    /// The layer whose mask the canvas tints red, by its place in `layers`. Not saved: it is set
    /// only on the recipe the canvas renders while the Masks tool shows a mask.
    public var maskOverlay: Int?

    private enum CodingKeys: String, CodingKey {
        case formatVersion, processVersion, profile, film, basic, curve, selectiveColor, blackAndWhite, detail, look, vignette, grain, halation, diffusion, bloom, lens, transform, crop, spots, layers, switchedOff
    }

    public init(
        profile: CameraProfile = .embedded,
        film: Film? = nil,
        basic: BasicAdjustments = BasicAdjustments(),
        curve: ToneCurve = ToneCurve(),
        selectiveColor: SelectiveColor = SelectiveColor(),
        blackAndWhite: BlackAndWhite = BlackAndWhite(),
        detail: DetailAdjustments = DetailAdjustments(),
        look: Look? = nil,
        vignette: VignetteAdjustments = VignetteAdjustments(),
        grain: GrainAdjustments = GrainAdjustments(),
        halation: GlowAdjustments = GlowAdjustments(),
        diffusion: DiffusionFilter? = nil,
        bloom: GlowAdjustments = GlowAdjustments(),
        lens: LensCorrections = LensCorrections(),
        transform: PerspectiveTransform = PerspectiveTransform(),
        crop: Crop? = nil,
        spots: [Spot] = [],
        layers: [Layer] = []
    ) {
        formatVersion = Self.currentFormatVersion
        processVersion = Self.currentProcessVersion
        self.profile = profile
        self.film = film
        self.basic = basic
        self.curve = curve
        self.selectiveColor = selectiveColor
        self.blackAndWhite = blackAndWhite
        self.detail = detail
        self.look = look
        self.vignette = vignette
        self.grain = grain
        self.halation = halation
        self.diffusion = diffusion
        self.bloom = bloom
        self.lens = lens
        self.transform = transform
        self.crop = crop
        self.spots = spots
        self.layers = layers
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? Self.currentFormatVersion
        processVersion = try c.decodeIfPresent(Int.self, forKey: .processVersion) ?? Self.currentProcessVersion
        // Edits saved before process version 2 always used Core Image's default profile.
        profile = try c.decodeIfPresent(CameraProfile.self, forKey: .profile) ?? (processVersion < 2 ? .apple : .embedded)
        // Edits saved before the film stage have no film. A film saved before process version 4
        // has no grain or halation of its own; from 4 on, a missing amount reads as the stock's own.
        film = try c.decodeIfPresent(Film.self, forKey: .film)
        if processVersion >= 4, var film {
            film.grain = film.grain ?? 100
            film.halation = film.halation ?? 100
            self.film = film
        }
        basic = try c.decodeIfPresent(BasicAdjustments.self, forKey: .basic) ?? BasicAdjustments()
        curve = try c.decodeIfPresent(ToneCurve.self, forKey: .curve) ?? ToneCurve()
        // Edits saved before Selective Color have none.
        selectiveColor = try c.decodeIfPresent(SelectiveColor.self, forKey: .selectiveColor) ?? SelectiveColor()
        // Edits saved before Black & White are in color.
        blackAndWhite = try c.decodeIfPresent(BlackAndWhite.self, forKey: .blackAndWhite) ?? BlackAndWhite()
        // Edits saved before the Detail card have no `detail`, which keeps the camera's sharpening
        // and noise reduction, as they always rendered.
        detail = try c.decodeIfPresent(DetailAdjustments.self, forKey: .detail) ?? DetailAdjustments()
        look = try c.decodeIfPresent(Look.self, forKey: .look)
        // Edits saved before the Vignette card have none.
        vignette = try c.decodeIfPresent(VignetteAdjustments.self, forKey: .vignette) ?? VignetteAdjustments()
        // Edits saved before Grain, Halation and Bloom have none.
        grain = try c.decodeIfPresent(GrainAdjustments.self, forKey: .grain) ?? GrainAdjustments()
        halation = try c.decodeIfPresent(GlowAdjustments.self, forKey: .halation) ?? GlowAdjustments()
        bloom = try c.decodeIfPresent(GlowAdjustments.self, forKey: .bloom) ?? GlowAdjustments()
        // Edits saved before diffusion filters have none, so they render as they did.
        diffusion = try c.decodeIfPresent(DiffusionFilter.self, forKey: .diffusion)
        // Edits saved before Lens Corrections keep the decoder's default, as they always rendered.
        lens = try c.decodeIfPresent(LensCorrections.self, forKey: .lens) ?? LensCorrections()
        // Edits saved before Transform have none.
        transform = try c.decodeIfPresent(PerspectiveTransform.self, forKey: .transform) ?? PerspectiveTransform()
        crop = try c.decodeIfPresent(Crop.self, forKey: .crop)
        // Edits saved before Spot Removal have none.
        spots = try c.decodeIfPresent([Spot].self, forKey: .spots) ?? []
        layers = try c.decodeIfPresent([Layer].self, forKey: .layers) ?? []
        // Edits saved before switches were saved have every card on. A card a newer Proof adds
        // is skipped here, and kept in the file by `Sidecar`'s merge only until this one saves.
        switchedOff = Set(try c.decodeIfPresent([String].self, forKey: .switchedOff)?.compactMap(AdjustmentGroup.init) ?? [])
        // Format 1 held temperature and tint as −100 to 100 offsets. Nothing rendered them, so
        // they are dropped and the photo keeps the camera's white balance, as it always showed.
        if formatVersion < 2 { basic.resetWhiteBalance() }
        // Format 2 had no turn, flips or ratio in `crop`, which read as none. No version of Proof
        // wrote or rendered a format 2 crop, so its rectangle and angle are kept as they are.
        formatVersion = Self.currentFormatVersion
    }

    /// Writes `film`, `diffusion`, `look` and `crop` as `null` when there are none, so saving over a sidecar that had
    /// one replaces it instead of keeping the old value (see `Sidecar`).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(formatVersion, forKey: .formatVersion)
        try c.encode(processVersion, forKey: .processVersion)
        try c.encode(profile, forKey: .profile)
        try c.encode(film, forKey: .film)
        try c.encode(basic, forKey: .basic)
        try c.encode(curve, forKey: .curve)
        try c.encode(selectiveColor, forKey: .selectiveColor)
        try c.encode(blackAndWhite, forKey: .blackAndWhite)
        try c.encode(detail, forKey: .detail)
        try c.encode(look, forKey: .look)
        try c.encode(vignette, forKey: .vignette)
        try c.encode(grain, forKey: .grain)
        try c.encode(halation, forKey: .halation)
        try c.encode(diffusion, forKey: .diffusion)
        try c.encode(bloom, forKey: .bloom)
        try c.encode(lens, forKey: .lens)
        try c.encode(transform, forKey: .transform)
        try c.encode(crop, forKey: .crop)
        try c.encode(spots, forKey: .spots)
        try c.encode(layers, forKey: .layers)
        // In the inspector's order, so the file doesn't change between saves.
        try c.encode(AdjustmentGroup.allCases.filter(switchedOff.contains).map(\.rawValue), forKey: .switchedOff)
    }

    /// Whether the edit leaves the photo as it is. The version numbers don't count; Apple's
    /// profile does, since for a photo that offers a choice it isn't where the photo starts. A
    /// switched-off card counts only where it changes the render, as Lens Corrections does.
    public var isNeutral: Bool {
        !switchedOff.contains { rendersDifferently(without: $0) } && profile == .embedded && film == nil && basic.isNeutral && curve == ToneCurve() && selectiveColor.isNeutral && blackAndWhite.isNeutral && detail.isNeutral && look == nil && vignette.isNeutral && grain.isNeutral && halation.isNeutral && diffusion == nil && bloom.isNeutral && lens.isNeutral && transform.isNeutral && (crop?.isIdentity ?? true) && spots.isEmpty && layers.isEmpty
    }

    /// The photo without its adjustments, for Show Original: the profile, lens corrections, the
    /// perspective correction and the crop, with its turns and flips, are kept, so the comparison
    /// starts from the same colors and frames the same picture. Geometry added later belongs here too.
    /// The lens and perspective switches come along, so a switched-off correction stays off.
    public var original: EditRecipe {
        var original = EditRecipe()
        original.processVersion = processVersion
        original.profile = profile
        original.lens = lens
        original.transform = transform
        original.crop = crop
        original.switchedOff = switchedOff.intersection([.lens, .transform])
        return original
    }

    /// The sidecar URL for an original photo: the full file name plus `.proof`.
    public static func sidecarURL(for original: URL) -> URL {
        let photo = SidecarLocation.photoURL(for: original)
        return photo.deletingLastPathComponent().appendingPathComponent(photo.lastPathComponent + ".proof")
    }
}

/// Lightroom-style Basic panel values. White balance is in Kelvin and tint, `nil` for the
/// camera's own (As Shot); exposure is in stops; the rest run from -100 to 100.
public struct BasicAdjustments: Codable, Equatable, Sendable {
    /// The white balance menu's choice. It labels `temperature` and `tint`; only they render.
    public var whiteBalance: WhiteBalancePreset = .asShot
    /// Kelvin, `nil` for the camera's.
    public var temperature: Double?
    /// Green (negative) to magenta (positive), `nil` for the camera's.
    public var tint: Double?
    /// Any change to it, by a slider, Reset, Auto Tone or a paste, turns Auto exposure off;
    /// only `setMetered(_:by:)` leaves it on. Decoding doesn't run the observer.
    public var exposure: Double = 0 {
        didSet { metering = nil }
    }
    /// How Auto exposure metered `exposure`, `nil` when Auto is off (decision 0068). It labels
    /// `exposure` as `whiteBalance` labels the temperature and tint; only `exposure` renders.
    public var metering: Metering?
    public var contrast: Double = 0
    public var texture: Double = 0
    public var clarity: Double = 0
    public var dehaze: Double = 0
    public var highlights: Double = 0
    public var shadows: Double = 0
    public var whites: Double = 0
    public var blacks: Double = 0
    public var vibrance: Double = 0
    public var saturation: Double = 0

    private enum CodingKeys: String, CodingKey {
        case whiteBalance, temperature, tint, exposure, metering, contrast, texture, clarity, dehaze, highlights, shadows, whites, blacks, vibrance, saturation
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys) throws -> Double { try c.decodeIfPresent(Double.self, forKey: key) ?? 0 }
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        tint = try c.decodeIfPresent(Double.self, forKey: .tint)
        // A preset this version doesn't know still renders by its values, so it reads as Custom.
        let preset = try c.decodeIfPresent(String.self, forKey: .whiteBalance)
        whiteBalance = preset.map { WhiteBalancePreset(rawValue: $0) ?? .custom } ?? (temperature == nil && tint == nil ? .asShot : .custom)
        exposure = try value(.exposure)
        // Edits saved before Auto exposure have it off. A metering this version doesn't know
        // reads as off; the exposure it set renders as it is.
        metering = try c.decodeIfPresent(String.self, forKey: .metering).flatMap(Metering.init)
        contrast = try value(.contrast)
        texture = try value(.texture)
        clarity = try value(.clarity)
        dehaze = try value(.dehaze)
        highlights = try value(.highlights)
        shadows = try value(.shadows)
        whites = try value(.whites)
        blacks = try value(.blacks)
        vibrance = try value(.vibrance)
        saturation = try value(.saturation)
    }

    /// Writes As Shot's `nil` temperature and tint, and `metering` with Auto off, as `null`, so saving over a sidecar that had
    /// values replaces them instead of keeping the old ones (see `Sidecar`).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(whiteBalance, forKey: .whiteBalance)
        try c.encode(temperature, forKey: .temperature)
        try c.encode(tint, forKey: .tint)
        try c.encode(exposure, forKey: .exposure)
        try c.encode(metering, forKey: .metering)
        try c.encode(contrast, forKey: .contrast)
        try c.encode(texture, forKey: .texture)
        try c.encode(clarity, forKey: .clarity)
        try c.encode(dehaze, forKey: .dehaze)
        try c.encode(highlights, forKey: .highlights)
        try c.encode(shadows, forKey: .shadows)
        try c.encode(whites, forKey: .whites)
        try c.encode(blacks, forKey: .blacks)
        try c.encode(vibrance, forKey: .vibrance)
        try c.encode(saturation, forKey: .saturation)
    }

    public var isNeutral: Bool { self == BasicAdjustments() }

    /// Back to the camera's white balance.
    public mutating func resetWhiteBalance() {
        whiteBalance = .asShot
        temperature = nil
        tint = nil
    }

    /// Chooses from the white balance menu. A preset sets its Kelvin with no tint. Custom isn't
    /// chosen; it is what the menu shows once a slider has moved. Auto needs the photo, so it
    /// is set with `setAuto(_:)`.
    public mutating func choose(_ preset: WhiteBalancePreset) {
        switch preset {
        case .asShot: resetWhiteBalance()
        case .auto, .custom: break
        default:
            temperature = preset.temperature
            tint = 0
            whiteBalance = preset
        }
    }

    /// Sets the white balance Auto estimated for the photo, which the menu shows as Auto.
    public mutating func setAuto(_ found: WhiteBalance) {
        temperature = min(max(found.temperature, WhiteBalance.temperatureRange.lowerBound), WhiteBalance.temperatureRange.upperBound)
        tint = min(max(found.tint, WhiteBalance.tintRange.lowerBound), WhiteBalance.tintRange.upperBound)
        whiteBalance = .auto
    }

    /// Sets the temperature from a slider or the value field, which makes the white balance Custom.
    public mutating func setTemperature(_ kelvin: Double) {
        temperature = min(max(kelvin, WhiteBalance.temperatureRange.lowerBound), WhiteBalance.temperatureRange.upperBound)
        whiteBalance = .custom
    }

    /// Sets the tint from a slider or the value field, which makes the white balance Custom.
    public mutating func setTint(_ value: Double) {
        tint = min(max(value, WhiteBalance.tintRange.lowerBound), WhiteBalance.tintRange.upperBound)
        whiteBalance = .custom
    }

    /// Puts the camera's temperature back. With the tint also the camera's, that is As Shot.
    public mutating func resetTemperature() {
        temperature = nil
        if tint == nil { whiteBalance = .asShot } else { whiteBalance = .custom }
    }

    /// Puts the camera's tint back. With the temperature also the camera's, that is As Shot.
    public mutating func resetTint() {
        tint = nil
        if temperature == nil { whiteBalance = .asShot } else { whiteBalance = .custom }
    }

    /// The white balance the photo renders with.
    public func whiteBalance(asShot: WhiteBalance) -> WhiteBalance {
        WhiteBalance(temperature: temperature ?? asShot.temperature, tint: tint ?? asShot.tint)
    }
}

/// The white balance menu, in its order. The presets are Lightroom's color temperatures.
public enum WhiteBalancePreset: String, Codable, CaseIterable, Sendable {
    case asShot, auto, daylight, cloudy, shade, tungsten, fluorescent, flash, custom

    /// The preset's Kelvin; `nil` for As Shot, Auto and Custom, which have no fixed value.
    public var temperature: Double? {
        switch self {
        case .asShot, .auto, .custom: nil
        case .daylight: 5500
        case .cloudy: 6500
        case .shade: 7500
        case .tungsten: 2850
        case .fluorescent: 3800
        case .flash: 5500
        }
    }

    /// The presets a white balance menu lists, in order. Custom isn't chosen, so it is listed only
    /// while it is what the sliders show. A JPEG or HEIC lists only As Shot, Auto and Custom, as in
    /// Lightroom: its white balance is relative to the photo as it is, so a light source's Kelvin
    /// means nothing for it.
    public static func menu(showing current: WhiteBalancePreset, isRAW: Bool = true) -> [WhiteBalancePreset] {
        allCases.filter { ($0 != .custom || current == .custom) && (isRAW || $0.temperature == nil) }
    }
}

extension EditRecipe {
    /// Sets the white balance Auto estimated, as part of Auto (#520), switching White Balance on
    /// so it renders. `nil` leaves it as it is.
    public mutating func setAutoWhiteBalance(_ found: WhiteBalance?) {
        guard let found else { return }
        basic.setAuto(found)
        switchedOff.remove(.whiteBalance)
    }
}

/// A white balance as `CIRAWFilter` takes it: the color temperature of the light in Kelvin,
/// and a tint from green (negative) to magenta (positive).
public struct WhiteBalance: Equatable, Sendable {
    public var temperature: Double
    public var tint: Double

    public static let temperatureRange = 2000.0...50000.0
    public static let tintRange = -150.0...150.0

    public init(temperature: Double, tint: Double) {
        self.temperature = temperature
        self.tint = tint
    }

    /// Where `kelvin` sits on the temperature slider, from 0 to 1. The slider is spaced evenly in
    /// mireds (a million over Kelvin), which matches how much the color appears to change, so
    /// 2000–10000 K takes most of the track and 10000–50000 K the rest.
    public static func sliderPosition(forTemperature kelvin: Double) -> Double {
        let low = 1e6 / temperatureRange.lowerBound, high = 1e6 / temperatureRange.upperBound
        let mired = 1e6 / min(max(kelvin, temperatureRange.lowerBound), temperatureRange.upperBound)
        return (low - mired) / (low - high)
    }

    /// The Kelvin at `position` (0 to 1) on the temperature slider.
    public static func temperature(atSliderPosition position: Double) -> Double {
        let low = 1e6 / temperatureRange.lowerBound, high = 1e6 / temperatureRange.upperBound
        return 1e6 / (low - min(max(position, 0), 1) * (low - high))
    }
}

/// Control points per channel, each (input, output) in 0...1, sorted by input, and each
/// channel's black, midtone and white handles, which apply before its points.
public struct ToneCurve: Codable, Equatable, Sendable {
    public static let identity: [CurvePoint] = [CurvePoint(0, 0), CurvePoint(1, 1)]

    public var rgb: [CurvePoint] = ToneCurve.identity
    public var red: [CurvePoint] = ToneCurve.identity
    public var green: [CurvePoint] = ToneCurve.identity
    public var blue: [CurvePoint] = ToneCurve.identity
    public var levels = ChannelLevels()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func points(_ key: CodingKeys) throws -> [CurvePoint] {
            try c.decodeIfPresent([CurvePoint].self, forKey: key) ?? ToneCurve.identity
        }
        rgb = try points(.rgb)
        red = try points(.red)
        green = try points(.green)
        blue = try points(.blue)
        levels = try c.decodeIfPresent(ChannelLevels.self, forKey: .levels) ?? ChannelLevels()
    }
}

/// The black, midtone and white handles of each channel.
public struct ChannelLevels: Codable, Equatable, Sendable {
    public var rgb = Levels()
    public var red = Levels()
    public var green = Levels()
    public var blue = Levels()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rgb = try c.decodeIfPresent(Levels.self, forKey: .rgb) ?? Levels()
        red = try c.decodeIfPresent(Levels.self, forKey: .red) ?? Levels()
        green = try c.decodeIfPresent(Levels.self, forKey: .green) ?? Levels()
        blue = try c.decodeIfPresent(Levels.self, forKey: .blue) ?? Levels()
    }
}

/// Input levels, as in Photoshop's Levels: tones at or below `black` become black, tones at or
/// above `white` become white, and `midtone` is where middle gray lands, as a fraction of the
/// way from `black` to `white`. Encoded as a three-element array `[black, midtone, white]`.
public struct Levels: Codable, Equatable, Sendable {
    public var black: Double
    public var midtone: Double
    public var white: Double

    public init(black: Double = 0, midtone: Double = 0.5, white: Double = 1) {
        self.black = black
        self.midtone = midtone
        self.white = white
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        black = try c.decode(Double.self)
        midtone = try c.decode(Double.self)
        white = try c.decode(Double.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(black)
        try c.encode(midtone)
        try c.encode(white)
    }
}

/// Encoded as a two-element array `[input, output]` to keep sidecars compact.
public struct CurvePoint: Codable, Equatable, Sendable {
    public var input: Double
    public var output: Double

    public init(_ input: Double, _ output: Double) {
        self.input = input
        self.output = output
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        input = try c.decode(Double.self)
        output = try c.decode(Double.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(input)
        try c.encode(output)
    }
}

public struct Look: Codable, Equatable, Sendable {
    /// File name of the LUT in the LUT library.
    public var lut: String
    /// 0 leaves the image unchanged; 1 applies the LUT fully.
    public var strength: Double

    public init(lut: String, strength: Double = 1) {
        self.lut = lut
        self.strength = strength
    }

    /// The LUT's name as the Looks card shows it: its file name without the folder or `.cube`.
    public var name: String {
        ((lut as NSString).lastPathComponent as NSString).deletingPathExtension
    }
}
