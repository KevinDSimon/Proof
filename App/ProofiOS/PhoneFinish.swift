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
        VStack(alignment: .leading, spacing: 14) { switches }
    }

    @ViewBuilder private var switches: some View {
        let edit = library.selectedEdit
        let corrections = edit?.recipe.lens ?? LensCorrections()
        // Two switches, as in Lightroom on iPhone. A photo without a profile, such as a Leica M
        // file, shows the switch off and dimmed, and says why. A JPEG or HEIC never has one.
        if let lens = edit?.cameraLens, edit?.isRAW != false {
            VStack(alignment: .leading, spacing: 4) {
                let processVersion = edit?.recipe.processVersion ?? EditRecipe.currentProcessVersion
                Toggle("Enable Lens Corrections", isOn: Binding(
                    get: { corrections.appliesProfile(for: lens, processVersion: processVersion) },
                    set: { isOn in
                        switchLensOn()
                        // Back to the photo's default rather than a saved value when they
                        // match, so the edit stays neutral.
                        let isDefault = isOn == lens.profileIsOn(byDefaultAt: processVersion)
                        library.changeEdit { $0.lens.profile = isDefault ? nil : isOn }
                    }))
                    .tint(.highlight)
                    .disabled(!lens.hasAnyProfile)
                    .accessibilityHint("Corrects the lens's distortion and darkened corners with the profile in the photo")
                if !lens.hasAnyProfile {
                    Text("This photo has no lens profile.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if !lens.hasProfile {
                    Text("Corrected from camera data.")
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
