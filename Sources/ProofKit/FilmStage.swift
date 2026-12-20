import CoreImage
import Foundation
import os
import simd

/// A film stock the film stage can simulate, by its spektrafilm name. Each prints on the paper
/// its profile was tuned against (#393): Kodak Portra Endura for the Kodak still stocks and
/// CineStill 800T, Fujifilm Crystal Archive Type II for the Fujifilm stocks, Kodak 2383 print
/// film for Kodak Vision3, and Ilford Multigrade RC Deluxe grade 2 for the black-and-white
/// stocks (#391). Slide films have no paper: the film itself is scanned (#394).
public struct FilmStock: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public var id: String { rawValue }

    public static let kodakPortra400 = FilmStock(rawValue: "kodak_portra_400")
    public static let kodakPortra160 = FilmStock(rawValue: "kodak_portra_160")
    public static let kodakEktar100 = FilmStock(rawValue: "kodak_ektar_100")
    public static let kodakGold200 = FilmStock(rawValue: "kodak_gold_200")
    public static let fujifilmXtra400 = FilmStock(rawValue: "fujifilm_xtra_400")
    public static let kodakPortra800 = FilmStock(rawValue: "kodak_portra_800")
    public static let kodakUltramax400 = FilmStock(rawValue: "kodak_ultramax_400")
    public static let fujifilmPro400H = FilmStock(rawValue: "fujifilm_pro_400h")
    public static let fujifilmC200 = FilmStock(rawValue: "fujifilm_c200")
    public static let kodakVision3_50D = FilmStock(rawValue: "kodak_vision3_50d")
    public static let kodakVision3_250D = FilmStock(rawValue: "kodak_vision3_250d")
    public static let kodakVision3_500T = FilmStock(rawValue: "kodak_vision3_500t")
    /// From Negs' profile, adapted from Fotufilm (CC BY-SA 4.0); spektrafilm has no CineStill.
    public static let cinestill800T = FilmStock(rawValue: "cinestill_800t")
    /// The black-and-white stocks, from Negs' profiles (#391): HP5 Plus, Delta 3200, Acros 100 II,
    /// FP4 Plus (#574) and T-MAX 100 (#596) adapted from Fotufilm, and Tri-X 400 made for Negs from
    /// Kodak's data sheet. T-MAX 400 and P3200 (#596) are made by Proof from Kodak's data sheets.
    public static let ilfordHP5Plus = FilmStock(rawValue: "ilford_hp5_plus")
    public static let ilfordDelta3200 = FilmStock(rawValue: "ilford_delta_3200")
    public static let fujifilmAcros100II = FilmStock(rawValue: "fujifilm_acros_100_ii")
    public static let kodakTriX400 = FilmStock(rawValue: "kodak_trix400_d76_8min")
    public static let ilfordFP4Plus = FilmStock(rawValue: "ilford_fp4_plus")
    public static let kodakTMax100 = FilmStock(rawValue: "kodak_tmax_100")
    public static let kodakTMax400 = FilmStock(rawValue: "kodak_tmax_400")
    public static let kodakTMaxP3200 = FilmStock(rawValue: "kodak_tmax_p3200")
    /// The slide films (#394). Velvia 50 is from Negs' profile, adapted from Fotufilm (CC BY-SA
    /// 4.0); spektrafilm has Velvia 100 but not 50.
    public static let fujifilmVelvia50 = FilmStock(rawValue: "fujifilm_velvia_50")
    public static let fujifilmProvia100F = FilmStock(rawValue: "fujifilm_provia_100f")
    public static let kodakEktachrome100 = FilmStock(rawValue: "kodak_ektachrome_100")
    public static let kodakKodachrome64 = FilmStock(rawValue: "kodak_kodachrome_64")

    /// The stocks the pickers list, in their order. Each has a table at its `currentVersion`.
    public static let all: [FilmStock] = [
        .kodakPortra160, .kodakPortra400, .kodakPortra800, .kodakEktar100, .kodakGold200, .kodakUltramax400,
        .fujifilmC200, .fujifilmXtra400, .fujifilmPro400H,
        .kodakVision3_50D, .kodakVision3_250D, .kodakVision3_500T, .cinestill800T,
        .fujifilmVelvia50, .fujifilmProvia100F, .kodakEktachrome100, .kodakKodachrome64,
        .kodakTriX400, .ilfordHP5Plus, .ilfordDelta3200, .fujifilmAcros100II, .ilfordFP4Plus,
        .kodakTMax100, .kodakTMax400, .kodakTMaxP3200,
    ]

    /// The version a new choice of the stock takes. X-TRA 400 was printed on Kodak Portra Endura at
    /// 0.3.4, and edits saved with it keep those tables; on its own paper it is the second bake of
    /// the same spektrafilm version (#393). spektrafilm 0.3.4 can't simulate black-and-white film,
    /// so those stocks are baked with the later commit the stocks' grain comes from (#391). Every
    /// other stock was baked at 0.3.4, on its own paper or, for a slide film, scanned (#394).
    public var currentVersion: String {
        switch self {
        case .fujifilmXtra400: "\(Film.currentVersion)-2"
        case _ where group == .blackAndWhite: Film.blackAndWhiteVersion
        default: Film.currentVersion
        }
    }

    /// The kinds of stock the Mac and iPad film picker shows one at a time (#402).
    public enum Group: String, CaseIterable, Sendable {
        case color, cine, slide, blackAndWhite

        public var title: String {
            switch self {
            case .color: "Color"
            case .cine: "Cine"
            case .slide: "Slide"
            case .blackAndWhite: "Black & White"
            }
        }

        /// The group's stocks, in the order of `FilmStock.all`.
        public var stocks: [FilmStock] { FilmStock.all.filter { $0.group == self } }

        /// The groups that have stocks, in order. The picker leaves out the others.
        public static var shown: [Group] { allCases.filter { !$0.stocks.isEmpty } }
    }

    /// The stock's group. CineStill 800T is Vision3 500T sold for still cameras, so it is a cine
    /// stock with Vision3.
    public var group: Group {
        switch self {
        case .kodakVision3_50D, .kodakVision3_250D, .kodakVision3_500T, .cinestill800T: .cine
        case .fujifilmVelvia50, .fujifilmProvia100F, .kodakEktachrome100, .kodakKodachrome64: .slide
        case .ilfordHP5Plus, .ilfordDelta3200, .fujifilmAcros100II, .kodakTriX400, .ilfordFP4Plus,
             .kodakTMax100, .kodakTMax400, .kodakTMaxP3200: .blackAndWhite
        default: .color
        }
    }

    /// The menu's name for the stock, or its saved name for one this version doesn't know.
    public var name: String {
        switch self {
        case .kodakPortra400: "Kodak Portra 400"
        case .kodakPortra160: "Kodak Portra 160"
        case .kodakEktar100: "Kodak Ektar 100"
        case .kodakGold200: "Kodak Gold 200"
        case .fujifilmXtra400: "Fujifilm X-TRA 400"
        case .kodakPortra800: "Kodak Portra 800"
        case .kodakUltramax400: "Kodak Ultramax 400"
        case .fujifilmPro400H: "Fujifilm Pro 400H"
        case .fujifilmC200: "Fujifilm C200"
        case .kodakVision3_50D: "Kodak Vision3 50D"
        case .kodakVision3_250D: "Kodak Vision3 250D"
        case .kodakVision3_500T: "Kodak Vision3 500T"
        case .cinestill800T: "CineStill 800T"
        case .ilfordHP5Plus: "Ilford HP5 Plus"
        case .ilfordDelta3200: "Ilford Delta 3200"
        case .fujifilmAcros100II: "Fujifilm Acros 100 II"
        case .kodakTriX400: "Kodak Tri-X 400"
        case .ilfordFP4Plus: "Ilford FP4 Plus"
        case .kodakTMax100: "Kodak T-MAX 100"
        case .kodakTMax400: "Kodak T-MAX 400"
        case .kodakTMaxP3200: "Kodak T-MAX P3200"
        case .fujifilmVelvia50: "Fujifilm Velvia 50"
        case .fujifilmProvia100F: "Fujifilm Provia 100F"
        case .kodakEktachrome100: "Kodak Ektachrome 100"
        case .kodakKodachrome64: "Kodak Kodachrome 64"
        default: rawValue
        }
    }
}

/// The film an edit is printed on: the stock and the spektrafilm version its table was baked
/// with, saved in `EditRecipe.film`. A newer spektrafilm can shift a stock's colors, so an edit
/// keeps the version it was made with and renders with that version's table, which stays in the
/// app; a new choice takes the stock's `currentVersion`. A stock or version this Proof has no table for, such
/// as one a newer Proof added, decodes and is kept, but renders as no film.
public struct Film: Codable, Hashable, Sendable {
    /// The spektrafilm version scripts/bake-film-tables.sh bakes, which new choices take, with a
    /// revision after a hyphen for a stock baked again at the same version (`FilmStock.currentVersion`).
    public static let currentVersion = "0.3.4"
    /// The spektrafilm commit the black-and-white stocks are baked with, which new choices of them
    /// take (#391): the commit their grain, and every color stock's, comes from.
    public static let blackAndWhiteVersion = "28bf883"
    /// The film's own grain and halation, as a share of the stock's, in percent (decision 0066).
    public static let amountRange = 0.0...200.0
    /// How much of the film's texture shows, in percent (#488).
    public static let characterRange = 0.0...100.0
    /// How much of the stock's scatter the film forms, in percent (#564). The scatter blends
    /// toward the stock's spread, so past 100 there is nothing more of it to blend.
    public static let softnessRange = 0.0...100.0

    public var stock: FilmStock
    public var version: String
    /// How much of the stock's own grain the film forms, in percent. `nil` in edits saved before
    /// process version 4, whose film had none; the Effects card's Grain applies to those instead.
    public var grain: Double?
    /// How much of the stock's own halation and scatter the film forms, in percent. `nil` in
    /// edits saved before process version 4, as `grain` is.
    public var halation: Double?
    /// How much of the stock's own emulsion scatter the film forms, in percent (#564): the
    /// softness of the whole frame, apart from the halo. `nil` in edits saved before it, whose
    /// scatter follows `halation` up to 100%, as it did; a new film choice sets 100.
    public var softness: Double?
    /// How much of its grain, halation and scatter the film forms, as a share of `grain`,
    /// `halation` and `softness`, in percent (#488). The film's color and tone don't change with
    /// it. `nil` for 100, in edits saved before it and once reset, so those render and save as they did.
    public var character: Double?
    /// The color filter on the lens, for a black-and-white stock (decision 0074). `nil` for none, and
    /// in edits saved before filters, which render as they did. Kept but not rendered on a stock
    /// without the filter's table, such as a color stock.
    public var filter: FilmFilter?
    /// The color, cine or slide stock that Black & White switched from, for a black-and-white stock
    /// (decision 0079), so Color returns to it. `nil` for none, and in edits saved before it: Color
    /// then removes the film. Never rendered.
    public var colorStock: FilmStock?
    /// Whether the developed negative is scanned rather than printed on the stock's paper (#575,
    /// decision 0094). `nil` prints, as every film saved before it did, so those render as they
    /// did. A new choice scans where this Proof has the stock's scan table (`scanningWhereItCan`).
    /// A scanned film without one prints.
    public var scanned: Bool?

    /// `version` `nil` takes the stock's current version.
    public init(_ stock: FilmStock, version: String? = nil, grain: Double? = 100, halation: Double? = 100,
                softness: Double? = 100, filter: FilmFilter? = nil) {
        self.stock = stock
        self.version = version ?? stock.currentVersion
        self.grain = grain
        self.halation = halation
        self.softness = softness
        self.filter = filter
    }

    /// The softness the film shows before Character: `softness`, or for an edit saved without
    /// it, `halation` up to 100, which its scatter followed. A new stock chosen in this one's
    /// place takes it, so the frame stays as soft. A film saved before its own halation takes
    /// 100, as its halation does on a new choice.
    public var effectiveSoftness: Double {
        softness ?? min(halation ?? 100, Self.softnessRange.upperBound)
    }

    /// `character` as it renders: 100 for `nil`, and values outside the range at the nearer end.
    public var renderedCharacter: Double {
        FilmStage.clamped(character ?? 100, to: Self.characterRange)
    }

    /// The film's own grain, halation and scatter as they render, as shares of the stock's: each
    /// amount scaled by Character, then held to its range. 0 for an amount the film doesn't have.
    /// Without `softness`, the scatter is the rendered halation up to 1, as it was before #564.
    var renderedAmounts: (grain: Double, halation: Double, softness: Double) {
        let scale = renderedCharacter / 100
        func rendered(_ amount: Double?, in range: ClosedRange<Double> = Self.amountRange) -> Double {
            amount.map { FilmStage.clamped($0 * scale, to: range) / 100 } ?? 0
        }
        let halation = rendered(halation)
        // A film saved at process version 3 forms no halation, and no scatter with it.
        let softness = self.halation == nil ? 0 : softness.map { _ in rendered(softness, in: Self.softnessRange) } ?? min(halation, 1)
        return (rendered(grain), halation, softness)
    }

    /// The share of the stock's scatter that Softness 100% forms in an edit saved at
    /// `processVersion`. To 12 it was the whole scatter, which left a new choice far softer than
    /// the stock: Portra 400's own response (Kodak E-4050) is about 100% at 10 and 20 cycles/mm
    /// and 70% at 40, where the whole scatter's is 76%, 51% and 36%. From 13 a 30% share gives
    /// 93%, 85% and 81% (#576).
    static func scatterShare(processVersion: Int) -> Double {
        processVersion >= 13 ? 0.3 : 1
    }

    /// The table's file name in `Films`, without its extension.
    var tableName: String { "\(stock.rawValue)@\(version)" }

    /// Whether the film renders scanned: it is `scanned` and this Proof has the stock's scan table.
    public var rendersScanned: Bool { scanned == true && FilmTables.scan(for: self) != nil }

    /// The film as a new choice takes it: scanned where this Proof has the stock's scan table,
    /// printed on its paper otherwise (decision 0094).
    public func scanningWhereItCan() -> Film {
        var film = self
        film.scanned = true
        film.scanned = film.rendersScanned ? true : nil
        return film
    }

    /// Whether the film forms its own grain, in place of the Effects card's. True when it has a
    /// grain amount, even 0, and this Proof has the stock's split tables.
    public var formsGrain: Bool { grain != nil && FilmTables.split(for: self) != nil }
    /// Whether the film forms its own halation, in place of the Effects card's.
    public var formsHalation: Bool { halation != nil && FilmTables.split(for: self) != nil }

    /// Whether the stock takes the color filters: the black-and-white stocks, which have an expose
    /// table for each. The inspector shows the filters only for them.
    public var takesFilters: Bool { stock.group == .blackAndWhite }

    /// The filter the film renders with: `filter`, where this Proof has its table for the stock.
    public var renderedFilter: FilmFilter? {
        guard let filter, FilmTables.filteredExpose(for: self, filter: filter) != nil else { return nil }
        return filter
    }
}

/// The tables in `Films`, baked by scripts/bake-film-tables.sh (decision 0065): each stock
/// printed on its own paper, from ACEScct to sRGB, one file per stock and version. Beside each, the same simulation split in three at the film's exposure and density,
/// with the stock's halation and grain parameters (decision 0066), and for a black-and-white stock,
/// an expose table behind each color filter, which shares the develop and print tables (decision
/// 0074). A table is read once, the first time a render uses it, and kept.
enum FilmTables {
    static let fileExtension = "filmtable"
    private static let cache = OSAllocatedUnfairLock<[String: PreparedLUT]>(initialState: [:])
    private static let splitCache = OSAllocatedUnfairLock<[String: FilmSplit]>(initialState: [:])

    /// The film's table, or `nil` for a stock or version without one.
    static func table(for film: Film) -> PreparedLUT? {
        if let table = cache.withLock({ $0[film.tableName] }) { return table }
        guard let table = load(film.tableName) else { return nil }
        cache.withLock { $0[film.tableName] = table }
        return table
    }

    /// The film's split tables and data, or `nil` for a stock or version without them. With a
    /// filter this Proof has the table for, the expose table is the filter's; scanned, the
    /// print table is the scan's (decision 0094).
    static func split(for film: Film) -> FilmSplit? {
        guard let open = openSplit(for: film) else { return nil }
        let expose = film.filter.flatMap { filteredExpose(for: film, filter: $0) } ?? open.expose
        let print = film.scanned == true ? scan(for: film) ?? open.print : open.print
        return FilmSplit(expose: expose, develop: open.develop, print: print, data: open.data)
    }

    /// The stock's scan table for its version, from the film's density to sRGB (decision 0094),
    /// or `nil` without one.
    static func scan(for film: Film) -> PreparedLUT? {
        let name = "\(film.tableName).scan"
        if let table = cache.withLock({ $0[name] }) { return table }
        guard let table = load(name) else { return nil }
        cache.withLock { $0[name] = table }
        return table
    }

    /// The expose table behind `filter` for the film's stock and version, or `nil` without one.
    static func filteredExpose(for film: Film, filter: FilmFilter) -> PreparedLUT? {
        let name = "\(film.tableName).\(filter.rawValue).expose"
        if let table = cache.withLock({ $0[name] }) { return table }
        guard let table = load(name) else { return nil }
        cache.withLock { $0[name] = table }
        return table
    }

    private static func openSplit(for film: Film) -> FilmSplit? {
        if let split = splitCache.withLock({ $0[film.tableName] }) { return split }
        guard let expose = load("\(film.tableName).expose"), let develop = load("\(film.tableName).develop"),
              let print = load("\(film.tableName).print"),
              let url = Bundle.module.url(forResource: "\(film.tableName).film", withExtension: "json", subdirectory: "Films"),
              let json = try? Data(contentsOf: url),
              let data = try? JSONDecoder().decode(FilmData.self, from: json) else { return nil }
        let split = FilmSplit(expose: expose, develop: develop, print: print, data: data)
        splitCache.withLock { $0[film.tableName] = split }
        return split
    }

    private static func load(_ name: String) -> PreparedLUT? {
        guard let url = Bundle.module.url(forResource: name, withExtension: fileExtension, subdirectory: "Films"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return read(data)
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
    /// Applies `film`. With its own grain or halation, through the split tables with them
    /// between (decision 0066); otherwise through the single table, which the split matches to
    /// within about 1 of 255 for nearly all colors. Without a film, or for one without a table,
    /// the image is returned as it came. `image` is the whole photo, before the crop, at the
    /// render's scale, as the negative is: grain and halation are sized against its long edge.
    /// Edits saved at process version 4 keep spektrafilm 0.3.4's grain, the same for every stock;
    /// from 5 on, the grain is the stock's own, blurred alike in every channel at 5 and by each
    /// channel's own amount from 6. A color filter has only an expose table, so a film with one
    /// renders through the split tables even without grain or halation (decision 0074), and so
    /// does a scanned film, whose scan takes the print table's place (decision 0094).
    static func apply(_ film: Film?, processVersion: Int = EditRecipe.currentProcessVersion, to image: CIImage) -> CIImage {
        guard let film, let encode = encodeKernel, let decode = decodeKernel else { return image }
        let (grain, halation, softness) = film.renderedAmounts
        let spreads = halation > 0 || softness > 0
        // The split path reads the photo twice, for its color and, at the end, its coverage. Kept
        // between the two, it is worked out once; without that a slider drag took twice as long.
        let source = grain > 0 || spreads ? image.insertingIntermediate(cache: true) : image
        if grain > 0 || spreads || film.renderedFilter != nil || film.rendersScanned, let split = FilmTables.split(for: film),
           let encoded = encode.apply(extent: source.extent, arguments: [source]) {
            let extent = image.extent
            let micrometersPerPixel = FilmData.frameMicrometers / Float(max(extent.width, extent.height))
            let exposed = cube(split.expose, encoded)
            let scatter = softness * Film.scatterShare(processVersion: processVersion)
            let spread = FilmHalation.apply(split.data, amount: Float(halation), scatter: Float(scatter),
                                            to: exposed, micrometersPerPixel: micrometersPerPixel)
            let developed = cube(split.develop, spread)
            let grained = FilmGrain.apply(split.data, model: FilmGrain.Model(processVersion: processVersion),
                                          amount: Float(grain), to: developed,
                                          micrometersPerPixel: micrometersPerPixel)
            let printed = cube(split.print, grained)
            return decode.apply(extent: printed.extent, arguments: [printed, source]) ?? image
        }
        guard let table = FilmTables.table(for: film),
              let encoded = encode.apply(extent: image.extent, arguments: [image]) else { return image }
        return decode.apply(extent: encoded.extent, arguments: [cube(table, encoded), image]) ?? image
    }

    private static func cube(_ table: PreparedLUT, _ image: CIImage) -> CIImage {
        image.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": table.size,
            "inputCubeData": table.data,
        ])
    }

    static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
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
            // A scaled-down decode can end in pixels only partly covered, which Core Image holds
            // multiplied by their coverage. The film sees their own color, as an opaque pixel;
            // taken as they are held, they print as a bright line along the edge (#517).
            float3 ap1 = toAP1 * (pixel.a > 0 ? pixel.rgb / pixel.a : float3(0));
            // Below the line segment's reach, log2 would be undefined; the cube clamps there anyway.
            float3 code = select((log2(max(ap1, 1e-10)) + 9.72) / 17.52,
                                 10.5402377416545 * ap1 + 0.0729055341958355,
                                 ap1 <= 0.0078125);
            return float4(code, 1);
        }

        // `source` is the image the film was given, for its coverage.
        [[stitchable]] float4 proofFilmDecode(sample_t pixel, sample_t source) {
            float3 c = pixel.rgb;
            float3 lin = select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
            return float4(lin * source.a, source.a);
        }
    }
    }
    """
}
