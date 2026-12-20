import CoreImage
import CryptoKit
import Foundation
import simd
import Testing
@testable import ProofKit

/// Compares renders of the sample photo with PNGs in `References/`, so a change that alters
/// pixels shows up in a test. RAW files can't be committed, so the PNGs are kept with a
/// fingerprint of the photo they came from, and the comparison runs only when
/// `PROOF_SAMPLE_DNG` names that same photo.
///
/// To record new references after an intended change, run
/// `PROOF_SAMPLE_DNG=<photo> PROOF_RECORD_REFERENCES=1 swift test --filter ReferenceRenderTests`
/// and say in the pull request which renders changed and why.
struct ReferenceRenderTests {
    /// Each reference: its file name, the recipe it renders and the LUT its look names. They were
    /// recorded before the embedded profile (process version 1), so all but `profile-embedded`
    /// render with Apple's profile, which also shows that older edits render as they did.
    static let references: [(name: String, recipe: EditRecipe, lut: PreparedLUT?)] = ([
        ("neutral", EditRecipe(), nil),
        ("edited", edited, nil),
        ("contrast-whites-blacks", contrastWhitesBlacks, nil),
        ("color", color, nil),
        ("selective-color", selectiveColor, nil),
        ("black-and-white", blackAndWhite, nil),
        ("crop", crop, nil),
        ("curve", curve, nil),
        ("look", look, PreparedLUT(lookTable)),
        ("texture", texture, nil),
        ("clarity", clarity, nil),
        ("dehaze", dehaze, nil),
        ("vignette", vignette, nil),
        ("grain", grain, nil),
        ("halation", halation, nil),
        ("bloom", bloom, nil),
        ("diffusion", diffusion, nil),
        ("chromatic-aberration", chromaticAberration, nil),
        ("lens-manual", lensManual, nil),
        ("perspective", perspective, nil),
        ("spots", spots, nil),
        ("spot-stroke", spotStroke, nil),
        // Healed to everything around each spot, as before process version 9 (#494).
        ("spots-version-8", { var recipe = spots; recipe.processVersion = 8; return recipe }(), nil),
        ("spot-stroke-version-8", { var recipe = spotStroke; recipe.processVersion = 8; return recipe }(), nil),
        ("mask-linear", maskLinear, nil),
        ("mask-radial", maskRadial, nil),
        ("mask-brush", maskBrush, nil),
        ("mask-subject", maskSubject, nil),
        ("mask-luminance", maskLuminance, nil),
        ("mask-color", maskColor, nil),
        ("mask-combined", maskCombined, nil),
        ("film", film(exposure: 0), nil),
        ("film-overexposed", film(exposure: 3), nil),
        ("film-gold-overexposed", film(.kodakGold200, exposure: 2), nil),
        // Each stock added in #393 at the photo's exposure, on its own paper, and X-TRA 400 on
        // Crystal Archive Type II, its paper since #393.
        ("film-portra-800", film(.kodakPortra800, exposure: 0), nil),
        ("film-ultramax-400", film(.kodakUltramax400, exposure: 0), nil),
        ("film-c200", film(.fujifilmC200, exposure: 0), nil),
        ("film-xtra-400", film(.fujifilmXtra400, exposure: 0), nil),
        ("film-pro-400h", film(.fujifilmPro400H, exposure: 0), nil),
        ("film-vision3-50d", film(.kodakVision3_50D, exposure: 0), nil),
        ("film-vision3-250d", film(.kodakVision3_250D, exposure: 0), nil),
        ("film-vision3-500t", film(.kodakVision3_500T, exposure: 0), nil),
        ("film-cinestill-800t", film(.cinestill800T, exposure: 0), nil),
        ("film-trix-400", film(.kodakTriX400, exposure: 0), nil),
        ("film-hp5-plus", film(.ilfordHP5Plus, exposure: 0), nil),
        ("film-delta-3200", film(.ilfordDelta3200, exposure: 0), nil),
        ("film-acros-100-ii", film(.fujifilmAcros100II, exposure: 0), nil),
        // The slide films (#394), scanned with no paper.
        ("film-velvia-50", film(.fujifilmVelvia50, exposure: 0), nil),
        ("film-provia-100f", film(.fujifilmProvia100F, exposure: 0), nil),
        ("film-ektachrome-100", film(.kodakEktachrome100, exposure: 0), nil),
        ("film-kodachrome-64", film(.kodakKodachrome64, exposure: 0), nil),
        // A red filter on Tri-X: the blue sky darker than film-trix-400's, middle gray the same (#398).
        ("film-trix-400-red", film(.kodakTriX400, exposure: 0, filter: .red), nil),
        // Negatives scanned instead of printed (#575): the scan's tone in the print's color, and Tri-X
        // scanned; shadows lighter and whites brighter than film and film-trix-400.
        ("film-scanned", { var recipe = film(exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        ("film-scanned-overexposed", { var recipe = film(exposure: 3); recipe.film?.scanned = true; return recipe }(), nil),
        ("film-trix-400-scanned", { var recipe = film(.kodakTriX400, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        // FP4 Plus (#574), scanned as a new choice of it is.
        ("film-fp4-plus-scanned", { var recipe = film(.ilfordFP4Plus, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        // T-MAX 100, 400 and P3200 (#596), scanned as new choices of them are.
        ("film-tmax-100-scanned", { var recipe = film(.kodakTMax100, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        ("film-tmax-400-scanned", { var recipe = film(.kodakTMax400, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        ("film-tmax-p3200-scanned", { var recipe = film(.kodakTMaxP3200, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        // The rest of the negatives scan the same way: the tungsten cine stocks keep their print's
        // daylight balance rather than turning blue, X-TRA 400 scans at 0.3.4-2, and HP5 Plus is
        // scanned from Negs' profile.
        ("film-vision3-500t-scanned", { var recipe = film(.kodakVision3_500T, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        ("film-cinestill-800t-scanned", { var recipe = film(.cinestill800T, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        ("film-xtra-400-scanned", { var recipe = film(.fujifilmXtra400, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        ("film-hp5-plus-scanned", { var recipe = film(.ilfordHP5Plus, exposure: 0); recipe.film?.scanned = true; return recipe }(), nil),
        // A film saved at process version 6, decoded with the decoder's tone curve as before #435:
        // the same pixels `film` had then.
        ("film-version-6", { var recipe = film(exposure: 0); recipe.processVersion = 6; return recipe }(), nil),
        // Highlights, Shadows and Dehaze on Portra 400, before the film from process version 11
        // (#566), and after it in an edit saved at 10, as they rendered then.
        ("film-scene", filmScene, nil),
        ("film-scene-version-10", { var recipe = filmScene; recipe.processVersion = 10; return recipe }(), nil),
        // Layers on Portra 400: from process version 12 (#567) their Exposure and Temperature
        // act before the film and the luminance range measures the light; in an edit saved at
        // 11 the whole layer changes the print and the range measures it, as they rendered then.
        ("film-layers", filmLayers, nil),
        ("film-layers-version-11", { var recipe = filmLayers; recipe.processVersion = 11; return recipe }(), nil),
    ] as [(name: String, recipe: EditRecipe, lut: PreparedLUT?)]).map { ($0.name, apple($0.recipe), $0.lut) } + [
        // The Leica M11's own profile: cooler, with bluer blues, and a frame a few pixels larger.
        ("profile-embedded", EditRecipe(profile: .embedded), nil),
    ]

    private static func apple(_ recipe: EditRecipe) -> EditRecipe {
        var recipe = recipe
        recipe.profile = .apple
        return recipe
    }

    /// Uses every adjustment the pipeline applies so far. As later stages are built, add their
    /// adjustments here and record the edited reference again.
    static let edited: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.whiteBalance = .custom
        recipe.basic.temperature = 4800
        recipe.basic.tint = 12
        recipe.basic.exposure = 0.7
        recipe.basic.highlights = -60
        recipe.basic.shadows = 40
        recipe.basic.contrast = 25
        recipe.basic.whites = 20
        recipe.basic.blacks = -15
        recipe.basic.vibrance = 30
        recipe.basic.saturation = -10
        recipe.curve.rgb = [CurvePoint(0, 0.03), CurvePoint(0.3, 0.26), CurvePoint(0.7, 0.75), CurvePoint(1, 1)]
        recipe.curve.blue = [CurvePoint(0, 0), CurvePoint(0.5, 0.47), CurvePoint(1, 1)]
        return recipe
    }()

    /// The tone lookup alone, strong enough that a change to its curve shows.
    static let contrastWhitesBlacks: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.contrast = 50
        recipe.basic.whites = 40
        recipe.basic.blacks = -40
        return recipe
    }()

    /// Texture alone, at its strongest, so a change to its radius or strength shows.
    static let texture: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.texture = 100
        return recipe
    }()

    /// Clarity alone, at its strongest, so a change to its area, strength or midtone range shows.
    static let clarity: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.clarity = 100
        return recipe
    }()

    /// Dehaze alone, at its strongest, so a change to the haze map, the haze's color or the
    /// strength shows.
    static let dehaze: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.dehaze = 100
        return recipe
    }()

    /// The tone curve alone: an S-curve on RGB with its ends moved, a different curve on each
    /// color channel, and levels on RGB and green, so a change to the interpolation, the levels,
    /// the order or a channel shows.
    static let curve: EditRecipe = {
        var recipe = EditRecipe()
        recipe.curve.rgb = [CurvePoint(0.04, 0), CurvePoint(0.25, 0.18), CurvePoint(0.75, 0.84), CurvePoint(0.97, 1)]
        recipe.curve.red = [CurvePoint(0, 0), CurvePoint(0.5, 0.55), CurvePoint(1, 1)]
        recipe.curve.green = [CurvePoint(0, 0.03), CurvePoint(1, 1)]
        recipe.curve.blue = [CurvePoint(0, 0), CurvePoint(0.6, 0.55), CurvePoint(1, 0.95)]
        recipe.curve.levels.rgb = Levels(black: 0.02, midtone: 0.45, white: 0.96)
        recipe.curve.levels.green = Levels(black: 0, midtone: 0.55, white: 1)
        return recipe
    }()

    /// A LUT alone, at part strength, so a change to the cube, the color space it is applied
    /// in or the blend shows.
    /// Portra 400 at the photo's exposure and 3 stops over, where the film's shoulder keeps the
    /// highlights that the neutral render clips, with its own grain and halation. Gold 200 2 stops
    /// over, whose weaker antihalation layer spreads more red light around the bright sky.
    static func film(_ stock: FilmStock = .kodakPortra400, exposure: Double, filter: FilmFilter? = nil) -> EditRecipe {
        var recipe = EditRecipe(film: Film(stock, filter: filter))
        recipe.basic.exposure = exposure
        return recipe
    }

    static let filmScene: EditRecipe = {
        var recipe = film(exposure: 0)
        recipe.basic.highlights = -60
        recipe.basic.shadows = 40
        recipe.basic.dehaze = 30
        return recipe
    }()

    /// A sky gradient made darker and warmer, with Shadows on the print, and the shadows by a
    /// luminance range made a little lighter.
    static let filmLayers: EditRecipe = {
        var sky = LocalAdjustments()
        sky.exposure = -0.7
        sky.temperature = 25
        sky.shadows = 30
        var shadows = LocalAdjustments()
        shadows.exposure = 0.7
        var recipe = film(exposure: 0)
        recipe.layers = [
            Layer(name: "Sky", mask: Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.45)))),
                  adjustments: sky),
            Layer(name: "Shadows", mask: Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 30))), adjustments: shadows),
        ]
        return recipe
    }()

    static let look: EditRecipe = {
        var recipe = EditRecipe()
        recipe.look = Look(lut: "Reference.cube", strength: 0.6)
        return recipe
    }()

    /// A film-like grade that moves every channel differently: warmer highlights, teal shadows,
    /// lifted blacks and less saturation. Written out here so the reference doesn't depend on a file.
    static let lookTable: CubeLUT = {
        let size = 33
        var values = [SIMD3<Float>]()
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    let c = SIMD3(Float(r), Float(g), Float(b)) / Float(size - 1)
                    let luma = (c * SIMD3(0.2126, 0.7152, 0.0722)).sum()
                    let muted = luma + (c - luma) * 0.8
                    let tint = SIMD3<Float>(0.06, 0.01, -0.05) * luma + SIMD3<Float>(-0.03, 0.01, 0.03) * (1 - luma)
                    values.append(simd_clamp(0.04 + muted * 0.94 + tint, .zero, .one))
                }
            }
        }
        return CubeLUT(kind: .threeDimensional, size: size, values: values)
    }()

    /// Vibrance and saturation alone, strong enough that a change to either filter shows.
    static let color: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.vibrance = 60
        recipe.basic.saturation = 25
        return recipe
    }()

    /// A quarter turn, a flip and a straightened 4:5 crop, so a change to any part of the
    /// geometry stage, or to its order, shows.
    static let crop: EditRecipe = {
        var crop = Crop(aspect: AspectRatio(4, 5))
        crop.rotate(clockwise: true)
        crop.flipHorizontally()
        let turned = crop.turnedSize(of: CGSize(width: 3, height: 2))
        crop = CropFrame.whole(turned).withAspect(crop.aspect).straightened(6)
            .moved(by: CGVector(dx: 0, dy: -1)).applied(to: crop)
        var recipe = EditRecipe()
        recipe.crop = crop
        return recipe
    }()

    /// Every kind of change on ranges the sample photo holds: warm tones turned and brightened,
    /// greens and blues muted and darkened, so a change to the ranges, their blending or the
    /// stage's place in the pipeline shows.
    static let selectiveColor: EditRecipe = {
        var recipe = EditRecipe()
        recipe.selectiveColor[.orange] = ColorRangeAdjustment(hue: -40, saturation: 30, brightness: 25)
        recipe.selectiveColor[.yellow] = ColorRangeAdjustment(hue: 50, saturation: 20)
        recipe.selectiveColor[.green] = ColorRangeAdjustment(hue: 30, saturation: -60, brightness: -30)
        recipe.selectiveColor[.blue] = ColorRangeAdjustment(hue: -30, saturation: 60, brightness: -40)
        recipe.selectiveColor[.aqua] = ColorRangeAdjustment(saturation: -100)
        return recipe
    }()

    /// A red-filter mix with green held back, over warm tones lifted and blues darkened in
    /// Selective Color, so a change to the weights, their normalizing or the stage's place after
    /// Selective Color shows.
    static let blackAndWhite: EditRecipe = {
        var recipe = EditRecipe()
        recipe.blackAndWhite = BlackAndWhite(isOn: true, red: 60, green: -20, blue: -40)
        recipe.selectiveColor[.orange] = ColorRangeAdjustment(brightness: 30)
        recipe.selectiveColor[.blue] = ColorRangeAdjustment(brightness: -40)
        return recipe
    }()

    /// Vignette -100 on the `crop` reference, so it shows that the vignette centers on the cropped,
    /// straightened frame rather than on the photo.
    static let vignette: EditRecipe = {
        var recipe = crop
        recipe.vignette = VignetteAdjustments(amount: -100)
        return recipe
    }()

    /// Strong, rough grain. At this size each pixel averages many grains, so the render shows
    /// the grain an export shrunk to 400 pixels would have.
    static let grain: EditRecipe = {
        var recipe = EditRecipe()
        recipe.grain = GrainAdjustments(amount: 100, size: 100, roughness: 100)
        return recipe
    }()

    /// The sample has no lights, so it is pushed until the sky clips: halation then shows as a
    /// red fringe where the sky meets the rock, and not inside the sky.
    static let halation: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.exposure = 1.5
        recipe.halation = GlowAdjustments(amount: 100, size: 100)
        return recipe
    }()

    /// The same clipped sky with Bloom, which spreads it over the rock in every color.
    static let bloom: EditRecipe = {
        var recipe = EditRecipe()
        recipe.basic.exposure = 1.5
        recipe.bloom = GlowAdjustments(amount: 100, size: 100)
        return recipe
    }()

    /// The same clipped sky through a grade 1 Black Pro-Mist, with Bloom set, which the filter
    /// replaces: a warm halo over the rock, lifted shadows and lower contrast.
    static let diffusion: EditRecipe = {
        var recipe = bloom
        recipe.diffusion = DiffusionFilter(.blackProMist, strength: 1)
        return recipe
    }()

    /// Red enlarged and blue shrunk far more than any lens needs, so a change to the kernel, its
    /// center or its place in the pipeline shows as fringes that move.
    static let chromaticAberration: EditRecipe = {
        var recipe = EditRecipe()
        recipe.lens.chromaticAberration = ChromaticAberration(red: 1.004, blue: 0.996)
        return recipe
    }()

    /// Distortion and lens vignetting far stronger than the sample's lens needs, so a change to
    /// either model, the fill scale or their place in the pipeline shows.
    static let lensManual: EditRecipe = {
        var recipe = EditRecipe()
        recipe.lens.distortion = 40
        recipe.lens.vignetting = LensVignetting(amount: 60, midpoint: 40)
        return recipe
    }()

    /// Every Transform slider, with Constrain Crop, and a turn, so the correction shows it
    /// comes before the crop's turns.
    /// A healed spot on the rock and a softer cloned one in the sky, under a crop that turns the
    /// photo, so a change to where spots land relative to the crop shows too.
    static let spots: EditRecipe = {
        var recipe = EditRecipe()
        recipe.spots = [
            Spot(x: 0.48, y: 0.4, sourceX: 0.524, sourceY: 0.428, radius: 0.02),
            Spot(mode: .clone, x: 0.3, y: 0.15, sourceX: 0.2, sourceY: 0.17, radius: 0.03, feather: 30, opacity: 80),
        ]
        recipe.crop = Crop(x: 0.1, y: 0.05, width: 0.8, height: 0.8, rotation: 90)
        return recipe
    }()

    /// A long healed stroke across the rock and a cloned one in the sky, under the same crop as
    /// `spots`, so a change to how strokes are drawn, or where they land, shows.
    static let spotStroke: EditRecipe = {
        var recipe = EditRecipe()
        recipe.spots = [
            Spot(x: 0.4, y: 0.42, sourceX: 0.4, sourceY: 0.47, radius: 0.008,
                 path: [CGPoint(x: 0.4, y: 0.42), CGPoint(x: 0.45, y: 0.4), CGPoint(x: 0.5, y: 0.41), CGPoint(x: 0.56, y: 0.38)]),
            Spot(mode: .clone, x: 0.25, y: 0.12, sourceX: 0.25, sourceY: 0.2, radius: 0.01, feather: 20,
                 path: [CGPoint(x: 0.25, y: 0.12), CGPoint(x: 0.35, y: 0.14)]),
        ]
        recipe.crop = Crop(x: 0.1, y: 0.05, width: 0.8, height: 0.8, rotation: 90)
        return recipe
    }()

    /// The sky darkened and cooled by a linear gradient from the top, under a crop that turns the
    /// photo, so a change to where masks land relative to the crop shows too.
    static let maskLinear: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.exposure = -1
        adjustments.highlights = -40
        adjustments.temperature = -20
        var recipe = EditRecipe()
        recipe.layers = [Layer(name: "Sky", mask: Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.45)))),
                               adjustments: adjustments)]
        recipe.crop = Crop(x: 0.1, y: 0.05, width: 0.8, height: 0.8, rotation: 90)
        return recipe
    }()

    /// Everything outside a turned, feathered ellipse darkened, with clarity.
    static let maskRadial: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.exposure = -0.8
        adjustments.clarity = 30
        var recipe = EditRecipe()
        recipe.layers = [Layer(name: "Edges",
                               mask: Mask(.radial(RadialMask(center: CGPoint(x: 0.48, y: 0.45), radiusX: 0.25, radiusY: 0.15,
                                                                 angle: 30, feather: 60)), isInverted: true),
                               adjustments: adjustments)]
        return recipe
    }()

    /// Two strokes across the lower half with lifted shadows, and an erased gap.
    static let maskBrush: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.shadows = 60
        adjustments.exposure = 0.5
        adjustments.saturation = 30
        var recipe = EditRecipe()
        recipe.layers = [Layer(name: "Foreground", mask: Mask(.brush(BrushMask(strokes: [
            BrushStroke(points: [CGPoint(x: 0.1, y: 0.7), CGPoint(x: 0.5, y: 0.75), CGPoint(x: 0.9, y: 0.7)], radius: 0.08),
            BrushStroke(points: [CGPoint(x: 0.2, y: 0.9), CGPoint(x: 0.8, y: 0.9)], radius: 0.05, feather: 20, flow: 60),
            BrushStroke(points: [CGPoint(x: 0.5, y: 0.6), CGPoint(x: 0.5, y: 0.95)], radius: 0.03, erases: true),
        ]))), adjustments: adjustments)]
        return recipe
    }()

    /// The subject Vision found in the sample photo when the references were recorded, brightened,
    /// warmed and given texture. The mask is kept with the references, so Vision changing later
    /// doesn't change the render.
    static let maskSubject: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.exposure = 0.5
        adjustments.texture = 40
        adjustments.temperature = 15
        let png = (try? Data(contentsOf: subjectMaskFile)) ?? Data()
        var recipe = EditRecipe()
        recipe.layers = [Layer(name: "Subject", mask: Mask(.subject(SubjectMask(png: png))), adjustments: adjustments)]
        return recipe
    }()

    /// The bright sky darkened by a luminance range, which leaves the darker rock alone.
    static let maskLuminance: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.exposure = -0.7
        adjustments.highlights = -30
        var recipe = EditRecipe()
        recipe.layers = [Layer(name: "Highlights", mask: Mask(.luminance(LuminanceRangeMask(lower: 65, upper: 100, smoothness: 40))),
                               adjustments: adjustments)]
        return recipe
    }()

    /// The pink clouds, picked from the photo, made warmer and more saturated by a color range.
    static let maskColor: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.saturation = 50
        adjustments.temperature = 20
        adjustments.exposure = 0.3
        var recipe = EditRecipe()
        let pink = ColorSample(red: 0.406, green: 0.263, blue: 0.276, at: CGPoint(x: 0.75, y: 0.29))
        recipe.layers = [Layer(name: "Clouds", mask: Mask(.color(ColorRangeMask(samples: [pink], refine: 60))),
                               adjustments: adjustments)]
        return recipe
    }()

    /// A gradient from the top narrowed to the bright sky by a luminance range, so the peaks it
    /// reaches stay as they were, and an inverted radial gradient subtracted around the dome.
    static let maskCombined: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.exposure = -1
        adjustments.temperature = -25
        var recipe = EditRecipe()
        recipe.layers = [Layer(name: "Sky", masks: [
            Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.5)))),
            Mask(.luminance(LuminanceRangeMask(lower: 55, upper: 100, smoothness: 30)), operation: .intersect),
            Mask(.radial(RadialMask(center: CGPoint(x: 0.5, y: 0.3), radiusX: 0.12, radiusY: 0.1, feather: 80)),
                 operation: .subtract),
        ], adjustments: adjustments)]
        return recipe
    }()

    static let subjectMaskFile = referencesFolder.appendingPathComponent("mask-subject-input.png")

    static let perspective: EditRecipe = {
        var recipe = EditRecipe()
        recipe.transform = PerspectiveTransform(vertical: -25, horizontal: 10, rotate: 1.5, aspect: 10,
                                                scale: 105, xOffset: 4, yOffset: -3)
        recipe.crop = Crop(rotation: 90)
        return recipe
    }()

    /// Sharpening and noise reduction, rendered at 100% on a region at the photo's center, since
    /// the decoder sharpens only above half size. The camera's own detail is kept as a reference
    /// too, so a change to the defaults shows. The sample is ISO 64, where the decoder's luminance
    /// noise reduction does almost nothing, so the noise reduction render mostly shows color.
    static let detailReferences: [(name: String, recipe: EditRecipe)] = [
        ("detail-camera", EditRecipe(profile: .apple)),
        ("sharpening", EditRecipe(profile: .apple, detail: DetailAdjustments(sharpening: 100))),
        ("noise-reduction", EditRecipe(profile: .apple, detail: DetailAdjustments(sharpening: 0, noiseReduction: 100,
                                                                                  noiseReductionDetail: 0, colorNoiseReduction: 100))),
        ("detail-mask-luminance", detailMaskLuminance),
        // The film's own grain and scatter at full resolution, where each pixel is 3.7 µm of film.
        ("film-grain", apple(film(exposure: 0))),
        // CineStill 800T's coarse blue grain, blurred by each channel's own amount (process version 6).
        ("film-grain-cinestill-800t", apple(film(.cinestill800T, exposure: 0))),
        // A black-and-white stock's grain: one silver layer, the same in every channel.
        ("film-grain-trix-400", apple(film(.kodakTriX400, exposure: 0))),
    ]

    /// The shadows lifted through a luminance range, at full resolution, where the range is
    /// measured on the photo shrunk: the rock keeps its texture rather than turning hazy.
    static let detailMaskLuminance: EditRecipe = {
        var adjustments = LocalAdjustments()
        adjustments.exposure = 1.2
        var recipe = EditRecipe(profile: .apple)
        recipe.layers = [Layer(name: "Shadows", mask: Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 30, smoothness: 50))),
                               adjustments: adjustments)]
        return recipe
    }()

    static let size = CGSize(width: 400, height: 400)
    /// Allows for rounding differences between GPUs, in 8-bit steps per channel.
    static let tolerance = 2

    @Test("Renders of the sample photo match the reference renders", .enabled(if: SampleFingerprint.matchesReferences))
    func matchesReferences() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        for reference in try await renders(renderer) {
            let actual = reference.image
            let expected = try #require(CIImage(contentsOf: referencesFolder.appendingPathComponent("\(reference.name).png")))
            #expect(actual.extent == expected.extent, "\(reference.name): size changed")
            guard actual.extent == expected.extent else { continue }
            let difference = largestDifference(pixels(actual), pixels(expected))
            #expect(difference <= Self.tolerance, "\(reference.name): a channel differs by \(difference) steps")
        }
    }

    @Test("Record the reference renders", .enabled(if: sampleDNG != nil && isRecording))
    func record() async throws {
        let url = try #require(sampleDNG)
        let renderer = try RAWRenderer()
        try await renderer.open(url)
        try FileManager.default.createDirectory(at: referencesFolder, withIntermediateDirectories: true)
        // The subject mask is found once and kept, since `maskSubject` reads it.
        if !FileManager.default.fileExists(atPath: Self.subjectMaskFile.path) {
            let subject = try #require(try await renderer.subjectMask(recipe: EditRecipe()))
            try subject.png.write(to: Self.subjectMaskFile)
        }
        for reference in try await renders(renderer) {
            try CIContext().writePNGRepresentation(of: reference.image, to: referencesFolder.appendingPathComponent("\(reference.name).png"),
                                                   format: .RGBA8, colorSpace: RAWRenderer.colorSpace)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(try SampleFingerprint(of: url)).write(to: SampleFingerprint.file)
    }

    /// Every reference rendered from the open photo, named as its PNG.
    private func renders(_ renderer: RAWRenderer) async throws -> [(name: String, image: CIImage)] {
        var result: [(name: String, image: CIImage)] = []
        for reference in Self.references {
            result.append((reference.name, try await image(renderer.render(fitting: Self.size, recipe: reference.recipe,
                                                                            lut: reference.lut))))
        }
        let photo = try await renderer.render(fitting: Self.size, recipe: EditRecipe(profile: .apple)).photoSize
        let region = CGRect(x: 0.5 - Self.size.width / photo.width / 2, y: 0.5 - Self.size.height / photo.height / 2,
                            width: Self.size.width / photo.width, height: Self.size.height / photo.height)
        for reference in Self.detailReferences {
            result.append((reference.name, try await image(renderer.render(region: region, scale: 1, recipe: reference.recipe))))
        }
        return result
    }

    private func image(_ photo: RenderedPhoto) throws -> CIImage {
        try #require(CIImage(mtlTexture: photo.texture, options: [.colorSpace: RAWRenderer.colorSpace]))
    }

    private func pixels(_ image: CIImage) -> [UInt8] {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        CIContext().render(image, toBitmap: &bytes, rowBytes: width * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: RAWRenderer.colorSpace)
        return bytes
    }

    private func largestDifference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        zip(a, b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }
}

/// Identifies the photo the references were rendered from.
struct SampleFingerprint: Codable, Equatable {
    var fileName: String
    var byteCount: Int
    var sha256: String

    init(of url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        fileName = url.lastPathComponent
        byteCount = data.count
        sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static let file = referencesFolder.appendingPathComponent("sample.json")

    static var matchesReferences: Bool {
        guard let sampleDNG, !isRecording,
              let data = try? Data(contentsOf: file),
              let recorded = try? JSONDecoder().decode(SampleFingerprint.self, from: data)
        else { return false }
        return (try? SampleFingerprint(of: sampleDNG)) == recorded
    }
}

private let referencesFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("References")

private let isRecording = ProcessInfo.processInfo.environment["PROOF_RECORD_REFERENCES"] == "1"
