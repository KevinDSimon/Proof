import CoreGraphics
import Foundation
import ImageIO
import Metal
import Testing
@testable import ProofKit

/// Times the three ways Proof reads a DNG, for issue #4. Runs only when `PROOF_SAMPLE_DNG` names
/// a file and `PROOF_TIMING` is set, so the same test measures local disk and a network share by
/// pointing it at each copy:
/// `PROOF_SAMPLE_DNG=/Volumes/photo/L1000725.DNG PROOF_TIMING=1 swift test --filter DNGTimingTests`.
///
/// The first read of each kind is reported on its own because it is the only one that can miss
/// the operating system's file cache. Unmount and remount a share, or copy a fresh file, before a
/// run to measure a cold read.
@Suite(.serialized, .enabled(if: checksTiming && timingDNG != nil))
struct DNGTimingTests {
    /// A filmstrip thumbnail, a window-sized preview, a Retina full-screen preview and the whole
    /// embedded image. Each read opens the file again.
    @Test("Embedded preview read timings")
    func previewTimings() throws {
        let url = try #require(timingDNG)
        for maxPixelSize in [512, 1600, 2880, nil] {
            var size = ""
            let times = try (0..<7).map { _ in
                let start = ContinuousClock.now
                let image = try #require(Self.embeddedPreview(url, maxPixelSize: maxPixelSize))
                let ms = (ContinuousClock.now - start) / .milliseconds(1)
                size = "\(image.width)×\(image.height)"
                return ms
            }
            report("Embedded preview (\(size))", times)
        }
    }

    /// An exposure change on an open photo at the sizes a slider drag could use. Each size is
    /// warmed up once, so these exclude the file read.
    @Test("Proxy render timings")
    func proxyTimings() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(timingDNG))
        for scale in [0.25, 0.125] {
            _ = try await renderer.render(scaleFactor: scale, recipe: EditRecipe())
            var size = ""
            var times: [Double] = []
            for exposure in [0.5, -0.5, 1, -1, 1.5, -1.5, 2] {
                let start = ContinuousClock.now
                let photo = try await renderer.render(scaleFactor: scale, recipe: .exposure(exposure))
                times.append((ContinuousClock.now - start) / .milliseconds(1))
                size = "\(photo.texture.width)×\(photo.texture.height)"
            }
            report("Proxy render, scaleFactor \(scale) (\(size))", times)
        }
    }

    /// Opening the file and rendering it at full sensor resolution, as export will. Each run uses
    /// a new renderer so the file is read again.
    @Test("Full render timings, from opening the file")
    func fullTimings() async throws {
        let url = try #require(timingDNG)
        var opens: [Double] = []
        var totals: [Double] = []
        var size = ""
        for _ in 0..<3 {
            let renderer = try RAWRenderer()
            let start = ContinuousClock.now
            try await renderer.open(url)
            opens.append((ContinuousClock.now - start) / .milliseconds(1))
            let photo = try await renderer.render(scaleFactor: 1, recipe: EditRecipe())
            totals.append((ContinuousClock.now - start) / .milliseconds(1))
            size = "\(photo.texture.width)×\(photo.texture.height)"
        }
        report("Open", opens)
        report("Open and full render (\(size))", totals)
    }

    /// A full-size export, for issue #196: the render, reading the original's metadata, and
    /// encoding the file, each timed on its own. Each run uses a new renderer, as an export does.
    @Test("Export timings")
    func exportTimings() async throws {
        let url = try #require(timingDNG)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // The photo's saved edit and look, when it has them, as the app exports it.
        let recipe = (try? Sidecar.read(for: url))??.recipe ?? EditRecipe()
        let lut = await LUTLibrary().lut(for: recipe.look)
        print("Exporting with \(recipe == EditRecipe() ? "no edit" : "the saved edit"), look: \(lut != nil)")
        for format in [ExportSettings.Format.jpeg, .tiff] {
            let settings = ExportSettings(format: format)
            var renders: [Double] = [], encodes: [Double] = [], totals: [Double] = []
            var size = ""
            for _ in 0..<3 {
                let renderer = try RAWRenderer()
                let start = ContinuousClock.now
                let image = try await renderer.export(url, recipe: recipe, lut: lut, settings: settings)
                let rendered = ContinuousClock.now
                try PhotoExport.write(image, to: PhotoExport.destination(for: url, format: format, in: folder),
                                      format: format, quality: settings.quality, properties: [:])
                let end = ContinuousClock.now
                renders.append((rendered - start) / .milliseconds(1))
                encodes.append((end - rendered) / .milliseconds(1))
                totals.append((end - start) / .milliseconds(1))
                size = "\(image.width)×\(image.height)"
            }
            report("\(format.title) export render (\(size))", renders)
            report("\(format.title) export encode and write", encodes)
            report("\(format.title) export total", totals)
        }
    }

    /// One full-size JPEG render for each part of the photo's saved edit on its own, and for the
    /// whole edit, to find which stage makes an export slow (#196). Needs a sidecar beside the photo.
    @Test("Export render timing per edit stage")
    func exportStageTimings() async throws {
        let url = try #require(timingDNG)
        let saved = try #require((try? Sidecar.read(for: url))??.recipe)
        let lut = await LUTLibrary().lut(for: saved.look)
        var stages: [(String, EditRecipe, PreparedLUT?)] = [("none", EditRecipe(), nil)]
        func stage(_ name: String, lut: PreparedLUT? = nil, _ change: (inout EditRecipe) -> Void) {
            var recipe = EditRecipe()
            change(&recipe)
            stages.append((name, recipe, lut))
        }
        stage("clarity") { $0.basic.clarity = saved.basic.clarity }
        stage("dehaze") { $0.basic.dehaze = saved.basic.dehaze }
        stage("highlights/shadows") { $0.basic.highlights = saved.basic.highlights; $0.basic.shadows = saved.basic.shadows }
        stage("curve") { $0.curve = saved.curve }
        stage("crop") { $0.crop = saved.crop }
        stage("look", lut: lut) { $0.look = saved.look }
        stage("detail") { $0.detail = saved.detail }
        stage("vignette") { $0.vignette = saved.vignette }
        stage("spots (\(saved.spots.count))") { $0.spots = saved.spots }
        // A linear mask layer with tone and whole-photo map sliders when the saved edit has no
        // layer, since the slow full-size export of #283 came from a mask layer with the rest of the edit.
        var masked = saved
        if masked.layers.isEmpty {
            var adjustments = LocalAdjustments()
            adjustments.exposure = -0.5
            adjustments.highlights = -40
            adjustments.clarity = 20
            adjustments.dehaze = 15
            masked.layers = [Layer(name: "Sky", mask: Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.45)))),
                                   adjustments: adjustments)]
        }
        stage("mask layers (\(masked.layers.count))") { $0.layers = masked.layers }
        stages.append(("whole edit", saved, lut))
        if masked.layers != saved.layers { stages.append(("whole edit with a mask layer", masked, lut)) }
        // The canvas's full-size render of the whole edit, for comparison: the second reuses the decode.
        let canvas = try RAWRenderer()
        try await canvas.open(url)
        for run in 1...2 {
            let start = ContinuousClock.now
            _ = try await canvas.render(scaleFactor: 1, recipe: saved, lut: lut)
            print("Canvas, whole edit, run \(run): \(Self.ms((ContinuousClock.now - start) / .milliseconds(1)))")
        }
        // `PROOF_STAGE=whole` times only the stages whose names start with it.
        let only = ProcessInfo.processInfo.environment["PROOF_STAGE"]
        let settings = ExportSettings(format: .jpeg)
        for (name, recipe, lut) in stages where only.map({ name.hasPrefix($0) }) ?? true {
            let renderer = try RAWRenderer()
            for run in 1...2 {
                let start = ContinuousClock.now
                _ = try await renderer.export(url, recipe: recipe, lut: lut, settings: settings)
                print("Stage \(name), run \(run): \(Self.ms((ContinuousClock.now - start) / .milliseconds(1)))")
            }
        }
    }

    /// On the sample photo this edit's full-size render needs more than Core Image's default
    /// 256 MB of intermediates, which split it into about 128 parts that each built Dehaze's
    /// whole-photo maps again, and the export took 80–130 s instead of about 5 (#392).
    @Test("Full-size export of an edit with several tone adjustments takes seconds, not minutes")
    func toneEditExportTiming() async throws {
        let url = try #require(timingDNG)
        #expect(RAWRenderer.defaultExportMemoryTarget != nil)
        let (time, peak) = try await FootprintSampler.measure {
            let renderer = try RAWRenderer()
            let start = ContinuousClock.now
            let image = try await renderer.export(url, recipe: Self.toneEdit, lut: nil, settings: ExportSettings(format: .jpeg))
            #expect(image.width > 8000)
            return (ContinuousClock.now - start) / .milliseconds(1)
        }
        print("Tone edit export render: \(Self.ms(time)), peak footprint \(peak / 1_000_000) MB")
        // About 5 s on an M-series Mac; minutes when Core Image splits the render into parts.
        #expect(time < 20_000, "\(Self.ms(time))")
    }

    /// Core Image splitting a render into parts, as it does with its default memory limit on iPad
    /// and iPhone, must not change the pixels by more than a level of rounding, at 8 bits for JPEG
    /// and at 16 for TIFF (#413). Takes about 15 s.
    @Test("A full-size export in one pass has the pixels of one Core Image splits into parts",
          arguments: [ExportSettings.Format.jpeg, .tiff])
    func memoryTargetKeepsPixelsTiming(format: ExportSettings.Format) async throws {
        let url = try #require(timingDNG)
        let settings = ExportSettings(format: format)
        let whole = try await RAWRenderer(device: MTLCreateSystemDefaultDevice(), exportMemoryTarget: 4096)
            .export(url, recipe: Self.toneEdit, lut: nil, settings: settings)
        let start = ContinuousClock.now
        let parts = try await RAWRenderer(device: MTLCreateSystemDefaultDevice(), exportMemoryTarget: nil)
            .export(url, recipe: Self.toneEdit, lut: nil, settings: settings)
        print("Tone edit \(format.title) export render in parts: \(Self.ms((ContinuousClock.now - start) / .milliseconds(1)))")
        #expect(parts.width == whole.width && parts.height == whole.height)
        #expect(parts.bitsPerComponent == format.bitsPerChannel)
        let a = try #require(whole.dataProvider?.data as Data?), b = try #require(parts.dataProvider?.data as Data?)
        try #require(a.count == b.count)
        // In levels of the format's own bit depth: little-endian 16-bit values for TIFF.
        func values(_ data: Data) -> [Int] {
            format.bitsPerChannel == 16
                ? data.withUnsafeBytes { $0.bindMemory(to: UInt16.self).map(Int.init) }
                : data.map(Int.init)
        }
        var largest = 0, differing = 0
        for (x, y) in zip(values(a), values(b)) where x != y {
            largest = max(largest, abs(x - y))
            differing += 1
        }
        print("\(format.title) values that differ: \(differing) of \(a.count / (format.bitsPerChannel / 8)), by at most \(largest)")
        // One level at 8 bits is 257 at 16.
        #expect(largest <= (format.bitsPerChannel == 16 ? 257 : 1))
    }

    /// The edit from #392, made here so it doesn't depend on the sidecar.
    static var toneEdit: EditRecipe {
        var recipe = EditRecipe()
        recipe.processVersion = 3
        recipe.profile = .embedded
        recipe.film = Film(.kodakPortra160, grain: nil, halation: nil)
        recipe.basic.exposure = 0.9
        recipe.basic.whiteBalance = .custom
        recipe.basic.temperature = 7610
        recipe.basic.contrast = -5
        recipe.basic.shadows = 34
        recipe.basic.dehaze = 10
        return recipe
    }

    /// Auto as the Auto menu runs it, for #552: without a film, white balance and then the Tone
    /// sliders (`autoAdjustments`); with one, white balance, the metered Exposure and the other
    /// Tone sliders at it (`Library.meterOnce`). Each run measures again on the open photo, as
    /// choosing Auto twice does; the first includes the file's first decode.
    @Test("Auto timings, with and without a film")
    func autoTimings() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(timingDNG))
        var plain: [Double] = []
        for _ in 0..<4 {
            let start = ContinuousClock.now
            _ = try await renderer.autoAdjustments(recipe: EditRecipe())
            plain.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        report("Auto without a film", plain)
        let filmed = EditRecipe(film: Film(.kodakPortra400))
        var withFilm: [Double] = []
        for _ in 0..<4 {
            let start = ContinuousClock.now
            _ = try await Self.autoWithFilm(renderer, recipe: filmed)
            withFilm.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        report("Auto with a film", withFilm)
    }

    /// Choosing a stock on a photo without one, for #552, as the iPhone's Film sheet does it: the
    /// canvas renders the stock, its Exposure is metered, and the canvas renders at that Exposure.
    /// Each run steps to another stock, so the canvas can't reuse the last render.
    @Test("Choosing a film timings, with the canvas renders around it")
    func chooseFilmTimings() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(timingDNG))
        _ = try await renderer.render(fitting: Self.phoneCanvas, recipe: EditRecipe())
        let stocks: [FilmStock] = [.kodakPortra400, .kodakGold200, .fujifilmC200, .kodakEktar100]
        var renders: [Double] = [], meterings: [Double] = [], totals: [Double] = []
        for stock in stocks {
            var recipe = EditRecipe()
            recipe.chooseFilm(stock)
            let start = ContinuousClock.now
            _ = try await renderer.render(fitting: Self.phoneCanvas, recipe: recipe)
            let rendered = ContinuousClock.now
            let stops = try await renderer.meteredExposure(recipe: recipe, metering: .default)
            let metered = ContinuousClock.now
            recipe.basic.setMetered(stops, by: .default)
            _ = try await renderer.render(fitting: Self.phoneCanvas, recipe: recipe)
            renders.append((rendered - start) / .milliseconds(1))
            meterings.append((metered - rendered) / .milliseconds(1))
            totals.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        report("Choosing a film: first canvas render", renders)
        report("Choosing a film: metering", meterings)
        report("Choosing a film: both renders and metering", totals)
    }

    /// An iPhone Pro's screen in pixels, which the canvas fits the photo to.
    static let phoneCanvas = CGSize(width: 1206, height: 2622)

    /// Auto on a photo with a film, in the order `Library.meterOnce` measures it.
    static func autoWithFilm(_ renderer: RAWRenderer, recipe: EditRecipe) async throws
        -> (whiteBalance: WhiteBalance?, exposure: Double, tone: AutoAdjust.Tone) {
        let whiteBalance = try? await renderer.autoWhiteBalance(recipe: recipe)
        var balanced = recipe
        balanced.setAutoWhiteBalance(whiteBalance)
        let stops = try await renderer.meteredExposure(recipe: balanced, metering: .default)
        return (whiteBalance, stops, try await renderer.autoTone(recipe: balanced, exposure: stops))
    }

    /// The preview the camera embedded in the file, decoded no larger than `maxPixelSize` on its
    /// long side. A smaller size is much faster because the JPEG decoder skips detail it would
    /// discard. Never decodes the RAW data: if the file has no preview this returns nil.
    static func embeddedPreview(_ url: URL, maxPixelSize: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailFromImageAlways: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let maxPixelSize { options[kCGImageSourceThumbnailMaxPixelSize] = maxPixelSize }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func report(_ label: String, _ times: [Double]) {
        let rest = times.dropFirst().sorted()
        let median = rest.isEmpty ? times[0] : rest[rest.count / 2]
        print("\(label): first \(Self.ms(times[0])), then median \(Self.ms(median)) over \(rest.count) "
            + "(range \(Self.ms(rest.first ?? times[0]))–\(Self.ms(rest.last ?? times[0])))")
    }

    private static func ms(_ value: Double) -> String { String(format: "%.1f ms", value) }
}

private let timingDNG = ProcessInfo.processInfo.environment["PROOF_SAMPLE_DNG"].map(URL.init(fileURLWithPath:))
