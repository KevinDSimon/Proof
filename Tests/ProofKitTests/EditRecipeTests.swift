import Foundation
import Testing
@testable import ProofKit

struct EditRecipeTests {
    @Test("The original keeps the crop and drops every adjustment")
    func originalKeepsCrop() {
        var recipe = EditRecipe()
        recipe.basic.exposure = 1
        recipe.vignette.amount = -20
        recipe.look = Look(lut: "Film.cube", strength: 0.5)
        recipe.crop = Crop(x: 0.1, y: 0.05, width: 0.8, height: 0.9, angle: 1.5)

        let original = recipe.original
        #expect(original.crop == recipe.crop)
        #expect(original.basic.isNeutral)
        #expect(original.vignette.isNeutral)
        #expect(original.look == nil)
        #expect(EditRecipe().original == EditRecipe())
    }

    @Test("A new recipe is neutral and has no layers")
    func newRecipeIsNeutral() {
        let recipe = EditRecipe()
        #expect(recipe.basic.isNeutral)
        #expect(recipe.curve == ToneCurve())
        #expect(recipe.look == nil)
        #expect(recipe.layers.isEmpty)
        #expect(recipe.formatVersion == EditRecipe.currentFormatVersion)
    }

    @Test("A recipe survives a JSON round trip")
    func roundTrip() throws {
        var recipe = EditRecipe()
        recipe.basic.exposure = 0.3
        recipe.basic.highlights = -40
        recipe.curve.rgb = [CurvePoint(0, 0.02), CurvePoint(0.5, 0.55), CurvePoint(1, 1)]
        recipe.look = Look(lut: "Portra.cube", strength: 0.7)
        recipe.crop = Crop(x: 0.1, y: 0.05, width: 0.8, height: 0.9, angle: 1.5)

        let data = try JSONEncoder().encode(recipe)
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: data)
        #expect(decoded == recipe)
    }

    @Test("Switched-off cards are saved in the inspector's order and survive a round trip")
    func switchedOffRoundTrip() throws {
        var recipe = EditRecipe()
        recipe.look = Look(lut: "Portra.cube", strength: 0.7)
        recipe.switchedOff = [.look, .whiteBalance, .curve]
        let data = try JSONEncoder().encode(recipe)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["switchedOff"] as? [String] == ["whiteBalance", "curve", "look"])
        #expect(try JSONDecoder().decode(EditRecipe.self, from: data) == recipe)
    }

    @Test("An edit saved before switches were saved opens with every card on and renders as it did")
    func switchedOffMigration() throws {
        let json = #"{"formatVersion": 3, "processVersion": 2, "basic": {"exposure": 1}, "look": {"lut": "Portra.cube", "strength": 1}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.switchedOff.isEmpty)
        #expect(recipe.rendered == recipe)
        #expect(recipe.processVersion == 2)
        // A card this version doesn't know is skipped.
        let newer = #"{"formatVersion": 3, "switchedOff": ["look", "sharpenMore"]}"#
        #expect(try JSONDecoder().decode(EditRecipe.self, from: Data(newer.utf8)).switchedOff == [.look])
    }

    @Test("Missing fields fall back to no adjustment")
    func missingFieldsDefault() throws {
        let json = #"{"formatVersion": 1, "basic": {"exposure": 1.5}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.basic.exposure == 1.5)
        #expect(recipe.basic.contrast == 0)
        #expect(recipe.curve == ToneCurve())
        #expect(recipe.layers.isEmpty)
    }

    @Test("A format 2 crop reads with no turn, flips or ratio, and saves as format 3")
    func migratesFormat2Crop() throws {
        let json = #"{"formatVersion": 2, "crop": {"x": 0.1, "y": 0.2, "width": 0.5, "height": 0.6, "angle": 2}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.crop == Crop(x: 0.1, y: 0.2, width: 0.5, height: 0.6, angle: 2))
        #expect(recipe.crop?.rotation == 0 && recipe.crop?.flipHorizontal == false && recipe.crop?.aspect == nil)
        #expect(recipe.formatVersion == 3)
    }

    @Test("A crop that changes nothing leaves the recipe neutral")
    func identityCropIsNeutral() {
        var recipe = EditRecipe()
        recipe.crop = Crop(aspect: AspectRatio(3, 2))
        #expect(recipe.isNeutral)
        recipe.crop?.rotation = 90
        #expect(!recipe.isNeutral)
    }

    @Test("A format 3 curve saved before levels reads with every handle at its default")
    func migratesCurveWithoutLevels() throws {
        let json = #"{"formatVersion": 3, "curve": {"rgb": [[0, 0], [0.5, 0.6], [1, 1]]}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.curve.rgb == [CurvePoint(0, 0), CurvePoint(0.5, 0.6), CurvePoint(1, 1)])
        #expect(recipe.curve.levels == ChannelLevels())
        let partial = #"{"curve": {"levels": {"red": [0.1, 0.4, 0.9]}}}"#
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: Data(partial.utf8))
        #expect(decoded.curve.levels.red == Levels(black: 0.1, midtone: 0.4, white: 0.9))
        #expect(decoded.curve.levels.rgb == Levels())
    }

    @Test("Levels encode as three-element arrays and survive a round trip")
    func levelsEncoding() throws {
        let data = try JSONEncoder().encode(Levels(black: 0.05, midtone: 0.5, white: 0.9))
        #expect(String(decoding: data, as: UTF8.self) == "[0.05,0.5,0.9]")
        var recipe = EditRecipe()
        recipe.curve.levels.blue = Levels(black: 0.1, midtone: 0.6, white: 1)
        #expect(!recipe.isNeutral)
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(decoded == recipe)
    }

    @Test("Curve points encode as two-element arrays")
    func curvePointEncoding() throws {
        let data = try JSONEncoder().encode(CurvePoint(0.25, 0.5))
        #expect(String(decoding: data, as: UTF8.self) == "[0.25,0.5]")
    }

    @Test("The sidecar sits next to the original with .proof appended")
    func sidecarURL() {
        let original = URL(fileURLWithPath: "/Volumes/home/Albums/2025/L1000957.DNG")
        #expect(EditRecipe.sidecarURL(for: original).path == "/Volumes/home/Albums/2025/L1000957.DNG.proof")
    }

    @Test("A recipe with any adjustment isn't neutral")
    func neutrality() {
        var recipe = EditRecipe()
        recipe.basic.shadows = 10
        #expect(!recipe.isNeutral)
        recipe.basic.shadows = 0
        recipe.look = Look(lut: "Portra.cube")
        #expect(!recipe.isNeutral)
        recipe.look = nil
        #expect(recipe.isNeutral)
    }

    @Test("An edit saved before the film stage opens with no film, keeps its process version and renders as it did")
    func filmMigration() throws {
        let json = #"{"formatVersion": 3, "processVersion": 2, "basic": {"exposure": 1}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.film == nil)
        #expect(recipe.processVersion == 2)
        #expect(EditRecipe().processVersion == EditRecipe.currentProcessVersion)
    }

    @Test("A film saved before process version 4 has no grain or halation of its own; from 4 on, missing amounts read as 100%")
    func filmAmountsMigration() throws {
        let old = #"{"formatVersion": 3, "processVersion": 3, "film": {"stock": "kodak_gold_200", "version": "0.3.4"}, "grain": {"amount": 30}}"#
        let opened = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(opened.processVersion == 3)
        #expect(opened.film?.grain == nil && opened.film?.halation == nil)
        #expect(opened.film?.formsGrain == false)
        // It saves as it opened, so it keeps rendering with the Effects card's grain.
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any]
        #expect((saved?["film"] as? [String: Any])?["grain"] == nil)

        let current = #"{"formatVersion": 3, "processVersion": 4, "film": {"stock": "kodak_gold_200", "version": "0.3.4", "grain": 40}}"#
        let film = try #require(try JSONDecoder().decode(EditRecipe.self, from: Data(current.utf8)).film)
        #expect(film.grain == 40)
        #expect(film.halation == 100)
        #expect(film.formsGrain && film.formsHalation)
    }

    @Test("A film saved at process version 4 keeps the grain every stock shared; from 5 on, the grain is the stock's own")
    func stockGrainMigration() throws {
        let saved = #"{"formatVersion": 3, "processVersion": 4, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}}"#
        let opened = try JSONDecoder().decode(EditRecipe.self, from: Data(saved.utf8))
        #expect(opened.processVersion == 4)
        let resaved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any]
        #expect(resaved?["processVersion"] as? Int == 4)

        // spektrafilm 0.3.4's grain is coarser than Portra 400's own, so it varies more.
        let film = try #require(opened.film)
        let gray = FilmEffectsTests.image(width: 96, height: 96) { _, _ in SIMD3(repeating: 0.18) }
        func rms(_ version: Int) -> Float {
            let values = FilmEffectsTests.pixels(FilmStage.apply(film, processVersion: version, to: gray)).map { $0.y }
            let mean = values.reduce(0, +) / Float(values.count)
            return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(values.count)).squareRoot()
        }
        #expect(rms(4) > 1.5 * rms(5), "version 4 \(rms(4)), version 5 \(rms(5))")
    }

    @Test("A film saved at process version 5 keeps one grain blur for every channel; from 6 on, each channel has its own")
    func channelGrainMigration() throws {
        let saved = #"{"formatVersion": 3, "processVersion": 5, "film": {"stock": "kodak_portra_400", "version": "0.3.4"}}"#
        let opened = try JSONDecoder().decode(EditRecipe.self, from: Data(saved.utf8))
        #expect(opened.processVersion == 5)
        let resaved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(opened)) as? [String: Any]
        #expect(resaved?["processVersion"] as? Int == 5)
        #expect(EditRecipe().processVersion == EditRecipe.currentProcessVersion)
        #expect(FilmGrain.Model(processVersion: 7) == .stock)

        #expect(FilmGrain.Model(processVersion: 4) == .version4)
        #expect(FilmGrain.Model(processVersion: 5) == .stockVersion5)
        #expect(FilmGrain.Model(processVersion: 6) == .stock)

        // CineStill 800T's blue grains are ten times the size of its red, so one blur for all three
        // channels, their mean, blurs its fine red grain far more than spektrafilm does.
        let data = try FilmEffectsTests.data(.cinestill800T)
        let input = FilmEffectsTests.image(width: 128, height: 128) { _, _ in SIMD3(repeating: 0.4) }
        func rms(_ model: FilmGrain.Model) -> SIMD3<Float> {
            let values = FilmEffectsTests.pixels(FilmGrain.apply(data, model: model, amount: 1, to: input, micrometersPerPixel: 3.5))
            let mean = values.reduce(SIMD3<Float>(), +) / Float(values.count)
            return (values.map { ($0 - mean) * ($0 - mean) }.reduce(SIMD3<Float>(), +) / Float(values.count)).squareRoot()
        }
        let five = rms(.stockVersion5), six = rms(.stock)
        #expect(six.x > 1.2 * five.x, "red: version 5 \(five.x), version 6 \(six.x)")
    }

    @Test("A film is saved with its stock and spektrafilm version, survives a round trip, and an unknown one is kept")
    func filmRoundTrip() throws {
        var recipe = EditRecipe()
        recipe.film = Film(.kodakPortra400)
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let film = try #require(object?["film"] as? [String: Any])
        #expect(film["stock"] as? String == "kodak_portra_400")
        #expect(film["version"] as? String == Film.currentVersion)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe)) == recipe)
        #expect(!recipe.isNeutral)
        #expect((try JSONSerialization.jsonObject(with: JSONEncoder().encode(EditRecipe())) as? [String: Any])?["film"] is NSNull)

        // An edit made with an older or newer spektrafilm keeps its version, so it renders with that table or none.
        let older = #"{"formatVersion": 3, "processVersion": 3, "film": {"stock": "kodak_portra_400", "version": "0.2.0"}}"#
        #expect(try JSONDecoder().decode(EditRecipe.self, from: Data(older.utf8)).film
                == Film(.kodakPortra400, version: "0.2.0", grain: nil, halation: nil, softness: nil))
        let newer = #"{"formatVersion": 3, "processVersion": 3, "film": {"stock": "kodak_aerochrome", "version": "0.3.4"}}"#
        let unknown = try JSONDecoder().decode(EditRecipe.self, from: Data(newer.utf8))
        #expect(unknown.film?.stock.rawValue == "kodak_aerochrome")
        #expect(unknown.film?.stock.name == "kodak_aerochrome")
    }

    @Test("No look and no crop are written as null")
    func absentValuesEncodeAsNull() throws {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(EditRecipe())) as? [String: Any]
        #expect(object?["look"] is NSNull)
        #expect(object?["crop"] is NSNull)
    }

    @Test("As Shot white balance is written as null temperature and tint")
    func asShotEncodesAsNull() throws {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(EditRecipe())) as? [String: Any]
        let basic = object?["basic"] as? [String: Any]
        #expect(basic?["whiteBalance"] as? String == "asShot")
        #expect(basic?["temperature"] is NSNull)
        #expect(basic?["tint"] is NSNull)
    }

    @Test("A format 1 file's temperature and tint offsets are dropped, keeping the camera's white balance")
    func migratesFormat1WhiteBalance() throws {
        let json = #"""
        {"formatVersion": 1, "processVersion": 1, "basic": {"temperature": 12, "tint": -4, "exposure": 0.5},
         "layers": [{"name": "Sky", "isEnabled": true, "basic": {"temperature": 30, "tint": 0}}]}
        """#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.formatVersion == EditRecipe.currentFormatVersion)
        #expect(recipe.basic.whiteBalance == .asShot)
        #expect(recipe.basic.temperature == nil)
        #expect(recipe.basic.tint == nil)
        #expect(recipe.basic.exposure == 0.5)
        // Layers held Basic sliders then, which no version rendered; they read as no adjustment.
        #expect(recipe.layers[0].adjustments.isNeutral)
    }

    @Test("A format 2 white balance survives a JSON round trip")
    func whiteBalanceRoundTrip() throws {
        var recipe = EditRecipe()
        recipe.basic.choose(.tungsten)
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(decoded.basic.whiteBalance == .tungsten)
        #expect(decoded.basic.temperature == 2850)
        #expect(decoded.basic.tint == 0)
    }

    @Test("Auto white balance is written as auto with its values and survives a JSON round trip")
    func autoWhiteBalanceRoundTrip() throws {
        var recipe = EditRecipe()
        recipe.basic.setAuto(WhiteBalance(temperature: 7010, tint: -1))
        let data = try JSONEncoder().encode(recipe)
        let basic = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])["basic"] as? [String: Any]
        #expect(basic?["whiteBalance"] as? String == "auto")
        let decoded = try JSONDecoder().decode(EditRecipe.self, from: data)
        #expect(decoded.basic.whiteBalance == .auto)
        #expect(decoded.basic.whiteBalance(asShot: Self.asShot) == WhiteBalance(temperature: 7010, tint: -1))
    }

    @Test("Choosing Auto from the menu changes nothing until the photo is measured, and Auto stays within range")
    func autoNeedsThePhoto() {
        var basic = BasicAdjustments()
        basic.choose(.auto)
        #expect(basic == BasicAdjustments())
        basic.setAuto(WhiteBalance(temperature: 90000, tint: -400))
        #expect(basic.temperature == WhiteBalance.temperatureRange.upperBound)
        #expect(basic.tint == WhiteBalance.tintRange.lowerBound)
    }

    @Test("A white balance preset this version doesn't know reads as Custom with its values")
    func unknownPresetIsCustom() throws {
        let json = #"{"formatVersion": 2, "basic": {"whiteBalance": "candlelight", "temperature": 1900, "tint": 5}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.basic.whiteBalance == .custom)
        #expect(recipe.basic.temperature == 1900)
    }

    @Test("A format 2 file's contrast, whites and blacks read and write unchanged, as the current format")
    func contrastWhitesBlacksRoundTrip() throws {
        let json = #"{"formatVersion": 2, "processVersion": 1, "basic": {"contrast": 35, "whites": -20, "blacks": 15.5}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(json.utf8))
        #expect(recipe.basic.contrast == 35)
        #expect(recipe.basic.whites == -20)
        #expect(recipe.basic.blacks == 15.5)
        #expect(recipe.processVersion == 1)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let basic = try #require(written?["basic"] as? [String: Any])
        #expect(basic["contrast"] as? Double == 35)
        #expect(basic["whites"] as? Double == -20)
        #expect(basic["blacks"] as? Double == 15.5)
        #expect(written?["formatVersion"] as? Int == EditRecipe.currentFormatVersion)
    }

    @Test("A file saved before Texture and Clarity reads both as 0 and stays neutral; both survive a round trip")
    func migratesWithoutTextureClarity() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "basic": {"contrast": 0, "highlights": 0}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.basic.texture == 0)
        #expect(recipe.basic.clarity == 0)
        #expect(recipe.isNeutralButProfile)
        #expect(recipe.processVersion == 1)

        var edited = recipe
        edited.basic.texture = 35
        edited.basic.clarity = -20.5
        #expect(!edited.isNeutral)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any]
        let basic = try #require(written?["basic"] as? [String: Any])
        #expect(basic["texture"] as? Double == 35)
        #expect(basic["clarity"] as? Double == -20.5)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)
    }

    @Test("A file saved before Dehaze reads it as 0 and stays neutral; it survives a round trip")
    func migratesWithoutDehaze() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "basic": {"texture": 0, "clarity": 0}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.basic.dehaze == 0)
        #expect(recipe.isNeutralButProfile)
        #expect(recipe.processVersion == 1)

        var edited = recipe
        edited.basic.dehaze = -42.5
        #expect(!edited.isNeutral)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any]
        let basic = try #require(written?["basic"] as? [String: Any])
        #expect(basic["dehaze"] as? Double == -42.5)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)
    }

    @Test("A file saved before Spot Removal reads no spots and stays neutral; spots survive a round trip")
    func migratesWithoutSpots() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "crop": null, "layers": []}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.spots.isEmpty)
        #expect(recipe.isNeutralButProfile)
        #expect(recipe.processVersion == 1)

        let partial = #"{"formatVersion": 3, "spots": [{"x": 0.2, "y": 0.3, "sourceX": 0.25, "sourceY": 0.3, "mode": "smudge"}]}"#
        let read = try JSONDecoder().decode(EditRecipe.self, from: Data(partial.utf8))
        #expect(read.spots == [Spot(x: 0.2, y: 0.3, sourceX: 0.25, sourceY: 0.3)])

        var edited = recipe
        edited.spots = [Spot(mode: .clone, x: 0.41, y: 0.62, sourceX: 0.44, sourceY: 0.6, radius: 0.012, feather: 20, opacity: 80)]
        #expect(!edited.isNeutral)
        #expect(edited.original.spots.isEmpty)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any]
        let spot = try #require((written?["spots"] as? [[String: Any]])?.first)
        #expect(spot["mode"] as? String == "clone" && spot["radius"] as? Double == 0.012)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)
    }

    @Test("A spot saved before strokes reads as a circle and is written as it was; a stroke's path survives a round trip")
    func migratesSpotStrokes() throws {
        let old = #"{"formatVersion": 3, "spots": [{"mode": "heal", "x": 0.2, "y": 0.3, "sourceX": 0.25, "sourceY": 0.3, "radius": 0.006, "feather": 50, "opacity": 100}]}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        let circle = try #require(recipe.spots.first)
        #expect(circle.points.isEmpty && !circle.isStroke)
        let rewritten = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let written = try #require((rewritten?["spots"] as? [[String: Any]])?.first)
        #expect(written["points"] == nil)

        var edited = recipe
        edited.spots.append(Spot(x: 0.4, y: 0.5, sourceX: 0.4, sourceY: 0.56, radius: 0.004,
                                 path: [CGPoint(x: 0.4, y: 0.5), CGPoint(x: 0.45, y: 0.52), CGPoint(x: 0.5, y: 0.51)]))
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any]
        let stroke = try #require((json?["spots"] as? [[String: Any]])?.last)
        #expect(stroke["points"] as? [Double] == [0.4, 0.5, 0.45, 0.52, 0.5, 0.51])
        let read = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited))
        #expect(read == edited)
        #expect(read.spots.last?.isStroke == true)
    }

    @Test("A file saved before Vignette reads it as off and stays neutral; a partial one keeps its other defaults")
    func migratesWithoutVignette() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "basic": {"dehaze": 0}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.vignette == VignetteAdjustments(amount: 0, midpoint: 50, roundness: 0, feather: 50))
        #expect(recipe.isNeutralButProfile)
        #expect(recipe.processVersion == 1)

        let partial = #"{"formatVersion": 3, "vignette": {"amount": -30}}"#
        let read = try JSONDecoder().decode(EditRecipe.self, from: Data(partial.utf8))
        #expect(read.vignette == VignetteAdjustments(amount: -30))

        var edited = recipe
        edited.vignette = VignetteAdjustments(amount: -42.5, midpoint: 30, roundness: -20, feather: 80)
        #expect(!edited.isNeutral)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any]
        let vignette = try #require(written?["vignette"] as? [String: Any])
        #expect(vignette["amount"] as? Double == -42.5 && vignette["feather"] as? Double == 80)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)
    }

    @Test("A file saved before Selective Color reads every range as unadjusted; a partial one keeps the rest at 0")
    func migratesWithoutSelectiveColor() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "basic": {"saturation": 0}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.selectiveColor.isNeutral)
        #expect(ColorRange.allCases.allSatisfy { recipe.selectiveColor[$0] == ColorRangeAdjustment() })
        #expect(recipe.isNeutralButProfile)
        #expect(recipe.processVersion == 1)

        let partial = #"{"formatVersion": 3, "selectiveColor": {"green": {"saturation": -40}, "teal": {"hue": 10}}}"#
        let read = try JSONDecoder().decode(EditRecipe.self, from: Data(partial.utf8))
        #expect(read.selectiveColor[.green] == ColorRangeAdjustment(saturation: -40))
        #expect(read.selectiveColor[.red].isNeutral)

        var edited = recipe
        edited.selectiveColor[.orange] = ColorRangeAdjustment(hue: 12.5, saturation: -20, brightness: 30)
        #expect(!edited.isNeutral)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any]
        let ranges = try #require(written?["selectiveColor"] as? [String: [String: Double]])
        #expect(Set(ranges.keys) == Set(ColorRange.allCases.map(\.rawValue)))
        #expect(ranges["orange"] == ["hue": 12.5, "saturation": -20, "brightness": 30])
        #expect(ranges["red"] == ["hue": 0, "saturation": 0, "brightness": 0])
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)

        edited.selectiveColor[.orange] = ColorRangeAdjustment()
        #expect(edited.isNeutralButProfile)
    }

    @Test("A file saved before Black & White reads as Color with an even mix; a partial one keeps the rest at 0")
    func migratesWithoutBlackAndWhite() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "basic": {"saturation": 0}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.blackAndWhite == BlackAndWhite())
        #expect(recipe.isNeutralButProfile)
        #expect(recipe.processVersion == 1)

        let partial = #"{"formatVersion": 3, "blackAndWhite": {"isOn": true, "blue": -30}}"#
        let read = try JSONDecoder().decode(EditRecipe.self, from: Data(partial.utf8))
        #expect(read.blackAndWhite == BlackAndWhite(isOn: true, blue: -30))

        var edited = recipe
        edited.blackAndWhite = BlackAndWhite(isOn: true, red: 25, green: -10.5, blue: 0)
        #expect(!edited.isNeutral)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(edited)) as? [String: Any]
        let mix = try #require(written?["blackAndWhite"] as? [String: Any])
        #expect(mix["isOn"] as? Bool == true)
        #expect(mix["red"] as? Double == 25 && mix["green"] as? Double == -10.5 && mix["blue"] as? Double == 0)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)

        // Back to Color keeps the mix, which then doesn't render.
        edited.blackAndWhite.isOn = false
        #expect(edited.isNeutralButProfile)
        #expect(edited.original.blackAndWhite == BlackAndWhite())
    }

    static let asShot = WhiteBalance(temperature: 6112, tint: 10)

    @Test("A preset sets its Kelvin with no tint, and As Shot clears both")
    func choosingPresets() {
        var basic = BasicAdjustments()
        basic.choose(.shade)
        #expect(basic.whiteBalance(asShot: Self.asShot) == WhiteBalance(temperature: 7500, tint: 0))
        #expect(!basic.isNeutral)
        basic.choose(.asShot)
        #expect(basic.isNeutral)
    }

    @Test("Moving the temperature makes the white balance Custom and leaves the camera's tint")
    func settingTemperature() {
        var basic = BasicAdjustments()
        basic.setTemperature(4700)
        #expect(basic.whiteBalance == .custom)
        #expect(basic.whiteBalance(asShot: Self.asShot) == WhiteBalance(temperature: 4700, tint: 10))
        basic.setTint(-200)
        #expect(basic.tint == -150)
        basic.setTemperature(90000)
        #expect(basic.temperature == 50000)
    }

    @Test("Resetting temperature and tint one by one returns to As Shot")
    func resettingOneByOne() {
        var basic = BasicAdjustments()
        basic.choose(.daylight)
        basic.resetTemperature()
        #expect(basic.whiteBalance == .custom)
        #expect(basic.whiteBalance(asShot: Self.asShot) == WhiteBalance(temperature: 6112, tint: 0))
        basic.resetTint()
        #expect(basic.whiteBalance == .asShot)
        #expect(basic.isNeutral)
    }

    @Test("The temperature slider is spaced in mireds, so the ends and the middle land where expected")
    func temperatureSliderSpacing() {
        #expect(WhiteBalance.sliderPosition(forTemperature: 2000) == 0)
        #expect(WhiteBalance.sliderPosition(forTemperature: 50000) == 1)
        #expect(WhiteBalance.sliderPosition(forTemperature: 10000) > 0.8)
        for kelvin in [2000.0, 2850, 5500, 6112, 12000, 50000] {
            let position = WhiteBalance.sliderPosition(forTemperature: kelvin)
            #expect(abs(WhiteBalance.temperature(atSliderPosition: position) - kelvin) < 0.001)
        }
    }
}
