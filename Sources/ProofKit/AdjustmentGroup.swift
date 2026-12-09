/// A group of adjustments that the inspector shows on one card with its own switch. The raw
/// values are saved in `EditRecipe.switchedOff`.
public enum AdjustmentGroup: String, Hashable, Sendable, CaseIterable {
    case film, whiteBalance, basic, selectiveColor, curve, detail, lens, transform, effects, look

    /// The inspector card's title.
    public var title: String {
        switch self {
        case .film: "Film"
        case .whiteBalance: "White Balance"
        case .basic: "Basic"
        case .curve: "Curve"
        case .selectiveColor: "Selective Color"
        case .detail: "Detail"
        case .lens: "Lens Corrections"
        case .transform: "Transform"
        case .effects: "Effects"
        case .look: "Look"
        }
    }

    /// The groups whose switches start off when `recipe` opens, besides those it switched off:
    /// Film, Selective Color, Curve, Detail, Transform, Effects and Looks, so their controls stay
    /// closed, unless the recipe has a film, a selective color adjustment, a curve, changed detail,
    /// a perspective correction, an effect or a look. Detail is judged at 100% zoom, so most photos never need it
    /// open. These are at their defaults, so their switches change nothing that renders.
    public static func initiallyOff(for recipe: EditRecipe?) -> Set<AdjustmentGroup> {
        var off: Set<AdjustmentGroup> = []
        if recipe?.selectiveColor.isNeutral ?? true { off.insert(.selectiveColor) }
        if recipe?.curve.isIdentity ?? true { off.insert(.curve) }
        if recipe?.detail.isNeutral ?? true { off.insert(.detail) }
        if recipe?.transform.isNeutral ?? true { off.insert(.transform) }
        if recipe?.hasNoEffects ?? true { off.insert(.effects) }
        if recipe?.look == nil { off.insert(.look) }
        if recipe?.film == nil { off.insert(.film) }
        return off
    }
}

extension EditRecipe {
    /// The recipe as it renders: without the adjustments of the groups it switched off. The
    /// renderer applies this itself, so the canvas, thumbnails and export all leave them out.
    public var rendered: EditRecipe {
        switchedOff.isEmpty ? self : without(switchedOff)
    }

    /// Whether switching `group` off would change how the photo renders: false for a card at its
    /// defaults, whose switch is then only a way to close it and isn't saved.
    public func rendersDifferently(without group: AdjustmentGroup) -> Bool {
        without([group]) != self
    }

    /// Whether `group`'s card shows its switch: while the card has something away from its
    /// defaults, or while it is switched off, so it can be switched back on (#450). A card at its
    /// defaults has no switch, so a column of switches that are on doesn't suggest edits the
    /// photo doesn't have. Lens Corrections at its defaults still renders the decoder's profile,
    /// which switching it off would leave out, but that isn't a change of the person's.
    public func showsSwitch(for group: AdjustmentGroup) -> Bool {
        if switchedOff.contains(group) { return true }
        return group == .lens ? !lens.isNeutral : rendersDifferently(without: group)
    }

    /// The switched-off groups whose settings differ from `previous`'s while both have them off, so
    /// a change made where the card has no switch switches the card back on (#535). The fields
    /// compared for each group are the ones `without(_:)` leaves out.
    public func switchedOffGroupsChanged(from previous: EditRecipe) -> Set<AdjustmentGroup> {
        switchedOff.intersection(previous.switchedOff).filter { !hasSameSettings(as: previous, in: $0) }
    }

    func hasSameSettings(as other: EditRecipe, in group: AdjustmentGroup) -> Bool {
        switch group {
        case .film: film == other.film
        case .whiteBalance:
            basic.whiteBalance == other.basic.whiteBalance && basic.temperature == other.basic.temperature
                && basic.tint == other.basic.tint
        case .basic:
            // White balance and metering are the rest of `basic`, which this card's switch leaves.
            Self.basicTone(basic) == Self.basicTone(other.basic) && blackAndWhite.isOn == other.blackAndWhite.isOn
        case .selectiveColor: selectiveColor == other.selectiveColor
        case .curve: curve == other.curve
        case .detail: detail == other.detail
        case .lens: lens == other.lens
        case .transform: transform == other.transform
        case .effects:
            vignette == other.vignette && grain == other.grain && halation == other.halation
                && diffusion == other.diffusion && bloom == other.bloom
        case .look: look == other.look
        }
    }

    private static func basicTone(_ basic: BasicAdjustments) -> [Double] {
        [basic.exposure, basic.contrast, basic.texture, basic.clarity, basic.dehaze, basic.highlights,
         basic.shadows, basic.whites, basic.blacks, basic.vibrance, basic.saturation]
    }

    /// The recipe with the adjustments of `groups` left out, as it renders while their switches
    /// are off. `switchedOff` is left as it is.
    public func without(_ groups: Set<AdjustmentGroup>) -> EditRecipe {
        var recipe = self
        if groups.contains(.film) { recipe.film = nil }
        if groups.contains(.whiteBalance) { recipe.basic.resetWhiteBalance() }
        if groups.contains(.basic) {
            recipe.basic.exposure = 0
            recipe.basic.contrast = 0
            recipe.basic.texture = 0
            recipe.basic.clarity = 0
            recipe.basic.dehaze = 0
            recipe.basic.highlights = 0
            recipe.basic.shadows = 0
            recipe.basic.whites = 0
            recipe.basic.blacks = 0
            recipe.basic.vibrance = 0
            recipe.basic.saturation = 0
            recipe.blackAndWhite.isOn = false
        }
        if groups.contains(.selectiveColor) { recipe.selectiveColor = SelectiveColor() }
        if groups.contains(.curve) { recipe.curve = ToneCurve() }
        if groups.contains(.detail) { recipe.detail = DetailAdjustments() }
        // Off means no lens correction at all, the profile included, even where the decoder
        // applies it by default, so the switch shows the lens as it drew the photo.
        if groups.contains(.lens) { recipe.lens = LensCorrections(profile: false) }
        if groups.contains(.transform) { recipe.transform = PerspectiveTransform() }
        if groups.contains(.effects) { recipe.removeEffects() }
        if groups.contains(.look) { recipe.look = nil }
        return recipe
    }
}

extension EditRecipe {
    /// Whether the Effects card is at its defaults: no vignette, grain, halation, diffusion filter
    /// or bloom.
    public var hasNoEffects: Bool {
        vignette.isNeutral && grain.isNeutral && halation.isNeutral && diffusion == nil && bloom.isNeutral
    }

    /// Sets the Effects card back to its defaults.
    public mutating func removeEffects() {
        vignette = VignetteAdjustments()
        grain = GrainAdjustments()
        halation = GlowAdjustments()
        diffusion = nil
        bloom = GlowAdjustments()
    }

    /// Whether `bloom` renders: a diffusion filter replaces it (decision 0073).
    public var rendersBloom: Bool { diffusion == nil }
}

/// The fine-tuning controls the inspector and the iPhone's sheets offer only for an edit that
/// already sets them, so that edit can still change or reset them (#445). Their defaults work for
/// most photos; a new edit renders with them as before.
extension EditRecipe {
    public var offersGrainRoughness: Bool { grain.roughness != GrainAdjustments().roughness }
    public var offersHalationSize: Bool { halation.size != GlowAdjustments().size }
    public var offersVignetteMidpoint: Bool { vignette.midpoint != VignetteAdjustments().midpoint }
    public var offersVignetteRoundness: Bool { vignette.roundness != VignetteAdjustments().roundness }
    /// Bloom, which a diffusion filter replaces and covers (decision 0073).
    public var offersBloom: Bool { rendersBloom && !bloom.isNeutral }
    /// Noise reduction's Detail; without a saved value it follows the camera's.
    public var offersNoiseReductionDetail: Bool { detail.noiseReductionDetail != nil }
    /// The black, midtone and white handles under the Curve's graph; points do the same job.
    public var offersLevels: Bool { curve[levels: .rgb] != Levels() }
    /// A LUT's name, Strength and Remove: LUTs can't be chosen since #467 (decision 0078), so
    /// they show only for an edit saved with one.
    public var offersLook: Bool { look != nil }
}

/// The inspector cards folded with their disclosure arrows, by title. Folding is apart from a
/// card's switch: a card that is on can be folded out of the way and keep its adjustments, and it
/// stays folded from photo to photo (decision 0034). A card that is off is closed either way.
public struct FoldedCards: Hashable, Sendable {
    public private(set) var titles: Set<String>

    public init(_ titles: Set<String> = []) {
        self.titles = titles
    }

    /// Whether the card titled `title` shows its controls.
    public func isExpanded(_ title: String, isOn: Bool = true) -> Bool {
        isOn && !titles.contains(title)
    }

    /// The cards folded until the person unfolds them: the ones for finishing touches, so the
    /// inspector opens on the look, white balance, tone and curve (#445).
    public static let initial = FoldedCards(["Selective Color", "Detail", "Lens & Transform", "Effects"])

    public mutating func setFolded(_ title: String, _ isFolded: Bool) {
        if isFolded { titles.insert(title) } else { titles.remove(title) }
    }
}
