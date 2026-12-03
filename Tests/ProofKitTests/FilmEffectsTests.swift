import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// Proof's film halation and grain against spektrafilm's, run on the same test images by
/// scripts/film-effects-fixtures.py (decision 0066).
struct FilmEffectsTests {
    struct Fixtures: Decodable {
        struct Halation: Decodable {
            let size: Int
            let pixelMicrometers: Float
            let background: Float
            let light: Float
            let lightRadius: Float
            let stocks: [String: [[Float]]]
        }
        struct Grain: Decodable {
            let pixelMicrometers: [Float]
            let densities: [Float]
            /// [stock][pixel size][density][channel]
            let stocks: [String: [[[Float]]]]
        }
        let halation: Halation
        /// spektrafilm 0.3.4's grain, which process version 4 renders.
        let grain: Grain
        /// Each stock's own grain, from spektrafilm's grain commit.
        let stockGrain: Grain
    }

    static let fixtures: Fixtures = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Samples/film-effects.json")
        return try! JSONDecoder().decode(Fixtures.self, from: Data(contentsOf: url))
    }()

    static let context = CIContext(options: [.workingColorSpace: NSNull(), .workingFormat: CIFormat.RGBAf])

    static func image(width: Int, height: Int, _ pixel: (Int, Int) -> SIMD3<Float>) -> CIImage {
        var floats = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let p = pixel(x, y)
                floats[(y * width + x) * 4] = p.x
                floats[(y * width + x) * 4 + 1] = p.y
                floats[(y * width + x) * 4 + 2] = p.z
            }
        }
        return CIImage(bitmapData: floats.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: width * 16,
                       size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: nil)
    }

    static func pixels(_ image: CIImage) -> [SIMD3<Float>] {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var floats = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &floats, rowBytes: width * 16, bounds: image.extent, format: .RGBAf, colorSpace: nil)
        return (0..<(width * height)).map { SIMD3(floats[$0 * 4], floats[$0 * 4 + 1], floats[$0 * 4 + 2]) }
    }

    static func data(_ stock: FilmStock) throws -> FilmData {
        try #require(FilmTables.split(for: Film(stock))).data
    }

    @Test("Every listed stock has split tables and film data at its current version")
    func splitTablesLoad() throws {
        for stock in FilmStock.all {
            let split = try #require(FilmTables.split(for: Film(stock)), "\(stock.rawValue)")
            #expect(split.expose.size == 33)
            #expect(split.develop.size == 65)
            #expect(split.print.size == 65)
            #expect(split.data.grain.layerTable.count == 3)
            #expect(split.data.logExposure.min < -3 && split.data.logExposure.max > 3)
        }
    }

    /// Proof spreads the scatter by the channels' mean width, so the light's own fringe, its first
    /// few pixels, differs by up to 12% (a sixth of a stop); the halo beyond matches within 3%.
    /// spektrafilm's blur reaches a little further out than Proof's Gaussians, so the halo is a
    /// few percent short 2 to 5 bounce widths out, by a share that grows with the stock's
    /// halation. CineStill 800T, with no antihalation layer and the most halation, is within 5.2%
    /// on the Mac and 6.2% on the iOS simulator, whose blur differs a little.
    @Test("Halation around a small light matches spektrafilm's: within 3% in the halo (7% for CineStill 800T), 12% at the light's fringe")
    func halationMatchesSpektrafilm() throws {
        let h = Self.fixtures.halation
        let center = h.size / 2
        for (name, expected) in h.stocks {
            let data = try Self.data(FilmStock(rawValue: name))
            let span = data.logExposure.max - data.logExposure.min
            func code(_ e: Float) -> Float { (log10(e) - data.logExposure.min) / span }
            let input = Self.image(width: h.size, height: h.size) { x, y in
                let r = Float(hypot(Double(x - center), Double(y - center)))
                return SIMD3(repeating: code(r <= h.lightRadius ? h.light : h.background))
            }
            let output = FilmHalation.apply(data, amount: 1, to: input, micrometersPerPixel: h.pixelMicrometers)
            let row = Array(Self.pixels(output)[(center * h.size)..<((center + 1) * h.size)])
            var worst: Float = 0, worstHalo: Float = 0
            for x in 0..<h.size {
                for c in 0..<3 {
                    let actual = pow(10, row[x][c] * span + data.logExposure.min)
                    let difference = abs(actual / expected[x][c] - 1)
                    worst = max(worst, difference)
                    if abs(x - center) > 10 { worstHalo = max(worstHalo, difference) }
                }
            }
            #expect(worst < 0.12, "\(name): largest difference \(worst)")
            #expect(worstHalo < (name == FilmStock.cinestill800T.rawValue ? 0.07 : 0.03),
                    "\(name): largest difference in the halo \(worstHalo)")
        }
    }

    @Test("Through the split tables, with the film's own halation and grain all but off, the film prints as the single table does")
    func splitMatchesSingleTable() throws {
        let image = FilmStageTests.image(FilmStageTests.colors)
        let single = FilmStageTests.linear(FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0), to: image))
        let split = FilmStageTests.linear(FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0.0001), to: image))
        func encoded(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        for (a, b) in zip(single, split) {
            for c in 0..<3 { #expect(abs(encoded(a[c]) - encoded(b[c])) * 255 < 3, "\(a) vs \(b)") }
        }
    }

    @Test("Halation at 0 leaves the exposure as it came")
    func halationOff() throws {
        let data = try Self.data(.kodakGold200)
        let input = Self.image(width: 8, height: 8) { _, _ in SIMD3(repeating: 0.5) }
        #expect(FilmHalation.apply(data, amount: 0, to: input, micrometersPerPixel: 10) === input)
    }

    /// Measured: 5% apart on average, 12% at most, the random draws' own spread on these patches.
    @Test("Grain RMS matches spektrafilm 0.3.4's to within 15% from fog to the shoulder, at two pixel sizes")
    func version4GrainMatchesSpektrafilm() throws {
        try Self.grainMatches(Self.fixtures.grain, model: .version4, within: 0.15)
    }

    @Test("Each stock's own grain RMS matches spektrafilm's to within 15% from fog to the shoulder, at two pixel sizes")
    func stockGrainMatchesSpektrafilm() throws {
        try Self.grainMatches(Self.fixtures.stockGrain, model: .stock, within: 0.15)
    }

    @Test("A finer stock has finer grain: Portra 160, then Portra 400, then Gold 200")
    func stockGrainFollowsGranularity() throws {
        let input = Self.image(width: 128, height: 128) { _, _ in SIMD3(repeating: 0.4) }
        func rms(_ stock: FilmStock) throws -> Float {
            let data = try Self.data(stock)
            let span = data.density.max[1] - data.density.min[1]
            let values = Self.pixels(FilmGrain.apply(data, amount: 1, to: input, micrometersPerPixel: 5)).map { $0.y * span }
            let mean = values.reduce(0, +) / Float(values.count)
            return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(values.count)).squareRoot()
        }
        let portra160 = try rms(.kodakPortra160), portra400 = try rms(.kodakPortra400), gold = try rms(.kodakGold200)
        #expect(portra160 < portra400 && portra400 < gold, "\(portra160), \(portra400), \(gold)")
    }

    static func grainMatches(_ g: Fixtures.Grain, model: FilmGrain.Model, within tolerance: Float) throws {
        let patch = 160
        for (name, expected) in g.stocks {
            let data = try Self.data(FilmStock(rawValue: name))
            func code(_ d: Float, _ c: Int) -> Float { (d - data.density.min[c]) / (data.density.max[c] - data.density.min[c]) }
            let input = Self.image(width: patch * g.densities.count, height: patch) { x, _ in
                let d = g.densities[x / patch]
                return SIMD3(code(d, 0), code(d, 1), code(d, 2))
            }
            for (p, pixel) in g.pixelMicrometers.enumerated() {
                let output = Self.pixels(FilmGrain.apply(data, model: model, amount: 1, to: input, micrometersPerPixel: pixel))
                for (i, density) in g.densities.enumerated() {
                    for c in 0..<3 {
                        let span = data.density.max[c] - data.density.min[c]
                        var values = [Float]()
                        for y in 8..<(patch - 8) {
                            for x in (i * patch + 8)..<((i + 1) * patch - 8) {
                                values.append(output[y * patch * g.densities.count + x][c] * span + data.density.min[c])
                            }
                        }
                        let mean = values.reduce(0, +) / Float(values.count)
                        let rms = (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(values.count)).squareRoot()
                        let reference = expected[p][i][c]
                        #expect(abs(rms / reference - 1) < tolerance,
                                "\(name) at \(pixel) µm, density \(density), channel \(c): RMS \(rms), spektrafilm \(reference)")
                        #expect(abs(mean - density) < 0.01, "\(name) density \(density) channel \(c): mean \(mean)")
                    }
                }
            }
        }
    }

    @Test("Grain at 0 leaves the density as it came; at 200% its RMS doubles")
    func grainAmount() throws {
        let data = try Self.data(.kodakPortra400)
        let input = Self.image(width: 128, height: 128) { _, _ in SIMD3(repeating: 0.4) }
        #expect(FilmGrain.apply(data, amount: 0, to: input, micrometersPerPixel: 5) === input)
        func rms(_ amount: Float) -> Float {
            let values = Self.pixels(FilmGrain.apply(data, amount: amount, to: input, micrometersPerPixel: 5)).map { $0.y }
            let mean = values.reduce(0, +) / Float(values.count)
            return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(values.count)).squareRoot()
        }
        #expect(abs(rms(2) / rms(1) - 2) < 0.02)
    }

    @Test("Grain is the same in every tile of a render, so a tiled export has no seams")
    func grainIsStableAcrossTiles() throws {
        let data = try Self.data(.kodakPortra400)
        let input = Self.image(width: 64, height: 64) { _, _ in SIMD3(repeating: 0.4) }
        let grained = FilmGrain.apply(data, amount: 1, to: input, micrometersPerPixel: 20)
        let whole = Self.pixels(grained)
        let tile = Self.pixels(grained.cropped(to: CGRect(x: 24, y: 24, width: 16, height: 16)))
        // Away from the tile's edge, where the grain's blur reads pixels outside it.
        for y in 4..<12 {
            for x in 4..<12 {
                #expect(abs(tile[y * 16 + x].x - whole[(y + 24) * 64 + x + 24].x) < 1e-5)
            }
        }
    }

    // MARK: Speed

    /// A film's own grain and halation render on every slider change, so with both at full
    /// strength a full-screen render still has to finish within one 30 fps frame. The film's
    /// grain amount moves, which redraws the grain but reuses the decoded photo, as a drag does.
    @Test("A film with its own grain and halation renders within one frame at full-screen size", .enabled(if: timesSamplePhoto))
    func filmFullScreenTiming() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        for target in [CGSize(width: 2880, height: 1800), CGSize(width: 3456, height: 2234)] {
            _ = try await renderer.render(fitting: target, recipe: recipe)
            var size = ""
            let times = try await frameTimes(for: Array(stride(from: 20.0, through: 180, by: 20))) { value in
                recipe.film?.grain = value
                let photo = try await renderer.render(fitting: target, recipe: recipe)
                size = "\(photo.texture.width)×\(photo.texture.height)"
            }
            Self.report("Film render fitting \(Int(target.width))×\(Int(target.height)) (\(size))", times)
            #expect(times.first! < frameBudget)
        }
    }

    /// Zoomed to 100%, the grain has the most grains per pixel to draw and the film still
    /// renders the whole photo for its halation; this records a film slider change there.
    @Test("Film render timings at 100% while a slider moves", .enabled(if: timesSamplePhoto))
    func filmRegionTiming() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        let view = CGSize(width: 2560, height: 1600)
        let size = try await renderer.render(fitting: view).photoSize
        let region = CGRect(x: 0.3, y: 0.3, width: view.width / size.width, height: view.height / size.height)
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        _ = try await renderer.render(region: region, scale: 1, recipe: recipe)
        var times: [Double] = []
        for value in stride(from: 20.0, through: 180, by: 20) {
            recipe.film?.halation = value
            let start = ContinuousClock.now
            _ = try await renderer.render(region: region, scale: 1, recipe: recipe)
            times.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        Self.report("Film change on one region at 100%", times)
    }

    /// A full-size export with the film's own grain and halation, against `DNGTimingTests`'
    /// export of the same photo.
    @Test("Film export timings", .enabled(if: timesSamplePhoto))
    func filmExportTiming() async throws {
        let url = try #require(sampleDNG)
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        var times: [Double] = []
        var size = ""
        for _ in 0..<2 {
            let renderer = try RAWRenderer()
            let start = ContinuousClock.now
            let image = try await renderer.export(url, recipe: recipe, lut: nil, settings: ExportSettings(format: .jpeg))
            times.append((ContinuousClock.now - start) / .milliseconds(1))
            size = "\(image.width)×\(image.height)"
        }
        Self.report("Film export render (\(size))", times)
    }

    static func report(_ label: String, _ times: [Double]) {
        let sorted = times.sorted()
        print("\(label): median \(String(format: "%.1f", sorted[sorted.count / 2])) ms, "
            + "range \(String(format: "%.1f", sorted.first!))–\(String(format: "%.1f", sorted.last!)) ms")
    }
}
