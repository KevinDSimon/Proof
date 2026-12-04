import CoreImage
import Foundation

/// Proof's own sharpening, from process version 8 (decision 0075): an unsharp mask in linear light,
/// `out = in + amount × (in − blurred)`, run right after the film stage, where Negs' scanner
/// sharpens. Its radius is sized on the photo rather than in pixels, so the canvas at any zoom
/// and the export show the same sharpness. `CIRAWFilter`, which sharpens only above half size,
/// no longer sharpens at that version.
public struct Sharpening: Equatable, Sendable {
    /// How much of the difference from the blur is added back; 0 leaves the photo as it is.
    var amount: Float
    /// The blur's sigma in pixels of the render.
    var sigmaPixels: Float

    /// Negs' scanner sharpens by 0.7 of a Gaussian of 0.7 pixels on its preview, capped at 12 MP
    /// (`ScannerParams.unsharp_mask`). On a 3:2 frame that is 4243 pixels across 35 mm, so its sigma
    /// is 5.8 µm of film, which Proof keeps at every render size.
    static let filmAmount: Float = 0.7
    static let filmSigmaMicrometers: Float = 5.8
    /// Without a film, the sigma in pixels of the photo at full size. With `sharpnessAmount` as the
    /// amount, this matched `CIRAWFilter`'s sharpening at 100% best on both a Leica M11 DNG and
    /// an iPhone DNG: the decoder's radius follows the sensor's pixels, not the frame.
    static let photoSigmaPixels: Float = 1.2
    /// The Sharpening slider's value for one unit of the amount: 50 is the default with a film
    /// and, without one, the camera's default `sharpnessAmount` of 1.
    static let sliderScale: Double = CameraDetail.sharpnessScale
    /// Below this sigma the blur moves less than 1% of a pixel's light, so it is skipped.
    static let smallestSigma: Float = 0.2
    /// The `sharpnessAmount` a decoder is given once Proof sharpens itself. Exactly 0 sends
    /// Apple's decoder down a path that took about 15 ms more per full-screen render of the
    /// sample, about half a 30 fps frame, so Apple's gets 0.001, which moved a film render at
    /// 100% by 4 steps of 255. The `.dng` decoders sharpen at full strength at any amount above
    /// 0, so they get 0 and are as slow: 48 ms against 16 for an exposure drag frame with the
    /// embedded profile. Worth revisiting if a later macOS makes 0 fast (decision 0075).
    static func decoderAmount(for decoder: CIRAWDecoderVersion) -> Double {
        decoder.rawValue.hasSuffix(".dng") ? 0 : 0.001
    }

    /// The sharpening `recipe` renders with at process version 8 or later; `nil` before, where the
    /// decoder sharpens. `camera` is the photo's default detail, and `decodeScale` the decode's
    /// scale against the photo's full size. `photoLongEdge` is the long edge, in pixels of the
    /// render, of the whole photo the film stage sees, before the crop.
    static func of(_ recipe: EditRecipe, camera: CameraDetail, decodeScale: Float, photoLongEdge: Float) -> Sharpening? {
        guard recipe.sharpensItself else { return nil }
        let value = recipe.shownSharpening(camera: camera)
        let units = Float(min(max(value, DetailAdjustments.range.lowerBound), DetailAdjustments.range.upperBound) / sliderScale)
        if recipe.film != nil {
            let micrometersPerPixel = FilmData.frameMicrometers / max(photoLongEdge, 1)
            return Sharpening(amount: units * filmAmount, sigmaPixels: filmSigmaMicrometers / micrometersPerPixel)
        }
        return Sharpening(amount: units, sigmaPixels: photoSigmaPixels * decodeScale)
    }

    /// Sharpens `image`, or returns it as it came at amount 0 or a sigma too small to show.
    func apply(to image: CIImage) -> CIImage {
        guard amount > 0, sigmaPixels >= Self.smallestSigma, let kernels = Self.kernels else { return image }
        let extent = image.extent
        guard !extent.isInfinite, extent.width >= 1, extent.height >= 1 else { return image }
        let radius = (3 * sigmaPixels + 0.5).rounded(.up)
        let reach = CGFloat(radius)
        let source = image.clampedToExtent()
        guard let rows = kernels.rows.apply(extent: extent.insetBy(dx: 0, dy: -reach), roiCallback: { _, rect in
            rect.insetBy(dx: -reach, dy: 0)
        }, arguments: [source, sigmaPixels, radius]) else { return image }
        return kernels.sharpen.apply(extent: extent, roiCallback: { index, rect in
            index == 0 ? rect : rect.insetBy(dx: 0, dy: -reach)
        }, arguments: [source, rows.clampedToExtent(), sigmaPixels, radius, amount]) ?? image
    }

    private struct Kernels {
        let rows: CIKernel
        let sharpen: CIKernel
    }

    /// Compiled once. `nil` only on a GPU that can't compile Metal at run time, where sharpening
    /// is then left out rather than failing the whole render.
    private static let kernels: Kernels? = {
        guard let compiled = try? CIKernel.kernels(withMetalString: source),
              let rows = compiled.first(where: { $0.name == "proofSharpenRows" }),
              let sharpen = compiled.first(where: { $0.name == "proofSharpen" })
        else { return nil }
        return Kernels(rows: rows, sharpen: sharpen)
    }()

    /// Each tap's weight is the Gaussian's share of that pixel's width, not its value at the
    /// pixel's center, so a blur well under a pixel, as in a small render, still spreads the
    /// light it should instead of none.
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" {
    namespace coreimage {
        // Abramowitz and Stegun 7.1.26, within 1.5e-7; Metal has no erf.
        static float proofErf(float x) {
            float s = sign(x), a = fabs(x);
            float t = 1.0 / (1.0 + 0.3275911 * a);
            float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-a * a);
            return s * y;
        }

        static float proofTap(float d, float sigma) {
            float k = 0.70710678 / sigma;
            return 0.5 * (proofErf((d + 0.5) * k) - proofErf((d - 0.5) * k));
        }

        [[stitchable]] float4 proofSharpenRows(coreimage::sampler image, float sigma, float radius, destination dest) {
            float2 center = dest.coord();
            float3 sum = 0.0;
            float weights = 0.0;
            for (float dx = -radius; dx <= radius; dx += 1.0) {
                float w = proofTap(dx, sigma);
                sum += w * image.sample(image.transform(center + float2(dx, 0.0))).rgb;
                weights += w;
            }
            return float4(sum / weights, 1.0);
        }

        // The rows' blur blurred along the columns too, then the unsharp mask. A pixel never goes
        // below 0 unless it already was, so dark edges don't turn into negative light.
        [[stitchable]] float4 proofSharpen(coreimage::sampler image, coreimage::sampler rows, float sigma, float radius,
                                           float amount, destination dest) {
            float4 c = image.sample(image.coord());
            float2 center = dest.coord();
            float3 sum = 0.0;
            float weights = 0.0;
            for (float dy = -radius; dy <= radius; dy += 1.0) {
                float w = proofTap(dy, sigma);
                sum += w * rows.sample(rows.transform(center + float2(0.0, dy))).rgb;
                weights += w;
            }
            float3 sharpened = c.rgb + amount * (c.rgb - sum / weights);
            return float4(max(sharpened, min(c.rgb, 0.0)), c.a);
        }
    }
    }
    """
}
