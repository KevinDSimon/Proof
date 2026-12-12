import CoreImage
import Foundation
import Metal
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
        // Bloom set before the filter was chosen still doesn't show while it is (decision 0073).
        recipe.bloom.amount = 30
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

    /// For the canvas and, `exact`, for export, which make the spread in different formats (#557).
    @Test("A change of grade mixes the kept spread again; another image under the filter makes it again", arguments: [false, true])
    func keepsSpread(exact: Bool) throws {
        let queue = try #require(MTLCreateSystemDefaultDevice()?.makeCommandQueue())
        // As the renderer's: half floats in linear light, where lights brighter than 1 must keep
        // their glow.
        let context = CIContext(mtlCommandQueue: queue, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, .workingFormat: CIFormat.RGBAh,
        ])
        let cache = DiffusionCache(context: context, commandQueue: queue, exact: exact)
        let size = 200
        func light(at x0: Int) -> CIImage {
            Pixels.image(width: size, height: size) { x, y in
                abs(x - x0) < 3 && abs(y - size / 2) < 3 ? SIMD3(repeating: 20) : SIMD3(repeating: 0.05)
            }
        }
        func pixels(_ image: CIImage) -> [SIMD3<Float>] {
            var floats = [Float](repeating: 0, count: size * size * 4)
            context.render(image, toBitmap: &floats, rowBytes: size * 16, bounds: image.extent, format: .RGBAf, colorSpace: nil)
            return (0..<(size * size)).map { SIMD3(floats[$0 * 4], floats[$0 * 4 + 1], floats[$0 * 4 + 2]) }
        }
        // The largest difference, against the brightest pixel.
        func difference(_ a: CIImage, _ b: CIImage) -> Float {
            let b = pixels(b)
            return zip(pixels(a), b).map { simd_reduce_max(simd_abs($0 - $1)) }.max()! / b.map { simd_reduce_max($0) }.max()!
        }
        var recipe = EditRecipe()
        recipe.diffusion = DiffusionFilter(.proMist, strength: 0.5)
        let input = (cache: cache, input: RAWRenderer.diffusionInput(recipe), scale: Float(0.5))
        let left = light(at: 60), right = light(at: 140)
        let first = LensDiffusion.apply(recipe.diffusion, to: left, cache: input)
        #expect(difference(first, LensDiffusion.apply(recipe.diffusion, to: left)) < 0.02)

        // Same key: the kept image and spread are mixed by the new grade, whatever image is given.
        recipe.diffusion?.strength = 2
        recipe.basic.contrast = 40
        let regraded = LensDiffusion.apply(recipe.diffusion, to: right,
                                           cache: (cache, RAWRenderer.diffusionInput(recipe), Float(0.5)))
        #expect(difference(regraded, LensDiffusion.apply(recipe.diffusion, to: left)) < 0.02)

        // An exposure changes the image under the filter, so the spread is made of the new one.
        recipe.basic.exposure = 1
        let exposed = LensDiffusion.apply(recipe.diffusion, to: right,
                                          cache: (cache, RAWRenderer.diffusionInput(recipe), Float(0.5)))
        #expect(difference(exposed, LensDiffusion.apply(recipe.diffusion, to: right)) < 0.02)
    }

    /// Export keeps the image under the filter and its spread at any size, so Core Image doesn't
    /// work the RAW decode out again for each region of the spread's copies (#413).
    @Test("The export's diffusion cache keeps a photo of any size; the canvas's stops at its limit")
    func exportCacheHasNoLimit() throws {
        let queue = try #require(MTLCreateSystemDefaultDevice()?.makeCommandQueue())
        let context = CIContext(mtlCommandQueue: queue, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, .workingFormat: CIFormat.RGBAh,
        ])
        let photo = Pixels.image(width: 200, height: 100) { x, _ in SIMD3(repeating: Float(x) / 200) }
        var recipe = EditRecipe()
        recipe.diffusion = DiffusionFilter(.proMist, strength: 0.25)
        let key = DiffusionCache.Key(input: RAWRenderer.diffusionInput(recipe), scale: 1, extent: photo.extent)
        let limited = DiffusionCache(context: context, commandQueue: queue, limit: 100 * 100)
        #expect(limited.kept(for: key, of: photo, making: { photo, _ in photo }) == nil)
        let unlimited = DiffusionCache(context: context, commandQueue: queue, limit: .infinity)
        let kept = try #require(unlimited.kept(for: key, of: photo, making: { photo, _ in photo }))
        #expect(kept.photo.extent == photo.extent && kept.spread.extent == photo.extent)
        #expect(DiffusionCache(context: context, commandQueue: queue).kept(for: key, of: photo, making: { photo, _ in photo }) != nil)
    }

    @Test("Edits after the filter and its grade leave the image under it the same; edits before it don't")
    func diffusionInput() {
        var recipe = EditRecipe()
        recipe.diffusion = DiffusionFilter(.blackProMist, strength: 0.5)
        let input = RAWRenderer.diffusionInput(recipe)
        var later = recipe
        later.diffusion?.strength = 2
        later.basic.contrast = 30
        later.basic.saturation = -20
        later.halation = GlowAdjustments(amount: 40)
        later.crop = Crop(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        later.grain = GrainAdjustments(amount: 30)
        #expect(RAWRenderer.diffusionInput(later) == input)
        // A film decodes the photo without the tone curve (#435), so it changes the image under the
        // filter; another stock doesn't. A film saved at process version 6 kept the curve.
        var filmed = recipe
        filmed.film = Film(.kodakPortra400)
        #expect(RAWRenderer.diffusionInput(filmed) != input)
        var otherStock = filmed
        otherStock.film = Film(.kodakGold200)
        #expect(RAWRenderer.diffusionInput(otherStock) == RAWRenderer.diffusionInput(filmed))
        var saved = recipe
        saved.processVersion = 6
        var savedFilm = saved
        savedFilm.film = Film(.kodakPortra400)
        #expect(RAWRenderer.diffusionInput(savedFilm) == RAWRenderer.diffusionInput(saved))
        var earlier = recipe
        earlier.basic.exposure = 0.3
        #expect(RAWRenderer.diffusionInput(earlier) != input)
        earlier = recipe
        earlier.lens.distortion = 10
        #expect(RAWRenderer.diffusionInput(earlier) != input)
        earlier = recipe
        earlier.diffusion = DiffusionFilter(.cineBloom, strength: 0.5)
        #expect(RAWRenderer.diffusionInput(earlier) != input)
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

    // MARK: Speed

    /// See `EffectsTests.fullScreenTiming`. With each filter on, a change of grade or of an
    /// adjustment after the filter, such as Contrast, at full-screen size mixes the kept spread
    /// again and fits in a frame (#423). An exposure drag changes the
    /// image under the filter, so each frame blurs it again; it is timed against the same drag
    /// without a filter, and checked against what it took before #423 (110–180 ms).
    @Test("With a filter on, a change of grade or contrast renders within one frame at full-screen size; an exposure drag within three", .enabled(if: timesSamplePhoto))
    func fullScreenTiming() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        let target = CGSize(width: 3456, height: 2234)
        func report(_ label: String, _ times: [Double]) {
            print("Diffusion \(label) fitting 3456×2234: median \(String(format: "%.1f", times[times.count / 2])) ms, "
                + "range \(String(format: "%.1f", times.first!))–\(String(format: "%.1f", times.last!)) ms")
        }
        let exposures = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7]
        var recipe = EditRecipe()
        _ = try await renderer.render(fitting: target, recipe: recipe)
        report("none, exposure drag", try await frameTimes(for: exposures) { exposure in
            recipe.basic.exposure = exposure
            _ = try await renderer.render(fitting: target, recipe: recipe)
        })
        for kind in DiffusionFilter.Kind.all {
            recipe = EditRecipe()
            recipe.diffusion = DiffusionFilter(kind)
            _ = try await renderer.render(fitting: target, recipe: recipe)
            let drag = try await frameTimes(for: exposures, budget: 3 * frameBudget) { exposure in
                recipe.basic.exposure = exposure
                _ = try await renderer.render(fitting: target, recipe: recipe)
            }
            report("\(kind.name), exposure drag", drag)
            #expect(drag.first! < 3 * frameBudget, "\(kind.name)")
            let strengths = DiffusionFilter.grades.map(\.strength)
            let grade = try await frameTimes(for: strengths + strengths.reversed()) { strength in
                recipe.diffusion?.strength = strength
                _ = try await renderer.render(fitting: target, recipe: recipe)
            }
            report("\(kind.name), grade change", grade)
            #expect(grade.first! < frameBudget, "\(kind.name)")
            let contrast = try await frameTimes(for: Array(stride(from: 10.0, through: 70, by: 10))) { value in
                recipe.basic.contrast = value
                _ = try await renderer.render(fitting: target, recipe: recipe)
            }
            report("\(kind.name), contrast drag", contrast)
            #expect(contrast.first! < frameBudget, "\(kind.name)")
        }
    }
}
