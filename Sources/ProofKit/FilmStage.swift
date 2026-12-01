import CoreImage
import Foundation
import os
import simd

/// A film stock the film stage can simulate, by its spektrafilm name.
public struct FilmStock: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var id: String { rawValue }

    public static let kodakPortra400 = FilmStock(rawValue: "kodak_portra_400")
    public static let kodakPortra160 = FilmStock(rawValue: "kodak_portra_160")
    public static let kodakEktar100 = FilmStock(rawValue: "kodak_ektar_100")
    public static let kodakGold200 = FilmStock(rawValue: "kodak_gold_200")
    public static let fujifilmXtra400 = FilmStock(rawValue: "fujifilm_xtra_400")

    /// The stocks the Film menu lists, in its order. Each has a table at `Film.currentVersion`.
    public static let all: [FilmStock] = [.kodakPortra160, .kodakPortra400, .kodakEktar100, .kodakGold200, .fujifilmXtra400]

    /// The menu's name for the stock, or its saved name for one this version doesn't know.
    public var name: String {
        switch self {
        case .kodakPortra400: "Kodak Portra 400"
        case .kodakPortra160: "Kodak Portra 160"
        case .kodakEktar100: "Kodak Ektar 100"
        case .kodakGold200: "Kodak Gold 200"
        case .fujifilmXtra400: "Fujifilm X-TRA 400"
        default: rawValue
        }
    }
}

/// The film an edit is printed on: the stock and the spektrafilm version its table was baked
/// with, saved in `EditRecipe.film`. A newer spektrafilm can shift a stock's colors, so an edit
/// keeps the version it was made with and renders with that version's table, which stays in the
/// app; a new choice takes `currentVersion`. A stock or version this Proof has no table for, such
/// as one a newer Proof added, decodes and is kept, but renders as no film.
public struct Film: Codable, Hashable, Sendable {
    /// The spektrafilm version scripts/bake-film-tables.sh bakes, which new choices take.
    public static let currentVersion = "0.3.4"

    public var stock: FilmStock
    public var version: String

    public init(_ stock: FilmStock, version: String = Film.currentVersion) {
        self.stock = stock
        self.version = version
    }

    /// The table's file name in `Films`, without its extension.
    var tableName: String { "\(stock.rawValue)@\(version)" }
}

/// The tables in `Films`, baked by scripts/bake-film-tables.sh (decision 0065): each stock
/// printed on Kodak Portra Endura, from ACEScct to sRGB, one file per stock and spektrafilm
/// version. A table is read once, the first time a render uses it, and kept.
enum FilmTables {
    static let fileExtension = "filmtable"
    private static let cache = OSAllocatedUnfairLock<[Film: PreparedLUT]>(initialState: [:])

    /// The film's table, or `nil` for a stock or version without one.
    static func table(for film: Film) -> PreparedLUT? {
        if let table = cache.withLock({ $0[film] }) { return table }
        guard let url = Bundle.module.url(forResource: film.tableName, withExtension: fileExtension, subdirectory: "Films"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let table = read(data) else { return nil }
        cache.withLock { $0[film] = table }
        return table
    }

    /// Reads the layout scripts/film-table.py writes: "PFT1", the size per side as a
    /// little-endian UInt32, then size³ RGB half floats, red changing fastest.
    static func read(_ data: Data) -> PreparedLUT? {
        guard data.count >= 8, data.prefix(4) == Data("PFT1".utf8) else { return nil }
        let size = data.subdata(in: 4..<8).withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        let count = size * size * size
        guard (2...PreparedLUT.maximumSize).contains(size), data.count == 8 + count * 6 else { return nil }
        var floats = [Float](repeating: 1, count: count * 4)
        data.subdata(in: 8..<data.count).withUnsafeBytes { raw in
            for i in 0..<count {
                for c in 0..<3 {
                    let bits = UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: (i * 3 + c) * 2, as: UInt16.self))
                    floats[i * 4 + c] = Float(Float16(bitPattern: bits))
                }
            }
        }
        return PreparedLUT(size: size, data: floats.withUnsafeBufferPointer { Data(buffer: $0) })
    }
}

/// The film stage, step 1 in docs/architecture.md, after exposure, white balance and halation and
/// before tone, so exposure moves the photo along the film's toe and shoulder. The linear working
/// image goes to ACES AP1 primaries in the ACEScct encoding, through the stock's table, and from
/// the table's sRGB back to linear. Unlike the LUT stage, which cuts at white, the encoding holds
/// about 15 stops above middle gray, so the shoulder is inside the table.
enum FilmStage {
    /// Applies `film`'s table. Without a film, or for one without a table, the image is
    /// returned as it came.
    static func apply(_ film: Film?, to image: CIImage) -> CIImage {
        guard let film, let table = FilmTables.table(for: film),
              let encode = encodeKernel, let decode = decodeKernel,
              let encoded = encode.apply(extent: image.extent, arguments: [image]) else { return image }
        let printed = encoded.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": table.size,
            "inputCubeData": table.data,
        ])
        return decode.apply(extent: printed.extent, arguments: [printed]) ?? image
    }

    /// Linear sRGB to AP1, adapting D65 to ACES's white with CAT02, as the spike that measured the
    /// tables did (#385). Rows, for `toAP1 * rgb`.
    static let toAP1 = simd_float3x3(rows: [
        SIMD3(0.6131178129, 0.3411819959, 0.0457873443),
        SIMD3(0.0699340823, 0.9181030375, 0.0119327755),
        SIMD3(0.0204629926, 0.1067686634, 0.8727159106),
    ])

    /// ACEScct as S-2016-001 defines it: a straight line below 2⁻⁷, log2 above.
    static func acescct(_ linear: Float) -> Float {
        linear <= 0.0078125 ? 10.5402377416545 * linear + 0.0729055341958355 : (log2(linear) + 9.72) / 17.52
    }

    static func linear(fromACEScct code: Float) -> Float {
        code <= 0.155251141552511 ? (code - 0.0729055341958355) / 10.5402377416545 : exp2(code * 17.52 - 9.72)
    }

    /// Compiled once. `nil` only on a GPU that can't compile Metal at run time, where the film
    /// is then left out rather than failing the whole render.
    private static let kernels = try? CIKernel.kernels(withMetalString: source)
    private static let encodeKernel = kernels?.first { $0.name == "proofFilmEncode" } as? CIColorKernel
    private static let decodeKernel = kernels?.first { $0.name == "proofFilmDecode" } as? CIColorKernel

    /// Mirrors `toAP1`, `acescct` and the sRGB decode; FilmStageTests checks them against each other.
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" {
    namespace coreimage {
        [[stitchable]] float4 proofFilmEncode(sample_t pixel) {
            const float3x3 toAP1 = float3x3(float3(0.6131178129, 0.0699340823, 0.0204629926),
                                            float3(0.3411819959, 0.9181030375, 0.1067686634),
                                            float3(0.0457873443, 0.0119327755, 0.8727159106));
            float3 ap1 = toAP1 * pixel.rgb;
            // Below the line segment's reach, log2 would be undefined; the cube clamps there anyway.
            float3 code = select((log2(max(ap1, 1e-10)) + 9.72) / 17.52,
                                 10.5402377416545 * ap1 + 0.0729055341958355,
                                 ap1 <= 0.0078125);
            return float4(code, pixel.a);
        }

        [[stitchable]] float4 proofFilmDecode(sample_t pixel) {
            float3 c = pixel.rgb;
            float3 lin = select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
            return float4(lin, pixel.a);
        }
    }
    }
    """
}
