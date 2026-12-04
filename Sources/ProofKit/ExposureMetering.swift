import Foundation
import simd

/// How Auto exposure weighs the photo when it meters it (decision 0068). Ported from Negs
/// (github.com/noahhaasis/negs, `crates/spektrafilm-core/src/stages/filming.rs`, GPL-3.0), which
/// follows spektrafilm's `utils/autoexposure.py`. Negs offers seven patterns; Proof offers the
/// four that differ most on real photos. Average and median read much like Matrix, and
/// multi-zone much like Center-weighted. Camera, Match Camera Brightness, compares the photo
/// through its film with the camera's own preview instead (`CameraMatch`, decision 0072).
public enum Metering: String, Codable, CaseIterable, Sendable {
    /// A Gaussian about the center, σ a fifth of the long edge: Negs' default.
    case centerWeighted
    /// A 5 × 5 grid of zones, each weighed less the farther it is from the center.
    case matrix
    /// A circle at the center, its radius 15% of the long edge.
    case partial
    /// Weighed toward the bright areas, so they keep their detail.
    case highlight
    /// As bright as the camera's own preview of the photo, through the film chosen.
    case camera

    /// What Auto exposure meters with when it is turned on, as in Negs.
    public static let `default` = Metering.centerWeighted

    public var title: String {
        switch self {
        case .centerWeighted: "Center-weighted"
        case .matrix: "Matrix"
        case .partial: "Partial"
        case .highlight: "Highlight-weighted"
        case .camera: "Camera"
        }
    }

    /// What the metering menu says of each, for its help tag and VoiceOver.
    public var summary: String {
        switch self {
        case .centerWeighted: "Exposes for the middle of the photo, with less weight toward the edges"
        case .matrix: "Exposes for the whole photo, with the middle counting most"
        case .partial: "Exposes for a small circle in the middle of the photo"
        case .highlight: "Exposes so the bright areas keep their detail"
        case .camera: "Matches the brightness of the camera's own preview of the photo"
        }
    }

    /// The metered value of `field`, the brightness of each pixel of a `width` × `height` image,
    /// row by row from the top left. `nil` when there is nothing to meter, and for Camera, which
    /// doesn't weigh the photo's light.
    func metered(_ field: [Double], width: Int, height: Int) -> Double? {
        guard self != .camera, width > 0, height > 0, field.count == width * height else { return nil }
        let average = field.reduce(0, +) / Double(field.count)
        // The long edge spans −0.5 to 0.5, so the patterns are round on any shape of photo.
        let longEdge = Double(max(width, height))
        func coordinate(_ i: Int, _ count: Int) -> Double {
            (Double(i) / Double(count) - 0.5) * (Double(count) / longEdge)
        }
        switch self {
        case .centerWeighted:
            let sigma = 0.2
            var weighted = 0.0, total = 0.0
            for y in 0..<height {
                let ny = coordinate(y, height)
                for x in 0..<width {
                    let nx = coordinate(x, width)
                    let weight = exp(-(nx * nx + ny * ny) / (2 * sigma * sigma))
                    weighted += field[y * width + x] * weight
                    total += weight
                }
            }
            return weighted / total
        case .partial:
            var sum = 0.0, count = 0
            for y in 0..<height {
                let ny = coordinate(y, height)
                for x in 0..<width {
                    let nx = coordinate(x, width)
                    if (nx * nx + ny * ny).squareRoot() < 0.15 {
                        sum += field[y * width + x]
                        count += 1
                    }
                }
            }
            return count == 0 ? average : sum / Double(count)
        case .matrix:
            // Each zone weighed by a raised cosine of its distance from the center, so the corner
            // zones count least. Pixels past the last whole zone are left out, as in Negs.
            let zones = 5
            let zoneHeight = height / zones, zoneWidth = width / zones
            guard zoneHeight > 0, zoneWidth > 0 else { return average }
            let middle = Double(zones - 1) / 2
            var weighted = 0.0, total = 0.0
            for row in 0..<zones {
                for column in 0..<zones {
                    var sum = 0.0
                    for y in row * zoneHeight..<(row + 1) * zoneHeight {
                        for x in column * zoneWidth..<(column + 1) * zoneWidth {
                            sum += field[y * width + x]
                        }
                    }
                    let dy = (Double(row) - middle) / middle, dx = (Double(column) - middle) / middle
                    let distance = (dx * dx + dy * dy).squareRoot() / 2.0.squareRoot()
                    let weight = 0.5 * (1 + cos(.pi * distance))
                    weighted += sum / Double(zoneHeight * zoneWidth) * weight
                    total += weight
                }
            }
            return weighted / total
        case .highlight:
            // Each pixel weighed by its brightness squared.
            var weighted = 0.0, total = 0.0
            for value in field {
                weighted += value * value * value
                total += value * value
            }
            return total < 1e-12 ? average : weighted / total
        case .camera:
            return nil
        }
    }

    /// The Exposure, in stops, that brings the metered value of `pixels`, linear RGB of a
    /// `width` × `height` render at Exposure 0, to middle gray, where the film's color layers stay
    /// in balance. Each pixel counts as the mean of its channels, as Negs meters. Within the
    /// slider's −5 to +5 and to a hundredth of a stop; 0 for a photo with nothing to meter.
    public func exposure(for pixels: [SIMD3<Float>], width: Int, height: Int) -> Double {
        let field = pixels.map { Double($0.x + $0.y + $0.z) / 3 }
        guard let metered = metered(field, width: width, height: height), metered > 0 else { return 0 }
        let stops = log2(AutoAdjust.middleGray / metered)
        guard stops.isFinite else { return 0 }
        return (min(max(stops, -5), 5) * 100).rounded() / 100
    }
}

extension BasicAdjustments {
    /// Sets the Exposure Auto metered with `metering`, which the Auto switch shows as on.
    public mutating func setMetered(_ stops: Double, by metering: Metering) {
        exposure = stops
        self.metering = metering
    }
}

extension EditRecipe {
    /// Whether choosing a film turns Auto exposure on, with Auto off: for a photo without a film,
    /// whatever its Exposure, since a film decodes without the decoder's tone curve (#435) and an
    /// Exposure set for the photo without one leaves it a stop or two dark (#447); and for one
    /// whose film is still at Exposure 0, as Negs meters before every film (#437). An Exposure the
    /// person set for a film already fits the next one, so it stays.
    public var metersOnChoosingFilm: Bool {
        basic.metering == nil && (film == nil || basic.exposure == 0)
    }

    /// How choosing `stock` meters the photo, `nil` when it doesn't: the default pattern when
    /// choosing another film turns Auto on, and Camera again for another stock while Auto is on
    /// Camera, which matches the photo through its film (decision 0072). Choosing the stock already
    /// chosen meters nothing, so an Exposure the person set for it stays.
    public func metering(onChoosing stock: FilmStock?) -> Metering? {
        guard stock != nil, stock != film?.stock else { return nil }
        if metersOnChoosingFilm { return .default }
        return basic.metering == .camera ? .camera : nil
    }

    /// Sets the Exposure Auto metered for `measured`, unless the stock or the Exposure changed
    /// while it metered, as by Undo, another stock or the person's own Exposure: the result no
    /// longer fits the photo then, and is dropped. Returns whether it was set.
    @discardableResult
    public mutating func setMetered(_ stops: Double, by metering: Metering, measuredFor measured: EditRecipe) -> Bool {
        guard film?.stock == measured.film?.stock, basic.exposure == measured.basic.exposure else { return false }
        basic.setMetered(stops, by: metering)
        return true
    }

    /// Whether Auto should meter again after a result for `measured` was dropped: another stock
    /// was chosen while it metered and the Exposure is still the one it measured from, so the
    /// stock now chosen is still waiting for its Exposure. Not after Undo back to no film, or the
    /// person's own Exposure.
    public func metersAgain(afterDropping measured: EditRecipe) -> Bool {
        film != nil && film?.stock != measured.film?.stock && basic.exposure == measured.basic.exposure
    }
}
