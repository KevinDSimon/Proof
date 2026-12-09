import CoreGraphics
import Testing
@testable import ProofKit

struct CopiedSettingsTests {
    static var source: EditRecipe {
        var recipe = AdjustmentGroupTests.edited
        recipe.profile = .apple
        recipe.film = Film(.kodakGold200)
        recipe.basic.highlights = -50
        recipe.blackAndWhite = BlackAndWhite(isOn: true, red: 20)
        recipe.lens.distortion = 12
        recipe.grain = GrainAdjustments(amount: 30)
        recipe.transform.upright = .level
        recipe.transform.guides = [GuideLine(start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.1, y: 0.9))]
        recipe.crop = Crop(width: 0.5, height: 0.5, angle: 3)
        recipe.spots = [Spot(x: 0.3, y: 0.4, sourceX: 0.35, sourceY: 0.4)]
        return recipe
    }

    static var target: EditRecipe {
        var recipe = EditRecipe()
        recipe.basic.exposure = -1
        recipe.basic.clarity = 10
        recipe.crop = Crop(x: 0.2, width: 0.8, rotation: 1)
        recipe.spots = [Spot(mode: .clone, x: 0.7, y: 0.1, sourceX: 0.7, sourceY: 0.2)]
        return recipe
    }

    @Test("Pasting every item makes the edit match the copied one, Transform's guides and the crop included")
    func pastesEverything() {
        let pasted = Self.target.pasting(CopiedSettings(from: Self.source, items: Set(SettingsItem.allCases)))
        #expect(pasted == Self.source)
    }

    @Test("Pasting a Transform set by Upright straightens each photo by its own lines")
    func pastingUpright() throws {
        let size = PerspectiveTransformTests.size
        var copiedRecipe = EditRecipe()
        copiedRecipe.transform = PerspectiveTransform(vertical: -20, rotate: 1, aspect: 10, upright: .vertical)
        let copied = CopiedSettings(from: copiedRecipe, items: [.transform])
        #expect(copied.uprightMode == .vertical)
        // This photo's building leans back further and is turned the other way.
        let lines = PerspectiveTransformTests.building(seenThrough: PerspectiveTransform(vertical: -35, rotate: -2,
                                                                                        constrainCrop: false))
        var target = EditRecipe()
        target.crop = Crop(angle: 4)
        let pasted = target.pasting(copied, segments: lines, size: size)
        #expect(abs(pasted.transform.vertical - -35) < 0.5)
        #expect(abs(pasted.transform.rotate - -2) < 0.1)
        #expect(pasted.transform.aspect == 10 && pasted.transform.upright == .vertical)
        #expect(pasted.crop?.angle == 0)
    }

    @Test("A photo with no lines keeps its own Transform; Guided and hand-set sliders paste as values")
    func pastingUprightWithoutLines() {
        var copiedRecipe = EditRecipe()
        copiedRecipe.transform = PerspectiveTransform(vertical: -20, upright: .auto)
        var target = EditRecipe()
        target.transform = PerspectiveTransform(horizontal: 12)
        let pasted = target.pasting(CopiedSettings(from: copiedRecipe, items: [.transform]), segments: [], size: .zero)
        #expect(pasted.transform == target.transform)

        copiedRecipe.transform.upright = .guided
        #expect(CopiedSettings(from: copiedRecipe, items: [.transform]).uprightMode == nil)
        copiedRecipe.transform.upright = nil
        #expect(CopiedSettings(from: copiedRecipe, items: [.transform]).uprightMode == nil)
        copiedRecipe.transform.upright = .auto
        #expect(CopiedSettings(from: copiedRecipe, items: [.exposure]).uprightMode == nil)
    }

    @Test("Film is ticked by default and pastes the copied film, on the Film card")
    func pastesFilm() {
        #expect(SettingsItem.defaultItems.contains(.film))
        #expect(SettingsItem.film.group == .film)
        #expect(Self.target.pasting(CopiedSettings(from: Self.source, items: [.film])).film == Film(.kodakGold200))
        #expect(Self.target.pasting(CopiedSettings(from: Self.source, items: [.look])).film == nil)
    }

    @Test("Pasting the default items leaves the target's crop, Transform and spots as they were")
    func defaultsKeepGeometry() {
        let pasted = Self.target.pasting(CopiedSettings(from: Self.source, items: SettingsItem.defaultItems))
        #expect(pasted.crop == Self.target.crop)
        #expect(pasted.transform == Self.target.transform)
        #expect(pasted.spots == Self.target.spots)
        #expect(pasted.basic == Self.source.basic)
    }

    @Test("Items that aren't copied keep the target photo's values")
    func keepsUncopiedItems() {
        let pasted = Self.target.pasting(CopiedSettings(from: Self.source, items: [.exposure, .highlights, .look]))
        #expect(pasted.basic.exposure == Self.source.basic.exposure)
        #expect(pasted.basic.highlights == -50)
        #expect(pasted.basic.contrast == 0)
        #expect(pasted.look == Self.source.look)
        #expect(pasted.basic.clarity == 10)
        #expect(pasted.basic.temperature == nil)
        #expect(pasted.curve == ToneCurve())
        #expect(!pasted.blackAndWhite.isOn)
        #expect(pasted.crop == Self.target.crop)
    }

    @Test("A neutral copied item resets that item on the target")
    func pastesNeutralValues() {
        let pasted = Self.target.pasting(CopiedSettings(from: EditRecipe(), items: [.exposure, .clarity]))
        #expect(pasted.basic.exposure == 0)
        #expect(pasted.basic.clarity == 0)
        #expect(pasted.crop == Self.target.crop)
    }

    @Test("Noise Reduction copies its Detail slider with it, and leaves sharpening alone")
    func pastesNoiseReduction() {
        var source = EditRecipe()
        source.detail.sharpening = 80
        source.detail.noiseReduction = 40
        source.detail.noiseReductionDetail = 60
        let pasted = EditRecipe().pasting(CopiedSettings(from: source, items: [.noiseReduction]))
        #expect(pasted.detail.noiseReduction == 40)
        #expect(pasted.detail.noiseReductionDetail == 60)
        #expect(pasted.detail.sharpening == nil)
    }

    @Test("Pasting Spot Removal replaces the target's spots with the copied ones")
    func pastesSpots() {
        let pasted = Self.target.pasting(CopiedSettings(from: Self.source, items: [.spotRemoval]))
        #expect(pasted.spots == Self.source.spots)
        #expect(pasted.crop == Self.target.crop)
    }

    @Test("Every card has at least one item, and every item but Profile, Crop, Spot Removal and Masks belongs to one card")
    func groupsCoverEveryItem() {
        let grouped = AdjustmentGroup.allCases.flatMap { SettingsItem.items(in: $0) }
        #expect(AdjustmentGroup.allCases.allSatisfy { !SettingsItem.items(in: $0).isEmpty })
        #expect(grouped.count == SettingsItem.allCases.count - 4)
        #expect(Set(grouped) == Set(SettingsItem.allCases).subtracting([.profile, .crop, .spotRemoval, .masks]))
    }

    @Test("The sheet's groups list every card once, and with Profile every item once, so the Mac and iOS sheets offer the same")
    func sheetGroupsCoverEveryItem() {
        let cards = SettingsItem.sheetGroups.compactMap { $0 }
        #expect(Set(cards) == Set(AdjustmentGroup.allCases))
        #expect(cards.count == AdjustmentGroup.allCases.count)
        let items = [SettingsItem.profile] + SettingsItem.sheetGroups.flatMap(SettingsItem.items(inSheetGroup:))
        #expect(items.count == SettingsItem.allCases.count)
        #expect(Set(items) == Set(SettingsItem.allCases))
    }

    @Test("Transform, Crop, Spot Removal and Masks start unticked; every other item starts ticked")
    func defaultItems() {
        #expect(SettingsItem.defaultItems == Set(SettingsItem.allCases).subtracting([.transform, .crop, .spotRemoval, .masks]))
    }

    @Test("Pasting a card's settings brings its switch, and leaves the switches of cards not copied")
    func pastesSwitches() {
        var source = Self.source
        source.switchedOff = [.look, .curve]
        var target = Self.target
        target.switchedOff = [.basic, .detail]
        let pasted = target.pasting(CopiedSettings(from: source, items: [.look, .exposure, .sharpening]))
        #expect(pasted.switchedOff == [.look])
        #expect(pasted.look == source.look)
        // Curve wasn't copied, so its switch stays as the target had it.
        #expect(!pasted.switchedOff.contains(.curve))
        // Copying no item of a card leaves its switch alone.
        #expect(target.pasting(CopiedSettings(from: source, items: [.crop])).switchedOff == target.switchedOff)
    }
}
