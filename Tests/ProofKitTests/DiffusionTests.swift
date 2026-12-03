import CoreImage
import Foundation
import simd
import Testing
@testable import ProofKit

struct DiffusionTests {
    private typealias Pixels = FilmEffectsTests

    // MARK: Recipe

    @Test("A file saved before diffusion filters reads with none, keeps its process version and renders Bloom")
    func migratesWithoutDiffusion() throws {
        let old = #"{"formatVersion": 3, "processVersion": 6, "bloom": {"amount": 40, "size": 50}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.diffusion == nil)
        #expect(recipe.processVersion == 6)
        #expect(recipe.rendersBloom)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        // Written as null, so saving over a sidecar that had a filter removes it.
        #expect(written?["diffusion"] is NSNull)
    }

    @Test("A filter is saved by its family and grade, and replaces Bloom while it is chosen")
    func savesFilter() throws {
        var recipe = EditRecipe()
        recipe.bloom = GlowAdjustments(amount: 40)
        recipe.diffusion = DiffusionFilter(.blackProMist, strength: 0.25)
        #expect(!recipe.isNeutral && !recipe.hasNoEffects && !recipe.rendersBloom)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let diffusion = try #require(written?["diffusion"] as? [String: Any])
        #expect(diffusion["filter"] as? String == "black_pro_mist" && diffusion["strength"] as? Double == 0.25)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe)) == recipe)
        // Switching Effects off removes the filter too, so Bloom stays off in the render as well.
        #expect(recipe.without([.effects]).diffusion == nil)
        #expect(!AdjustmentGroup.initiallyOff(for: EditRecipe(diffusion: DiffusionFilter(.proMist))).contains(.effects))
    }

    @Test("A family this Proof doesn't know is kept and renders as no filter; a missing grade reads as half")
    func unknownFamily() throws {
        let file = #"{"formatVersion": 3, "processVersion": 6, "diffusion": {"filter": "softnet_white"}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(file.utf8))
        #expect(recipe.diffusion == DiffusionFilter(DiffusionFilter.Kind(rawValue: "softnet_white"), strength: 0.5))
        #expect(recipe.diffusion?.kind.name == "softnet_white")
        let image = Pixels.image(width: 16, height: 16) { x, _ in SIMD3(repeating: Float(x)) }
        #expect(LensDiffusion.apply(recipe.diffusion, to: image) === image)
    }

    @Test("Paste Settings copies the filter, ticked by default, with the Effects card")
    func copiesFilter() {
        var source = EditRecipe()
        source.diffusion = DiffusionFilter(.cineBloom, strength: 1)
        #expect(SettingsItem.defaultItems.contains(.diffusion) && SettingsItem.diffusion.group == .effects)
        let pasted = EditRecipe().pasting(CopiedSettings(from: source, items: [.diffusion]))
        #expect(pasted.diffusion == source.diffusion)
        #expect(EditRecipe(diffusion: DiffusionFilter(.proMist)).changeLabel(from: EditRecipe()) == "Diffusion")
    }

    @Test("On iPhone, Effects has the filter, leaves out Bloom while one is chosen, and Reset removes it")
    func phoneDiffusion() {
        var recipe = EditRecipe(diffusion: DiffusionFilter(.blackProMist))
        let groups = PhoneToolSection.effects.groups(in: recipe, range: .red)
        #expect(groups.map(\.title) == ["Grain", "Halation", "Diffusion", "Vignette"])
        #expect(groups[2].controls == [.diffusion] && groups[2].sliders.isEmpty)
        #expect(PhoneToolSection.effects.adjustments.contains(.bloom))
        #expect(PhoneToolSection.effects.isChanged(in: recipe))
        PhoneToolSection.effects.reset(in: &recipe)
        #expect(recipe.diffusion == nil && !PhoneToolSection.effects.isChanged(in: recipe))
    }

    // MARK: Model

    @Test("The share of light deflected follows spektrafilm's grades, by the family's gain, held below 1/8")
    func deflectedShare() {
        #expect(LensDiffusion.deflected(strength: 0, gain: 1) == 0)
        #expect(abs(LensDiffusion.deflected(strength: 0.5, gain: 0.75) - 0.2625) < 1e-12)
        #expect(abs(LensDiffusion.deflected(strength: 2, gain: 1.05) - 0.7875) < 1e-12)
        #expect(LensDiffusion.deflected(strength: 0.01, gain: 1) == LensDiffusion.deflected(strength: 0.125, gain: 1))
        // Halfway between 1/4 and 1/2 in stops.
        #expect(abs(LensDiffusion.deflected(strength: 0.25 * 2.0.squareRoot(), gain: 1) - 0.275) < 1e-12)
        let grades = DiffusionFilter.grades.map { LensDiffusion.deflected(strength: $0.strength, gain: 1) }
        #expect(grades == grades.sorted() && Set(grades).count == grades.count)
    }

    @Test("Each family's spread keeps every channel's light, and Black Pro-Mist's halo sends red wider than blue")
    func spreadKeepsLight() throws {
        for kind in DiffusionFilter.Kind.all {
            let shape = try #require(LensDiffusion.shape(of: kind))
            let total = LensDiffusion.exponentials(shape).map(\.weight).reduce(.zero, +)
            for c in 0..<3 { #expect(abs(total[c] - 1) < 1e-9, "\(kind.name) channel \(c)") }
            let blurs = LensDiffusion.blurs(shape, micrometersPerPixel: 10)
            let shares = blurs.widths.values.reduce(blurs.unspread, +)
            for c in 0..<3 { #expect(abs(shares[c] - 1) < 1e-9, "\(kind.name) channel \(c)") }
        }
        let shape = try #require(LensDiffusion.shape(of: .blackProMist))
        func meanLength(_ c: Int) -> Double {
            LensDiffusion.exponentials(shape).reduce(0) { $0 + $1.weight[c] * $1.lambda }
        }
        #expect(meanLength(0) > meanLength(1) && meanLength(1) > meanLength(2))
    }

    // MARK: Rendering

    @Test("Without a filter, or at strength 0, the image is returned as it came; an even image stays as it was")
    func leavesEvenLight() throws {
        let image = Pixels.image(width: 64, height: 48) { _, _ in SIMD3(0.18, 0.5, 2) }
        #expect(LensDiffusion.apply(nil, to: image) === image)
        #expect(LensDiffusion.apply(DiffusionFilter(.proMist, strength: 0), to: image) === image)
        for kind in DiffusionFilter.Kind.all {
            let pixels = Pixels.pixels(LensDiffusion.apply(DiffusionFilter(kind, strength: 2), to: image))
            #expect(pixels.allSatisfy { simd_reduce_max(simd_abs($0 - SIMD3<Float>(0.18, 0.5, 2))) < 1e-3 }, "\(kind.name)")
        }
    }

    @Test("A small light spreads as spektrafilm's exponentials do: within 15% from the core out to where the glow fades")
    func pointSpreadMatchesSpektrafilm() throws {
        let width = 1200, height = 800, center = (x: 600, y: 400)
        let micrometersPerPixel = Double(FilmData.frameMicrometers) / Double(width)
        let light = Pixels.image(width: width, height: height) { x, y in
            x == center.x && y == center.y ? SIMD3(repeating: 1000) : .zero
        }
        for kind in DiffusionFilter.Kind.all {
            let shape = try #require(LensDiffusion.shape(of: kind))
            let filter = DiffusionFilter(kind, strength: 1)
            let deflected = LensDiffusion.deflected(strength: 1, gain: shape.gain)
            let pixels = Pixels.pixels(LensDiffusion.apply(filter, to: light))
            let exponentials = LensDiffusion.exponentials(shape)
            // spektrafilm's point spread at a radius, in pixels, per channel.
            func expected(_ r: Double) -> SIMD3<Double> {
                exponentials.reduce(.zero) { sum, e in
                    let lambda = e.lambda / micrometersPerPixel
                    return sum + e.weight * exp(-r / lambda) / (2 * .pi * lambda * lambda)
                }
            }
            let largest = exponentials.map(\.lambda).max()! / micrometersPerPixel
            for r in [3, 6, 12, 24, 48, 96, 192].map(Double.init) where r < 6 * largest {
                // Averaged over the four directions: halving the photo moves a single pixel's light
                // by up to half a pixel of each copy, one way or the other by where it falls.
                let offsets = [Int(r), -Int(r), Int(r) * width, -Int(r) * width]
                let actual = offsets.map { pixels[center.y * width + center.x + $0] }.reduce(.zero, +) / 4
                let want = deflected * 1000 * expected(r)
                for c in 0..<3 {
                    let ratio = Double(actual[c]) / want[c]
                    #expect(abs(ratio - 1) < 0.15, "\(kind.name) r \(Int(r)) channel \(c): \(ratio)")
                }
            }
        }
    }

    @Test("A grade a size larger spreads more light around a light, and CineBloom reaches farther than Glimmerglass")
    func strongerAndWider() {
        let size = 400
        let light = Pixels.image(width: size, height: size) { x, y in
            abs(x - size / 2) < 3 && abs(y - size / 2) < 3 ? SIMD3(repeating: 100) : .zero
        }
        func glow(_ kind: DiffusionFilter.Kind, _ strength: Double, at r: Int) -> Float {
            Pixels.pixels(LensDiffusion.apply(DiffusionFilter(kind, strength: strength), to: light))[size / 2 * size + size / 2 + r].y
        }
        #expect(glow(.proMist, 1, at: 20) > glow(.proMist, 0.25, at: 20))
        #expect(glow(.cineBloom, 1, at: 60) > glow(.glimmerglass, 1, at: 60) * 4)
    }
}
