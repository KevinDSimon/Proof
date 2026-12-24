import ProofKit
import SwiftUI

/// The White Balance card's eyedropper button. While the eyedropper is open it is inverted, as
/// selection is marked throughout Proof, rather than tinted.
struct EyedropperButton: View {
    let isOn: Bool
    var title = "White Balance Selector"
    var help = "Click something neutral gray in the photo to set the white balance (W)"
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Label(title, systemImage: "eyedropper")
                .labelStyle(.iconOnly)
        }
        .help(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        if isOn {
            button.buttonStyle(.borderedProminent).tint(.primary)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

/// Reads the histogram in its own body, so a new one redraws only the graph, not the inspector.
private struct SelectedHistogram: View {
    let library: Library

    var body: some View {
        HistogramView(histogram: library.selectedHistogram)
            .equatable()
    }
}

/// The panel height below which the histogram is left out, so the controls keep the room.
private let minimumHeightForHistogram: CGFloat = 360

/// The adjustments for the photo being edited, in the trailing inspector: the histogram and tabs,
/// which stay in view, over the chosen tab's cards (decision 0098). It sits on the same plain
/// color as the photo's canvas, so the panel and the photo read as one surface.
public struct AdjustmentsInspector: View {
    let library: Library
    let renderer: RAWRenderer?
    /// Selective Color's range and the curve's channel, kept while another tab shows.
    @State private var colorRange: ColorRange = .red
    @State private var curveChannel: ToneCurve.Channel = .rgb
    /// Whether the panel is tall enough for the histogram beside the tabs and controls.
    @State private var hasRoomForHistogram = true

    public init(library: Library, renderer: RAWRenderer?) {
        self.library = library
        self.renderer = renderer
    }

    public var body: some View {
        InspectorPanel(contentID: library.inspectorTab) {
            VStack(spacing: 16) {
                if hasRoomForHistogram {
                    InspectorCard {
                        SelectedHistogram(library: library)
                        CaptureSettingsLine(settings: library.selectedEdit?.captureSettings)
                    }
                }
                InspectorTabPicker(library: library)
            }
        } content: {
            // First, so it is in view in every tab.
            unsavedCard
            switch library.inspectorTab {
            case .looks: LookCard(library: library, renderer: renderer)
            case .light: lightCards
            case .color: colorCards
            case .detail: detailCards
            case .effects: effectsCard
            }
        }
        // The iPad's compact-width sheet at its small height has room for the tabs and a control.
        .onGeometryChange(for: Bool.self) { $0.size.height >= minimumHeightForHistogram } action: {
            hasRoomForHistogram = $0
        }
    }

    // MARK: Light

    @ViewBuilder private var lightCards: some View {
        InspectorCard(title: "Tone", accessory: AnyView(autoControl)) {
            ExposureSlider(library: library)
            CameraMatchNote(library: library)
            AdjustmentSlider(
                title: "Contrast",
                value: Binding(get: { basic.contrast },
                               set: { value in library.changeEdit { $0.basic.contrast = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.contrastTrack,
                reset: { library.changeEdit { $0.basic.contrast = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
            AdjustmentSlider(
                title: "Highlights",
                value: Binding(get: { basic.highlights },
                               set: { value in library.changeEdit { $0.basic.highlights = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.highlightsTrack,
                reset: { library.changeEdit { $0.basic.highlights = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
            AdjustmentSlider(
                title: "Shadows",
                value: Binding(get: { basic.shadows },
                               set: { value in library.changeEdit { $0.basic.shadows = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.shadowsTrack,
                reset: { library.changeEdit { $0.basic.shadows = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
            AdjustmentSlider(
                title: "Whites",
                value: Binding(get: { basic.whites },
                               set: { value in library.changeEdit { $0.basic.whites = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.whitesTrack,
                reset: { library.changeEdit { $0.basic.whites = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
            AdjustmentSlider(
                title: "Blacks",
                value: Binding(get: { basic.blacks },
                               set: { value in library.changeEdit { $0.basic.blacks = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.blacksTrack,
                reset: { library.changeEdit { $0.basic.blacks = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
        }
        .disabled(library.selectedEdit == nil)
        InspectorCard(title: "Curve") {
            CurveEditor(library: library, channel: $curveChannel)
        }
        .disabled(library.selectedEdit == nil)
    }

    /// Auto across from Tone, as in Lightroom's Basic panel, with a spinner while it measures.
    private var autoControl: some View {
        HStack {
            if library.isMetering {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Metering")
            }
            AutoMenu(library: library, renderer: renderer) { Text("Auto") }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .fixedSize()
                .help(library.selectedEdit?.recipe.film != nil && library.isOn(.film)
                      ? "Set white balance, meter Exposure for the film, so the middle tones reach it at middle gray, and set the other Tone sliders for the photo at that Exposure"
                      : "Set white balance, Exposure, Contrast, Highlights, Shadows, Whites and Blacks from the photo")
                .accessibilityLabel("Auto Tone")
        }
    }

    // MARK: Color

    @ViewBuilder private var colorCards: some View {
        // The decoder's profile sets the colors every adjustment starts from. A JPEG or HEIC has
        // none (#239).
        if library.selectedEdit?.isRAW != false {
            InspectorCard { ProfileRow(library: library) }
        }
        InspectorCard(title: "White Balance") {
            // The eyedropper after the pop-up; Custom is listed only while it is chosen.
            HStack {
                PopUpMenu(title: basic.whiteBalance.title,
                          items: WhiteBalancePreset.menu(showing: basic.whiteBalance,
                                                         isRAW: library.selectedEdit?.isRAW ?? true)
                              .map { preset in
                                  .action(preset.title, isChecked: preset == basic.whiteBalance) {
                                      if preset == .auto {
                                          guard let renderer else { return }
                                          Task { await library.autoWhiteBalance(with: renderer) }
                                      } else {
                                          library.changeEdit { $0.basic.choose(preset) }
                                      }
                                  }
                              })
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("White Balance Preset")
                EyedropperButton(isOn: library.isPickingWhiteBalance) { library.toggleWhiteBalancePicker() }
                    .disabled(renderer == nil)
            }
            AdjustmentSlider(
                title: "Temperature",
                value: Binding(get: { shown.temperature },
                               set: { kelvin in library.changeEdit { $0.basic.setTemperature(kelvin) } }),
                range: WhiteBalance.temperatureRange, fineStep: 1, step: 10, coarseStep: 100, fractionDigits: 0,
                unit: "Kelvin", track: AdjustmentSlider.temperatureTrack,
                position: WhiteBalance.sliderPosition(forTemperature:),
                valueAtPosition: WhiteBalance.temperature(atSliderPosition:),
                reset: { library.changeEdit { $0.basic.resetTemperature() } },
                isAdjusting: { library.isAdjusting = $0 })
            AdjustmentSlider(
                title: "Tint",
                value: Binding(get: { shown.tint },
                               set: { tint in library.changeEdit { $0.basic.setTint(tint) } }),
                range: WhiteBalance.tintRange, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.tintTrack,
                reset: { library.changeEdit { $0.basic.resetTint() } },
                isAdjusting: { library.isAdjusting = $0 })
        }
        // White balance can't be shown until the camera's has been read from the photo.
        .disabled(library.selectedEdit?.asShot == nil)
        // Color or Black & White, with or without a film (decision 0079). Each treatment shows only
        // the controls that change it; the other's keep their values. A black-and-white stock keeps
        // Vibrance and Saturation, which change its grays.
        InspectorCard(title: "Color") {
            Picker("Treatment", selection: Binding(get: { selectedRecipe?.isBlackAndWhite ?? false },
                                                   set: { isOn in library.setBlackAndWhite(isOn, with: renderer) })) {
                Text("Color").tag(false)
                Text("Black & White").tag(true)
            }
            .segmentedPicker()
            .labelsHidden()
            // Flexible segments span the row, as the Curve card's channel picker does.
            .buttonSizing(.flexible)
            .frame(maxWidth: .infinity)
            if selectedRecipe?.isBlackAndWhite == true {
                BlackAndWhiteFilterPicker(library: library)
                    .padding(.top, 4)
            }
            if blackAndWhite.isOn && selectedRecipe?.film?.takesFilters != true {
                // Only a mix of the person's own, from before the swatches, shows its sliders, so
                // it can be changed or reset (#468).
                if selectedRecipe?.hasCustomBlackAndWhiteMix == true {
                    mixSlider("Red", \.red, hue: 0, help: "Lightens or darkens reds, oranges and skin, as a red filter does on film")
                    mixSlider("Green", \.green, hue: 120, help: "Lightens or darkens greens and foliage, as a green filter does on film")
                    mixSlider("Blue", \.blue, hue: 240, help: "Lightens or darkens blue skies and water, as a blue filter does on film")
                }
            } else {
                AdjustmentSlider(
                    title: "Vibrance",
                    value: Binding(get: { basic.vibrance },
                                   set: { value in library.changeEdit { $0.basic.vibrance = value } }),
                    range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                    showsSign: true, track: AdjustmentSlider.vibranceTrack,
                    reset: { library.changeEdit { $0.basic.vibrance = 0 } },
                    isAdjusting: { library.isAdjusting = $0 })
                AdjustmentSlider(
                    title: "Saturation",
                    value: Binding(get: { basic.saturation },
                                   set: { value in library.changeEdit { $0.basic.saturation = value } }),
                    range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                    showsSign: true, track: AdjustmentSlider.saturationTrack,
                    reset: { library.changeEdit { $0.basic.saturation = 0 } },
                    isAdjusting: { library.isAdjusting = $0 })
            }
        }
        .disabled(library.selectedEdit == nil)
        SelectiveColorCard(library: library, selected: $colorRange)
    }

    // MARK: Detail

    @ViewBuilder private var detailCards: some View {
        InspectorCard(title: "Presence") {
            AdjustmentSlider(
                title: "Texture",
                value: Binding(get: { basic.texture },
                               set: { value in library.changeEdit { $0.basic.texture = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.textureTrack,
                reset: { library.changeEdit { $0.basic.texture = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
            AdjustmentSlider(
                title: "Clarity",
                value: Binding(get: { basic.clarity },
                               set: { value in library.changeEdit { $0.basic.clarity = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.clarityTrack,
                reset: { library.changeEdit { $0.basic.clarity = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
            AdjustmentSlider(
                title: "Dehaze",
                value: Binding(get: { basic.dehaze },
                               set: { value in library.changeEdit { $0.basic.dehaze = value } }),
                range: -100...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: AdjustmentSlider.dehazeTrack,
                reset: { library.changeEdit { $0.basic.dehaze = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
        }
        .disabled(library.selectedEdit == nil)
        // A JPEG or HEIC has no sharpening or noise reduction to set (#239).
        if library.selectedEdit?.isRAW != false { sharpeningCard }
        lensCard
    }

    /// Sharpening, which Proof applies after the film from process version 8 (decision 0075), and
    /// noise reduction, which `CIRAWFilter` applies as it decodes. The sliders start at the
    /// camera's values, or the scanner's sharpening with a film, and reset to them.
    private var sharpeningCard: some View {
        let shown = shownDetail
        let sharpensItself = library.selectedEdit?.recipe.sharpensItself ?? true
        return InspectorCard(title: "Sharpening and Noise") {
            // Grouped as in Lightroom's Detail panel, so Detail reads as part of noise reduction
            // rather than as the card's own control.
            sectionHeading("Sharpening")
            detailSlider("Amount", spoken: "Sharpening Amount", \.sharpening,
                         help: sharpensItself
                            ? "Sharpens fine edges. It looks the same at every zoom as in export, so it shows most at 100%"
                            : "Shows at 100% zoom, or when the photo is shown at more than half its size")
            sectionHeading("Noise Reduction")
                .padding(.top, 6)
            detailSlider("Luminance", spoken: "Luminance Noise Reduction", \.noiseReduction,
                         help: "Smooths brightness noise. The camera's amount follows the photo's ISO")
            // Only for an edit that already sets it; the camera's amount suits most photos (#445).
            if library.selectedEdit?.recipe.offersNoiseReductionDetail == true {
                detailSlider("Detail", spoken: "Noise Reduction Detail", \.noiseReductionDetail,
                             help: "How much fine detail luminance noise reduction keeps. No effect while Luminance is 0")
                    // `CIRAWFilter` ignores it without luminance noise reduction to temper.
                    .disabled((shown?.noiseReduction ?? 0) == 0)
            }
            detailSlider("Color", spoken: "Color Noise Reduction", \.colorNoiseReduction,
                         help: "Smooths colored speckles")
        }
        // The sliders can't show the camera's values until they have been read from the photo.
        .disabled(shown == nil)
    }

    /// Remove Chromatic Aberration, which Proof measures, and the lens's correction profile, which
    /// `CIRAWFilter` applies as it decodes. Many RAW files carry no profile, such as Leica M files;
    /// the card then leaves that switch out. The lens's name is in Info, not here, since it can't
    /// be changed (#473).
    private var lensCard: some View {
        let edit = library.selectedEdit
        let lens = edit?.cameraLens
        let corrections = edit?.recipe.lens ?? LensCorrections()
        return InspectorCard(title: "Lens Corrections") {
            InspectorSwitch("Remove Chromatic Aberration", isOn: Binding(
                get: { corrections.chromaticAberration != nil || library.isMeasuringChromaticAberration },
                set: { value in
                    guard let renderer else { return }
                    Task { await library.setRemovesChromaticAberration(value, with: renderer) }
                }),
                isBusy: library.isMeasuringChromaticAberration,
                help: "Lines up the red and blue fringes along edges, measured from this photo")
                .disabled(renderer == nil || library.isAutoAdjusting)
            // Only a RAW file with a profile has the switch; nothing is said in its place.
            let isRAW = edit?.isRAW != false
            if let lens, lens.hasProfile, isRAW {
                InspectorSwitch("Profile Corrections", isOn: Binding(
                    get: { corrections.appliesProfile(for: lens) },
                    set: { value in
                        // Back to the decoder's default rather than a saved value when they match,
                        // so the edit stays neutral.
                        library.changeEdit { $0.lens.profile = value == lens.profileIsOnByDefault ? nil : value }
                    }),
                    help: "Corrects the lens's distortion and darkened corners with the profile in the photo")
            }
            // Manual corrections, for lenses without a profile, grouped as in Lightroom's Manual tab.
            sectionHeading("Distortion")
                .padding(.top, 6)
            lensSlider("Amount", spoken: "Distortion Amount", range: LensCorrections.distortionRange,
                       value: corrections.distortion ?? 0,
                       set: { value, lens in lens.distortion = value == 0 ? nil : value },
                       showsGrid: true,
                       help: "Straightens lines that bow outward, or inward with negative values. The photo fills the frame")
            // Not "Vignetting", which was taken for the Effects card's Vignette (#602).
            sectionHeading("Corner Brightness")
                .padding(.top, 6)
            let vignetting = corrections.vignetting ?? LensVignetting()
            lensSlider("Amount", spoken: "Corner Brightness Amount", range: LensVignetting.amountRange,
                       value: vignetting.amount, track: AdjustmentSlider.vignetteAmountTrack,
                       set: { value, lens in Self.setVignetting(&lens) { $0.amount = value } },
                       help: "Brightens the corners the lens darkened, or darkens them")
            // The midpoint does nothing without an amount, as in Lightroom.
            lensSlider("Midpoint", spoken: "Corner Brightness Midpoint", range: LensVignetting.midpointRange,
                       value: vignetting.midpoint, showsSign: false, defaultValue: 50,
                       set: { value, lens in Self.setVignetting(&lens) { $0.midpoint = value } },
                       help: "How far toward the center the correction reaches")
                .disabled(vignetting.amount == 0)
        }
        .disabled(edit == nil)
    }

    /// Changes the lens vignetting, back to `nil` at its defaults so the edit stays neutral.
    private static func setVignetting(_ lens: inout LensCorrections, _ change: (inout LensVignetting) -> Void) {
        var vignetting = lens.vignetting ?? LensVignetting()
        change(&vignetting)
        lens.vignetting = vignetting == LensVignetting() ? nil : vignetting
    }

    private func lensSlider(_ title: String, spoken: String, range: ClosedRange<Double>, value: Double,
                            showsSign: Bool = true, track: [Color] = [], defaultValue: Double = 0,
                            set: @escaping (Double, inout LensCorrections) -> Void, showsGrid: Bool = false,
                            help: String) -> some View {
        AdjustmentSlider(
            title: title,
            spokenTitle: spoken,
            value: Binding(get: { value }, set: { new in library.changeEdit { set(new, &$0.lens) } }),
            range: range, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
            showsSign: showsSign, track: track,
            reset: { library.changeEdit { set(defaultValue, &$0.lens) } },
            isAdjusting: { adjusting in
                library.isAdjusting = adjusting
                if showsGrid { library.isAdjustingGeometry = adjusting }
            })
            .help(help)
    }

    // MARK: Effects

    /// Vignette, then the film effects, as in Lightroom's Effects panel. The
    /// vignette is Lightroom's post-crop one: it centers on the cropped frame and follows any crop.
    private var effectsCard: some View {
        let recipe = library.selectedEdit?.recipe ?? EditRecipe()
        return InspectorCard(title: "Effects") {
            sectionHeading("Vignette")
            effectSlider("Amount", spoken: "Vignette Amount", \.vignette.amount, range: VignetteAdjustments.amountRange,
                         showsSign: true, track: AdjustmentSlider.vignetteAmountTrack,
                         help: "Darkens the edges of the photo, or lightens them")
            // Each effect's other sliders do nothing without an amount, as in Lightroom.
            // Midpoint and Roundness only for an edit that already sets them (#445).
            Group {
                if recipe.offersVignetteMidpoint {
                    effectSlider("Midpoint", spoken: "Vignette Midpoint", \.vignette.midpoint, range: VignetteAdjustments.midpointRange,
                                 help: "How far toward the center the vignette reaches")
                }
                if recipe.offersVignetteRoundness {
                    effectSlider("Roundness", spoken: "Vignette Roundness", \.vignette.roundness, range: VignetteAdjustments.roundnessRange,
                                 showsSign: true, help: "From the frame's rectangle to a circle")
                }
                effectSlider("Feather", spoken: "Vignette Feather", \.vignette.feather, range: VignetteAdjustments.featherRange,
                             help: "How gradually the vignette fades in. At 0 it has a hard edge")
            }
            .disabled(recipe.vignette.amount == 0)
            // A film that forms its own grain or halation replaces these, and its amounts are
            // under Character in the Looks card (#576).
            if !filmForms(\.formsGrain, in: recipe) {
                sectionHeading("Grain")
                effectSlider("Amount", spoken: "Grain Amount", \.grain.amount, range: GrainAdjustments.amountRange,
                             help: "Adds film grain. Judge it at 100%; smaller views show it as a shrunk export would")
                Group {
                    effectSlider("Size", spoken: "Grain Size", \.grain.size, range: GrainAdjustments.sizeRange,
                                 help: "How large the grains are, relative to the photo")
                    if recipe.offersGrainRoughness {
                        effectSlider("Roughness", spoken: "Grain Roughness", \.grain.roughness, range: GrainAdjustments.roughnessRange,
                                     help: "From soft, even grain to a mix of finer, sharper grains")
                    }
                }
                .disabled(recipe.grain.amount == 0)
            }
            if !filmForms(\.formsHalation, in: recipe) {
                sectionHeading("Halation")
                effectSlider("Amount", spoken: "Halation Amount", \.halation.amount, range: GlowAdjustments.amountRange,
                             help: "A red glow around bright lights, as film shows where light reflects off its base")
                if recipe.offersHalationSize {
                    effectSlider("Size", spoken: "Halation Size", \.halation.size, range: GlowAdjustments.sizeRange,
                                 help: "How far the glow spreads from the lights")
                        .disabled(recipe.halation.amount == 0)
                }
            }
            diffusionSection(recipe.diffusion)
            // A diffusion filter replaces Bloom and covers it (decision 0073), so Bloom shows only
            // for an edit that already uses it (#445).
            if recipe.offersBloom {
                sectionHeading("Bloom")
                effectSlider("Amount", spoken: "Bloom Amount", \.bloom.amount, range: GlowAdjustments.amountRange,
                             help: "A soft glow around highlights, as a diffusion filter gives")
                effectSlider("Size", spoken: "Bloom Size", \.bloom.size, range: GlowAdjustments.sizeRange,
                             help: "How far the glow spreads from the highlights")
                    .disabled(recipe.bloom.amount == 0)
            }
        }
        .disabled(library.selectedEdit == nil)
    }

    /// The diffusion filter on the lens and, with one chosen, its grade as filters are sold. A
    /// filter chosen in place of another keeps the grade.
    @ViewBuilder private func diffusionSection(_ diffusion: DiffusionFilter?) -> some View {
        sectionHeading("Diffusion")
        PopUpMenu(title: diffusion?.kind.name ?? "None",
                  items: [.action("None", isChecked: diffusion == nil) { library.changeEdit { $0.diffusion = nil } }, .separator]
                      + DiffusionFilter.Kind.all.map { kind in
                          .action(kind.name, isChecked: kind == diffusion?.kind) {
                              library.changeEdit { $0.diffusion = DiffusionFilter(kind, strength: $0.diffusion?.strength ?? 0.5) }
                          }
                      })
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Diffusion Filter")
            .help("A filter on the lens that spreads light from highlights into a soft glow and lowers contrast. Glimmerglass is the subtlest, CineBloom the widest")
        if let diffusion {
            Text("Strength")
                .inspectorLabelStyle()
                .accessibilityHidden(true)
            Picker("Strength", selection: Binding(get: { diffusion.strength },
                                                  set: { strength in library.changeEdit { $0.diffusion?.strength = strength } })) {
                ForEach(DiffusionFilter.grades, id: \.strength) { grade in
                    Text(grade.title).tag(grade.strength)
                }
            }
            .segmentedPicker()
            .labelsHidden()
            .buttonSizing(.flexible)
            .frame(maxWidth: .infinity)
            .help("The filter's grade, as sold. A stronger grade spreads more light, which also lifts the shadows")
        }
    }

    /// Whether the film, switched on, forms its own grain or halation.
    private func filmForms(_ forms: KeyPath<Film, Bool>, in recipe: EditRecipe) -> Bool {
        library.isOn(.film) && recipe.film?[keyPath: forms] == true
    }

    private func effectSlider(_ title: String, spoken: String, _ keyPath: WritableKeyPath<EditRecipe, Double>,
                              range: ClosedRange<Double>, showsSign: Bool = false, track: [Color] = [],
                              help: String) -> some View {
        AdjustmentSlider(
            title: title,
            spokenTitle: spoken,
            value: Binding(get: { library.selectedEdit?.recipe[keyPath: keyPath] ?? EditRecipe()[keyPath: keyPath] },
                           set: { value in library.changeEdit { $0[keyPath: keyPath] = value } }),
            range: range, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
            showsSign: showsSign, track: track,
            reset: { library.changeEdit { $0[keyPath: keyPath] = EditRecipe()[keyPath: keyPath] } },
            isAdjusting: { library.isAdjusting = $0 })
            .help(help)
    }

    /// A heading over a group of sliders inside a card, as in Lightroom's panels.
    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .groupHeading()
    }

    /// The detail amounts the photo shows, the camera's where the edit has none; `nil` until the
    /// camera's have been read.
    private var shownDetail: DetailAdjustments? {
        guard let edit = library.selectedEdit else { return nil }
        return edit.cameraDetail.map { edit.recipe.shownDetail(camera: $0) }
    }

    private func detailSlider(_ title: String, spoken: String, _ keyPath: WritableKeyPath<DetailAdjustments, Double?>,
                              help: String) -> some View {
        AdjustmentSlider(
            title: title,
            spokenTitle: spoken,
            // Read from the edit on each call, not from a copy taken when the card was drawn: the
            // slider reads the value back right after setting it, to show the number.
            value: Binding(get: { shownDetail?[keyPath: keyPath] ?? 0 },
                           set: { value in library.changeEdit { $0.detail[keyPath: keyPath] = value } }),
            range: DetailAdjustments.range, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
            reset: { library.changeEdit { $0.detail[keyPath: keyPath] = nil } },
            isAdjusting: { library.isAdjusting = $0 })
            .help(help)
    }

    /// The white balance the photo shows, the camera's where it hasn't been changed.
    private var shown: WhiteBalance {
        basic.whiteBalance(asShot: library.selectedEdit?.asShot ?? WhiteBalance(temperature: 5500, tint: 0))
    }

    /// Why the edit, or the rating and flag, isn't saved.
    @ViewBuilder private var unsavedCard: some View {
        if let unsaved = library.selectedEdit?.unsaved {
            InspectorCard {
                Text(Self.message(for: unsaved))
                    .foregroundStyle(.secondary)
                if unsaved == .noAccess {
                    Button("Grant Access…") { library.grantWriteAccessForSelectedPhoto() }
                }
            }
        } else if let photo = library.browse.selectedPhoto, library.unsavedMetadata.contains(photo) {
            InspectorCard {
                Text("Rating and flag not saved. Proof needs permission to save in this photo's folder.")
                    .foregroundStyle(.secondary)
                Button("Grant Access…") { library.grantWriteAccessForSelectedPhoto() }
            }
        }
    }

    private var basic: BasicAdjustments { library.selectedEdit?.recipe.basic ?? BasicAdjustments() }
    private var selectedRecipe: EditRecipe? { library.selectedEdit?.recipe }
    private var blackAndWhite: BlackAndWhite { library.selectedEdit?.recipe.blackAndWhite ?? BlackAndWhite() }

    /// One channel of the black-and-white mix. Its track runs from that channel's color in shadow
    /// to the color lit, as the channel goes from darkening to lightening it.
    private func mixSlider(_ title: String, _ keyPath: WritableKeyPath<BlackAndWhite, Double>,
                           hue: Double, help: String) -> some View {
        AdjustmentSlider(
            title: title,
            value: Binding(get: { blackAndWhite[keyPath: keyPath] },
                           set: { value in library.changeEdit { $0.blackAndWhite[keyPath: keyPath] = value } }),
            range: BlackAndWhite.range, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
            showsSign: true, track: SelectiveColorCard.brightnessTrack(hue: hue),
            reset: { library.changeEdit { $0.blackAndWhite[keyPath: keyPath] = 0 } },
            isAdjusting: { library.isAdjusting = $0 })
            .help(help)
    }

    private static func message(for unsaved: PhotoEdit.Unsaved) -> String {
        switch unsaved {
        case .noAccess: "Not saved. Proof needs permission to save edits in this photo's folder."
        case .unreadable: "This photo's edit file couldn't be read, so changes aren't saved."
        case .failed: "The last change couldn't be saved."
        }
    }
}
