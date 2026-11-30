import CoreImage
import Foundation
import ImageIO

/// Lens corrections: the profile, the distortion and vignetting correction that `CIRAWFilter`
/// reads from the RAW file where the camera or Apple provides one, or else the corrections the
/// camera wrote into the file (`EmbeddedLensCorrection`), chromatic aberration, which Proof
/// measures itself, and manual distortion and vignetting for lenses without a profile.
public struct LensCorrections: Codable, Equatable, Sendable {
    /// Whether the profile applies, Apple's or the camera's. `nil` keeps the photo's default (see
    /// `CameraLens.profileIsOn(byDefaultAt:)`), which is how every edit rendered before this
    /// setting existed.
    public var profile: Bool?
    /// Measured when Remove Chromatic Aberration is turned on; `nil` while it is off. The values
    /// are kept, not measured again, so the photo renders the same in a later version.
    public var chromaticAberration: ChromaticAberration?
    /// Manual distortion, -100 to 100: positive straightens lines that bow outward (barrel),
    /// negative lines that bow inward (pincushion). `nil` at 0. See `LensDistortion`.
    public var distortion: Double?
    /// Manual lens vignetting; `nil` while Amount is 0. See `LensVignetting`.
    public var vignetting: LensVignetting?

    public static let distortionRange = -100.0...100.0

    public init(profile: Bool? = nil, chromaticAberration: ChromaticAberration? = nil,
                distortion: Double? = nil, vignetting: LensVignetting? = nil) {
        self.profile = profile
        self.chromaticAberration = chromaticAberration
        self.distortion = distortion
        self.vignetting = vignetting
    }

    private enum CodingKeys: String, CodingKey { case profile, chromaticAberration, distortion, vignetting }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profile = try c.decodeIfPresent(Bool.self, forKey: .profile)
        chromaticAberration = try c.decodeIfPresent(ChromaticAberration.self, forKey: .chromaticAberration)
        distortion = try c.decodeIfPresent(Double.self, forKey: .distortion)
        vignetting = try c.decodeIfPresent(LensVignetting.self, forKey: .vignetting)
    }

    /// Writes the decoder's default and settings that are off as `null`, so saving over a sidecar
    /// that had a value replaces it instead of keeping the old one (see `Sidecar`).
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(profile, forKey: .profile)
        try c.encode(chromaticAberration, forKey: .chromaticAberration)
        try c.encode(distortion, forKey: .distortion)
        try c.encode(vignetting, forKey: .vignetting)
    }

    public var isNeutral: Bool {
        profile == nil && chromaticAberration == nil && (distortion ?? 0) == 0 && (vignetting?.amount ?? 0) == 0
    }

    /// Whether the profile applies to a photo taken with `lens`, in an edit saved at
    /// `processVersion`. Never for a photo without one.
    public func appliesProfile(for lens: CameraLens, processVersion: Int) -> Bool {
        lens.hasAnyProfile && (profile ?? lens.profileIsOn(byDefaultAt: processVersion))
    }
}

/// The lens a photo was taken with, and whether its RAW file carries a correction profile that
/// `CIRAWFilter` can apply, or else corrections the camera wrote that Proof applies itself.
public struct CameraLens: Equatable, Sendable {
    /// The lens's name as the camera recorded it, `nil` when it recorded none, as with an
    /// uncoded or adapted lens.
    public var name: String?
    /// Whether `CIRAWFilter` has a profile for the photo (Apple's).
    public var hasProfile: Bool
    /// The decoder's default for Apple's profile, which an edit without its own setting keeps.
    public var profileIsOnByDefault: Bool
    /// The corrections the camera wrote into the file, used only where Apple has no profile, so
    /// the two are never applied together. `nil` for a photo without them or with Apple's.
    public var embedded: EmbeddedLensCorrection? {
        get { hasProfile ? nil : storedEmbedded }
        set { storedEmbedded = newValue }
    }
    private var storedEmbedded: EmbeddedLensCorrection?

    /// The first process version that applies `embedded` to an edit without its own setting.
    /// Edits saved before it rendered without them, and still do.
    public static let embeddedProcessVersion = 3

    public init(name: String? = nil, hasProfile: Bool = false, profileIsOnByDefault: Bool = false,
                embedded: EmbeddedLensCorrection? = nil) {
        self.name = name
        self.hasProfile = hasProfile
        self.profileIsOnByDefault = profileIsOnByDefault
        storedEmbedded = embedded
    }

    /// Whether the photo has a profile to apply, Apple's or the camera's.
    public var hasAnyProfile: Bool { hasProfile || embedded != nil }

    /// Whether the profile applies to an edit saved at `processVersion` without its own setting:
    /// Apple's as the decoder defaults, the camera's from process version 3.
    public func profileIsOn(byDefaultAt processVersion: Int) -> Bool {
        hasProfile ? profileIsOnByDefault : embedded != nil && processVersion >= Self.embeddedProcessVersion
    }

    /// What `filter` offers before anything changes it. The name isn't read.
    init(of filter: CIRAWFilter) {
        name = nil
        hasProfile = filter.isLensCorrectionSupported
        profileIsOnByDefault = filter.isLensCorrectionSupported && filter.isLensCorrectionEnabled
    }

    /// What `filter`, decoding the file at `url`, offers before anything changes it, with the
    /// corrections the camera wrote into the file. Blocks on file I/O.
    init(of filter: CIRAWFilter, embeddedIn url: URL) {
        self.init(of: filter)
        embedded = EmbeddedLensCorrection.of(url)
    }

    /// The lens of the photo at `url`, or `nil` if it isn't a RAW photo. Blocks on file I/O.
    public static func of(_ url: URL) -> CameraLens? {
        guard let filter = CIRAWFilter(imageURL: url), filter.nativeSize != .zero else { return nil }
        var lens = CameraLens(of: filter)
        if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            lens.name = name(in: properties)
        }
        lens.embedded = EmbeddedLensCorrection.of(url)
        return lens
    }

    /// The EXIF lens model, or the older auxiliary one some cameras write instead.
    static func name(in properties: [CFString: Any]) -> String? {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any]
        for value in [exif?[kCGImagePropertyExifLensModel], aux?[kCGImagePropertyExifAuxLensModel]] {
            if let name = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
        }
        return nil
    }
}
