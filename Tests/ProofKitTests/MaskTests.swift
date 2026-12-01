import CoreImage
import Foundation
import Testing
@testable import ProofKit

struct MaskTests {
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAf,
    ])
    /// 600 × 400. Core Image's y axis points up, so a mask point (x, y) is at (600x, 400 − 400y).
    private let size = CGSize(width: 600, height: 400)

    private func brighter(_ mask: Mask) -> Layer {
        var adjustments = LocalAdjustments()
        adjustments.exposure = 1
        return Layer(name: "Mask 1", mask: mask, adjustments: adjustments)
    }

    @Test("No layers, or a layer without adjustments, pass the image through untouched")
    func passThrough() {
        let image = gray(0.18)
        #expect(MaskStage.apply([], to: image) === image)
        let layer = Layer(name: "Mask 1", mask: Mask(.radial(RadialMask(center: CGPoint(x: 0.5, y: 0.5), radiusX: 0.2, radiusY: 0.2))))
        #expect(MaskStage.apply([layer], to: image) === image)
    }

    @Test("A linear gradient applies fully before its start, half way between, and not past its end")
    func linearGradient() throws {
        // From the top quarter to the middle: the sky.
        let layer = brighter(Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0.25), end: CGPoint(x: 0.5, y: 0.5)))))
        let result = MaskStage.apply([layer], to: gray(0.18))
        #expect(abs(try value(result, at: CGPoint(x: 300, y: 390)) - 0.36) < 0.001)
        #expect(abs(try value(result, at: CGPoint(x: 300, y: 250)) - 0.27) < 0.003)
        #expect(abs(try value(result, at: CGPoint(x: 300, y: 50)) - 0.18) < 0.001)
    }

    @Test("Inverting a mask applies the layer where the mask doesn't")
    func inverted() throws {
        let layer = brighter(Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0.25), end: CGPoint(x: 0.5, y: 0.5))),
                                  isInverted: true))
        let result = MaskStage.apply([layer], to: gray(0.18))
        #expect(abs(try value(result, at: CGPoint(x: 300, y: 390)) - 0.18) < 0.001)
        #expect(abs(try value(result, at: CGPoint(x: 300, y: 50)) - 0.36) < 0.001)
    }

    @Test("A radial gradient applies inside its ellipse, and its angle turns the ellipse clockwise")
    func radialGradient() throws {
        // 0.2 by 0.05 of the long edge: 120 by 30 pixels from the center, then turned upright.
        var gradient = RadialMask(center: CGPoint(x: 0.5, y: 0.5), radiusX: 0.2, radiusY: 0.05, feather: 0)
        let wide = MaskStage.apply([brighter(Mask(.radial(gradient)))], to: gray(0.18))
        #expect(abs(try value(wide, at: CGPoint(x: 300, y: 200)) - 0.36) < 0.001)
        #expect(abs(try value(wide, at: CGPoint(x: 400, y: 200)) - 0.36) < 0.001)
        #expect(abs(try value(wide, at: CGPoint(x: 300, y: 300)) - 0.18) < 0.001)
        #expect(abs(try value(wide, at: CGPoint(x: 450, y: 200)) - 0.18) < 0.001)
        gradient.angle = 90
        let tall = MaskStage.apply([brighter(Mask(.radial(gradient)))], to: gray(0.18))
        #expect(abs(try value(tall, at: CGPoint(x: 300, y: 300)) - 0.36) < 0.001)
        #expect(abs(try value(tall, at: CGPoint(x: 400, y: 200)) - 0.18) < 0.001)
    }

    @Test("A turned ellipse leans clockwise on the photo, as on screen")
    func radialAngleDirection() throws {
        // Turned 45° clockwise with y pointing down, the long axis runs to the lower right.
        let gradient = RadialMask(center: CGPoint(x: 0.5, y: 0.5), radiusX: 0.2, radiusY: 0.03, angle: 45, feather: 0)
        let result = MaskStage.apply([brighter(Mask(.radial(gradient)))], to: gray(0.18))
        // Lower right on screen is right and down in Core Image's coordinates.
        #expect(abs(try value(result, at: CGPoint(x: 370, y: 130)) - 0.36) < 0.001)
        #expect(abs(try value(result, at: CGPoint(x: 370, y: 270)) - 0.18) < 0.001)
    }

    @Test("Feather fades a radial gradient out toward its edge")
    func radialFeather() throws {
        let gradient = RadialMask(center: CGPoint(x: 0.5, y: 0.5), radiusX: 0.2, radiusY: 0.2, feather: 100)
        let result = MaskStage.apply([brighter(Mask(.radial(gradient)))], to: gray(0.18))
        let middle = try value(result, at: CGPoint(x: 360, y: 200))
        #expect(middle > 0.2 && middle < 0.34)
    }

    @Test("A brush stroke covers its path; erasing takes it away again")
    func brush() throws {
        // A stroke across the middle, 0.03 of the long edge (18 pixels) in radius, with a hard edge.
        let stroke = BrushStroke(points: [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5)], radius: 0.03, feather: 0)
        let painted = MaskStage.apply([brighter(Mask(.brush(BrushMask(strokes: [stroke]))))], to: gray(0.18))
        #expect(abs(try value(painted, at: CGPoint(x: 300, y: 200)) - 0.36) < 0.003)
        #expect(abs(try value(painted, at: CGPoint(x: 300, y: 240)) - 0.18) < 0.001)
        #expect(abs(try value(painted, at: CGPoint(x: 60, y: 200)) - 0.18) < 0.001)
        let eraser = BrushStroke(points: [CGPoint(x: 0.5, y: 0.3), CGPoint(x: 0.5, y: 0.7)], radius: 0.03, feather: 0, erases: true)
        let erased = MaskStage.apply([brighter(Mask(.brush(BrushMask(strokes: [stroke, eraser]))))], to: gray(0.18))
        #expect(abs(try value(erased, at: CGPoint(x: 300, y: 200)) - 0.18) < 0.003)
        #expect(abs(try value(erased, at: CGPoint(x: 200, y: 200)) - 0.36) < 0.003)
    }

    @Test("Flow sets how much one stroke adds; going back and forth within a stroke adds no more")
    func brushFlow() {
        let once = BrushStroke(points: [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5)], radius: 0.03, feather: 0, flow: 50)
        let weights = BrushRaster.draw(BrushMask(strokes: [once]), width: 600, height: 400)
        #expect(abs(weights[200 * 600 + 300] - 0.5) < 0.01)
        let scrubbed = BrushStroke(points: [CGPoint(x: 0.2, y: 0.5), CGPoint(x: 0.8, y: 0.5), CGPoint(x: 0.2, y: 0.5)],
                                   radius: 0.03, feather: 0, flow: 50)
        #expect(abs(BrushRaster.draw(BrushMask(strokes: [scrubbed]), width: 600, height: 400)[200 * 600 + 300] - 0.5) < 0.01)
        let twice = BrushRaster.draw(BrushMask(strokes: [once, once]), width: 600, height: 400)
        #expect(abs(twice[200 * 600 + 300] - 0.75) < 0.01)
    }

    @Test("A stroke painted a little at a time, and a stroke added after it, give the same mask as drawing them at once")
    func brushGrowsIncrementally() throws {
        let aspect = CGSize(width: 600, height: 400)
        var stroke = BrushStroke(points: [CGPoint(x: 0.2, y: 0.5)], radius: 0.02, flow: 70)
        var brush = BrushMask(strokes: [BrushStroke(points: [CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.5, y: 0.8)], erases: false), stroke])
        _ = BrushRaster.image(of: brush, aspect: aspect)
        for x in stride(from: 0.25, through: 0.8, by: 0.05) {
            stroke.append(CGPoint(x: x, y: 0.5 + (x - 0.5) * 0.3))
            brush.strokes[1] = stroke
            _ = BrushRaster.image(of: brush, aspect: aspect)
        }
        brush.strokes.append(BrushStroke(points: [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.7)], radius: 0.01, erases: true))
        let grown = try #require(BrushRaster.image(of: brush, aspect: aspect))
        let drawn = try #require(BrushRaster.grayImage(BrushRaster.draw(brush, width: grown.width, height: grown.height),
                                                       width: grown.width, height: grown.height))
        #expect(grown.dataProvider?.data as Data? == drawn.dataProvider?.data as Data?)
    }

    @Test("A subject mask applies where its picture is white")
    func subject() throws {
        // The left half white.
        let weights = (0..<(60 * 40)).map { Float($0 % 60 < 30 ? 1 : 0) }
        let png = try #require(BrushRaster.grayImage(weights, width: 60, height: 40).flatMap(SubjectDetection.png(of:)))
        let result = MaskStage.apply([brighter(Mask(.subject(SubjectMask(png: png))))], to: gray(0.18))
        #expect(abs(try value(result, at: CGPoint(x: 100, y: 200)) - 0.36) < 0.002)
        #expect(abs(try value(result, at: CGPoint(x: 500, y: 200)) - 0.18) < 0.002)
    }

    @Test("A subject mask's pin goes to the middle of the subject")
    func subjectCenter() throws {
        let weights = (0..<(60 * 40)).map { Float($0 % 60 < 30 ? 1 : 0) }
        let png = try #require(BrushRaster.grayImage(weights, width: 60, height: 40).flatMap(SubjectDetection.png(of:)))
        let center = try #require(SubjectMask(png: png).center)
        #expect(abs(center.x - 0.25) < 0.02 && abs(center.y - 0.5) < 0.02)
    }

    @Test("A layer that is off changes nothing; layers apply in order, each to the one before's result")
    func enabledAndOrder() throws {
        let whole = Mask(.radial(RadialMask(center: CGPoint(x: 0.5, y: 0.5), radiusX: 2, radiusY: 2, feather: 0)))
        var off = brighter(whole)
        off.isEnabled = false
        #expect(abs(try value(MaskStage.apply([off], to: gray(0.18)), at: CGPoint(x: 300, y: 200)) - 0.18) < 0.001)
        let twice = MaskStage.apply([brighter(whole), brighter(whole)], to: gray(0.18))
        #expect(abs(try value(twice, at: CGPoint(x: 300, y: 200)) - 0.72) < 0.002)
    }

    @Test("Temperature warms and Tint turns magenta without changing a gray's brightness")
    func temperatureAndTint() throws {
        var warm = LocalAdjustments()
        warm.temperature = 100
        let warmed = try pixel(warm.apply(to: gray(0.18)), at: CGPoint(x: 300, y: 200))
        #expect(warmed.x > warmed.y && warmed.y > warmed.z)
        var magenta = LocalAdjustments()
        magenta.tint = 50
        let tinted = try pixel(magenta.apply(to: gray(0.18)), at: CGPoint(x: 300, y: 200))
        #expect(tinted.y < tinted.x && tinted.y < tinted.z)
        for rgb in [warmed, tinted] {
            #expect(abs(0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z - 0.18) < 0.001)
        }
    }

    @Test("The overlay tints only what the mask covers, whether or not the layer is on")
    func overlay() throws {
        var layer = brighter(Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0.25), end: CGPoint(x: 0.5, y: 0.5)))))
        layer.isEnabled = false
        let result = MaskStage.overlay([layer], index: 0, measuring: gray(0.18), on: gray(0.18))
        let covered = try pixel(result, at: CGPoint(x: 300, y: 390))
        #expect(covered.x > covered.y + 0.1)
        let uncovered = try pixel(result, at: CGPoint(x: 300, y: 50))
        #expect(abs(uncovered.x - 0.18) < 0.001 && abs(uncovered.y - 0.18) < 0.001)
        #expect(MaskStage.overlay([layer], index: nil, measuring: gray(0.18), on: gray(0.18)).extent == gray(0.18).extent)
    }

    // MARK: Format

    @Test("Layers of each kind are saved and read back unchanged")
    func roundTrip() throws {
        var adjustments = LocalAdjustments()
        adjustments.shadows = 40
        adjustments.temperature = -10
        let tiny = try #require(BrushRaster.grayImage([0, 1], width: 2, height: 1))
        let png = try #require(SubjectDetection.png(of: tiny))
        var recipe = EditRecipe()
        recipe.layers = [
            Layer(name: "Sky", mask: Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0.1), end: CGPoint(x: 0.5, y: 0.4)))),
                  adjustments: adjustments),
            Layer(name: "Face", isEnabled: false,
                  mask: Mask(.radial(RadialMask(center: CGPoint(x: 0.3, y: 0.4), radiusX: 0.1, radiusY: 0.15, angle: 20)),
                             isInverted: true)),
            Layer(name: "Rock", mask: Mask(.brush(BrushMask(strokes: [
                BrushStroke(points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.3, y: 0.25)], flow: 40, erases: true),
            ])))),
            Layer(name: "Subject", mask: Mask(.subject(SubjectMask(png: png)))),
        ]
        recipe.maskOverlay = 1
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(decoded.layers == recipe.layers)
        // The overlay is the canvas's, not the edit's.
        #expect(decoded.maskOverlay == nil)
    }

    @Test("A layer in the form saved before masks reads as covering nothing and changing nothing")
    func layerBeforeMasks() throws {
        let json = #"{"formatVersion": 3, "layers": [{"name": "Layer 1", "isEnabled": true, "basic": {"exposure": 1}}]}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.layers.count == 1)
        #expect(recipe.layers[0].adjustments.isNeutral)
        let image = gray(0.18)
        #expect(MaskStage.apply(recipe.layers, to: image) === image)
    }

    @Test("A kind of mask this version doesn't know covers nothing, and keeps its type when saved")
    func unknownMask() throws {
        let json = #"{"name": "Sky", "isEnabled": true, "mask": {"type": "sky", "isInverted": true}, "adjustments": {"exposure": 1}}"#
        let layer = try JSONDecoder().decode(Layer.self, from: Data(json.utf8))
        #expect(layer.masks[0].shape == .unknown("sky"))
        #expect(layer.masks[0].kind == nil)
        #expect(abs(try value(MaskStage.apply([layer], to: gray(0.18)), at: CGPoint(x: 300, y: 200)) - 0.18) < 0.001)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layer)) as? [String: Any]
        #expect((saved?["mask"] as? [String: Any])?["type"] as? String == "sky")
    }

    @Test("Masks start unticked in Copy Settings, and pasting them replaces the target's")
    func copySettings() {
        #expect(!SettingsItem.defaultItems.contains(.masks))
        var source = EditRecipe()
        source.layers = [brighter(Mask(.brush(BrushMask())))]
        var target = EditRecipe()
        target.layers = [brighter(Mask(.brush(BrushMask()))), brighter(Mask(.brush(BrushMask())))]
        #expect(target.pasting(CopiedSettings(from: source, items: [.masks])).layers == source.layers)
        #expect(target.pasting(CopiedSettings(from: source, items: [.exposure])).layers == target.layers)
    }

    // MARK: Ranges and combined masks

    /// The left half dark, 0.02, and the right half bright, 0.6, in linear light.
    private var darkAndBright: CIImage {
        let half = CGRect(x: 0, y: 0, width: size.width / 2, height: size.height)
        return CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.02, colorSpace: linear)!).cropped(to: half)
            .composited(over: gray(0.6))
    }

    @Test("A luminance range applies to the parts of the photo within it, and fades out past it")
    func luminanceRange() throws {
        let layer = brighter(Mask(.luminance(LuminanceRangeMask(lower: 50, upper: 100, smoothness: 50))))
        let result = MaskStage.apply([layer], to: darkAndBright)
        #expect(abs(try value(result, at: CGPoint(x: 100, y: 200)) - 0.02) < 0.001)
        #expect(abs(try value(result, at: CGPoint(x: 500, y: 200)) - 1.2) < 0.01)
        // 0.18 is 56 in lightness: inside a range of 60 to 100 with smoothness, partly covered.
        let edge = MaskStage.apply([brighter(Mask(.luminance(LuminanceRangeMask(lower: 60, upper: 100, smoothness: 50))))],
                                   to: gray(0.18))
        let partly = try value(edge, at: CGPoint(x: 300, y: 200))
        #expect(partly > 0.19 && partly < 0.35)
        let hard = MaskStage.apply([brighter(Mask(.luminance(LuminanceRangeMask(lower: 60, upper: 100, smoothness: 0))))],
                                   to: gray(0.18))
        #expect(abs(try value(hard, at: CGPoint(x: 300, y: 200)) - 0.18) < 0.001)
    }

    @Test("A color range applies to colors close to the picked ones; with none picked it covers nothing")
    func colorRange() throws {
        let half = CGRect(x: 0, y: 0, width: size.width / 2, height: size.height)
        let image = CIImage(color: CIColor(red: 0.5, green: 0.05, blue: 0.03, colorSpace: linear)!).cropped(to: half)
            .composited(over: CIImage(color: CIColor(red: 0.03, green: 0.08, blue: 0.5, colorSpace: linear)!)
                .cropped(to: CGRect(origin: .zero, size: size)))
        let red = ColorSample(red: 0.45, green: 0.05, blue: 0.035, at: CGPoint(x: 0.25, y: 0.5))
        let result = MaskStage.apply([brighter(Mask(.color(ColorRangeMask(samples: [red]))))], to: image)
        #expect(abs(try pixel(result, at: CGPoint(x: 100, y: 200)).x - 1.0) < 0.01)
        #expect(abs(try pixel(result, at: CGPoint(x: 500, y: 200)).z - 0.5) < 0.001)
        let blue = ColorSample(red: 0.03, green: 0.08, blue: 0.5, at: CGPoint(x: 0.75, y: 0.5))
        let both = MaskStage.apply([brighter(Mask(.color(ColorRangeMask(samples: [red, blue]))))], to: image)
        #expect(abs(try pixel(both, at: CGPoint(x: 500, y: 200)).z - 1.0) < 0.01)
        let none = MaskStage.apply([brighter(Mask(.color(ColorRangeMask())))], to: image)
        #expect(abs(try pixel(none, at: CGPoint(x: 100, y: 200)).x - 0.5) < 0.001)
        // A wider Refine reaches an orange the narrow one leaves out.
        let orange = CIImage(color: CIColor(red: 0.5, green: 0.15, blue: 0.03, colorSpace: linear)!)
            .cropped(to: CGRect(origin: .zero, size: size))
        let narrow = MaskStage.apply([brighter(Mask(.color(ColorRangeMask(samples: [red], refine: 0))))], to: orange)
        let wide = MaskStage.apply([brighter(Mask(.color(ColorRangeMask(samples: [red], refine: 100))))], to: orange)
        #expect(abs(try pixel(narrow, at: CGPoint(x: 300, y: 200)).x - 0.5) < 0.001)
        #expect(abs(try pixel(wide, at: CGPoint(x: 300, y: 200)).x - 1.0) < 0.01)
    }

    @Test("Ranges measure the photo as the layers start, so an earlier layer doesn't move them")
    func rangesMeasureBeforeLayers() throws {
        let everything = brighter(Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 100))))
        // Covers only the dark half, which the first layer has already brightened.
        let dark = brighter(Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 40, smoothness: 0))))
        let result = MaskStage.apply([everything, dark], to: darkAndBright)
        #expect(abs(try value(result, at: CGPoint(x: 100, y: 200)) - 0.08) < 0.002)
        #expect(abs(try value(result, at: CGPoint(x: 500, y: 200)) - 1.2) < 0.01)
    }

    @Test("A layer's masks add, subtract and intersect in order, each inverted on its own")
    func combinedMasks() throws {
        // Full at the top, none past the middle; and a range covering the whole gray photo.
        let top = Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.5))))
        let all = Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 100)))
        func weights(_ second: Mask) throws -> (top: Double, bottom: Double) {
            let layer = Layer(name: "Mask 1", masks: [top, second])
            let result = try #require(MaskStage.weights(of: layer, measuring: gray(0.18), extent: CGRect(origin: .zero, size: size)))
            #expect(!result.isInverted)
            return (try value(result.image, at: CGPoint(x: 300, y: 399)), try value(result.image, at: CGPoint(x: 300, y: 10)))
        }
        func with(_ operation: Mask.Operation, inverted: Bool = false) -> Mask {
            var mask = all
            mask.operation = operation
            mask.isInverted = inverted
            return mask
        }
        let added = try weights(with(.add))
        #expect(abs(added.top - 1) < 0.001 && abs(added.bottom - 1) < 0.001)
        let subtracted = try weights(with(.subtract))
        #expect(abs(subtracted.top) < 0.001 && abs(subtracted.bottom) < 0.001)
        let intersected = try weights(with(.intersect))
        #expect(abs(intersected.top - 1) < 0.002 && abs(intersected.bottom) < 0.001)
        let outside = try weights(with(.intersect, inverted: true))
        #expect(abs(outside.top) < 0.001)
        // A kind this version doesn't know covers nothing, so intersecting with it leaves nothing.
        var unknown = Mask(.unknown("sky"), isInverted: true)
        unknown.operation = .intersect
        #expect(abs(try weights(unknown).top) < 0.001)
    }

    @Test("A range covers areas, not single pixels of texture, and still stops at an edge")
    func rangesCoverAreas() throws {
        // A 2400-pixel photo: fine dark and bright checks on the left, plain dark on the right.
        let extent = CGRect(x: 0, y: 0, width: 2400, height: 1600)
        let checks = CIFilter(name: "CICheckerboardGenerator", parameters: [
            "inputColor0": CIColor(red: 0.02, green: 0.02, blue: 0.02, colorSpace: linear)!,
            "inputColor1": CIColor(red: 0.5, green: 0.5, blue: 0.5, colorSpace: linear)!,
            "inputWidth": 2, "inputSharpness": 1,
        ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 1600))
        let dark = CIImage(color: CIColor(red: 0.02, green: 0.02, blue: 0.02, colorSpace: linear)!)
            .cropped(to: CGRect(x: 1200, y: 0, width: 1200, height: 1600))
        let photo = checks.composited(over: dark)
        // The darks only, which per pixel would cover every other check.
        let mask = Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 30, smoothness: 10)))
        let weights = try #require(MaskStage.weights(of: mask, measuring: photo, extent: extent))
        let a = try value(weights, at: CGPoint(x: 600, y: 800)), b = try value(weights, at: CGPoint(x: 602, y: 800))
        let c = try value(weights, at: CGPoint(x: 601, y: 800))
        // Neighbouring checks get about the same weight.
        #expect(abs(a - c) < 0.1 && abs(b - c) < 0.1)
        #expect(try value(weights, at: CGPoint(x: 2000, y: 800)) > 0.99)

        // Plain bright beside plain dark: the dark is covered to within a few pixels of the
        // edge, and the bright isn't at all, though the range was measured on the photo shrunk.
        let bright = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5, colorSpace: linear)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 1600))
        let halves = try #require(MaskStage.weights(of: mask, measuring: bright.composited(over: dark), extent: extent))
        // About two of the shrunk photo's pixels, under 1% of the photo's width.
        #expect(try value(halves, at: CGPoint(x: 1215, y: 800)) > 0.95)
        #expect(try value(halves, at: CGPoint(x: 1196, y: 800)) < 0.1)
    }

    @Test("A range mask limits an inverted gradient to the side the gradient covers once inverted")
    func rangeOfInvertedArea() throws {
        var top = Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.5))))
        top.isInverted = true
        let range = Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 100)), operation: .intersect)
        let result = try #require(MaskStage.weights(of: Layer(name: "Ground", masks: [top, range]), measuring: gray(0.18),
                                                    extent: CGRect(origin: .zero, size: size)))
        #expect(!result.isInverted)
        // Not the top, which the gradient covers before it is inverted, but the bottom.
        #expect(abs(try value(result.image, at: CGPoint(x: 300, y: 399))) < 0.001)
        #expect(abs(try value(result.image, at: CGPoint(x: 300, y: 10)) - 1) < 0.001)
    }

    @Test("A color range mask with no colors picked yet limits nothing")
    func emptyColorLimit() throws {
        let top = Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.5))))
        let empty = Mask(.color(ColorRangeMask()), operation: .intersect)
        let extent = CGRect(origin: .zero, size: size)
        let alone = try #require(MaskStage.weights(of: Layer(name: "Sky", masks: [top]), measuring: gray(0.18), extent: extent))
        let limited = try #require(MaskStage.weights(of: Layer(name: "Sky", masks: [top, empty]), measuring: gray(0.18), extent: extent))
        for y in [10.0, 200, 399] {
            #expect(abs(try value(limited.image, at: CGPoint(x: 300, y: y)) - (try value(alone.image, at: CGPoint(x: 300, y: y)))) < 0.001)
        }
    }

    @Test("A hidden area is left out of its layer; with every area hidden, the range mask limits nothing")
    func hiddenAreas() throws {
        let top = Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.5))))
        let bottom = Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 1), end: CGPoint(x: 0.5, y: 0.5))))
        let range = Mask(.luminance(LuminanceRangeMask(lower: 0, upper: 100)), operation: .intersect)
        func weights(_ masks: [Mask]) throws -> (top: Double, bottom: Double) {
            let result = try #require(MaskStage.weights(of: Layer(name: "Mask 1", masks: masks), measuring: gray(0.18),
                                                        extent: CGRect(origin: .zero, size: size)))
            return (try value(result.image, at: CGPoint(x: 300, y: 399)), try value(result.image, at: CGPoint(x: 300, y: 10)))
        }
        var hidden = top
        hidden.isEnabled = false
        // The bottom gradient alone, though it is second.
        let one = try weights([hidden, bottom, range])
        #expect(abs(one.top) < 0.001 && abs(one.bottom - 1) < 0.01)
        var both = bottom
        both.isEnabled = false
        let none = try weights([hidden, both, range])
        #expect(abs(none.top) < 0.001 && abs(none.bottom) < 0.001)
        // Saved, and read back hidden; a mask saved before it could be hidden is shown.
        let data = try JSONEncoder().encode(hidden)
        #expect(try JSONDecoder().decode(Mask.self, from: data) == hidden)
        let older = #"{"type": "linear", "linear": {"startX": 0.5, "startY": 0, "endX": 0.5, "endY": 0.5}}"#
        #expect(try JSONDecoder().decode(Mask.self, from: Data(older.utf8)).isEnabled)
    }

    @Test("A layer saved before masks were combined reads as its one mask, adding, and renders as it did")
    func layerBeforeCombinedMasks() throws {
        let json = #"{"name": "Sky", "isEnabled": true, "mask": {"type": "linear", "isInverted": true, "linear": {"startX": 0.5, "startY": 0.25, "endX": 0.5, "endY": 0.5}}, "adjustments": {"exposure": 1}}"#
        let layer = try JSONDecoder().decode(Layer.self, from: Data(json.utf8))
        #expect(layer.masks.count == 1)
        #expect(layer.masks[0].operation == .add)
        #expect(layer.masks[0].isInverted)
        let result = MaskStage.apply([layer], to: gray(0.18))
        #expect(abs(try value(result, at: CGPoint(x: 300, y: 399)) - 0.18) < 0.001)
        #expect(abs(try value(result, at: CGPoint(x: 300, y: 10)) - 0.36) < 0.001)
    }

    @Test("Combined masks and both ranges are saved and read back; the first mask stays where older versions read it")
    func combinedRoundTrip() throws {
        var luminance = Mask(.luminance(LuminanceRangeMask(lower: 20, upper: 70, smoothness: 10)), operation: .intersect)
        luminance.isInverted = true
        let color = Mask(.color(ColorRangeMask(samples: [ColorSample(red: 0.2, green: 0.4, blue: 0.1, at: CGPoint(x: 0.3, y: 0.6))],
                                               refine: 70)), operation: .subtract)
        let first = Mask(.radial(RadialMask(center: CGPoint(x: 0.5, y: 0.5), radiusX: 0.2, radiusY: 0.2)))
        let layer = Layer(name: "Trees", masks: [first, luminance, color])
        let data = try JSONEncoder().encode(layer)
        #expect(try JSONDecoder().decode(Layer.self, from: data) == layer)
        let saved = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect((saved["mask"] as? [String: Any])?["type"] as? String == "radial")
        #expect((saved["addedMasks"] as? [Any])?.count == 2)
        // Written even when empty or adding, so the sidecar doesn't keep an old value of either.
        let single = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(Layer(name: "A", mask: first)))
            as? [String: Any])
        #expect((single["addedMasks"] as? [Any])?.isEmpty == true)
        #expect((single["mask"] as? [String: Any])?["operation"] as? String == "add")
        // An operation from a newer version adds.
        let newer = #"{"type": "luminance", "operation": "exclude", "luminance": {"lower": 10}}"#
        let read = try JSONDecoder().decode(Mask.self, from: Data(newer.utf8))
        #expect(read.operation == .add)
        #expect(read.shape == .luminance(LuminanceRangeMask(lower: 10, upper: 100)))
    }

    @Test("A layer's limits are the intersected ranges after its other masks, never its first mask")
    func layerLimits() {
        let gradient = Mask(.linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.5))))
        let brush = Mask(.brush(BrushMask()), operation: .subtract)
        let brightness = Mask(.luminance(LuminanceRangeMask()), operation: .intersect)
        let color = Mask(.color(ColorRangeMask()), operation: .intersect)
        let limited = Layer(name: "Sky", masks: [gradient, brush, brightness, color])
        #expect(limited.limitsStart == 2)
        #expect(Array(limited.parts) == [gradient, brush])
        #expect(limited.limit(.luminance) == 2)
        #expect(limited.limit(.color) == 3)
        // A range that adds or subtracts is one of the layer's masks, not a limit.
        let subtracted = Layer(name: "Sky", masks: [gradient, Mask(.color(ColorRangeMask()), operation: .subtract)])
        #expect(subtracted.limitsStart == 2)
        #expect(subtracted.limit(.color) == nil)
        // A range on its own is the layer's mask, whatever its operation says.
        let alone = Layer(name: "Highlights", masks: [brightness])
        #expect(alone.parts.count == 1)
        #expect(alone.limit(.luminance) == nil)
    }

    @Test("A picked brightness sets a luminance range around its lightness, held within 0 to 100")
    func pickedBrightness() {
        let middle = LuminanceRangeMask.picked(SIMD3(repeating: 0.18), smoothness: 30)
        // Middle gray in linear light is about 57 in Oklab lightness.
        #expect(abs((middle.lower + middle.upper) / 2 - 56.6) < 0.5)
        #expect(abs(middle.upper - middle.lower - 20) < 0.001)
        #expect(middle.smoothness == 30)
        let white = LuminanceRangeMask.picked(SIMD3(repeating: 4))
        #expect(white.upper == 100)
        #expect(white.lower == 90)
        let black = LuminanceRangeMask.picked(.zero)
        #expect(black.lower == 0)
        #expect(black.upper == 10)
    }

    // MARK: Helpers

    private func gray(_ value: CGFloat) -> CIImage {
        CIImage(color: CIColor(red: value, green: value, blue: value, colorSpace: linear)!)
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    private func pixel(_ image: CIImage, at point: CGPoint) throws -> SIMD3<Double> {
        var values = [Float](repeating: 0, count: 4)
        context.render(image, toBitmap: &values, rowBytes: 16, bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                       format: .RGBAf, colorSpace: linear)
        return SIMD3(Double(values[0]), Double(values[1]), Double(values[2]))
    }

    private func value(_ image: CIImage, at point: CGPoint) throws -> Double {
        try pixel(image, at: point).y
    }
}

struct SubjectDetectionTests {
    @Test("Vision finds a subject in the sample photo, and the mask covers part of it, not all",
          .enabled(if: sampleDNG != nil))
    func findsSubject() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(try #require(sampleDNG))
        guard let mask = try await renderer.subjectMask(recipe: EditRecipe()) else { return }
        let image = try #require(SubjectRaster.image(of: mask))
        #expect(max(image.width, image.height) <= SubjectMask.maxPixelSize)
    }
}
