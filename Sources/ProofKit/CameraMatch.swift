import CoreGraphics
import Foundation
import ImageIO

/// Match Camera Brightness, Auto exposure's Camera pattern (decision 0072): the Exposure that
/// makes the photo, through its film, about as bright as the camera's own preview showed it.
/// Ported from Negs (github.com/noahhaasis/negs, `docs/exposure-placement.md`, GPL-3.0). It
/// matches brightness only, not the camera's color or tone curve.
public enum CameraMatch {
    /// Why a photo can't be matched, which the Film card says in a short line.
    public enum Refusal: Error, Equatable, Sendable {
        /// The file holds no preview, as some RAW files don't.
        case noPreview
        /// The preview's shape differs from the photo's, so it may show a different frame.
        case framing
        /// Too little of the preview is in the middle tones to compare brightness by.
        case fewMidtones
        /// Matching would take Exposure more than `range` stops from the camera's.
        case outOfRange

        public var message: String {
            switch self {
            case .noPreview: "This photo has no camera preview to match."
            case .framing: "The camera preview is framed differently from the photo."
            case .fewMidtones: "Too little of the photo is in the middle tones to match."
            case .outOfRange: "Matching the camera would take more than 3 stops."
            }
        }
    }

    /// The farthest, in stops, a match may take Exposure from the camera's.
    static let range = 3.0
    /// The points of the brightness distribution compared, from 30% to 70% in nine steps: the
    /// middle tones, where the film's curve and the camera's agree best on what brightness means.
    static let quantiles = (0..<9).map { 0.3 + Double($0) * 0.05 }
    /// The share of each edge compared, about the center, leaving out the edges where the
    /// preview's vignetting and the lens corrections differ most.
    static let central = 0.8
    /// Brightness, as encoded for display, counted as middle tones, and the share of the preview
    /// they must cover.
    static let midtones = 0.1...0.9
    static let minimumMidtones = 0.2
    /// Brightness counted as near white, and how much of the photo a match may add to it, so a
    /// dark scene isn't brightened until its highlights burn out.
    static let nearWhite = 0.97
    static let addedNearWhite = 0.01
    /// How far the preview's shape, long edge over short, may differ from the photo's.
    static let aspectTolerance = 0.03
    /// The long edge, in pixels, of the preview and of the photo as compared.
    static let size = 256

    /// The preview stored in `url`. A JPEG or HEIC is the camera's own rendering, so its image
    /// serves when it stores no smaller one; a RAW file's preview must be stored in it.
    static func preview(of url: URL, isRAW: Bool) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: !isRAW,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size * 2,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The brightness of `image`'s pixels, as encoded in sRGB, at about `size` on the long edge,
    /// with its shape, long edge over short.
    static func brightness(of image: CGImage) -> (values: [Double], aspect: Double)? {
        let scale = min(Double(size) / Double(max(image.width, image.height)), 1)
        let width = max(Int((Double(image.width) * scale).rounded()), 1)
        let height = max(Int((Double(image.height) * scale).rounded()), 1)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        let pixels = (0..<width * height).map { i in
            SIMD3(Float(bytes[i * 4]), Float(bytes[i * 4 + 1]), Float(bytes[i * 4 + 2])) / 255
        }
        return (brightness(of: pixels, width: width, height: height), aspect(width, height))
    }

    /// The brightness of the central part of `pixels`, encoded in sRGB from 0 to 1, a `width` ×
    /// `height` image row by row: Rec. 709's weights on the encoded values, as a display shows them.
    static func brightness(of pixels: [SIMD3<Float>], width: Int, height: Int) -> [Double] {
        let marginX = Int(Double(width) * (1 - central) / 2), marginY = Int(Double(height) * (1 - central) / 2)
        var values: [Double] = []
        values.reserveCapacity((width - 2 * marginX) * (height - 2 * marginY))
        for y in marginY..<height - marginY {
            for x in marginX..<width - marginX {
                let p = pixels[y * width + x]
                let value = 0.2126 * Double(p.x) + 0.7152 * Double(p.y) + 0.0722 * Double(p.z)
                values.append(min(max(value, 0), 1))
            }
        }
        return values
    }

    static func aspect(_ width: Int, _ height: Int) -> Double {
        Double(max(width, height)) / Double(max(min(width, height), 1))
    }

    /// The values at `quantiles` of `values`.
    static func quantiles(of values: [Double]) -> [Double] {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return quantiles.map { _ in 0 } }
        return quantiles.map { sorted[min(Int($0 * Double(sorted.count)), sorted.count - 1)] }
    }

    static func nearWhiteShare(of values: [Double]) -> Double {
        values.isEmpty ? 0 : Double(values.filter { $0 >= nearWhite }.count) / Double(values.count)
    }

    /// The Exposure, in stops, at which `render`, the photo's brightness through its film at a
    /// given Exposure, matches `preview`'s middle tones, the brightness of the camera's preview.
    /// A match that raises Exposure stops where it would add more than a percentage point of near
    /// white to the photo at the camera's exposure. To a hundredth of a stop. Throws a `Refusal`
    /// when the preview can't be trusted to match by.
    static func exposure(preview: [Double], previewAspect: Double, photoAspect: Double,
                         render: (Double) throws -> [Double]) throws -> Double {
        guard abs(previewAspect / photoAspect - 1) <= aspectTolerance else { throw Refusal.framing }
        let inMidtones = preview.filter { midtones.contains($0) }.count
        guard !preview.isEmpty, Double(inMidtones) / Double(preview.count) >= minimumMidtones else {
            throw Refusal.fewMidtones
        }
        let target = quantiles(of: preview)
        // How much brighter the photo's middle tones are than the preview's, which grows with Exposure.
        func difference(_ stops: Double) throws -> Double {
            zip(quantiles(of: try render(stops)), target).map { $0 - $1 }.reduce(0, +) / Double(target.count)
        }
        var low = -range, high = range
        guard try difference(low) <= 0, try difference(high) >= 0 else { throw Refusal.outOfRange }
        for _ in 0..<12 {
            let middle = (low + high) / 2
            if try difference(middle) < 0 { low = middle } else { high = middle }
        }
        var stops = (low + high) / 2
        if stops > 0 {
            let allowed = nearWhiteShare(of: try render(0)) + addedNearWhite
            if nearWhiteShare(of: try render(stops)) > allowed {
                var lower = 0.0, upper = stops
                for _ in 0..<10 {
                    let middle = (lower + upper) / 2
                    if nearWhiteShare(of: try render(middle)) > allowed { upper = middle } else { lower = middle }
                }
                stops = lower
            }
        }
        return (stops * 100).rounded() / 100
    }
}
