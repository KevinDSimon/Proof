import ProofKit
import ProofUI
import SwiftUI

/// The Lens Corrections group in the iPhone Finish sheet's Detail segment (#302): Enable Lens
/// Corrections, which applies the lens profile in the photo, and Remove Chromatic Aberration,
/// which Proof measures from the photo.
struct PhoneLensSwitches: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        VStack(alignment: .leading, spacing: GroupedStyle.sheetRowSpacing) { switches }
    }

    @ViewBuilder private var switches: some View {
        let edit = library.selectedEdit
        let corrections = edit?.recipe.lens ?? LensCorrections()
        // Two switches, as in Lightroom on iPhone. A photo without a profile, such as a Leica M
        // file, shows the switch off and dimmed, and says why. A JPEG or HEIC never has one.
        if let lens = edit?.cameraLens, edit?.isRAW != false {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Enable Lens Corrections", isOn: Binding(
                    get: { corrections.appliesProfile(for: lens) },
                    set: { isOn in
                        switchLensOn()
                        // Back to the decoder's default rather than a saved value when they
                        // match, so the edit stays neutral.
                        library.changeEdit { $0.lens.profile = isOn == lens.profileIsOnByDefault ? nil : isOn }
                    }))
                    .tint(.highlight)
                    .disabled(!lens.hasProfile)
                    .accessibilityHint("Corrects the lens's distortion and darkened corners with the profile in the photo")
                if !lens.hasProfile {
                    Text("This photo has no lens profile.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        Toggle(isOn: Binding(
            get: { corrections.chromaticAberration != nil || library.isMeasuringChromaticAberration },
            set: { isOn in
                guard let renderer else { return }
                switchLensOn()
                Task { await library.setRemovesChromaticAberration(isOn, with: renderer) }
            })) {
            HStack {
                Text("Remove Chromatic Aberration")
                if library.isMeasuringChromaticAberration {
                    ProgressView()
                        .accessibilityLabel("Measuring")
                }
            }
        }
        .tint(.highlight)
        .accessibilityHint("Lines up the red and blue fringes along edges, measured from this photo")
        .disabled(renderer == nil || library.isAutoAdjusting)
    }

    /// The sheet has no card switches, so a lens switch turns the card on, as a slider does.
    private func switchLensOn() {
        if !library.isOn(.lens) { library.setOn(.lens, true) }
    }
}

/// The diffusion filter in the Effects sheet (decision 0073): a full-width menu, None first, as the
/// profile's is, and with a filter chosen, its grade as filters are sold in, as on the Mac. A
/// filter chosen in place of another keeps the grade.
struct PhoneDiffusionRow: View {
    let library: Library

    var body: some View {
        let diffusion = library.selectedEdit?.recipe.diffusion
        Menu {
            Picker("Diffusion Filter", selection: Binding(get: { diffusion?.kind }, set: choose)) {
                Text("None").tag(DiffusionFilter.Kind?.none)
                ForEach(DiffusionFilter.Kind.all) { Text($0.name).tag(Optional($0)) }
            }
            .pickerStyle(.inline)
        } label: {
            PhoneMenuLabel(title: diffusion?.kind.name ?? "None")
        }
        .phoneMenuStyle()
        .accessibilityLabel("Diffusion Filter")
        .accessibilityValue(diffusion?.kind.name ?? "None")
        .accessibilityHint("A filter on the lens that spreads light from highlights into a soft glow")
        if let diffusion {
            Picker("Strength", selection: Binding(
                get: { diffusion.strength },
                set: { strength in change { $0.diffusion?.strength = strength } })) {
                ForEach(DiffusionFilter.grades, id: \.strength) { Text($0.title).tag($0.strength) }
            }
            .segmentedPicker()
            .accessibilityHint("The filter's grade, as sold")
        }
    }

    private func choose(_ kind: DiffusionFilter.Kind?) {
        change { recipe in recipe.diffusion = kind.map { DiffusionFilter($0, strength: recipe.diffusion?.strength ?? 0.5) } }
    }

    private func change(_ body: (inout EditRecipe) -> Void) {
        // The sheet has no switches, so choosing turns Effects on, as a slider does.
        if !library.isOn(.effects) { library.setOn(.effects, true) }
        library.changeEdit(body)
    }
}
