import CoreImage
import Foundation
import Metal

/// A diffusion filter on the lens, saved in `EditRecipe.diffusion` (decision 0073): the soft glow
/// around highlights, lifted shadows and lower contrast of a Pro-Mist or similar filter.
public struct DiffusionFilter: Codable, Hashable, Sendable {
    /// A family of filters, by spektrafilm's name for it. One this Proof doesn't know, as a newer
    /// Proof may add, decodes and is kept, but renders as no filter.
    public struct Kind: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public var id: String { rawValue }

        public static let glimmerglass = Kind(rawValue: "glimmerglass")
        public static let blackProMist = Kind(rawValue: "black_pro_mist")
        public static let proMist = Kind(rawValue: "pro_mist")
        public static let cineBloom = Kind(rawValue: "cinebloom")

        /// The filters the menu lists, from the tightest glow to the widest.
        public static let all: [Kind] = [.glimmerglass, .blackProMist, .proMist, .cineBloom]

        /// The menu's name for the filter, or its saved name for one this version doesn't know.
        public var name: String {
            switch self {
            case .glimmerglass: "Glimmerglass"
            case .blackProMist: "Black Pro-Mist"
            case .proMist: "Pro-Mist"
            case .cineBloom: "CineBloom"
            default: rawValue
            }
        }
    }

    /// The grades filters are sold in, which the Strength control offers, with their names.
    public static let grades: [(strength: Double, title: String)] = [(0.125, "1/8"), (0.25, "1/4"), (0.5, "1/2"), (1, "1"), (2, "2")]
    /// Strengths that render differently. Below 1/8 the filter deflects as much light as at 1/8.
    public static let strengthRange = 0.0...2.0

    public var kind: Kind
    /// The filter's grade, as sold: 1/8 is 0.125, 2 is 2. At 0 the filter does nothing.
    public var strength: Double

    private enum CodingKeys: String, CodingKey {
        case kind = "filter"
        case strength
    }

    /// Half grade, Negs' default, to start.
    public init(_ kind: Kind, strength: Double = 0.5) {
        self.kind = kind
        self.strength = strength
    }

    /// A missing strength, which only a hand-edited sidecar can leave out, reads as half grade.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 0.5
    }
}

/// The lens diffusion filter, ported from spektrafilm's `apply_diffusion_filter_um` (v0.3.2) as
/// Negs has it (github.com/noahhaasis/negs, commit 91bf26d,
/// `crates/spektrafilm-model/src/diffusion.rs`, GPL-3.0). The filter deflects a share of the light,
/// which grows with its grade; the rest passes as it was. The deflected light spreads by a sum of
/// exponentials in three groups, a core, a halo and a wide bloom, each family's own. The halo is
/// tinted by moving each channel's light between its narrow and wide parts. It works in linear
/// light on the whole photo before the crop, as the light reached the film, before halation and the
/// film stage, and it keeps the light's total.
///
/// Each exponential is spektrafilm's three-Gaussian fit, as Negs' GPU path has it. For speed, each
/// Gaussian's share is split between the two nearest of a fixed set of widths, √2 apart, and each
/// width is blurred on a copy halved as often as keeps it 2 to 4 of its pixels wide, so a wide glow
/// costs no more than a narrow one. Halo warmth, the groups' sizes and shares and the spread's
/// scale are left at each family's own (decision 0073).
enum LensDiffusion {
    /// A group of exponentials: `count` decay lengths spaced evenly in log from `lambda / spread`
    /// to `lambda * spread`, in micrometers on the film. `alpha` is the bloom's power-law tail.
    struct Group {
        let lambda: Double
        let spread: Double
        let count: Int
        let alpha: Double
    }

    /// A family's spread: its three groups, their shares, the halo's warmth and how much light the
    /// family deflects beside the others at the same grade.
    struct Shape {
        let core: Group
        let halo: Group
        let bloom: Group
        let coreWeight: Double
        let haloWeight: Double
        let bloomWeight: Double
        let haloWarmth: Double
        let gain: Double
    }

    static func shape(of kind: DiffusionFilter.Kind) -> Shape? {
        switch kind {
        case .glimmerglass:
            Shape(core: Group(lambda: 10, spread: 1.5, count: 2, alpha: 0),
                  halo: Group(lambda: 50, spread: 2, count: 3, alpha: 0),
                  bloom: Group(lambda: 260, spread: 2.5, count: 4, alpha: 3.2),
                  coreWeight: 0.60, haloWeight: 0.30, bloomWeight: 0.10, haloWarmth: 0, gain: 0.65)
        case .blackProMist:
            Shape(core: Group(lambda: 16, spread: 1.5, count: 2, alpha: 0),
                  halo: Group(lambda: 95, spread: 2, count: 3, alpha: 0),
                  bloom: Group(lambda: 380, spread: 2.5, count: 4, alpha: 3.5),
                  coreWeight: 0.40, haloWeight: 0.47, bloomWeight: 0.13, haloWarmth: 0.65, gain: 0.75)
        case .proMist:
            Shape(core: Group(lambda: 14, spread: 1.5, count: 2, alpha: 0),
                  halo: Group(lambda: 150, spread: 2, count: 3, alpha: 0),
                  bloom: Group(lambda: 650, spread: 2.5, count: 4, alpha: 2.9),
                  coreWeight: 0.28, haloWeight: 0.42, bloomWeight: 0.30, haloWarmth: 0.40, gain: 1.05)
        case .cineBloom:
            Shape(core: Group(lambda: 20, spread: 1.5, count: 2, alpha: 0),
                  halo: Group(lambda: 200, spread: 2, count: 3, alpha: 0),
                  bloom: Group(lambda: 1000, spread: 2.5, count: 4, alpha: 2.5),
                  coreWeight: 0.22, haloWeight: 0.30, bloomWeight: 0.48, haloWarmth: 0.85, gain: 1.00)
        default: nil
        }
    }

    /// spektrafilm's share of light deflected at each grade, before the family's gain; between
    /// grades it is interpolated in log2 of the grade, and held at either end.
    static let gradeFractions: [(grade: Double, fraction: Double)] = [(0.125, 0.10), (0.25, 0.20), (0.5, 0.35), (1, 0.55), (2, 0.75)]

    /// How the halo's warmth moves each channel's light: red and a little green to the wide part,
    /// blue to the narrow.
    static let warmthAxis = SIMD3<Double>(1.30, 0.15, -1.45)

    /// spektrafilm's three-Gaussian fit of an exponential, as `FilmHalation` uses it.
    static let exponentialFit: [(weight: Double, sigma: Double)] = [(0.1633, 0.5360), (0.6496, 1.5236), (0.1870, 2.7684)]

    /// The share of light the filter deflects, 0 to 0.99.
    static func deflected(strength: Double, gain: Double) -> Double {
        guard strength > 0 else { return 0 }
        let x = log2(max(strength, 1e-6))
        let points = gradeFractions.map { (x: log2($0.grade), y: $0.fraction) }
        var fraction = points.last!.y
        if x <= points[0].x {
            fraction = points[0].y
        } else if let i = points.firstIndex(where: { x <= $0.x }) {
            let t = (x - points[i - 1].x) / (points[i].x - points[i - 1].x)
            fraction = points[i - 1].y + t * (points[i].y - points[i - 1].y)
        }
        return min(max(fraction * gain, 0), 0.99)
    }

    /// The group's decay lengths and their shares, which add to 1.
    static func expand(_ group: Group, isBloom: Bool) -> [(lambda: Double, weight: Double)] {
        let n = max(group.count, 1)
        guard n > 1, group.spread > 1 else { return [(group.lambda, 1)] }
        let low = log(group.lambda / group.spread), high = log(group.lambda * group.spread)
        let lambdas = (0..<n).map { exp(low + (high - low) * Double($0) / Double(n - 1)) }
        let weights = lambdas.map { isBloom ? pow($0, 2 - group.alpha) : 1 }
        let total = weights.reduce(0, +)
        return zip(lambdas, weights).map { ($0, $1 / total) }
    }

    /// Each channel's shares of the halo's parts: the light moved along `warmthAxis` from one end
    /// to the other, each channel's total kept.
    static func haloWeights(_ weights: [Double], warmth: Double) -> [SIMD3<Double>] {
        let n = weights.count
        guard n > 1 else { return weights.map { SIMD3(repeating: $0) } }
        let warmth = min(max(warmth, -1.5), 1.5)
        let total = weights.reduce(0, +)
        var g = (0..<n).map { -1 + 2 * Double($0) / Double(n - 1) }
        let mean = zip(g, weights).map(*).reduce(0, +) / total
        g = g.map { $0 - mean }
        var result = [SIMD3<Double>](repeating: .zero, count: n)
        for c in 0..<3 {
            let raw = (0..<n).map { max(weights[$0] * (1 + warmth * warmthAxis[c] * g[$0]), 0) }
            let sum = raw.reduce(0, +)
            for k in 0..<n { result[k][c] = sum > 0 ? raw[k] * total / sum : weights[k] }
        }
        return result
    }

    /// The spread as exponentials: each one's decay length in micrometers and its share of each
    /// channel's light. Each channel's shares add to 1.
    static func exponentials(_ shape: Shape) -> [(lambda: Double, weight: SIMD3<Double>)] {
        let core = expand(shape.core, isBloom: false)
        let halo = expand(shape.halo, isBloom: false)
        let bloom = expand(shape.bloom, isBloom: true)
        let haloPerChannel = haloWeights(halo.map(\.weight), warmth: shape.haloWarmth)
        return core.map { ($0.lambda, SIMD3(repeating: shape.coreWeight * $0.weight)) }
            + zip(halo, haloPerChannel).map { ($0.lambda, shape.haloWeight * $1) }
            + bloom.map { ($0.lambda, SIMD3(repeating: shape.bloomWeight * $0.weight)) }
    }

    /// The narrowest of the widths the Gaussians are split between, in pixels. A Gaussian
    /// narrower than this moves almost nothing, so its share stays where it fell.
    static let narrowestSigma: Double = 0.5

    /// The spread as blurs at the fixed widths `narrowestSigma · √2ⁱ`, by `i`, with the share that
    /// stays where it fell. Each channel's shares add to 1.
    static func blurs(_ shape: Shape, micrometersPerPixel: Double) -> (unspread: SIMD3<Double>, widths: [Int: SIMD3<Double>]) {
        var unspread = SIMD3<Double>.zero
        var widths: [Int: SIMD3<Double>] = [:]
        for exponential in exponentials(shape) {
            for fit in exponentialFit {
                let weight = exponential.weight * fit.weight
                let sigma = fit.sigma * exponential.lambda / micrometersPerPixel
                guard sigma > narrowestSigma else {
                    unspread += weight
                    continue
                }
                // Between the two nearest widths, by where it falls between them in log.
                let position = 2 * log2(sigma / narrowestSigma)
                let lower = Int(position.rounded(.down))
                let share = position - Double(lower)
                widths[lower, default: .zero] += (1 - share) * weight
                widths[lower + 1, default: .zero] += share * weight
            }
        }
        // The fit's shares add to 0.9999; the rest goes to every part alike.
        let total = widths.values.reduce(unspread, +)
        return (unspread / total, widths.mapValues { $0 / total })
    }

    /// Applies `filter` to `image`, which is in linear light and is the whole photo before the
    /// crop, at the render's scale: the spread is sized on a 35 mm frame against its long edge, as
    /// the film's grain and halation are. Without a filter, at strength 0 or for a family this Proof
    /// doesn't know, the image is returned as it came. With `cache`, the spread is kept for
    /// `input`, the recipe as far as it sets the image under the filter, decoded at `scale`.
    static func apply(_ filter: DiffusionFilter?, to image: CIImage,
                      cache: (cache: DiffusionCache, input: EditRecipe, scale: Float)? = nil) -> CIImage {
        guard let filter, let shape = shape(of: filter.kind), let kernels else { return image }
        let strength = min(max(filter.strength, DiffusionFilter.strengthRange.lowerBound), DiffusionFilter.strengthRange.upperBound)
        let deflected = deflected(strength: strength, gain: shape.gain)
        guard deflected > 0 else { return image }
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return image }
        let micrometersPerPixel = Double(FilmData.frameMicrometers) / Double(max(extent.width, extent.height))
        let (unspread, widths) = blurs(shape, micrometersPerPixel: micrometersPerPixel)

        // Each width is blurred on the copy halved `level` times, where it is 2 to 4 pixels wide,
        // or on the photo itself below 4 pixels. A copy is kept at least `smallestCopy` pixels
        // across; a width too large for it is blurred there by more pixels.
        func level(_ index: Int) -> Int {
            let sigma = narrowestSigma * pow(2, Double(index) / 2)
            return sigma < 4 ? 0 : Int(log2(sigma / 2).rounded(.down))
        }
        let shortEdge = min(extent.width, extent.height)
        let deepest = max(0, Int(log2(max(shortEdge / smallestCopy, 1)).rounded(.down)))
        var byLevel: [Int: [(sigma: Double, weight: SIMD3<Double>)]] = [:]
        for (index, weight) in widths {
            let n = min(level(index), deepest)
            let sigma = narrowestSigma * pow(2, Double(index) / 2) / pow(2, Double(n))
            byLevel[n, default: []].append((n == 0 ? sigma : (sigma * sigma - copyVariance).squareRoot(), weight))
        }
        let top = byLevel.keys.max() ?? 0

        // `photo` at the origin, then each copy half the one before, in whole pixels with the
        // edge repeated into the last, each as `copied` keeps it: in Core Image's cache, or as
        // `DiffusionCache` makes it for each image under the filter.
        func spread(of photo: CIImage, copied: (CIImage) -> CIImage?) -> CIImage? {
            var copies = [photo]
            for n in stride(from: 1, through: top, by: 1) {
                let previous = copies[n - 1].extent
                let rect = CGRect(x: 0, y: 0, width: (previous.width / 2).rounded(.up), height: (previous.height / 2).rounded(.up))
                guard let copy = copied(copies[n - 1].clampedToExtent()
                    .transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5), highQualityDownsample: true)
                    .cropped(to: rect)) else { return nil }
                copies.append(copy)
            }

            // From the smallest copy up: each level's blurs, plus the levels below it enlarged. The
            // blurs on a copy are at least 2 of its pixels wide, so the linear sampling between its
            // pixels doesn't show.
            var spread: CIImage?
            for n in stride(from: top, through: 0, by: -1) {
                let copy = copies[n]
                var sum = spread.map { $0.clampedToExtent().transformed(by: CGAffineTransform(scaleX: 2, y: 2)).cropped(to: copy.extent) }
                if n == 0 {
                    sum = add(copy, weight: unspread, to: sum, extent: copy.extent)
                }
                for blur in byLevel[n] ?? [] {
                    let blurred = copy.clampedToExtent().applyingGaussianBlur(sigma: blur.sigma).cropped(to: copy.extent)
                    sum = add(blurred, weight: blur.weight, to: sum, extent: copy.extent)
                }
                spread = sum
            }
            return spread
        }

        let toOrigin = CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        let back = toOrigin.inverted()
        if let cache, let kept = cache.cache.kept(for: DiffusionCache.Key(input: cache.input, scale: cache.scale, extent: extent),
                                                  of: image.transformed(by: toOrigin),
                                                  making: { spread(of: $0, copied: $1) }) {
            return kernels.mix.apply(extent: extent, arguments: [kept.photo.transformed(by: back), kept.spread.transformed(by: back),
                                                                 Float(deflected)]) ?? image
        }
        guard let spread = spread(of: image.transformed(by: toOrigin), copied: { $0.insertingIntermediate(cache: true) }) else { return image }
        return kernels.mix.apply(extent: extent, arguments: [image, spread.transformed(by: back), Float(deflected)]) ?? image
    }

    /// The smallest copy's short edge, in pixels.
    static let smallestCopy: CGFloat = 8
    /// How much halving the photo into a copy and enlarging the blur back widens it, as a variance
    /// in the copy's pixels, measured from 1 to 4 halvings (0.29 to 0.43). Each blur on a copy is
    /// narrowed by it, so the widths stay within 1% of what they should be. A single bright pixel can still move by up to half a pixel of a copy.
    static let copyVariance: Double = 0.4

    private static func add(_ image: CIImage, weight: SIMD3<Double>, to sum: CIImage?, extent: CGRect) -> CIImage? {
        guard let kernels else { return sum }
        let w = CIVector(x: CGFloat(weight.x), y: CGFloat(weight.y), z: CGFloat(weight.z))
        guard let sum else { return kernels.scale.apply(extent: extent, arguments: [image, w]) }
        return kernels.add.apply(extent: extent, arguments: [sum, image, w])
    }

    private struct Kernels {
        let scale: CIColorKernel
        let add: CIColorKernel
        let mix: CIColorKernel
    }

    /// Compiled once. `nil` only on a GPU that can't compile Metal at run time, where the filter
    /// is then left out rather than failing the whole render.
    private static let kernels: Kernels? = {
        guard let compiled = try? CIKernel.kernels(withMetalString: source),
              let scale = compiled.first(where: { $0.name == "proofDiffusionScale" }) as? CIColorKernel,
              let add = compiled.first(where: { $0.name == "proofDiffusionAdd" }) as? CIColorKernel,
              let mix = compiled.first(where: { $0.name == "proofDiffusionMix" }) as? CIColorKernel
        else { return nil }
        return Kernels(scale: scale, add: add, mix: mix)
    }()

    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" {
    namespace coreimage {
        [[stitchable]] float4 proofDiffusionScale(sample_t image, float3 weight) {
            return float4(weight * image.rgb, 1.0);
        }

        [[stitchable]] float4 proofDiffusionAdd(sample_t sum, sample_t image, float3 weight) {
            return float4(sum.rgb + weight * image.rgb, 1.0);
        }

        [[stitchable]] float4 proofDiffusionMix(sample_t image, sample_t spread, float deflected) {
            return float4(mix(image.rgb, spread.rgb, deflected), image.a);
        }
    }
    }
    """
}

/// The image under the diffusion filter and its spread, before the grade mixes them, from the
/// canvas's last render of the whole photo. A change of grade, or of anything after the filter,
/// mixes them again instead of blurring the photo again (#423). Core Image's own cache of
/// intermediates didn't keep the spread: the open photo's decode takes most of its room, so the
/// spread was blurred again on most renders.
///
/// An edit before the filter, such as Exposure, changes the image under it, so both are made
/// again; Core Image's exposure isn't quite a gain in linear light, so a spread can't be scaled.
/// Both are made from a copy of the image rendered first, which the blurs and the mix then read,
/// so the decode isn't worked out again for each blur.
final class DiffusionCache {
    struct Key: Equatable {
        /// The recipe as far as it sets the image under the filter, and the filter's family.
        let input: EditRecipe
        /// The decoder's scale, and the whole photo at that scale.
        let scale: Float
        let extent: CGRect
    }

    /// Photos larger than this, in pixels, aren't kept: about a 6K display's, where the two
    /// half-float copies take about 340 MB. Only export and timing tests render more of the whole
    /// photo; a 60 MP photo's copies would take about 1 GB.
    static let largest: CGFloat = 6144 * 3456

    /// Renders the image under the filter, with the cached decode it comes from.
    private let context: CIContext
    /// Renders the spread from the copy of the image. Its working format is full float: with
    /// half floats, Core Image read a texture that the spread both blurs at full size and halves
    /// as if clipped at 1, so the lights the glow comes from lost most of it.
    private let spreadContext: CIContext
    /// For the canvas, `spreadContext` makes only the halved copies, each into a texture of its
    /// own, and this half-float context then blurs and adds them, which no longer halves a
    /// texture it blurs. That takes about half as long as the whole spread in full floats: the
    /// blurs at full size are most of an exposure drag's frame with a filter on, and they move
    /// twice as many bytes in full floats (#557). The kept spread differs from export's by
    /// rounding. `nil` for export, which renders the spread in full floats throughout.
    private let halfContext: CIContext?
    private let device: MTLDevice
    /// The most pixels this cache keeps: `largest` for the canvas, any size for export.
    private let limit: CGFloat
    private var key: Key?
    private var kept: (photo: CIImage, spread: CIImage)?

    /// `context` is the one the canvas renders with; the spread is rendered on its command queue.
    /// `exact` renders the spread in full floats throughout, as export does.
    init(context: CIContext, commandQueue: MTLCommandQueue, limit: CGFloat = DiffusionCache.largest, exact: Bool = false) {
        self.context = context
        self.limit = limit
        spreadContext = CIContext(mtlCommandQueue: commandQueue, options: [
            .workingColorSpace: Self.workingSpace,
            .workingFormat: CIFormat.RGBAf,
            .cacheIntermediates: false,
        ])
        device = commandQueue.device
        halfContext = exact ? nil : CIContext(mtlCommandQueue: commandQueue, options: [
            .workingColorSpace: Self.workingSpace,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
        ])
    }

    /// The image and spread kept for `key`, or `photo` and the spread `making` makes of it,
    /// rendered and kept for it. `photo` is at the origin, and so are both returned. `nil` when
    /// `photo` is too large to keep or can't be rendered. `making` is given how to keep each
    /// halved copy it makes.
    func kept(for key: Key, of photo: CIImage, making: (CIImage, _ copied: (CIImage) -> CIImage?) -> CIImage?) -> (photo: CIImage, spread: CIImage)? {
        if key == self.key, let kept { return kept }
        clear()
        let extent = photo.extent
        guard extent.origin == .zero, extent == extent.integral, extent.width * extent.height <= limit,
              let rendered = render(photo, with: context)
        else { return nil }
        let spread: CIImage?
        if let halfContext {
            spread = making(rendered, { self.render($0, with: self.spreadContext) }).flatMap { render($0, with: halfContext) }
        } else {
            spread = making(rendered, { $0.insertingIntermediate(cache: false) }).flatMap { render($0, with: spreadContext) }
        }
        guard let spread else { return nil }
        kept = (rendered, spread)
        self.key = key
        return kept
    }

    /// Frees what is kept, as when another photo opens or memory is low.
    func clear() {
        key = nil
        kept = nil
    }

    /// `image`, which starts at the origin, in a new texture, in the working space with no
    /// conversion and the half floats Core Image keeps intermediates in. A new texture each time,
    /// since a render's colors for the histogram may still read the last one.
    private func render(_ image: CIImage, with context: CIContext) -> CIImage? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: Int(image.extent.width),
                                                                  height: Int(image.extent.height), mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: nil)
        destination.colorSpace = Self.workingSpace
        guard (try? context.startTask(toRender: image, to: destination).waitUntilCompleted()) != nil else { return nil }
        return CIImage(mtlTexture: texture, options: [.colorSpace: Self.workingSpace])
    }

    private static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
}
