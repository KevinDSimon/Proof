import Testing
@testable import ProofKit

struct AdjustmentGroupTests {
    static var edited: EditRecipe {
        var recipe = EditRecipe()
        recipe.basic.setTemperature(4000)
        recipe.basic.exposure = 1
        recipe.basic.contrast = 20
        recipe.basic.texture = 25
        recipe.basic.clarity = -30
        recipe.basic.dehaze = 40
        recipe.basic.blacks = -10
        recipe.basic.vibrance = 30
        recipe.basic.saturation = -15
        recipe.selectiveColor[.blue] = ColorRangeAdjustment(saturation: -30)
        recipe.curve.rgb = [CurvePoint(0, 0.1), CurvePoint(1, 1)]
        recipe.detail.sharpening = 70
        recipe.look = Look(lut: "Portra/400.cube", strength: 0.6)
        recipe.film = Film(.kodakEktar100)
        recipe.vignette = VignetteAdjustments(amount: -40, feather: 70)
        recipe.transform = PerspectiveTransform(vertical: -20)
        return recipe
    }

    @Test("A card shows its switch only while it has changes or is switched off")
    func showsSwitch() {
        for group in AdjustmentGroup.allCases {
            #expect(!EditRecipe().showsSwitch(for: group), "\(group) at its defaults")
            #expect(Self.edited.showsSwitch(for: group) == (group != .lens), "\(group) edited")
        }
        var lens = EditRecipe()
        lens.lens.distortion = 10
        #expect(lens.showsSwitch(for: .lens) && !lens.showsSwitch(for: .transform))
        var asShot = EditRecipe()
        asShot.basic.setTemperature(4000)
        #expect(asShot.showsSwitch(for: .whiteBalance) && !asShot.showsSwitch(for: .basic))
        // Reset while off: the switch stays, so the card can be switched back on.
        var off = EditRecipe()
        off.switchedOff = [.effects, .lens]
        #expect(off.showsSwitch(for: .effects) && off.showsSwitch(for: .lens) && !off.showsSwitch(for: .curve))
    }

    @Test("Film, Selective Color, Curve, Detail, Transform, Effects and Looks start off, unless the recipe has that adjustment")
    func initiallyOff() {
        #expect(AdjustmentGroup.initiallyOff(for: nil) == [.film, .selectiveColor, .curve, .detail, .transform, .effects, .look])
        #expect(AdjustmentGroup.initiallyOff(for: EditRecipe()) == [.film, .selectiveColor, .curve, .detail, .transform, .effects, .look])
        #expect(AdjustmentGroup.initiallyOff(for: Self.edited).isEmpty)
        var lookOnly = EditRecipe()
        lookOnly.look = Look(lut: "Mono.cube")
        #expect(AdjustmentGroup.initiallyOff(for: lookOnly) == [.film, .selectiveColor, .curve, .detail, .transform, .effects])
        var filmOnly = EditRecipe()
        filmOnly.film = Film(.kodakPortra400)
        #expect(AdjustmentGroup.initiallyOff(for: filmOnly) == [.selectiveColor, .curve, .detail, .transform, .effects, .look])
        #expect(filmOnly.without([.film]).isNeutral && filmOnly.without([.look]).film == Film(.kodakPortra400))
        var vignetteOnly = EditRecipe()
        vignetteOnly.vignette.amount = 25
        #expect(AdjustmentGroup.initiallyOff(for: vignetteOnly) == [.film, .selectiveColor, .curve, .detail, .transform, .look])
        var selectiveOnly = EditRecipe()
        selectiveOnly.selectiveColor[.green] = ColorRangeAdjustment(hue: 20)
        #expect(AdjustmentGroup.initiallyOff(for: selectiveOnly) == [.film, .curve, .detail, .transform, .effects, .look])
        #expect(selectiveOnly.without([.selectiveColor]).selectiveColor.isNeutral)
        var grayOnly = EditRecipe()
        grayOnly.blackAndWhite = BlackAndWhite(isOn: true, red: 40)
        #expect(AdjustmentGroup.initiallyOff(for: grayOnly) == [.film, .selectiveColor, .curve, .detail, .transform, .effects, .look])
        #expect(grayOnly.without([.basic]).blackAndWhite == BlackAndWhite(isOn: false, red: 40))
        #expect(grayOnly.without([.basic]).isNeutral)
    }

    @Test("Lens Corrections switched off renders without any lens correction, the profile included, and leaves the rest")
    func withoutLens() {
        var recipe = Self.edited
        recipe.lens = LensCorrections(chromaticAberration: ChromaticAberration(red: 1.001, blue: 0.999),
                                      distortion: 20, vignetting: LensVignetting(amount: 40))
        let noLens = recipe.without([.lens])
        #expect(noLens.lens == LensCorrections(profile: false))
        #expect(!noLens.lens.appliesProfile(for: CameraLens(hasProfile: true, profileIsOnByDefault: true)))
        #expect(noLens.basic == recipe.basic && noLens.vignette == recipe.vignette && noLens.crop == recipe.crop)
        #expect(recipe.without([.effects]).lens == recipe.lens)
        // Lens Corrections starts on, so a photo whose profile applies by default opens as before.
        #expect(!AdjustmentGroup.initiallyOff(for: EditRecipe()).contains(.lens))
    }

    @Test("A group switched off renders as if its adjustments were neutral, and leaves the others")
    func withoutGroups() {
        let recipe = Self.edited
        #expect(recipe.without([]) == recipe)
        var none = recipe.without(Set(AdjustmentGroup.allCases))
        #expect(none.lens == LensCorrections(profile: false))
        none.lens = LensCorrections()
        #expect(none.isNeutral)

        #expect(recipe.without([.transform]).transform.isNeutral && recipe.without([.lens]).transform == recipe.transform)

        let noBasic = recipe.without([.basic])
        #expect(noBasic.basic.exposure == 0 && noBasic.basic.contrast == 0 && noBasic.basic.blacks == 0)
        #expect(noBasic.basic.texture == 0 && noBasic.basic.clarity == 0 && noBasic.basic.dehaze == 0)
        #expect(noBasic.basic.vibrance == 0 && noBasic.basic.saturation == 0)
        #expect(noBasic.basic.whiteBalance == recipe.basic.whiteBalance)
        #expect(noBasic.curve == recipe.curve && noBasic.look == recipe.look)

        let noWhiteBalance = recipe.without([.whiteBalance])
        #expect(noWhiteBalance.basic.whiteBalance == .asShot)
        #expect(noWhiteBalance.basic.exposure == 1)

        let noCurveLook = recipe.without([.curve, .look])
        #expect(noCurveLook.curve == ToneCurve() && noCurveLook.look == nil)
        #expect(noCurveLook.vignette == recipe.vignette)
        #expect(recipe.without([.effects]).vignette.isNeutral && recipe.without([.effects]).look == recipe.look)
        #expect(noCurveLook.basic.exposure == 1 && noCurveLook.basic.vibrance == 30 && noCurveLook.detail == recipe.detail)

        let noDetail = recipe.without([.detail])
        #expect(noDetail.detail == DetailAdjustments() && noDetail.curve == recipe.curve)
    }

    @Test("A change to a switched-off group's settings is found for that group alone, so it can switch it back on")
    func switchedOffGroupsChanged() {
        var previous = Self.edited
        previous.switchedOff = Set(AdjustmentGroup.allCases)
        for group in AdjustmentGroup.allCases {
            // `without` changes exactly the settings a group's switch covers.
            let changed = previous.without([group])
            #expect(changed.switchedOffGroupsChanged(from: previous) == [group], "\(group)")
        }
        var cropped = previous
        cropped.crop = Crop(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        #expect(cropped.switchedOffGroupsChanged(from: previous).isEmpty)
        // A group switched on or off by the change itself is left as the change set it.
        var switchedOn = previous.without([.curve])
        switchedOn.switchedOff.remove(.curve)
        #expect(switchedOn.switchedOffGroupsChanged(from: previous).isEmpty)
        var on = Self.edited
        on.basic.exposure = 2
        #expect(on.switchedOffGroupsChanged(from: Self.edited).isEmpty)
    }

    @Test("A switched-off card's adjustments are kept in the edit but left out of how it renders")
    func switchedOffRenders() {
        var recipe = Self.edited
        recipe.switchedOff = [.look, .basic]
        #expect(recipe.look != nil && recipe.basic.exposure == 1)
        #expect(recipe.rendered == recipe.without([.look, .basic]))
        #expect(recipe.rendered.look == nil && recipe.rendered.basic.exposure == 0)
        #expect(RAWRenderer.measuring(recipe).lens == recipe.lens)
        recipe.switchedOff = [.transform]
        #expect(RAWRenderer.measuring(recipe).transform.isNeutral)
        #expect(Self.edited.rendered == Self.edited)
    }

    @Test("Only a switch that changes the render keeps an edit from being neutral")
    func switchedOffNeutral() {
        var recipe = EditRecipe()
        recipe.switchedOff = [.curve, .look, .basic]
        #expect(!recipe.rendersDifferently(without: .curve))
        #expect(recipe.isNeutral)
        // Off means no lens profile at all, which renders differently from the default.
        recipe.switchedOff = [.lens]
        #expect(recipe.rendersDifferently(without: .lens))
        #expect(!recipe.isNeutral)
        // Adjustments that are switched off are still saved.
        var exposed = EditRecipe()
        exposed.basic.exposure = 1
        exposed.switchedOff = [.basic]
        #expect(!exposed.isNeutral)
    }

    @Test("A switch names itself in the History panel")
    func switchLabel() {
        let recipe = Self.edited
        var off = recipe
        off.switchedOff = [.look]
        #expect(off.changeLabel(from: recipe) == "Look Off")
        #expect(recipe.changeLabel(from: off) == "Look On")
        var both = off
        both.switchedOff.insert(.curve)
        #expect(both.changeLabel(from: recipe) == "Switches")
        var pasted = off
        pasted.basic.exposure = 2
        #expect(pasted.changeLabel(from: recipe) == "Exposure +2.00")
    }

    @Test("Show Original keeps the lens and perspective switches, so it frames the same picture")
    func originalKeepsGeometrySwitches() {
        var recipe = Self.edited
        recipe.switchedOff = [.transform, .lens, .basic, .look]
        #expect(recipe.original.switchedOff == [.transform, .lens])
    }

    @Test("Fine-tuning sliders are offered only for an edit that already sets them")
    func offeredFineTuning() {
        let recipe = EditRecipe()
        #expect(!recipe.offersGrainRoughness && !recipe.offersHalationSize && !recipe.offersBloom)
        #expect(!recipe.offersVignetteMidpoint && !recipe.offersVignetteRoundness && !recipe.offersNoiseReductionDetail)
        var tuned = recipe
        tuned.grain.roughness = 70
        tuned.halation.size = 30
        tuned.bloom.amount = 15
        tuned.vignette.midpoint = 40
        tuned.vignette.roundness = -20
        tuned.detail.noiseReductionDetail = 50
        #expect(tuned.offersGrainRoughness && tuned.offersHalationSize && tuned.offersBloom)
        #expect(tuned.offersVignetteMidpoint && tuned.offersVignetteRoundness && tuned.offersNoiseReductionDetail)
        #expect(!recipe.offersLevels)
        var leveled = recipe
        leveled.curve[levels: .rgb].black = 0.1
        #expect(leveled.offersLevels)
        // A diffusion filter replaces Bloom, so it isn't offered even when set.
        tuned.diffusion = DiffusionFilter(.proMist)
        #expect(!tuned.offersBloom)
    }
}
