import CoreImage
import Foundation

/// Proof's own noise reduction, from process version 10 (decision 0087): an edge-keeping blur of
/// brightness and a wider one of color, run on the decoded photo before anything else. Its radii
/// are in pixels of the photo at full size, so the canvas at any zoom and the export smooth alike.
/// `CIRAWFilter`'s smooths by a different amount at each decode scale, and is off at that version.
struct NoiseReduction: Equatable, Sendable {
    /// Luminance and color noise reduction and Detail, each from 0 to 1.
    var luminance: Float
    var detail: Float
    var color: Float
    /// The decode's scale against the photo's full size.
    var scale: Float

    /// The blurs' sigmas in pixels of the photo at full size, at amount 1.
    static let luminanceSigma: Float = 1.4
    static let colorSigma: Float = 5
    /// The brightness blur shrinks more slowly than the render: a small render has less noise
    /// for it to find, so a sigma in proportion smoothed less than the export shrunk to that
    /// size. Measured at half and quarter size on a Leica M11 and an iPhone DNG.
    static let luminanceShrink: Float = 0.8
    /// How far two pixels' brightness may differ, as a square root of linear light, and still be
    /// averaged: at luminance 1 with no Detail, and for color.
    static let luminanceRange: Float = 0.045
    static let colorRange: Float = 0.1
    /// Below this sigma a blur moves less than 1% of a pixel's light, so it is skipped.
    static let smallestSigma: Float = 0.2

    /// The noise reduction `recipe` renders with at process version 10 or later; `nil` before,
    /// where the decoder reduces noise. `camera` is the photo's default detail.
    static func of(_ recipe: EditRecipe, camera: CameraDetail, decodeScale: Float) -> NoiseReduction? {
        guard recipe.reducesNoiseItself else { return nil }
        let amounts = recipe.detail.decoded(camera: camera)
        return NoiseReduction(luminance: Float(amounts.luminanceNoiseReduction), detail: Float(amounts.detail),
                              color: Float(amounts.colorNoiseReduction), scale: decodeScale)
    }

    /// The blurs' sigmas in pixels of the render, 0 for one that is off or too small to show.
    var sigmas: (luminance: Float, color: Float) {
        func visible(_ sigma: Float) -> Float { sigma >= Self.smallestSigma ? sigma : 0 }
        return (luminance > 0 ? visible(Self.luminanceSigma * pow(scale, Self.luminanceShrink)) : 0,
                color > 0 ? visible(Self.colorSigma * color.squareRoot() * scale) : 0)
    }

    /// Smooths `image`, or returns it as it came when there is nothing to show.
    func apply(to image: CIImage) -> CIImage {
        let sigmas = self.sigmas
        guard sigmas.luminance > 0 || sigmas.color > 0, let kernels = Self.kernels else { return image }
        let extent = image.extent
        guard !extent.isInfinite, extent.width >= 1, extent.height >= 1 else { return image }
        let radius = (3 * max(sigmas.luminance, sigmas.color) + 0.5).rounded(.up)
        let reach = CGFloat(radius)
        let range = Self.luminanceRange * luminance * (1 - 0.75 * detail)
        let settings = CIVector(x: CGFloat(sigmas.luminance), y: CGFloat(sigmas.color),
                                z: CGFloat(max(range, 0.001)), w: CGFloat(Self.colorRange))
        guard let split = kernels.split.apply(extent: extent, arguments: [image]),
              let rows = kernels.blur.apply(extent: extent.insetBy(dx: 0, dy: -reach), roiCallback: { _, rect in
                  rect.insetBy(dx: -reach, dy: 0)
              }, arguments: [split.clampedToExtent(), settings, radius, CIVector(x: 1, y: 0)]),
              let columns = kernels.blur.apply(extent: extent, roiCallback: { _, rect in
                  rect.insetBy(dx: 0, dy: -reach)
              }, arguments: [rows.clampedToExtent(), settings, radius, CIVector(x: 0, y: 1)])
        else { return image }
        // How much of each blur replaces the photo's own.
        let mix = CIVector(x: CGFloat(sigmas.luminance > 0 ? min(luminance, 1) * 0.85 : 0),
                           y: CGFloat(sigmas.color > 0 ? min(color * 2, 1) : 0))
        return kernels.join.apply(extent: extent, arguments: [image, split, columns, mix]) ?? image
    }

    private struct Kernels {
        let split: CIColorKernel
        let blur: CIKernel
        let join: CIColorKernel
    }

    /// Compiled once. `nil` only on a GPU that can't compile Metal at run time, where noise
    /// reduction is then left out rather than failing the whole render.
    private static let kernels: Kernels? = {
        guard let compiled = try? CIKernel.kernels(withMetalString: source),
              let split = compiled.first(where: { $0.name == "proofNoiseSplit" }) as? CIColorKernel,
              let blur = compiled.first(where: { $0.name == "proofNoiseBlur" }),
              let join = compiled.first(where: { $0.name == "proofNoiseJoin" }) as? CIColorKernel
        else { return nil }
        return Kernels(split: split, blur: blur, join: join)
    }()

    /// Works on the square root of linear light, where noise is about as strong in the shadows
    /// as in the highlights, split into brightness and two color differences; green's difference
    /// follows from the other two. Taps are weighed as `Sharpening`'s are.
    private static let source = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" {
    namespace coreimage {
        // Abramowitz and Stegun 7.1.26, within 1.5e-7; Metal has no erf.
        static float proofNoiseErf(float x) {
            float s = sign(x), a = fabs(x);
            float t = 1.0 / (1.0 + 0.3275911 * a);
            float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-a * a);
            return s * y;
        }

        static float proofNoiseTap(float d, float sigma) {
            if (sigma <= 0.0) return d == 0.0 ? 1.0 : 0.0;
            float k = 0.70710678 / sigma;
            return 0.5 * (proofNoiseErf((d + 0.5) * k) - proofNoiseErf((d - 0.5) * k));
        }

        [[stitchable]] float4 proofNoiseSplit(coreimage::sample_t c) {
            float3 v = sign(c.rgb) * sqrt(fabs(c.rgb));
            float y = dot(v, float3(0.25, 0.5, 0.25));
            return float4(y, v.r - y, v.b - y, 1.0);
        }

        // One direction of the blur. settings: brightness sigma, color sigma, brightness range,
        // color range. Color is averaged only across similar brightness, so it doesn't bleed
        // over edges.
        [[stitchable]] float4 proofNoiseBlur(coreimage::sampler split, float4 settings, float radius, float2 direction,
                                             destination dest) {
            float2 center = dest.coord();
            float3 own = split.sample(split.transform(center)).rgb;
            float luma = 0.0, lumaWeights = 0.0, colorWeights = 0.0;
            float2 color = 0.0;
            for (float i = -radius; i <= radius; i += 1.0) {
                float3 s = split.sample(split.transform(center + i * direction)).rgb;
                float d = s.x - own.x;
                float l = proofNoiseTap(i, settings.x) * exp(-0.5 * d * d / (settings.z * settings.z));
                float c = proofNoiseTap(i, settings.y) * exp(-0.5 * d * d / (settings.w * settings.w));
                luma += l * s.x;
                lumaWeights += l;
                color += c * s.yz;
                colorWeights += c;
            }
            return float4(luma / lumaWeights, color / colorWeights, 1.0);
        }

        [[stitchable]] float4 proofNoiseJoin(coreimage::sample_t original, coreimage::sample_t split,
                                             coreimage::sample_t blurred, float2 amount) {
            float y = mix(split.r, blurred.r, amount.x);
            float2 d = mix(split.gb, blurred.gb, amount.y);
            float3 v = float3(y + d.x, y - 0.5 * (d.x + d.y), y + d.y);
            return float4(v * fabs(v), original.a);
        }
    }
    }
    """
}
