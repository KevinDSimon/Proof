/// A group of adjustments that an edit can leave out of the photo. The inspector's cards had a
/// switch for each until #535 and #605; edits saved with one off still render without it. The raw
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
}

extension EditRecipe {
    /// The recipe as it renders: without the adjustments of the groups it switched off. The
    /// renderer applies this itself, so the canvas, thumbnails and export all leave them out.
    public var rendered: EditRecipe {
        switchedOff.isEmpty ? self : without(switchedOff)
    }

    /// Whether switching `group` off would change how the photo renders: false for a group at its
    /// defaults.
    public func rendersDifferently(without group: AdjustmentGroup) -> Bool {
        without([group]) != self
    }

    /// The switched-off groups whose settings differ from `previous`'s while both have them off, so
    /// a change to one switches it back on (#535). The fields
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
