import CoreImage
import Foundation
import simd
import Testing
@testable import ProofKit

struct FilmStageTests {
    /// Linear-light grays from deep shadow to 3 stops over white, with colors, as the decode gives them.
    static let colors: [[Float]] = [[0.002, 0.002, 0.002], [0.045, 0.045, 0.045], [0.18, 0.18, 0.18], [0.72, 0.72, 0.72],
                                    [1.44, 1.44, 1.44], [0.05, 0.4, 0.9], [0.7, 0.2, 0.03], [3, 2.2, 1.6], [-0.01, 0.2, 0.3]]

    static func image(_ colors: [[Float]]) -> CIImage {
        let floats = colors.flatMap { $0 + [Float(1)] }
        return CIImage(bitmapData: floats.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: colors.count * 16,
                       size: CGSize(width: colors.count, height: 1), format: .RGBAf,
                       colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
    }

    /// Pixels in the linear working space, three per pixel.
    static func linear(_ image: CIImage) -> [SIMD3<Float>] {
        let count = Int(image.extent.width)
        var floats = [Float](repeating: 0, count: count * 4)
        LUTStageTests.context.render(image, toBitmap: &floats, rowBytes: count * 16, bounds: image.extent, format: .RGBAf,
                                     colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        return (0..<count).map { SIMD3(floats[$0 * 4], floats[$0 * 4 + 1], floats[$0 * 4 + 2]) }
    }

    /// The table as a `CubeLUT`, so `PreparedLUT.sample` can read it on the CPU.
    static func cube(_ table: PreparedLUT) -> CubeLUT {
        let floats = table.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let values = (0..<(floats.count / 4)).map { SIMD3(floats[$0 * 4], floats[$0 * 4 + 1], floats[$0 * 4 + 2]) }
        return CubeLUT(kind: .threeDimensional, size: table.size, values: values)
    }

    /// The stage worked out on the CPU from its definition: AP1, ACEScct, the table, sRGB to linear.
    static func expected(_ color: [Float], table: CubeLUT) -> SIMD3<Float> {
        let ap1 = FilmStage.toAP1 * SIMD3(color[0], color[1], color[2])
        let code = SIMD3(FilmStage.acescct(ap1.x), FilmStage.acescct(ap1.y), FilmStage.acescct(ap1.z))
        let printed = PreparedLUT.sample(table, at: code)
        func decode(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return SIMD3(decode(printed.x), decode(printed.y), decode(printed.z))
    }

    @Test("No film leaves the image unchanged, as does a stock or spektrafilm version this Proof has no table for")
    func noFilm() {
        let image = Self.image(Self.colors)
        #expect(FilmStage.apply(nil, to: image) === image)
        #expect(FilmStage.apply(Film(FilmStock(rawValue: "kodak_aerochrome")), to: image) === image)
        #expect(FilmStage.apply(Film(.kodakPortra400, version: "9.9.9"), to: image) === image)
    }

    @Test("A partly covered pixel, as a scaled-down photo ends in, prints as a covered one at its coverage, with no bright edge (#517)")
    func partlyCovered() {
        // By the table alone, and by the split tables that grain and halation need.
        for film in [Film(.kodakPortra400, grain: 0, halation: 0, softness: 0), Film(.kodakPortra400, grain: 0, halation: 100)] {
            for color in [[Float(0.002), 0.002, 0.002], [0.18, 0.18, 0.18], [0.72, 0.4, 0.1]] {
                let covered = Self.linear(FilmStage.apply(film, to: Self.image([color])))[0]
                for coverage: Float in [0.8, 0.1, 0] {
                    // `CIImage(bitmapData:)` takes premultiplied values.
                    let held = color.map { $0 * coverage } + [coverage]
                    let image = CIImage(bitmapData: held.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: 16,
                                        size: CGSize(width: 1, height: 1), format: .RGBAf,
                                        colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
                    let printed = Self.linear(FilmStage.apply(film, to: image))[0]
                    #expect(simd_reduce_max(simd_abs(printed - covered * coverage)) < 0.003,
                            "\(color) at \(coverage): \(printed), expected \(covered * coverage)")
                }
            }
        }
    }

    @Test("Every listed stock has a 65-point table at its current version")
    func tablesLoad() throws {
        for stock in FilmStock.all {
            let table = try #require(FilmTables.table(for: Film(stock)), "\(stock.rawValue)")
            #expect(table.size == 65)
        }
    }

    @Test("Mid gray prints neutral on every stock, the tungsten ones too, so a daylight photo doesn't turn blue; a slide film keeps its own slight cast")
    func midGrayPrintsNeutral() throws {
        func encoded(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        for stock in FilmStock.all {
            let gray = try #require(Self.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0, softness: 0),
                                                                to: Self.image([[0.18, 0.18, 0.18]]))).first)
            let channels = [encoded(gray.x), encoded(gray.y), encoded(gray.z)]
            // spektrafilm lights the scene with each stock's own balance light, as a daylight or
            // tungsten film is meant to be shot, so the photo's white balance carries over. A slide
            // has no printer to balance it and keeps its own cast, as a projected slide shows it:
            // Velvia 50 is warm by about 7 of 255.
            let tolerance: Float = stock.group == .slide ? 8 : 6
            #expect((channels.max()! - channels.min()!) * 255 < tolerance, "\(stock.rawValue): \(channels)")
        }
    }

    @Test("A black-and-white stock prints every color as a gray, through the single table and through the split tables")
    func blackAndWhitePrintsGray() throws {
        func encoded(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        let image = Self.image(Self.colors)
        for stock in FilmStock.Group.blackAndWhite.stocks {
            #expect(Film(stock).version == Film.blackAndWhiteVersion)
            let single = Self.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0, softness: 0), to: image))
            let split = Self.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0.0001, softness: 0), to: image))
            for (a, b) in zip(single, split) {
                for pixel in [a, b] {
                    let channels = [encoded(pixel.x), encoded(pixel.y), encoded(pixel.z)]
                    // Within one 8-bit step: the half-float tables round each channel a little differently.
                    #expect((channels.max()! - channels.min()!) * 255 < 1, "\(stock.rawValue): \(channels)")
                }
                // The split tables print as the single table does, as for the color stocks.
                #expect(abs(encoded(a.y) - encoded(b.y)) * 255 < 3, "\(stock.rawValue): \(a) vs \(b)")
            }
            // The film still sees color: a saturated blue and an orange of similar brightness print as different grays.
            let colors = Self.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0, softness: 0), to: Self.image([[0.05, 0.4, 0.9], [0.7, 0.2, 0.03]])))
            #expect(abs(colors[0].y - colors[1].y) > 0.005, "\(stock.rawValue): \(colors)")
        }
    }

    @Test("A slide film is scanned itself, with no paper: it reaches its white 3 stops over mid gray and its shadows go far deeper than a negative's print")
    func slideHasNoPaper() throws {
        func encoded(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        // Stops from mid gray: −4, 0, +3, +6.
        func grays(_ stock: FilmStock) -> [Float] {
            let image = Self.image([-4, 0, 3, 6].map { [Float](repeating: 0.18 * exp2($0), count: 3) })
            return Self.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0, softness: 0), to: image)).map { encoded($0.y) * 255 }
        }
        let negative = grays(.kodakPortra400)
        try #require(!FilmStock.Group.slide.stocks.isEmpty)
        for stock in FilmStock.Group.slide.stocks {
            #expect(Film(stock).version == Film.currentVersion)
            let slide = grays(stock)
            #expect(abs(slide[1] - negative[1]) < 4, "\(stock.rawValue): mid gray \(slide[1])")
            #expect(slide[3] - slide[2] < 5, "\(stock.rawValue): \(slide)")
            #expect(slide[0] < negative[0] / 2, "\(stock.rawValue): \(slide[0]) against Portra 400's \(negative[0])")
        }
    }

    @Test("A new choice of X-TRA 400 prints on Crystal Archive; an edit saved with 0.3.4 keeps Portra Endura")
    func xtraKeepsSavedPaper() throws {
        #expect(Film(.fujifilmXtra400).version == "0.3.4-2")
        #expect(Film(.kodakPortra400).version == Film.currentVersion)
        let saved = #"{"formatVersion": 3, "processVersion": 5, "film": {"stock": "fujifilm_xtra_400", "version": "0.3.4"}}"#
        let film = try #require(try JSONDecoder().decode(EditRecipe.self, from: Data(saved.utf8)).film)
        #expect(film.version == "0.3.4")
        #expect(FilmTables.split(for: film) != nil)
        let image = Self.image(Self.colors)
        let endura = Self.linear(FilmStage.apply(Film(.fujifilmXtra400, version: "0.3.4", grain: 0, halation: 0, softness: 0), to: image))
        let crystalArchive = Self.linear(FilmStage.apply(Film(.fujifilmXtra400, grain: 0, halation: 0, softness: 0), to: image))
        try #require(endura.count == Self.colors.count && crystalArchive.count == Self.colors.count)
        #expect(zip(endura, crystalArchive).contains { simd_reduce_max(simd_abs($0 - $1)) > 0.01 })
        // The saved edit renders through its own 0.3.4 table.
        let cube = Self.cube(try #require(FilmTables.table(for: film)))
        for (color, pixel) in zip(Self.colors, endura) {
            #expect(simd_reduce_max(simd_abs(pixel - Self.expected(color, table: cube))) < 0.002)
        }
    }

    @Test("ACEScct round-trips from deep shadow to far above white and matches its published points")
    func acescctRoundTrip() {
        for stops in stride(from: Float(-12), through: 10, by: 0.25) {
            let linear = 0.18 * exp2(stops)
            #expect(abs(FilmStage.linear(fromACEScct: FilmStage.acescct(linear)) - linear) <= linear * 1e-5)
        }
        #expect(abs(FilmStage.linear(fromACEScct: FilmStage.acescct(0.001)) - 0.001) < 1e-7)
        #expect(abs(FilmStage.acescct(0) - 0.0729055342) < 1e-7)
        #expect(abs(FilmStage.acescct(0.18) - 0.4135884025) < 1e-6)
        #expect(abs(FilmStage.acescct(1) - 0.5547945205) < 1e-6)
    }

    @Test("The GPU stage matches the stage worked out on the CPU from the table")
    func matchesDefinition() throws {
        let table = try #require(FilmTables.table(for: Film(.kodakPortra400)))
        let cube = Self.cube(table)
        // Without its own grain and halation the film goes through the single table.
        let rendered = Self.linear(FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0, softness: 0), to: Self.image(Self.colors)))
        try #require(rendered.count == Self.colors.count)
        for (color, pixel) in zip(Self.colors, rendered) {
            let expected = Self.expected(color, table: cube)
            #expect(simd_reduce_max(simd_abs(pixel - expected)) < 0.002, "\(color): \(pixel) vs \(expected)")
        }
    }

    @Test("Overexposure rolls off below the paper's white instead of clipping, and stays in order")
    func shoulder() throws {
        let stops: [Float] = [-3, -1.5, 0, 1.5, 3, 4.5]
        let grays = stops.map { s -> [Float] in let v = 0.18 * exp2(s); return [v, v, v] }
        let printed = Self.linear(FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0, softness: 0), to: Self.image(grays)))
            .map { ($0.x + $0.y + $0.z) / 3 }
        try #require(printed.count == stops.count)
        // Each stop brighter prints lighter, and 4.5 stops over still prints below white.
        #expect(zip(printed, printed.dropFirst()).allSatisfy { $0 < $1 })
        #expect(printed[5] < 1)
        // The shoulder compresses: the step from +3 to +4.5 is smaller than from −1.5 to 0.
        #expect(printed[5] - printed[4] < printed[2] - printed[1])
    }

    @Test("A table file that isn't the expected layout is rejected")
    func rejectsBadTables() {
        #expect(FilmTables.read(Data()) == nil)
        #expect(FilmTables.read(Data("CUBE0000".utf8)) == nil)
        var short = Data("PFT1".utf8)
        short.append(contentsOf: [65, 0, 0, 0, 1, 2, 3])
        #expect(FilmTables.read(short) == nil)
    }
}
