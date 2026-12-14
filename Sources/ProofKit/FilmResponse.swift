import Foundation
import os
import simd

/// The film's neutral response, which the Curve card draws behind the editable curve (#400):
/// middle gray from −6 to +6 EV through the stock's expose, develop and print tables, at the
/// photo's Exposure. It only reads the tables and changes nothing in the render.
///
/// The points are in the curve graph's unit square, with the photo's tones placed as on a
/// film's characteristic curve:
/// - x is the scene's exposure before the Exposure slider, from −6 EV at 0 to +6 EV at 1, with
///   middle gray (0.18 in linear light) at 0.5. The curve's own input puts middle gray at its
///   sRGB encoding, 0.46, so the film's middle gray falls close to where the curve's does.
/// - y is the print's value in the curve's own encoding, sRGB-encoded linear light, which is the
///   value the editable curve receives for that tone. A gray's print is near neutral; its
///   luminance is taken so a slight tint, or a black-and-white stock's single channel, reads the
///   same way.
/// Exposure moves the photo along the film's curve, so a higher Exposure shifts the line left:
/// a scene tone then lands where a brighter one would have.
public enum FilmResponse {
    /// The exposures the line spans, in stops from middle gray.
    public static let stops: ClosedRange<Double> = -6...6
    /// Quarter stops, enough for a line 200 points wide to look smooth.
    public static let stepsPerStop = 4

    /// The line for `film` at `exposure` stops, `stops` from left to right, or empty with no
    /// film or for a stock this Proof has no tables for. The response is worked out once per
    /// stock, across every exposure, and kept, so an Exposure drag or a redraw only reads it.
    /// A color filter's exposure brings middle gray back to where the open film puts it, and every
    /// gray passes the glass alike, so a filter leaves the line as it is (decision 0074).
    public static func points(for film: Film?, exposure: Double) -> [SIMD2<Double>] {
        guard var film else { return [] }
        film.filter = nil
        guard let neutral = neutral(for: film) else { return [] }
        let count = Int(stops.upperBound - stops.lowerBound) * stepsPerStop
        return (0...count).map { i in
            let ev = stops.lowerBound + Double(i) / Double(stepsPerStop)
            return SIMD2(Double(i) / Double(count), neutral.value(at: ev + exposure))
        }
    }

    /// The print's value for middle gray moved `ev` stops in the working image, after Exposure,
    /// sampled every `step` stops across `range`.
    struct Neutral: Sendable {
        static let range: ClosedRange<Double> = -16...16
        static let step = 1.0 / 8
        let values: [Double]

        /// Between samples in straight lines; past the range, the end value, as the table's
        /// edges hold it.
        func value(at ev: Double) -> Double {
            let position = (min(max(ev, Self.range.lowerBound), Self.range.upperBound) - Self.range.lowerBound) / Self.step
            let low = min(Int(position), values.count - 2)
            let t = position - Double(low)
            return values[low] + (values[low + 1] - values[low]) * t
        }
    }

    private static let cache = OSAllocatedUnfairLock<[String: Neutral]>(initialState: [:])

    /// Through the split tables where the stock has them, as the issue asks and as a film with
    /// its own grain or halation renders; otherwise the single table, which the split matches
    /// to within about 1 of 255 (decision 0066). Grain and halation move light between
    /// neighbouring pixels rather than change an even patch's level, so they're left out.
    static func neutral(for film: Film) -> Neutral? {
        if let neutral = cache.withLock({ $0[film.responseKey] }) { return neutral }
        let print: (SIMD3<Float>) -> SIMD3<Float>
        if let split = FilmTables.split(for: film) {
            print = { split.print.sample(at: split.develop.sample(at: split.expose.sample(at: $0))) }
        } else if let table = FilmTables.table(for: film) {
            print = { table.sample(at: $0) }
        } else {
            return nil
        }
        let count = Int((Neutral.range.upperBound - Neutral.range.lowerBound) / Neutral.step)
        let values = (0...count).map { i -> Double in
            let ev = Neutral.range.lowerBound + Double(i) * Neutral.step
            let ap1 = FilmStage.toAP1 * SIMD3(repeating: Float(0.18 * exp2(ev)))
            let printed = print(SIMD3(FilmStage.acescct(ap1.x), FilmStage.acescct(ap1.y), FilmStage.acescct(ap1.z)))
            let linear = SIMD3(ToneLookup.decode(printed.x), ToneLookup.decode(printed.y), ToneLookup.decode(printed.z))
            return ToneLookup.encode(Double(simd_dot(linear, SIMD3(0.2126, 0.7152, 0.0722))))
        }
        let neutral = Neutral(values: values)
        cache.withLock { $0[film.responseKey] = neutral }
        return neutral
    }
}

extension PreparedLUT {
    /// The table's output for `input`, across the eight surrounding entries, as `CIColorCube`
    /// interpolates it; input outside 0…1 takes the edge. Reads Core Image's layout directly, so
    /// the film tables don't need a second copy as a `CubeLUT`.
    func sample(at input: SIMD3<Float>) -> SIMD3<Float> {
        data.withUnsafeBytes { raw in
            let floats = raw.bindMemory(to: Float.self)
            let last = Float(size - 1)
            let position = simd_clamp(input, .zero, .one) * last
            let low = SIMD3<Int>(simd_min(position.rounded(.down), SIMD3(repeating: last - 1)))
            let t = position - SIMD3<Float>(low)
            func at(_ dr: Int, _ dg: Int, _ db: Int) -> SIMD3<Float> {
                let i = (((low.z + db) * size + low.y + dg) * size + low.x + dr) * 4
                return SIMD3(floats[i], floats[i + 1], floats[i + 2])
            }
            func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
            let g0 = mix(mix(at(0, 0, 0), at(1, 0, 0), t.x), mix(at(0, 1, 0), at(1, 1, 0), t.x), t.y)
            let g1 = mix(mix(at(0, 0, 1), at(1, 0, 1), t.x), mix(at(0, 1, 1), at(1, 1, 1), t.x), t.y)
            return mix(g0, g1, t.z)
        }
    }
}

private extension Film {
    /// The stock, version and whether it scans, which together set how a gray renders.
    var responseKey: String { rendersScanned ? "\(tableName).scan" : tableName }
}
