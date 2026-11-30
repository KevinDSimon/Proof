import CoreImage
import Foundation

/// The lens corrections a camera writes into its RAW file, for lenses Apple's decoder has no
/// profile for. Sony writes three tables into every ARW, matched to the focal length of the
/// shot: distortion, vignetting and lateral chromatic aberration, each sampled at radii evenly
/// spaced from the center of the photo to its corners. See
/// docs/decisions/0063-camera-lens-corrections.md.
///
/// Sony doesn't document the tables. The units below were worked out by rendering photos from
/// an A7R II with the FE 16-35mm F4 ZA OSS and checking straight lines, corner brightness and
/// the chromatic aberration Proof measures itself; changing them changes how saved edits
/// render, so it needs a `processVersion` bump.
public struct EmbeddedLensCorrection: Equatable, Sendable {
    /// Distortion knots in 1/16384: the pixel at a knot's radius is read from that radius
    /// × (1 + value / 16384). Negative values correct barrel distortion.
    public var distortion: [Int]?
    /// Vignetting knots in 1/8192 of a stop: how much the lens darkened that radius.
    public var vignetting: [Int]?
    /// Chromatic aberration knots in 1/4194304 (2^22), red and then blue: the channel at a
    /// knot's radius is read from that radius × (1 + value / 4194304).
    public var red: [Int]?
    public var blue: [Int]?

    public init(distortion: [Int]? = nil, vignetting: [Int]? = nil, red: [Int]? = nil, blue: [Int]? = nil) {
        self.distortion = distortion
        self.vignetting = vignetting
        self.red = red
        self.blue = blue
    }

    public var isEmpty: Bool { distortion == nil && vignetting == nil && red == nil && blue == nil }

    static let distortionUnit = 16384.0
    static let vignettingUnit = 8192.0
    static let chromaticAberrationUnit = 4_194_304.0

    /// The radius scale each distortion knot reads from, or `nil` when there are none.
    var distortionScales: [Double]? { distortion?.map { 1 + Double($0) / Self.distortionUnit } }
    /// The stops each vignetting knot brightens by, or `nil` when there are none.
    var vignettingStops: [Double]? { vignetting?.map { Double($0) / Self.vignettingUnit } }
    var redScales: [Double]? { red?.map { 1 + Double($0) / Self.chromaticAberrationUnit } }
    var blueScales: [Double]? { blue?.map { 1 + Double($0) / Self.chromaticAberrationUnit } }

    /// `knots`, evenly spaced from the center (0) to the corners (1), read at `radius` by
    /// linear interpolation, and held at the last knot past the corners.
    static func value(of knots: [Double], at radius: Double) -> Double {
        guard let first = knots.first else { return 0 }
        guard knots.count > 1 else { return first }
        let position = min(max(radius, 0), 1) * Double(knots.count - 1)
        let i = min(Int(position), knots.count - 2)
        let t = position - Double(i)
        return knots[i] + (knots[i + 1] - knots[i]) * t
    }

    // MARK: Reading

    /// The corrections in the RAW file at `url`, or `nil` when it carries none, as with every
    /// file but a Sony ARW. Reads only the file's directories, a few kilobytes. Blocks on file I/O.
    public static func of(_ url: URL) -> EmbeddedLensCorrection? {
        guard url.pathExtension.lowercased() == "arw", let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return read { offset, count -> Data? in
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return nil }
            return try? handle.read(upToCount: count)
        }
    }

    /// The corrections in a TIFF-based RAW file read through `bytes(offset, count)`. A part the
    /// camera already applied, or whose table is missing or malformed, is left out, so it is
    /// never corrected twice.
    static func read(_ bytes: @escaping (Int, Int) -> Data?) -> EmbeddedLensCorrection? {
        guard let tiff = TIFFReader(bytes) else { return nil }
        var found = EmbeddedLensCorrection()
        for subIFD in tiff.subIFDs() {
            let entries = tiff.entries(at: subIFD)
            func flag(_ tag: Int) -> Int? { entries[tag].flatMap { tiff.values(of: $0) }?.first }
            // A count, then the knots: 16 for distortion and vignetting, 16 red and 16 blue.
            func knots(_ tag: Int, sets: Int) -> [Int]? {
                guard let values = entries[tag].flatMap({ tiff.values(of: $0) }), let count = values.first,
                      count >= 2 * sets, count % sets == 0, values.count == count + 1 else { return nil }
                return Array(values.dropFirst())
            }
            // Applied only where the camera says it left the correction off (exiftool's names:
            // 256 Off, 257 Auto for vignetting; 0 Off, 1 Auto for the others).
            if flag(0x7031) == 256, let values = knots(0x7032, sets: 1) { found.vignetting = values }
            if flag(0x7034) == 0, let values = knots(0x7035, sets: 2) {
                found.red = Array(values.prefix(values.count / 2))
                found.blue = Array(values.suffix(values.count / 2))
            }
            if flag(0x7036) == 0, let values = knots(0x7037, sets: 1) { found.distortion = values }
            if !found.isEmpty { return found }
        }
        return nil
    }
}

/// Just enough TIFF to find a RAW file's SubIFDs and read their short integer tags.
private struct TIFFReader {
    struct Entry {
        var type: Int
        var count: Int
        /// The value field's offset in the file: the value itself when it fits in four bytes.
        var valueOffset: Int
    }

    let bytes: (Int, Int) -> Data?
    let littleEndian: Bool
    let firstIFD: Int

    init?(_ bytes: @escaping (Int, Int) -> Data?) {
        self.bytes = bytes
        guard let header = bytes(0, 8), header.count == 8 else { return nil }
        let order = [UInt8](header.prefix(2))
        if order == [0x49, 0x49] { littleEndian = true } else if order == [0x4D, 0x4D] { littleEndian = false } else { return nil }
        let start = header.startIndex
        let magic = Self.integer(header, at: start + 2, size: 2, littleEndian: littleEndian)
        guard magic == 42 else { return nil }
        firstIFD = Self.integer(header, at: start + 4, size: 4, littleEndian: littleEndian)
    }

    private static func integer(_ data: Data, at index: Int, size: Int, littleEndian: Bool) -> Int {
        var value = 0
        for k in 0..<size {
            let byte = Int(data[index + (littleEndian ? size - 1 - k : k)])
            value = value << 8 | byte
        }
        return value
    }

    private func integer(_ data: Data, at index: Int, size: Int) -> Int {
        Self.integer(data, at: data.startIndex + index, size: size, littleEndian: littleEndian)
    }

    /// The entries of the directory at `offset`, by tag. Empty when it can't be read.
    func entries(at offset: Int) -> [Int: Entry] {
        guard offset > 0, let countData = bytes(offset, 2), countData.count == 2 else { return [:] }
        let count = integer(countData, at: 0, size: 2)
        guard count > 0, count < 1000, let table = bytes(offset + 2, count * 12), table.count == count * 12 else { return [:] }
        var entries: [Int: Entry] = [:]
        for i in 0..<count {
            let base = i * 12
            entries[integer(table, at: base, size: 2)] = Entry(
                type: integer(table, at: base + 2, size: 2), count: integer(table, at: base + 4, size: 4),
                valueOffset: offset + 2 + base + 8)
        }
        return entries
    }

    /// The offsets of IFD0's SubIFDs.
    func subIFDs() -> [Int] {
        guard let entry = entries(at: firstIFD)[0x014A], [4, 13].contains(entry.type) else { return [] }
        return values(of: entry, unsigned: true) ?? []
    }

    /// An entry's values as integers, for the 16- and 32-bit integer types; `nil` for others.
    func values(of entry: Entry, unsigned: Bool = false) -> [Int]? {
        let size: Int, signed: Bool
        switch entry.type {
        case 3: (size, signed) = (2, false)
        case 8: (size, signed) = (2, true)
        case 4, 13: (size, signed) = (4, false)
        case 9: (size, signed) = (4, true)
        default: return nil
        }
        guard entry.count > 0, entry.count < 4096 else { return nil }
        let length = entry.count * size
        var start = entry.valueOffset
        if length > 4 {
            guard let pointer = bytes(entry.valueOffset, 4), pointer.count == 4 else { return nil }
            start = integer(pointer, at: 0, size: 4)
        }
        guard let data = bytes(start, length), data.count == length else { return nil }
        return (0..<entry.count).map { i in
            let raw = integer(data, at: i * size, size: size)
            guard signed && !unsigned else { return raw }
            let limit = 1 << (size * 8 - 1)
            return raw >= limit ? raw - 2 * limit : raw
        }
    }
}

/// A table of knots, evenly spaced from the center to the corners, as a Metal kernel takes it:
/// resampled to 16, Sony's count, and passed as four `float4`s that `proofKnot` reads.
struct Knots {
    static let count = 16
    let values: [Double]

    init(_ knots: [Double]) {
        values = knots.count == Self.count ? knots : (0..<Self.count).map {
            EmbeddedLensCorrection.value(of: knots, at: Double($0) / Double(Self.count - 1))
        }
    }

    var vectors: [CIVector] {
        stride(from: 0, to: Self.count, by: 4).map { i in
            CIVector(x: values[i], y: values[i + 1], z: values[i + 2], w: values[i + 3])
        }
    }

    /// Reads the knots at radius `r` the way `EmbeddedLensCorrection.value(of:at:)` does.
    static let metalFunction = """
    inline float proofKnot(float r, float4 k0, float4 k1, float4 k2, float4 k3) {
            float k[16] = { k0.x, k0.y, k0.z, k0.w, k1.x, k1.y, k1.z, k1.w,
                            k2.x, k2.y, k2.z, k2.w, k3.x, k3.y, k3.z, k3.w };
            float p = clamp(r, 0.0, 1.0) * 15.0;
            int i = min(int(p), 14);
            return mix(k[i], k[i + 1], p - float(i));
        }
    """
}

extension EmbeddedLensCorrection {
    /// Corrects `image`, the whole uncropped photo in linear light as decoded, in the order a
    /// profile's corrections come: chromatic aberration, then vignetting about the center where
    /// the sensor recorded it, then distortion.
    func apply(to image: CIImage) -> CIImage {
        let aligned = ChromaticAberration.apply(red: redScales, blue: blueScales, to: image)
        return LensDistortion.apply(knots: distortionScales, to: LensVignetting.apply(knots: vignettingStops, to: aligned))
    }
}
