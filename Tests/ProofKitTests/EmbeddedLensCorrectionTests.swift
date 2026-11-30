import CoreImage
import Foundation
import Testing
@testable import ProofKit

struct EmbeddedLensCorrectionTests {
    /// Tables from a Sony A7R II with the FE 16-35mm F4 ZA OSS at 16 mm and f/4.
    static let distortion = [38, 4, -38, -84, -142, -205, -275, -341, -408, -467, -526, -575, -620, -654, -683, -704]
    static let vignetting = [0, 64, 256, 576, 992, 1504, 2144, 2880, 3744, 4864, 6048, 7136, 8320, 9760, 11520, 13152]
    static let red = [-896, -512, -256, 0, 0, 0, 0, 256, 512, 768, 1024, 1152, 1280, 1408, 1280, 1152]
    static let blue = [1408, 1408, 1408, 1280, 1152, 896, 640, 384, 128, 0, 0, -128, -128, -128, 0, 256]

    /// A TIFF entry: tag, type and values, all 16-bit signed except the SubIFDs pointer.
    struct Entry {
        var tag: Int
        var type: Int = 8
        var values: [Int]
    }

    /// A minimal ARW-like TIFF: IFD0 points to one SubIFD holding `entries`.
    static func tiff(_ entries: [Entry], littleEndian: Bool = true) -> Data {
        var data = Data()
        func put(_ value: Int, _ size: Int) {
            for k in 0..<size {
                let shift = 8 * (littleEndian ? k : size - 1 - k)
                data.append(UInt8(truncatingIfNeeded: value >> shift))
            }
        }
        data.append(contentsOf: littleEndian ? [0x49, 0x49] : [0x4D, 0x4D])
        put(42, 2)
        put(8, 4)
        // IFD0: one entry, SubIFDs, pointing just past it.
        let subIFD = 8 + 2 + 12 + 4
        put(1, 2)
        put(0x014A, 2); put(4, 2); put(1, 4); put(subIFD, 4)
        put(0, 4)
        // The SubIFD, with values that don't fit in four bytes after it.
        var extra = subIFD + 2 + entries.count * 12 + 4
        var overflow: [Entry] = []
        put(entries.count, 2)
        for entry in entries.sorted(by: { $0.tag < $1.tag }) {
            put(entry.tag, 2); put(entry.type, 2); put(entry.values.count, 4)
            if entry.values.count * 2 <= 4 {
                for value in entry.values { put(value, 2) }
                for _ in entry.values.count..<2 { put(0, 2) }
            } else {
                put(extra, 4)
                extra += entry.values.count * 2
                overflow.append(entry)
            }
        }
        put(0, 4)
        for entry in overflow { for value in entry.values { put(value, 2) } }
        return data
    }

    static func sonyEntries(vignettingFlag: Int = 256, chromaticAberrationFlag: Int = 0, distortionFlag: Int = 0) -> [Entry] {
        [Entry(tag: 0x7031, values: [vignettingFlag]),
         Entry(tag: 0x7032, values: [16] + vignetting),
         Entry(tag: 0x7034, values: [chromaticAberrationFlag]),
         Entry(tag: 0x7035, values: [32] + red + blue),
         Entry(tag: 0x7036, values: [distortionFlag]),
         Entry(tag: 0x7037, values: [16] + distortion)]
    }

    static func read(_ data: Data) -> EmbeddedLensCorrection? {
        EmbeddedLensCorrection.read { offset, count in
            guard offset >= 0, offset < data.count else { return nil }
            return data.subdata(in: offset..<min(offset + count, data.count))
        }
    }

    @Test("Reads Sony's distortion, vignetting and red and blue chromatic aberration tables from a SubIFD")
    func readsTables() throws {
        let found = try #require(Self.read(Self.tiff(Self.sonyEntries())))
        #expect(found.distortion == Self.distortion)
        #expect(found.vignetting == Self.vignetting)
        #expect(found.red == Self.red)
        #expect(found.blue == Self.blue)
    }

    @Test("Reads big-endian files the same")
    func readsBigEndian() {
        #expect(Self.read(Self.tiff(Self.sonyEntries(), littleEndian: false))
                == Self.read(Self.tiff(Self.sonyEntries())))
    }

    @Test("A correction the camera already applied is left out, so it is never applied twice")
    func skipsAppliedCorrections() throws {
        let found = try #require(Self.read(Self.tiff(Self.sonyEntries(vignettingFlag: 257, distortionFlag: 1))))
        #expect(found.vignetting == nil && found.distortion == nil)
        #expect(found.red == Self.red && found.blue == Self.blue)
        // Every part applied, or no parameters for the lens: nothing to do.
        #expect(Self.read(Self.tiff(Self.sonyEntries(vignettingFlag: 511, chromaticAberrationFlag: 255, distortionFlag: 255))) == nil)
    }

    @Test("A table without its flag, with a wrong count, or a file that isn't a TIFF gives nothing")
    func rejectsMalformed() {
        let noFlags = Self.sonyEntries().filter { ![0x7031, 0x7034, 0x7036].contains($0.tag) }
        #expect(Self.read(Self.tiff(noFlags)) == nil)
        let wrongCount = [Entry(tag: 0x7036, values: [0]), Entry(tag: 0x7037, values: [17] + Self.distortion)]
        #expect(Self.read(Self.tiff(wrongCount)) == nil)
        let oddChromaticAberration = [Entry(tag: 0x7034, values: [0]), Entry(tag: 0x7035, values: [3, 1, 2, 3])]
        #expect(Self.read(Self.tiff(oddChromaticAberration)) == nil)
        #expect(Self.read(Data("not a tiff".utf8)) == nil)
        #expect(Self.read(Data()) == nil)
    }

    @Test("Only ARW files are read; a missing file gives nothing")
    func readsOnlyARW() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let arw = folder.appendingPathComponent("photo.ARW"), dng = folder.appendingPathComponent("photo.dng")
        try Self.tiff(Self.sonyEntries()).write(to: arw)
        try Self.tiff(Self.sonyEntries()).write(to: dng)
        #expect(EmbeddedLensCorrection.of(arw)?.distortion == Self.distortion)
        #expect(EmbeddedLensCorrection.of(dng) == nil)
        #expect(EmbeddedLensCorrection.of(folder.appendingPathComponent("missing.arw")) == nil)
    }

    @Test("Units: distortion in 1/16384 of the radius, vignetting in 1/8192 of a stop, chromatic aberration in 1/2^22")
    func units() throws {
        let correction = EmbeddedLensCorrection(distortion: Self.distortion, vignetting: Self.vignetting,
                                                red: Self.red, blue: Self.blue)
        let distortion = try #require(correction.distortionScales)
        #expect(abs(distortion[15] - (1 - 704.0 / 16384)) < 1e-12)
        #expect(abs(try #require(correction.vignettingStops)[15] - 13152.0 / 8192) < 1e-12)
        #expect(abs(try #require(correction.redScales)[13] - (1 + 1408.0 / 4_194_304)) < 1e-12)
        #expect(abs(try #require(correction.blueScales)[0] - (1 + 1408.0 / 4_194_304)) < 1e-12)
    }

    @Test("Knots are evenly spaced from the center to the corners, read between them in a straight line")
    func knots() {
        let knots = [0.0, 1, 4, 9]
        #expect(EmbeddedLensCorrection.value(of: knots, at: 0) == 0)
        #expect(EmbeddedLensCorrection.value(of: knots, at: 1) == 9)
        #expect(abs(EmbeddedLensCorrection.value(of: knots, at: 0.5) - 2.5) < 1e-12)
        #expect(EmbeddedLensCorrection.value(of: knots, at: 1.4) == 9)
        #expect(EmbeddedLensCorrection.value(of: knots, at: -1) == 0)
        #expect(Knots(knots).values.count == 16)
        #expect(Knots(knots).values.last == 9)
    }

    @Test("Corrected for barrel distortion, the photo fills its frame without empty edges")
    func fillsFrame() {
        let scales = Self.distortion.map { 1 + Double($0) / 16384 }
        let size = CGSize(width: 6000, height: 4000)
        let fill = LensDistortion.fillScale(knots: scales, size: size)
        // The middles of the long sides read from 0.974 of the way out, the corners from 0.957;
        // the fill scale enlarges as little as keeps both inside the photo.
        #expect(fill > 1.02 && fill < 1.03)
        let diagonal = (size.width * size.width + size.height * size.height).squareRoot()
        for radius in stride(from: size.height / diagonal, through: 1, by: 0.01) {
            #expect(fill * EmbeddedLensCorrection.value(of: scales, at: radius) <= 1 + 1e-9)
        }
    }

    @Test("Vignetting brightens the corners by the table's stops and leaves the center")
    func vignettingRender() throws {
        let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
        let image = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1, colorSpace: linear)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 300, height: 200))
        let corrected = EmbeddedLensCorrection(vignetting: Self.vignetting).apply(to: image)
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])
        var pixels = [Float](repeating: 0, count: 300 * 200 * 4)
        context.render(corrected, toBitmap: &pixels, rowBytes: 300 * 16, bounds: corrected.extent, format: .RGBAf,
                       colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
        let center = pixels[(100 * 300 + 150) * 4], corner = pixels[0]
        #expect(abs(center - 0.1) < 0.001)
        // The corner pixel's center is half a pixel in from the corner.
        #expect(abs(log2(corner / 0.1) - 13152.0 / 8192) < 0.03)
    }
}
