import ProofKit
import SwiftUI

/// A LUT saved with the photo's edit, in the Looks card on the Mac and iPad and in the iPhone's
/// Looks sheet. LUTs can't be chosen or imported since #467 (decision 0078), so these controls show
/// only for an edit that has one (`EditRecipe.offersLook`), as #445's controls that are no longer
/// offered do: the LUT's name, Remove and Strength. A removed LUT can't be chosen again, and
/// choosing a film removes it too. The LUT keeps rendering from the person's LUT library, which
/// Proof never deletes.
public struct SavedLUTControls: View {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        if let look {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(look.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("LUT, \(look.name)")
                    Spacer()
                    Button("Remove LUT") {
                        library.changeEdit(label: "Remove LUT") { $0.look = nil }
                    }
                    .help("Removes the LUT from this photo. LUTs can’t be chosen again.")
                }
                AdjustmentSlider(
                    title: "Strength",
                    spokenTitle: "LUT Strength",
                    value: Binding(get: { look.strength * 100 },
                                   set: { value in
                                       // The iPhone's sheet has no switch, so a switched-off LUT comes back on.
                                       if !library.isOn(.look) { library.setOn(.look, true) }
                                       library.changeEdit { $0.look?.strength = value / 100 }
                                   }),
                    range: 0...100, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                    unit: "percent",
                    reset: { library.changeEdit { $0.look?.strength = 1 } },
                    isAdjusting: { library.isAdjusting = $0 })
                if !library.looks.names.contains(look.lut) {
                    Text("“\(look.name)” isn’t in the LUT library, so the photo is shown without it.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .onAppear { library.looks.reload() }
        }
    }

    private var look: Look? { library.selectedEdit?.recipe.look }
}
