import CoreImage
import Foundation

/// A stock's three split tables and its film data (decision 0066).
struct FilmSplit: Sendable {
    /// Scene ACEScct to the film's log exposure code.
    let expose: PreparedLUT
    /// Log exposure code to the developed film's density code, above base and fog.
    let develop: PreparedLUT
    /// Density code to sRGB on the print.
    let print: PreparedLUT
    let data: FilmData
}

/// The wires between a stock's split tables and its halation and grain parameters, as
/// scripts/film-bake.py writes them to `<stock>@<version>.film.json` from spektrafilm.
struct FilmData: Decodable, Sendable {
    /// spektrafilm's frame: a 35 mm long edge, in micrometers. Halation and grain are sized in
    /// micrometers on the film, so their size in pixels follows the render's size.
    static let frameMicrometers: Float = 35000

    struct Range: Decodable, Sendable { let min: Float; let max: Float }
    struct ChannelRange: Decodable, Sendable { let min: [Float]; let max: [Float] }

    struct Halation: Decodable, Sendable {
        let scatterCoreMicrometers: [Float]
        let scatterTailMicrometers: [Float]
        let scatterTailWeight: [Float]
        let strength: [Float]
        let firstSigmaMicrometers: [Float]
        let bounces: Int
        let bounceDecay: Float
    }

    struct Grain: Decodable, Sendable {
        /// spektrafilm 0.3.4's grain settings, in the same object as the layers. `nil` for a
        /// black-and-white stock, which 0.3.4 can't simulate (#391).
        struct Version4: Decodable, Sendable {
            let particleAreaSquareMicrometers: Float
            let particleScale: [Float]
            let particleScaleLayers: [Float]
            let densityMin: [Float]
            let uniformity: [Float]
            let blurPixels: Float
            let dyeCloudBlur: Float
        }

        let version4: Version4?
        /// [layer][channel]. Three layers for a color stock, up to four for a black-and-white one.
        let layerDensityMax: [[Float]]
        /// [channel]: the density the last sample of `layerTable` stands for.
        let layerTableTop: [Float]
        /// [channel][layer][sample]: each layer's density for evenly spaced channel densities.
        let layerTable: [[[Float]]]

        private enum CodingKeys: String, CodingKey {
            case particleAreaSquareMicrometers, layerDensityMax, layerTableTop, layerTable
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            layerDensityMax = try container.decode([[Float]].self, forKey: .layerDensityMax)
            layerTableTop = try container.decode([Float].self, forKey: .layerTableTop)
            layerTable = try container.decode([[[Float]]].self, forKey: .layerTable)
            version4 = container.contains(.particleAreaSquareMicrometers) ? try Version4(from: decoder) : nil
        }
    }

    /// The stock's own grain, from spektrafilm's experimental branch (scripts/film-grain.py):
    /// grains sized from the stock's RMS granularity, and a texture that blurs the grain and
    /// sharpens it back. The layers' densities come from `Grain`, which this leaves as it is.
    struct StockGrain: Decodable, Sendable {
        let rmsGranularity: [Float]
        /// [channel]: a grain's area in the coarsest layer.
        let particleAreaSquareMicrometers: [Float]
        /// [layer]: each layer's grain area as a share of the coarsest's.
        let particleScaleLayers: [Float]
        let densityMin: [Float]
        let uniformity: [Float]
        let blurPixels: Float
        let dyeCloudBlur: Float
        let sharpenSigmaPixels: Float
        let sharpenAmount: Float
    }

    /// A black-and-white stock (#391): one silver layer, so each table carries the film's one
    /// channel in all three, every per-channel value is the same in all three, and its grain is
    /// drawn once and added to every channel alike.
    let monochrome: Bool
    /// log10 exposure at the expose table's output codes 0 and 1.
    let logExposure: Range
    /// Density above fog at the develop table's output codes 0 and 1, per channel.
    let density: ChannelRange
    let halation: Halation
    /// The layer table, and spektrafilm 0.3.4's grain, the same for every color stock, which
    /// process version 4 renders.
    let grain: Grain
    let stockGrain: StockGrain

    private enum CodingKeys: String, CodingKey {
        case monochrome, logExposure, density, halation, grain, stockGrain
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        monochrome = try container.decodeIfPresent(Bool.self, forKey: .monochrome) ?? false
        logExposure = try container.decode(Range.self, forKey: .logExposure)
        density = try container.decode(ChannelRange.self, forKey: .density)
        halation = try container.decode(Halation.self, forKey: .halation)
        grain = try container.decode(Grain.self, forKey: .grain)
        stockGrain = try container.decode(StockGrain.self, forKey: .stockGrain)
    }
}

/// Light spreading inside the film, ported from spektrafilm's `apply_halation_um`: scatter in
/// the emulsion, a Gaussian core and an exponential tail that keep the light's total, then
/// halation, light reflected off the film base back through it in bounces that widen and
/// fade. It works on the exposure, between the expose and develop tables.
///
/// Two simplifications for speed, both below what shows: the scatter uses the mean of the
/// three channels' widths, with each channel's own core-to-tail weight, and the halation is
/// spread on a smaller copy whose pixels are a quarter of its narrowest bounce, from the light
/// before scatter rather than after.
enum FilmHalation {
    /// spektrafilm's three-Gaussian fit of an exponential: (weight, sigma as a share of the
    /// decay length).
    static let exponentialFit: [(weight: Float, sigma: Float)] = [(0.1633, 0.5360), (0.6496, 1.5236), (0.1870, 2.7684)]
    /// The halation map's pixels, as a share of the first bounce's sigma.
    static let mapPixelsPerSigma: Float = 4

    /// `amount` scales the halation's strength and `scatter`, 0 to 1, blends in the scatter, so
    /// with both at 0 the light stays where it fell (#564).
    static func apply(_ data: FilmData, amount: Float, scatter: Float, to code: CIImage,
                      micrometersPerPixel: Float) -> CIImage {
        guard amount > 0 || scatter > 0, let kernels else { return code }
        let extent = code.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return code }
        let h = data.halation
        let wire = CIVector(x: CGFloat(data.logExposure.min), y: CGFloat(data.logExposure.max))
        guard let exposure = kernels.decode.apply(extent: extent, arguments: [code, wire]) else { return code }

        func blurred(_ image: CIImage, sigma: Float) -> CIImage {
            // Narrower than a third of a pixel, a Gaussian moves almost nothing.
            sigma < 0.33 ? image : image.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma)).cropped(to: image.extent)
        }
        // Without scatter or halation, their blurs are left out: the kernel weighs them by 0.
        let core = scatter > 0 ? blurred(exposure, sigma: mean(h.scatterCoreMicrometers) / micrometersPerPixel) : exposure
        let decay = mean(h.scatterTailMicrometers) / micrometersPerPixel
        let tails = exponentialFit.map { scatter > 0 ? blurred(exposure, sigma: $0.sigma * decay) : exposure }

        // The bounces, each sqrt(k) times wider than the first, on a copy small enough that the
        // first is `mapPixelsPerSigma` of its pixels wide.
        let sigma = mean(h.firstSigmaMicrometers) / micrometersPerPixel
        let shrink = min(CGFloat(mapPixelsPerSigma / max(sigma, 1e-6)), 1)
        let mapRect = CGRect(x: 0, y: 0, width: (extent.width * shrink).rounded(.up), height: (extent.height * shrink).rounded(.up))
        let toMap = CGAffineTransform(translationX: -extent.minX, y: -extent.minY).concatenating(CGAffineTransform(scaleX: shrink, y: shrink))
        let map = (shrink < 1
            ? exposure.clampedToExtent().transformed(by: toMap, highQualityDownsample: true).cropped(to: mapRect)
            : exposure.transformed(by: toMap)).insertingIntermediate(cache: true)
        let bounces = max(1, min(h.bounces, 3))
        var weights = (1...bounces).map { pow(h.bounceDecay, Float($0 - 1)) }
        let total = weights.reduce(0, +)
        weights = weights.map { $0 / total }
        let spread = (1...3).map { k -> CIImage in
            guard k <= bounces, amount > 0 else { return CIImage.empty() }
            let image = blurred(map, sigma: sigma * Float(shrink) * Float(k).squareRoot())
            return image.clampedToExtent().transformed(by: toMap.inverted()).cropped(to: extent)
        }

        let strength = CIVector(x: CGFloat(h.strength[0] * amount), y: CGFloat(h.strength[1] * amount), z: CGFloat(h.strength[2] * amount))
        let tailWeight = CIVector(x: CGFloat(h.scatterTailWeight[0]), y: CGFloat(h.scatterTailWeight[1]), z: CGFloat(h.scatterTailWeight[2]))
        let fit = CIVector(x: CGFloat(exponentialFit[0].weight), y: CGFloat(exponentialFit[1].weight), z: CGFloat(exponentialFit[2].weight))
        let bounceWeights = CIVector(x: CGFloat(weights[0]), y: CGFloat(weights.count > 1 ? weights[1] : 0),
                                     z: CGFloat(weights.count > 2 ? weights[2] : 0))
        return kernels.combine.apply(extent: extent, arguments: [
            exposure, core, tails[0], tails[1], tails[2], spread[0], spread[1], spread[2],
            tailWeight, fit, bounceWeights, strength, min(scatter, 1), wire,
        ]) ?? code
    }

    private static func mean(_ values: [Float]) -> Float { values.reduce(0, +) / Float(max(values.count, 1)) }

    private struct Kernels {
        let decode: CIColorKernel
        let combine: CIColorKernel
    }

    /// Compiled once. `nil` only on a GPU that can't compile Metal at run time, where the film's
    /// halation is then left out rather than failing the whole render.
    private static let kernels: Kernels? = {
        guard let compiled = try? CIKernel.kernels(withMetalString: source),
              let decode = compiled.first(where: { $0.name == "proofFilmExposure" }) as? CIColorKernel,
              let combine = compiled.first(where: { $0.name == "proofFilmHalation" }) as? CIColorKernel
        else { return nil }
        return Kernels(decode: decode, combine: combine)
    }()

    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" {
    namespace coreimage {
        // Log exposure code to exposure.
        [[stitchable]] float4 proofFilmExposure(sample_t code, float2 wire) {
            return float4(exp10(code.rgb * (wire.y - wire.x) + wire.x), code.a);
        }

        [[stitchable]] float4 proofFilmHalation(sample_t exposure, sample_t core, sample_t tail0, sample_t tail1,
                                                sample_t tail2, sample_t bounce0, sample_t bounce1, sample_t bounce2,
                                                float3 tailWeight, float3 fit, float3 bounceWeights, float3 strength,
                                                float scatter, float2 wire) {
            float3 e = exposure.rgb;
            float3 tail = fit.x * tail0.rgb + fit.y * tail1.rgb + fit.z * tail2.rgb;
            float3 scattered = mix(e, (1.0 - tailWeight) * core.rgb + tailWeight * tail, scatter);
            float3 reflected = bounceWeights.x * bounce0.rgb + bounceWeights.y * bounce1.rgb + bounceWeights.z * bounce2.rgb;
            float3 spread = (scattered + strength * reflected) / (1.0 + strength);
            return float4((log10(max(spread, 1e-10)) - wire.x) / (wire.y - wire.x), exposure.a);
        }
    }
    }
    """
}

/// Film grain, ported from spektrafilm's `apply_grain_to_density_layers`: each channel's density
/// is split into its emulsion's three layers, and each layer's developed grains are drawn at
/// random, so the grain follows the negative's density and each layer's grain size, and the
/// print reshapes it. It works on the density, between the develop and print tables.
///
/// The draw is spektrafilm's: of the grains a pixel holds, a Poisson number are seeds, of which
/// a binomial share develop, which together is one Poisson draw. Smaller renders have larger
/// pixels holding more grains, so their grain averages out as the export's does when shrunk.
/// spektrafilm then blurs the whole density by its dye clouds and a final blur; Proof blurs only
/// each layer's grain, by both at once, so the photo itself isn't softened. spektrafilm's
/// micro-structure only shows on pixels under a micrometer, so it's left out.
///
/// The stock's own grain (process version 5) follows spektrafilm's experimental branch: each
/// stock's grains are sized so its film reaches its RMS granularity, and after the final blur
/// the density is sharpened back in the log domain. Proof sharpens only the grain here too. On
/// grain that small next to the density, that sharpening is a plain unsharp mask of the grain,
/// so the filter is one Gaussian less a share of a wider one. To stay within a frame while a
/// slider moves, the stock's grain draws all three layers in one pass and blurs them together,
/// by the coarsest layer's blur in each channel. Process version 5 blurred every channel by their
/// mean, which the cine stocks (#393), whose blue grains are several times the size of their red,
/// showed to soften the red and green grain and leave the blue too coarse.
enum FilmGrain {
    /// Which grain a render draws: the stock's own; the stock's own blurred alike in every
    /// channel, for edits saved at process version 5; or spektrafilm 0.3.4's for edits saved at
    /// process version 4.
    enum Model: Sendable {
        case stock, stockVersion5, version4

        /// The grain an edit saved at `processVersion` renders.
        init(processVersion: Int) {
            self = processVersion >= 6 ? .stock : processVersion == 5 ? .stockVersion5 : .version4
        }
    }

    /// Grain settings in the one shape both models fit.
    private struct Settings {
        /// [channel]: a grain's area in the coarsest layer, which `layerScale` scales per layer.
        let channelArea: [Float]
        let layerScale: [Float]
        let densityMin: [Float]
        let uniformity: [Float]
        let blurPixels: Float
        let dyeCloudBlur: Float
        let sharpenSigma: Float
        let sharpenAmount: Float

        init(_ data: FilmData, _ model: Model) {
            switch (model, data.grain.version4) {
            case (.version4, let g?):
                channelArea = g.particleScale.map { g.particleAreaSquareMicrometers * $0 }
                layerScale = g.particleScaleLayers
                densityMin = g.densityMin
                uniformity = g.uniformity
                blurPixels = g.blurPixels
                dyeCloudBlur = g.dyeCloudBlur
                sharpenSigma = 0
                sharpenAmount = 0
            default:
                let s = data.stockGrain
                channelArea = s.particleAreaSquareMicrometers
                layerScale = s.particleScaleLayers
                densityMin = s.densityMin
                uniformity = s.uniformity
                blurPixels = s.blurPixels
                dyeCloudBlur = s.dyeCloudBlur
                sharpenSigma = s.sharpenSigmaPixels
                sharpenAmount = s.sharpenAmount
            }
        }
    }

    static func apply(_ data: FilmData, model: Model = .stock, amount: Float, to code: CIImage,
                      micrometersPerPixel: Float) -> CIImage {
        guard amount > 0, let kernels else { return code }
        let extent = code.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return code }
        if data.monochrome {
            return monochrome(data, amount: amount, to: code, micrometersPerPixel: micrometersPerPixel, kernels: kernels)
        }
        // A stock without 0.3.4's grain has only its own.
        let model = model == .version4 && data.grain.version4 == nil ? .stock : model
        let g = data.grain
        let settings = Settings(data, model)
        let pixelArea = micrometersPerPixel * micrometersPerPixel

        // Per layer and channel: the layer's most density, its share of fog, and its grains per pixel.
        var densityMax = [[Float]](), fog = [[Float]](), grains = [[Float]](), clouds = [[Float]]()
        for layer in 0..<3 {
            var maxes = [Float](), fogs = [Float](), counts = [Float](), cloud = [Float]()
            for channel in 0..<3 {
                let total = (0..<3).reduce(Float(0)) { $0 + g.layerDensityMax[$1][channel] }
                let share = g.layerDensityMax[layer][channel] / max(total, 1e-6)
                let layerFog = share * settings.densityMin[channel]
                let count = pixelArea * share / (settings.channelArea[channel] * settings.layerScale[layer])
                maxes.append(g.layerDensityMax[layer][channel] + layerFog)
                fogs.append(layerFog)
                counts.append(max(count, 1e-6))
                // spektrafilm's dye cloud blur: in pixels, by the square root of a grain's density.
                // Its setting is named in micrometers, but spektrafilm uses it as this factor.
                cloud.append(settings.dyeCloudBlur * (maxes[channel] / counts[channel]).squareRoot())
            }
            clouds.append(cloud)
            densityMax.append(maxes)
            fog.append(fogs)
            grains.append(counts)
        }

        // The layer table: a row per channel, a column per sample, a layer per color component.
        let samples = g.layerTable[0][0].count
        var table = [Float](repeating: 0, count: samples * 3 * 4)
        for channel in 0..<3 {
            for sample in 0..<samples {
                for layer in 0..<3 { table[(channel * samples + sample) * 4 + layer] = g.layerTable[channel][layer][sample] }
            }
        }
        let lookup = CIImage(bitmapData: table.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: samples * 16,
                             size: CGSize(width: samples, height: 3), format: .RGBAf, colorSpace: nil)
        let lookupExtent = lookup.extent

        func vector(_ v: [Float]) -> CIVector { CIVector(x: CGFloat(v[0]), y: CGFloat(v[1]), z: CGFloat(v[2])) }
        let low = vector(data.density.min), span = vector(zip(data.density.max, data.density.min).map { $0 - $1 })
        let blur = settings.blurPixels, sharpen = settings.sharpenSigma

        if model != .version4 {
            // All three layers drawn in one pass and blurred together, by the coarsest layer's
            // blur, which carries most of the grain. The finer layers' dye clouds are smaller, so
            // spektrafilm blurs them less: each finer layer's grain is drawn stronger by as much
            // as its own filter would have kept more of it. On the still stocks the clouds are a
            // few hundredths of a pixel beside the 0.89-pixel blur, and this changes little; on
            // the cine stocks' coarse blue grain they are over a pixel.
            let layerSigmas = clouds.map { $0.map { ($0 * $0 + blur * blur).squareRoot() } }
            var sigma = layerSigmas[0]
            if model == .stockVersion5 { sigma = Array(repeating: sigma.reduce(0, +) / 3, count: 3) }
            let wideSigma = sigma.map { ($0 * $0 + sharpen * sharpen).squareRoot() }
            let radius = min(Self.maximumRadius, (3 * wideSigma.max()! + 0.5).rounded(.down))
            let reach = CGFloat(radius)
            let gains = layerSigmas.map { layer in
                (0..<3).map { c -> Float in
                    guard model == .stock else { return 1 }
                    let own = Self.keptVariance(sigma: layer[c], sharpen: sharpen, amount: settings.sharpenAmount, radius: radius)
                    let shared = Self.keptVariance(sigma: sigma[c], sharpen: sharpen, amount: settings.sharpenAmount, radius: radius)
                    return (own / shared).squareRoot()
                }
            }
            guard let noise = kernels.layers.apply(extent: extent, roiCallback: { index, rect in
                index == 0 ? rect : lookupExtent
            }, arguments: [
                code, lookup, Float(samples), vector(g.layerTableTop), low, span, vector(settings.uniformity),
                vector(densityMax[0]), vector(densityMax[1]), vector(densityMax[2]),
                vector(fog[0]), vector(fog[1]), vector(fog[2]), vector(grains[0]), vector(grains[1]), vector(grains[2]),
                vector(gains[0]), vector(gains[1]), vector(gains[2]),
            ]) else { return code }
            // The two Gaussians are each a blur along rows and then along columns, which is the
            // same as the square window, at 2r + 1 samples a pass instead of (2r + 1)².
            let drawn = noise.insertingIntermediate(cache: false).clampedToExtent()
            func rows(_ s: [Float]) -> CIImage? {
                kernels.rows.apply(extent: extent.insetBy(dx: 0, dy: -reach), roiCallback: { _, rect in
                    rect.insetBy(dx: -reach, dy: 0)
                }, arguments: [drawn, vector(s), radius])?.clampedToExtent()
            }
            guard let narrow = rows(sigma), let wide = rows(wideSigma) else { return code }
            return kernels.sharpen.apply(extent: extent, roiCallback: { index, rect in
                index == 0 ? rect : rect.insetBy(dx: 0, dy: -reach)
            }, arguments: [code, narrow, wide, vector(sigma), vector(wideSigma), settings.sharpenAmount, radius, span, amount]) ?? code
        }

        // One grain image per layer, its channels in its color components.
        var noises = [CIImage]()
        for layer in 0..<3 {
            guard let noise = kernels.noise.apply(extent: extent, roiCallback: { index, rect in
                index == 0 ? rect : lookupExtent
            }, arguments: [
                code, lookup, Float(samples), vector(g.layerTableTop), low, span, vector(settings.uniformity), Float(layer),
                vector(densityMax[layer]), vector(fog[layer]), vector(grains[layer]),
            ]) else { return code }
            noises.append(noise.clampedToExtent())
        }
        // Each layer's blur: its dye clouds' and the final one together, sampled as spektrafilm's
        // small Gaussian filter is, out to three sigmas. Core Image's blur is smoother at this
        // size and would take a fifth of the grain away.
        let sigmas = clouds.map { $0.map { ($0 * $0 + blur * blur).squareRoot() } }
        let radius = min(Self.maximumRadius, (3 * (sigmas.joined().max() ?? 0) + 0.5).rounded(.down))
        let reach = CGFloat(radius)
        return kernels.add.apply(extent: extent, roiCallback: { index, rect in
            index == 0 ? rect : rect.insetBy(dx: -reach, dy: -reach)
        }, arguments: [code, noises[0], noises[1], noises[2], vector(sigmas[0]), vector(sigmas[1]), vector(sigmas[2]),
                       radius, span, amount]) ?? code
    }

    /// A black-and-white stock's grain (#391): one silver layer's grains, drawn once from the
    /// film's one channel through up to four sublayers and added to every channel alike, so the
    /// grain has no color. Otherwise as the stock's own grain: one pass for all the sublayers,
    /// each finer one drawn stronger by as much as its own narrower filter would keep, then the
    /// blur and the sharpening. Black-and-white stocks came after process version 6, so there is
    /// no earlier model to keep.
    private static func monochrome(_ data: FilmData, amount: Float, to code: CIImage, micrometersPerPixel: Float,
                                   kernels: Kernels) -> CIImage {
        let extent = code.extent
        let g = data.grain, s = data.stockGrain
        let layerCount = min(g.layerDensityMax.count, 4, s.particleScaleLayers.count)
        let pixelArea = micrometersPerPixel * micrometersPerPixel
        let total = (0..<layerCount).reduce(Float(0)) { $0 + g.layerDensityMax[$1][0] }
        var densityMax = [Float](repeating: 1, count: 4), fog = [Float](repeating: 0, count: 4)
        var grains = [Float](repeating: 1, count: 4), sigmas = [Float](repeating: 0, count: 4)
        for layer in 0..<layerCount {
            let share = g.layerDensityMax[layer][0] / max(total, 1e-6)
            fog[layer] = share * s.densityMin[0]
            densityMax[layer] = g.layerDensityMax[layer][0] + fog[layer]
            grains[layer] = max(pixelArea * share / (s.particleAreaSquareMicrometers[0] * s.particleScaleLayers[layer]), 1e-6)
            // spektrafilm's dye cloud blur, as for a color stock's layers.
            let cloud = s.dyeCloudBlur * (densityMax[layer] / grains[layer]).squareRoot()
            sigmas[layer] = (cloud * cloud + s.blurPixels * s.blurPixels).squareRoot()
        }
        let sigma = sigmas[0], sharpen = s.sharpenSigmaPixels
        let wideSigma = (sigma * sigma + sharpen * sharpen).squareRoot()
        let radius = min(Self.maximumRadius, (3 * wideSigma + 0.5).rounded(.down))
        let reach = CGFloat(radius)
        let shared = Self.keptVariance(sigma: sigma, sharpen: sharpen, amount: s.sharpenAmount, radius: radius)
        // 0 marks a sublayer the stock doesn't have.
        let gains = (0..<4).map { layer -> Float in
            guard layer < layerCount else { return 0 }
            return (Self.keptVariance(sigma: sigmas[layer], sharpen: sharpen, amount: s.sharpenAmount, radius: radius) / shared).squareRoot()
        }

        // The layer table: one row, a column per sample, a layer per color component.
        let samples = g.layerTable[0][0].count
        var table = [Float](repeating: 0, count: samples * 4)
        for sample in 0..<samples {
            for layer in 0..<layerCount { table[sample * 4 + layer] = g.layerTable[0][layer][sample] }
        }
        let lookup = CIImage(bitmapData: table.withUnsafeBufferPointer { Data(buffer: $0) }, bytesPerRow: samples * 16,
                             size: CGSize(width: samples, height: 1), format: .RGBAf, colorSpace: nil)
        let lookupExtent = lookup.extent
        func four(_ v: [Float]) -> CIVector { CIVector(x: CGFloat(v[0]), y: CGFloat(v[1]), z: CGFloat(v[2]), w: CGFloat(v[3])) }
        func three(_ v: Float) -> CIVector { CIVector(x: CGFloat(v), y: CGFloat(v), z: CGFloat(v)) }
        let span = data.density.max[0] - data.density.min[0]
        guard let noise = kernels.mono.apply(extent: extent, roiCallback: { index, rect in
            index == 0 ? rect : lookupExtent
        }, arguments: [
            code, lookup, Float(samples), g.layerTableTop[0], data.density.min[0], span, s.uniformity[0],
            four(densityMax), four(fog), four(grains), four(gains),
        ]) else { return code }
        let drawn = noise.insertingIntermediate(cache: false).clampedToExtent()
        func rows(_ s: Float) -> CIImage? {
            kernels.rows.apply(extent: extent.insetBy(dx: 0, dy: -reach), roiCallback: { _, rect in
                rect.insetBy(dx: -reach, dy: 0)
            }, arguments: [drawn, three(s), radius])?.clampedToExtent()
        }
        guard let narrow = rows(sigma), let wide = rows(wideSigma) else { return code }
        return kernels.sharpen.apply(extent: extent, roiCallback: { index, rect in
            index == 0 ? rect : rect.insetBy(dx: 0, dy: -reach)
        }, arguments: [code, narrow, wide, three(sigma), three(wideSigma), s.sharpenAmount, radius, three(span), amount]) ?? code
    }

    /// The widest blur, in pixels either side; the grain's, with its sharpening, is under 2 at
    /// any render size.
    static let maximumRadius: Float = 4

    /// The share of independent grain's variance the stock's grain filter keeps: the sum of the
    /// squared weights of the Gaussian of `sigma` sharpened by `amount` of a wider one, as the
    /// rows and sharpen kernels apply it within `radius`.
    static func keptVariance(sigma: Float, sharpen: Float, amount: Float, radius: Float) -> Float {
        let r = Int(radius)
        func gaussian(_ s: Float) -> [Float] {
            let w = (-r...r).map { exp(-0.5 * Float($0 * $0) / max(s * s, 1e-6)) }
            let total = w.reduce(0, +)
            return w.map { $0 / total }
        }
        let narrow = gaussian(sigma), wide = gaussian((sigma * sigma + sharpen * sharpen).squareRoot())
        var sum: Float = 0
        for y in 0..<narrow.count {
            for x in 0..<narrow.count {
                let h = (1 + amount) * narrow[x] * narrow[y] - amount * wide[x] * wide[y]
                sum += h * h
            }
        }
        return sum
    }

    private struct Kernels {
        let noise: CIKernel
        let add: CIKernel
        let layers: CIKernel
        let rows: CIKernel
        let sharpen: CIKernel
        let mono: CIKernel
    }

    /// Compiled once. `nil` only on a GPU that can't compile Metal at run time, where the film's
    /// grain is then left out rather than failing the whole render.
    private static let kernels: Kernels? = {
        guard let compiled = try? CIKernel.kernels(withMetalString: source),
              let noise = compiled.first(where: { $0.name == "proofFilmGrain" }),
              let add = compiled.first(where: { $0.name == "proofFilmGrainAdd" }),
              let layers = compiled.first(where: { $0.name == "proofFilmGrainLayers" }),
              let rows = compiled.first(where: { $0.name == "proofFilmGrainRows" }),
              let sharpen = compiled.first(where: { $0.name == "proofFilmGrainSharpen" }),
              let mono = compiled.first(where: { $0.name == "proofFilmGrainMono" })
        else { return nil }
        return Kernels(noise: noise, add: add, layers: layers, rows: rows, sharpen: sharpen, mono: mono)
    }()

    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" {
    namespace coreimage {
        // PCG hash, from Jarzynski and Olano, "Hash Functions for GPU Rendering" (2020).
        static uint pcg(uint v) {
            uint state = v * 747796405u + 2891336453u;
            uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
            return (word >> 22u) ^ word;
        }

        // Uniform in (0, 1), never 0, for the logarithm below.
        static float uniform(int2 cell, uint stream) {
            return (float(pcg(uint(cell.x) ^ pcg(uint(cell.y) ^ pcg(stream))) >> 8) + 0.5) / 16777216.0;
        }

        // A Poisson draw: by inversion while the mean is small, where its steps show, and from
        // the normal it approaches above that, as spektrafilm's fast_poisson does.
        static float poisson(float mean, int2 cell, uint stream) {
            float u = uniform(cell, stream);
            if (mean < 20.0) {
                float p = exp(-mean), cdf = p, k = 0.0;
                for (int i = 0; i < 64 && u > cdf; i++) {
                    k += 1.0;
                    p *= mean / k;
                    cdf += p;
                }
                return k;
            }
            float z = sqrt(-2.0 * log(u)) * cos(6.2831853 * uniform(cell, stream + 1000u));
            return max(0.0, floor(mean + sqrt(mean) * z + 0.5));
        }

        static float layerDensity(coreimage::sampler table, float density, float top, float samples, int channel, int layer) {
            float index = clamp(density / top, 0.0, 1.0) * (samples - 1.0);
            // The table's first row in memory, the red channel's, is the image's top row.
            return table.sample(table.transform(float2(index + 0.5, 2.5 - float(channel))))[layer];
        }

        // One layer's grain in each channel: its developed density, drawn grain by grain, less
        // the density it averages to.
        [[stitchable]] float4 proofFilmGrain(coreimage::sampler code, coreimage::sampler table, float samples, float3 top,
                                             float3 low, float3 span, float3 uniformity, float layer,
                                             float3 dmax, float3 fog, float3 n, destination dest) {
            float3 density = code.sample(code.coord()).rgb * span + low;
            int2 cell = int2(floor(dest.coord()));
            int l = int(layer);
            float3 noise = 0.0;
            for (int channel = 0; channel < 3; channel++) {
                float d = layerDensity(table, density[channel], top[channel], samples, channel, l) + fog[channel];
                float p = clamp(d / dmax[channel], 1e-6, 1.0 - 1e-6);
                float saturation = 1.0 - p * uniformity[channel] * (1.0 - 1e-6);
                float developed = poisson(n[channel] * p / saturation, cell, uint(channel * 3 + l) * 2u);
                noise[channel] = developed * (dmax[channel] / n[channel]) * saturation - p * dmax[channel];
            }
            return float4(noise, 1.0);
        }

        static float3 blurred(coreimage::sampler noise, float2 center, float3 sigma, float radius) {
            float3 sum = 0.0, weights = 0.0;
            float3 scale = -0.5 / max(sigma * sigma, 1e-6);
            for (float dy = -radius; dy <= radius; dy += 1.0) {
                for (float dx = -radius; dx <= radius; dx += 1.0) {
                    float3 w = exp((dx * dx + dy * dy) * scale);
                    sum += w * noise.sample(noise.transform(center + float2(dx, dy))).rgb;
                    weights += w;
                }
            }
            return sum / weights;
        }

        // The layers' grain, each blurred by its own sigma per channel, added to the density code.
        [[stitchable]] float4 proofFilmGrainAdd(coreimage::sampler code, coreimage::sampler noise0, coreimage::sampler noise1,
                                                coreimage::sampler noise2, float3 sigma0, float3 sigma1, float3 sigma2,
                                                float radius, float3 span, float amount, destination dest) {
            float4 c = code.sample(code.coord());
            float2 center = dest.coord();
            float3 grain = blurred(noise0, center, sigma0, radius) + blurred(noise1, center, sigma1, radius)
                + blurred(noise2, center, sigma2, radius);
            return float4(c.rgb + amount * grain / span, c.a);
        }

        // The stock's grain: every layer's grain in each channel, drawn as proofFilmGrain draws
        // one layer's, with the table read once per channel for all three layers. A layer whose
        // mean is large enough for poisson to take its normal draw joins one normal draw for all
        // such layers: normals add, so it has their summed variance, at a third of the work.
        [[stitchable]] float4 proofFilmGrainLayers(coreimage::sampler code, coreimage::sampler table, float samples, float3 top,
                                                   float3 low, float3 span, float3 uniformity,
                                                   float3 dmax0, float3 dmax1, float3 dmax2, float3 fog0, float3 fog1, float3 fog2,
                                                   float3 n0, float3 n1, float3 n2, float3 gain0, float3 gain1, float3 gain2,
                                                   destination dest) {
            float3 density = code.sample(code.coord()).rgb * span + low;
            int2 cell = int2(floor(dest.coord()));
            float3 dmax[3] = {dmax0, dmax1, dmax2}, fog[3] = {fog0, fog1, fog2}, n[3] = {n0, n1, n2};
            float3 gain[3] = {gain0, gain1, gain2};
            float3 noise = 0.0;
            for (int channel = 0; channel < 3; channel++) {
                float index = clamp(density[channel] / top[channel], 0.0, 1.0) * (samples - 1.0);
                float4 layers = table.sample(table.transform(float2(index + 0.5, 2.5 - float(channel))));
                float variance = 0.0;
                for (int l = 0; l < 3; l++) {
                    float m = dmax[l][channel], count = n[l][channel];
                    float p = clamp((layers[l] + fog[l][channel]) / m, 1e-6, 1.0 - 1e-6);
                    float saturation = 1.0 - p * uniformity[channel] * (1.0 - 1e-6);
                    float mean = count * p / saturation, weight = (m / count) * saturation * gain[l][channel];
                    if (mean < 20.0) {
                        noise[channel] += (poisson(mean, cell, uint(channel * 3 + l) * 2u) - mean) * weight;
                    } else {
                        variance += weight * weight * mean;
                    }
                }
                if (variance > 0.0) {
                    uint stream = 100u + uint(channel) * 2u;
                    float z = sqrt(-2.0 * log(uniform(cell, stream))) * cos(6.2831853 * uniform(cell, stream + 1u));
                    noise[channel] += sqrt(variance) * z;
                }
            }
            return float4(noise, 1.0);
        }

        // A black-and-white stock's grain: up to four sublayers of the film's one channel, drawn
        // as proofFilmGrainLayers draws a channel's, the same in every channel. A gain of 0
        // marks a sublayer the stock doesn't have.
        [[stitchable]] float4 proofFilmGrainMono(coreimage::sampler code, coreimage::sampler table, float samples, float top,
                                                 float low, float span, float uniformity,
                                                 float4 dmax, float4 fog, float4 n, float4 gain, destination dest) {
            float density = code.sample(code.coord()).r * span + low;
            int2 cell = int2(floor(dest.coord()));
            float index = clamp(density / top, 0.0, 1.0) * (samples - 1.0);
            float4 layers = table.sample(table.transform(float2(index + 0.5, 0.5)));
            float noise = 0.0, variance = 0.0;
            for (int l = 0; l < 4; l++) {
                if (gain[l] <= 0.0) { continue; }
                float p = clamp((layers[l] + fog[l]) / dmax[l], 1e-6, 1.0 - 1e-6);
                float saturation = 1.0 - p * uniformity * (1.0 - 1e-6);
                float mean = n[l] * p / saturation, weight = (dmax[l] / n[l]) * saturation * gain[l];
                if (mean < 20.0) {
                    noise += (poisson(mean, cell, uint(l) * 2u) - mean) * weight;
                } else {
                    variance += weight * weight * mean;
                }
            }
            if (variance > 0.0) {
                float z = sqrt(-2.0 * log(uniform(cell, 100u))) * cos(6.2831853 * uniform(cell, 101u));
                noise += sqrt(variance) * z;
            }
            return float4(noise, noise, noise, 1.0);
        }

        // The stock's grain blurred along its rows by a Gaussian of sigma per channel.
        [[stitchable]] float4 proofFilmGrainRows(coreimage::sampler noise, float3 sigma, float radius, destination dest) {
            float2 center = dest.coord();
            float3 scale = -0.5 / max(sigma * sigma, 1e-6);
            float3 sum = 0.0;
            float3 weights = 0.0;
            for (float dx = -radius; dx <= radius; dx += 1.0) {
                float3 w = exp(dx * dx * scale);
                sum += w * noise.sample(noise.transform(center + float2(dx, 0.0))).rgb;
                weights += w;
            }
            return float4(sum / weights, 1.0);
        }

        // The stock's grain, blurred along its rows by sigma (narrow) and by wideSigma (wide), now
        // blurred along its columns and unsharp masked: (1 + sharpenAmount) of the narrow blur
        // less sharpenAmount of the wide one, added to the density code.
        [[stitchable]] float4 proofFilmGrainSharpen(coreimage::sampler code, coreimage::sampler narrow, coreimage::sampler wide,
                                                    float3 sigma, float3 wideSigma, float sharpenAmount, float radius,
                                                    float3 span, float amount, destination dest) {
            float4 c = code.sample(code.coord());
            float2 center = dest.coord();
            float3 scale = -0.5 / max(sigma * sigma, 1e-6), wideScale = -0.5 / max(wideSigma * wideSigma, 1e-6);
            float3 sum = 0.0, wideSum = 0.0;
            float3 weights = 0.0, wideWeights = 0.0;
            for (float dy = -radius; dy <= radius; dy += 1.0) {
                float2 at = center + float2(0.0, dy);
                float3 w = exp(dy * dy * scale), ww = exp(dy * dy * wideScale);
                sum += w * narrow.sample(narrow.transform(at)).rgb;
                weights += w;
                wideSum += ww * wide.sample(wide.transform(at)).rgb;
                wideWeights += ww;
            }
            float3 grain = (1.0 + sharpenAmount) * sum / weights - sharpenAmount * wideSum / wideWeights;
            return float4(c.rgb + amount * grain / span, c.a);
        }
    }
    }
    """
}
