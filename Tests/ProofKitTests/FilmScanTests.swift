import CoreImage
import Foundation
import Testing
@testable import ProofKit

/// Scanned negatives (#575, decision 0094): the developed negative is scanned with Proof's own
/// inversion instead of printed on the stock's paper.
struct FilmScanTests {
    /// Every negative: slides are viewed themselves, with no paper to replace.
    static let scannedStocks = FilmStock.all.filter { $0.group != .slide }

    static func scanned(_ stock: FilmStock) -> Film {
        var film = Film(stock, grain: 0, halation: 0, softness: 0)
        film.scanned = true
        return film
    }

    /// sRGB of 0 to 255, as a display shows the pixel.
    static func display(_ linear: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(ToneLookup.encode(linear.x), ToneLookup.encode(linear.y), ToneLookup.encode(linear.z)) * 255
    }

    static func spread(_ rgb: SIMD3<Float>) -> Float { rgb.max() - rgb.min() }

    @Test("A mid gray scans neutral, at the same brightness in every stock")
    func midGrayNeutral() {
        let image = FilmStageTests.image([[0.18, 0.18, 0.18]])
        for stock in Self.scannedStocks {
            let film = Self.scanned(stock)
            #expect(film.rendersScanned)
            let gray = Self.display(FilmStageTests.linear(FilmStage.apply(film, to: image))[0])
            // 119 of 255, as scripts/film-scan.py puts it; the GPU's table lookup moves it by about 1,
            // and by up to 3 on X-TRA 400, Ultramax 400, Vision3 50D and CineStill 800T, where a channel's
            // curve is steep between the scan table's points at mid gray.
            let lookup: Set<FilmStock> = [.fujifilmXtra400, .kodakUltramax400, .kodakVision3_50D, .cinestill800T]
            #expect(Self.spread(gray) <= (lookup.contains(stock) ? 5 : 3), "\(stock): \(gray)")
            #expect(abs(gray.y - 119) <= 3, "\(stock): \(gray)")
        }
    }

    @Test("Grays stay as neutral as on the stock's print, from deep shadow to three stops over mid gray, and brighten as it does")
    func grayRamp() {
        let stops = stride(from: -5.0, through: 3.0, by: 1.0).map { Float(0.18 * exp2($0)) }
        let image = FilmStageTests.image(stops.map { [$0, $0, $0] })
        for stock in Self.scannedStocks {
            let grays = FilmStageTests.linear(FilmStage.apply(Self.scanned(stock), to: image)).map(Self.display)
            let printed = FilmStageTests.linear(FilmStage.apply(Film(stock, grain: 0, halation: 0, softness: 0), to: image))
                .map(Self.display)
            // A scan takes its color from the stock's print, so a gray carries the print's own cast at the
            // same exposure: up to 6 of 255 on Portra 400 a stop over mid gray, and up to 15 in the Vision3
            // stocks' warm highlights and cyan shadows, where their print is as far from neutral. The
            // GPU's lookup adds a few more.
            for (gray, print) in zip(grays, printed) {
                #expect(Self.spread(gray) <= max(8, Self.spread(print) + 4), "\(stock): \(gray), printed \(print)")
            }
            // Delta 3200's toe is flat from five to four stops under mid gray, on paper as in the scan, so a step
            // brightens wherever the print does.
            for i in grays.indices.dropFirst() where printed[i].y - printed[i - 1].y >= 1 {
                #expect(grays[i].y > grays[i - 1].y, "\(stock) at step \(i)")
            }
        }
    }

    @Test("A film saved without scanned prints on its paper, and saves without the field")
    func savedFilmsPrint() throws {
        let old = #"{"formatVersion": 3, "processVersion": 12, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}}"#
        let opened = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        let film = try #require(opened.film)
        #expect(film.scanned == nil)
        #expect(!film.rendersScanned)
        #expect(opened.processVersion == 12)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any]
        #expect((saved?["film"] as? [String: Any])?.keys.contains("scanned") == false)
        let image = FilmStageTests.image(FilmStageTests.colors)
        var printed = Film(.kodakPortra400, grain: 0, halation: 0, softness: 0)
        #expect(FilmStageTests.linear(FilmStage.apply(printed, to: image))
                == FilmStageTests.linear(FilmStage.apply({ printed.scanned = nil; return printed }(), to: image)))
    }

    @Test("Scanning changes the render from the paper print")
    func scanDiffersFromPrint() {
        let image = FilmStageTests.image(FilmStageTests.colors)
        let printed = FilmStageTests.linear(FilmStage.apply(Film(.kodakPortra400, grain: 0, halation: 0, softness: 0), to: image))
        let scanned = FilmStageTests.linear(FilmStage.apply(Self.scanned(.kodakPortra400), to: image))
        // The paper's white sits near 0.93; the scan rolls three stops over white close to 1.
        #expect(scanned[4].y > printed[4].y + 0.03)
    }

    @Test("A new choice of every negative scans, and a slide film has no scan to choose")
    func newChoices() throws {
        for stock in Self.scannedStocks { #expect(Film.choosing(stock, after: nil).scanned == true, "\(stock)") }
        #expect(Film.choosing(.fujifilmVelvia50, after: nil).scanned == nil)
        #expect(FilmPreviewTarget(url: URL(filePath: "/a.dng"), recipe: EditRecipe()).recipe(for: .kodakPortra400).film?.scanned == true)
        var recipe = EditRecipe()
        recipe.film = Film.choosing(.kodakPortra400, after: nil)
        recipe.setBlackAndWhite(true)
        #expect(recipe.film?.scanned == (recipe.film.map { FilmTables.scan(for: $0) != nil } == true ? true : nil))
        let saved = try JSONEncoder().encode(EditRecipe(film: Film.choosing(.kodakPortra400, after: nil)))
        #expect((try JSONSerialization.jsonObject(with: saved) as? [String: Any])
            .flatMap { $0["film"] as? [String: Any] }?["scanned"] as? Bool == true)
    }

    /// Renders `PROOF_SCAN_PHOTO` through each scanned stock, printed beside scanned, with the
    /// Exposure Auto gives a new choice, as one PNG per stock in `PROOF_COMPARE_OUTPUT` or a
    /// temporary folder (decision 0094).
    @Test("Print and scan comparison sheets", .enabled(if: ProcessInfo.processInfo.environment["PROOF_SCAN_PHOTO"] != nil))
    func comparisonSheets() async throws {
        let environment = ProcessInfo.processInfo.environment
        let photo = URL(fileURLWithPath: try #require(environment["PROOF_SCAN_PHOTO"]))
        let output = environment["PROOF_COMPARE_OUTPUT"].map(URL.init(fileURLWithPath:))
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("proof-scan-compare")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let renderer = try RAWRenderer()
        try await renderer.open(photo)
        let context = CIContext()
        for stock in Self.scannedStocks {
            var tiles = [CIImage]()
            for scanned in [false, true] {
                var film = Film.choosing(stock, after: nil)
                film.scanned = scanned ? true : nil
                var recipe = EditRecipe(film: film)
                recipe.basic.setMetered(try await renderer.meteredExposure(recipe: recipe, metering: .default), by: .default)
                let rendered = try await renderer.render(fitting: CGSize(width: 1600, height: 1600), recipe: recipe)
                tiles.append(try #require(CIImage(mtlTexture: rendered.texture, options: [.colorSpace: RAWRenderer.colorSpace])))
            }
            let gap: CGFloat = 24
            let sheet = tiles.enumerated().reduce(CIImage.empty()) { sheet, tile in
                let x = CGFloat(tile.offset) * (tiles[0].extent.width + gap)
                return tile.element.transformed(by: CGAffineTransform(translationX: x - tile.element.extent.minX,
                                                                      y: -tile.element.extent.minY)).composited(over: sheet)
            }
            let background = CIImage(color: CIColor(red: 0.13, green: 0.13, blue: 0.13)).cropped(to: sheet.extent)
            let file = output.appendingPathComponent("\(photo.deletingPathExtension().lastPathComponent)-\(stock.rawValue)-print-scan.png")
            try context.writePNGRepresentation(of: sheet.composited(over: background), to: file,
                                               format: .RGBA8, colorSpace: RAWRenderer.colorSpace)
            print("Comparison sheet: \(file.path)")
        }
    }
}
