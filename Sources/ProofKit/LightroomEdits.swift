import CoreGraphics
import Foundation
import ImageIO

/// A photo's Lightroom Classic develop settings, read from the `crs:` (Camera Raw settings) tags
/// Lightroom writes into XMP, as far as Proof has controls for them. Photo › Import Lightroom
/// Edits turns them into an ordinary Proof edit (see docs/decisions/0063-lightroom-import.md).
///
/// Values map onto Proof's sliders of the same names on the same scales, but Proof renders with
/// `CIRAWFilter` rather than Adobe's engine and profiles, so the result is a close starting point,
/// not the same pixels.
public struct LightroomEdits: Equatable, Sendable {
    public var basic = BasicAdjustments()
    public var curve = ToneCurve()
    public var selectiveColor = SelectiveColor()
    public var blackAndWhite = BlackAndWhite()
    /// `.some(nil)` when Lightroom has no crop, `nil` when the XMP doesn't say.
    public var crop: Crop??
    /// Settings that are set in Lightroom but have no Proof equivalent were left out.
    public var leftOut = false

    /// Why a photo's XMP gives nothing to import.
    public enum Skipped: Error, Equatable, Sendable {
        /// No Lightroom develop settings: not edited, or Lightroom hasn't written them to the file.
        case noEdits
        /// Edited with process version 2010 or earlier, whose sliders work differently.
        case oldProcessVersion
        /// A JPEG or TIFF Lightroom exported from another photo: its edits are already applied.
        case export
    }

    /// The Camera Raw settings namespace, matched by URI since apps choose their own prefixes.
    static let crs = "http://ns.adobe.com/camera-raw-settings/1.0/"
    static let tiff = "http://ns.adobe.com/tiff/1.0/"

    /// Process version 2012, the first with today's Basic sliders, is written as 6.7.
    static let firstProcessVersion = 6.7

    // MARK: Reading files

    /// Reads the Lightroom edits of the photo at `url` with `NSFileCoordinator`: from its `.xmp`
    /// sidecar when that has develop settings, as Lightroom writes for RAW files, otherwise from
    /// the XMP inside the photo, as for JPEG, TIFF and DNG. Blocks on file I/O.
    public static func read(for url: URL) -> Result<LightroomEdits, Skipped> {
        let isRAW = FolderContents.isRAW(name: url.lastPathComponent)
        var properties: [CFString: Any] = [:]
        var embedded: CGImageMetadata?
        coordinatedRead(url) { url in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { return }
            properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
            embedded = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        var sidecar: CGImageMetadata?
        if let sidecarURL = XMPSidecar.existing(for: url) {
            coordinatedRead(sidecarURL) { url in
                sidecar = (try? Data(contentsOf: url)).flatMap { CGImageMetadataCreateFromXMPData($0 as CFData) }
            }
        }
        let candidates = [sidecar, embedded].compactMap { $0 }.map(Tags.init)
        let tags = candidates.first(where: \.hasDevelopSettings) ?? candidates.first ?? Tags()
        var result = Self.edits(from: tags, isRAW: isRAW, fileName: url.lastPathComponent, fileOrientation: orientation)
        // Lightroom Classic 15 keeps masks and AI edits in an `.acr` file beside the photo.
        if case .success(var edits) = result, hasACRSidecar(for: url) {
            edits.leftOut = true
            result = .success(edits)
        }
        return result
    }

    private static func coordinatedRead(_ url: URL, _ read: (URL) -> Void) {
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error, byAccessor: read)
    }

    private static func hasACRSidecar(for url: URL) -> Bool {
        let base = url.deletingPathExtension()
        return ["acr", "ACR"].contains { FileManager.default.fileExists(atPath: base.appendingPathExtension($0).path) }
    }

    // MARK: Mapping

    /// The edits in `metadata`, from a sidecar or a photo. `fileName` is the photo's, used to
    /// recognize a Lightroom export; `fileOrientation` is the EXIF orientation the photo was
    /// stored with, which Lightroom's crop edges are measured in.
    public static func edits(in metadata: CGImageMetadata, isRAW: Bool, fileName: String,
                             fileOrientation: Int = 1) -> Result<LightroomEdits, Skipped> {
        edits(from: Tags(metadata), isRAW: isRAW, fileName: fileName, fileOrientation: fileOrientation)
    }

    static func edits(from tags: Tags, isRAW: Bool, fileName: String, fileOrientation: Int) -> Result<LightroomEdits, Skipped> {
        guard tags.hasDevelopSettings else { return .failure(.noEdits) }
        guard let version = tags.string("ProcessVersion").flatMap(Double.init), version >= firstProcessVersion
        else { return .failure(.oldProcessVersion) }
        // An export records the photo it was made from. A JPEG edited in Lightroom names itself.
        if !isRAW, let source = tags.string("RawFileName"), source.lowercased() != fileName.lowercased() {
            return .failure(.export)
        }
        var edits = LightroomEdits()
        edits.readBasic(tags, isRAW: isRAW)
        edits.readColor(tags)
        edits.readCurve(tags)
        edits.crop = Self.crop(tags, fileOrientation: fileOrientation)
        edits.leftOut = edits.leftOut || Self.hasUnmappedSettings(tags)
        return .success(edits)
    }

    private mutating func readBasic(_ tags: Tags, isRAW: Bool) {
        func value(_ name: String, _ range: ClosedRange<Double> = -100...100) -> Double {
            min(max(tags.number(name) ?? 0, range.lowerBound), range.upperBound)
        }
        basic.exposure = value("Exposure2012", -5...5)
        basic.contrast = value("Contrast2012")
        basic.highlights = value("Highlights2012")
        basic.shadows = value("Shadows2012")
        basic.whites = value("Whites2012")
        basic.blacks = value("Blacks2012")
        basic.texture = value("Texture")
        basic.clarity = value("Clarity2012")
        basic.dehaze = value("Dehaze")
        basic.vibrance = value("Vibrance")
        basic.saturation = value("Saturation")

        // A JPEG's white balance is relative in Lightroom (`IncrementalTemperature`) and in Kelvin
        // in Proof, so it isn't carried across.
        guard isRAW else {
            if tags.number("IncrementalTemperature") ?? 0 != 0 || tags.number("IncrementalTint") ?? 0 != 0 { leftOut = true }
            return
        }
        let preset = tags.string("WhiteBalance") ?? "As Shot"
        guard preset != "As Shot", let kelvin = tags.number("Temperature") else { return }
        let found = WhiteBalance(temperature: kelvin, tint: tags.number("Tint") ?? 0)
        switch preset {
        case "Auto":
            basic.setAuto(found)
        default:
            basic.setTemperature(found.temperature)
            basic.setTint(found.tint)
            if let named = WhiteBalancePreset.allCases.first(where: { $0.temperature != nil && $0.rawValue == preset.lowercased() }) {
                basic.whiteBalance = named
            }
        }
    }

    private mutating func readColor(_ tags: Tags) {
        for range in ColorRange.allCases {
            let name = range.title
            func value(_ prefix: String) -> Double {
                min(max(tags.number(prefix + name) ?? 0, ColorRangeAdjustment.range.lowerBound), ColorRangeAdjustment.range.upperBound)
            }
            selectiveColor[range] = ColorRangeAdjustment(hue: value("HueAdjustment"), saturation: value("SaturationAdjustment"),
                                                         brightness: value("LuminanceAdjustment"))
        }
        guard tags.bool("ConvertToGrayscale") == true else { return }
        func mix(_ name: String) -> Double {
            min(max(tags.number("GrayMixer" + name) ?? 0, BlackAndWhite.range.lowerBound), BlackAndWhite.range.upperBound)
        }
        blackAndWhite = BlackAndWhite(isOn: true, red: mix("Red"), green: mix("Green"), blue: mix("Blue"))
        // Proof mixes red, green and blue; Lightroom's other five ranges have no slider.
        if ["Orange", "Yellow", "Aqua", "Purple", "Magenta"].contains(where: { tags.number("GrayMixer" + $0) ?? 0 != 0 }) {
            leftOut = true
        }
    }

    private mutating func readCurve(_ tags: Tags) {
        func points(_ name: String) -> [CurvePoint] {
            let found = tags.items(name).compactMap { item -> CurvePoint? in
                let parts = item.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard parts.count == 2 else { return nil }
                return CurvePoint(min(max(parts[0] / 255, 0), 1), min(max(parts[1] / 255, 0), 1))
            }
            .sorted { $0.input < $1.input }
            guard found.count >= 2 else { return ToneCurve.identity }
            if found.count > ToneCurve.maximumPoints { leftOut = true }
            return Array(found.prefix(ToneCurve.maximumPoints))
        }
        curve.rgb = points("ToneCurvePV2012")
        curve.red = points("ToneCurvePV2012Red")
        curve.green = points("ToneCurvePV2012Green")
        curve.blue = points("ToneCurvePV2012Blue")
    }

    /// Lightroom's crop edges are fractions of the photo as stored, before its orientation turns
    /// it, as in a DNG `DefaultUserCrop`. A turn made in Lightroom is the XMP's `tiff:Orientation`.
    static func crop(_ tags: Tags, fileOrientation: Int) -> Crop?? {
        guard let hasCrop = tags.bool("HasCrop") else { return nil }
        let shown = tags.number("Orientation", in: tiff).map(Int.init) ?? fileOrientation
        // Quarter turns from the camera's orientation; mirrored orientations aren't turns.
        let turns = [1: 0, 6: 90, 3: 180, 8: 270]
        let rotation = turns[shown].flatMap { shownTurn in turns[fileOrientation].map { (shownTurn - $0 + 360) % 360 } } ?? 0
        let orientation = turns[shown] != nil && turns[fileOrientation] != nil ? shown : fileOrientation
        var crop = Crop(rotation: rotation)
        if hasCrop,
           let top = tags.number("CropTop"), let left = tags.number("CropLeft"),
           let bottom = tags.number("CropBottom"), let right = tags.number("CropRight"),
           let rectangle = CameraSettings.crop(fromDefaultUserCrop: [top, left, bottom, right], orientation: orientation, storedSize: nil) {
            crop.x = rectangle.x
            crop.y = rectangle.y
            crop.width = rectangle.width
            crop.height = rectangle.height
        }
        if hasCrop { crop.angle = min(max(tags.number("CropAngle") ?? 0, Crop.angleRange.lowerBound), Crop.angleRange.upperBound) }
        return .some(crop.isIdentity ? nil : crop)
    }

    /// Settings Lightroom has that Proof doesn't import, by the tags that hold them and the value
    /// each has when unused. A tag listed with `nil` counts whenever it is present.
    static let unmapped: [(name: String, unused: String?)] = [
        // Masks, local adjustments, spot removal and red eye.
        ("MaskGroupBasedCorrections", nil), ("PaintBasedCorrections", nil), ("GradientBasedCorrections", nil),
        ("CircularGradientBasedCorrections", nil), ("RetouchAreas", nil), ("RetouchInfo", nil), ("RedEyeInfo", nil),
        // Color Grading and its older Split Toning.
        ("ColorGradeShadowSat", "0"), ("ColorGradeMidtoneSat", "0"), ("ColorGradeHighlightSat", "0"),
        ("ColorGradeGlobalSat", "0"), ("ColorGradeShadowLum", "0"), ("ColorGradeMidtoneLum", "0"),
        ("ColorGradeHighlightLum", "0"), ("ColorGradeGlobalLum", "0"),
        ("SplitToningShadowSaturation", "0"), ("SplitToningHighlightSaturation", "0"),
        // The parametric tone curve.
        ("ParametricShadows", "0"), ("ParametricDarks", "0"), ("ParametricLights", "0"), ("ParametricHighlights", "0"),
        // Lens profiles, Upright and AI Denoise.
        ("LensProfileEnable", "0"), ("PerspectiveUpright", "0"), ("EnhanceDenoise", nil),
        // Detail, Lens, Transform, Vignette and Grain, which a later version maps (#373).
        ("LuminanceSmoothing", "0"), ("LensManualDistortionAmount", "0"), ("VignetteAmount", "0"),
        ("PerspectiveVertical", "0"), ("PerspectiveHorizontal", "0"), ("PerspectiveRotate", "0"),
        ("PerspectiveScale", "100"), ("PerspectiveAspect", "0"), ("PerspectiveX", "0"), ("PerspectiveY", "0"),
        ("PostCropVignetteAmount", "0"), ("GrainAmount", "0"),
    ]

    /// Lightroom's base profiles, which Proof's own base rendering stands in for.
    static let baseProfiles: Set<String> = ["Adobe Standard", "Adobe Color", "Embedded"]

    static func hasUnmappedSettings(_ tags: Tags) -> Bool {
        // Profiles other than the base ones, camera matching and creative profiles alike.
        if let profile = tags.string("CameraProfile"), !baseProfiles.contains(profile) { return true }
        if tags.has("Look"), !baseProfiles.contains(tags.lookName ?? "") { return true }
        return unmapped.contains { name, unused in
            guard tags.has(name) else { return false }
            guard let unused else { return true }
            guard let value = tags.string(name) else { return true }
            return Double(value).map { $0 != Double(unused) } ?? (value != unused)
        }
    }

    // MARK: Applying

    /// The edit a photo gets from these settings, starting from `base`, the edit it opens with:
    /// Basic, Color Mixer, Black & White, Tone Curve and Crop are Lightroom's, and every other
    /// adjustment is as in `base`. Levels are reset, since Lightroom's curve has none.
    public func recipe(from base: EditRecipe) -> EditRecipe {
        var recipe = base
        recipe.basic = basic
        recipe.curve = curve
        recipe.selectiveColor = selectiveColor
        recipe.blackAndWhite = blackAndWhite
        if let crop { recipe.crop = crop }
        return recipe
    }
}

extension LightroomEdits {
    /// The tags of one XMP packet, by name, in the namespaces the import reads.
    struct Tags {
        private var tags: [String: CGImageMetadataTag] = [:]

        init() {}

        init(_ metadata: CGImageMetadata) {
            var found: [String: CGImageMetadataTag] = [:]
            CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { _, tag in
                guard let namespace = CGImageMetadataTagCopyNamespace(tag) as String?,
                      let name = CGImageMetadataTagCopyName(tag) as String?,
                      [LightroomEdits.crs, LightroomEdits.tiff].contains(namespace) else { return true }
                found[namespace + name] = tag
                return true
            }
            tags = found
        }

        /// The name of the profile in `crs:Look`, a structure Lightroom writes for every profile
        /// chosen from its Profile browser, Adobe Color included.
        var lookName: String? {
            guard let tag = tags[LightroomEdits.crs + "Look"],
                  let fields = CGImageMetadataTagCopyValue(tag) as? [String: CGImageMetadataTag] else { return nil }
            return fields.values.first { CGImageMetadataTagCopyName($0) as String? == "Name" }
                .flatMap { CGImageMetadataTagCopyValue($0) as? String }
        }

        /// Lightroom marks an edited photo `crs:HasSettings`. A camera can write `crs:` tags of its
        /// own, such as its default noise reduction, which aren't edits.
        var hasDevelopSettings: Bool {
            bool("HasSettings") == true || has("Exposure2012")
        }

        func has(_ name: String, in namespace: String = LightroomEdits.crs) -> Bool {
            tags[namespace + name] != nil
        }

        func string(_ name: String, in namespace: String = LightroomEdits.crs) -> String? {
            tags[namespace + name].flatMap { CGImageMetadataTagCopyValue($0) as? String }?
                .trimmingCharacters(in: .whitespaces)
        }

        /// A number, which Lightroom writes with a sign: `+0.35`.
        func number(_ name: String, in namespace: String = LightroomEdits.crs) -> Double? {
            string(name, in: namespace).flatMap { Double($0.hasPrefix("+") ? String($0.dropFirst()) : $0) }
        }

        /// An XMP Boolean, `True` or `False`.
        func bool(_ name: String) -> Bool? {
            switch string(name)?.lowercased() {
            case "true": true
            case "false": false
            default: nil
            }
        }

        /// The items of a list such as a tone curve's points.
        func items(_ name: String) -> [String] {
            guard let tag = tags[LightroomEdits.crs + name] else { return [] }
            if let value = CGImageMetadataTagCopyValue(tag) as? String { return [value] }
            let items = CGImageMetadataTagCopyValue(tag) as? [CGImageMetadataTag] ?? []
            return items.compactMap { CGImageMetadataTagCopyValue($0) as? String }
        }
    }
}

/// What Import Lightroom Edits did, as its closing alert says it.
public struct LightroomImportSummary: Equatable, Sendable {
    public var imported = 0
    /// Of those imported, the photos with settings that couldn't be imported.
    public var leftOut = 0
    public var noEdits = 0
    public var oldProcessVersion = 0
    public var exports = 0
    /// Photos with a Proof edit the person chose to keep.
    public var kept = 0

    public init() {}

    public mutating func count(_ skipped: LightroomEdits.Skipped) {
        switch skipped {
        case .noEdits: noEdits += 1
        case .oldProcessVersion: oldProcessVersion += 1
        case .export: exports += 1
        }
    }

    public var skipped: Int { noEdits + oldProcessVersion + exports + kept }

    /// One photo imported with everything in it needs no alert: the photo shows the result.
    public var needsAlert: Bool { imported + skipped > 1 || skipped > 0 || leftOut > 0 }

    public var title: String {
        switch imported {
        case 0: "No Lightroom Edits Imported"
        case 1: "Imported Lightroom Edits for 1 Photo"
        default: "Imported Lightroom Edits for \(imported) Photos"
        }
    }

    public var message: String {
        func photos(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n) photos" }
        func verb(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? one : many }
        var lines: [String] = []
        if leftOut > 0 {
            lines.append("Some settings in \(photos(leftOut)) couldn't be imported, such as masks, Color Grading, spot removal and profiles.")
        }
        if kept > 0 { lines.append("\(photos(kept).capitalizedFirst) kept \(verb(kept, "its", "their")) Proof edit.") }
        if exports > 0 {
            lines.append("\(photos(exports).capitalizedFirst) \(verb(exports, "was", "were")) exported from Lightroom, with the edits already applied.")
        }
        if oldProcessVersion > 0 {
            lines.append("\(photos(oldProcessVersion).capitalizedFirst) \(verb(oldProcessVersion, "was", "were")) edited with a Lightroom process version from before 2012, which Proof can't import.")
        }
        if noEdits > 0 {
            lines.append("\(photos(noEdits).capitalizedFirst) had no Lightroom edits. Lightroom saves edits to the photo’s files only when “Automatically write changes into XMP” is on in Catalog Settings, or after Metadata › Save Metadata to File.")
        }
        return lines.joined(separator: "\n\n")
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
