import ProofKit
import ProofUI
import SwiftUI

/// Spot Removal's controls on iPhone (#288), in a panel below the photo where the tool tabs were:
/// Heal or Clone, and the selected spot's Size, Feather and Opacity. Spots are placed, painted,
/// moved and removed on the photo itself (`SpotOverlay`). It is as tall as its controls, up to half
/// the space, and scrolls beyond that, as with larger text.
struct PhoneSpotPanel: View {
    let library: Library
    /// The height the editor gives the photo and the panel together.
    let availableHeight: CGFloat
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GroupedStyle.sheetRowSpacing) {
                Picker("Mode", selection: Binding(get: { library.shownSpot.mode },
                                                  set: { mode in library.changeSpot { $0.mode = mode } })) {
                    Text("Heal").tag(Spot.Mode.heal)
                    Text("Clone").tag(Spot.Mode.clone)
                }
                .segmentedPicker()
                .labelsHidden()
                SpotSliders(library: library)
            }
            .padding(GroupedStyle.sheetMargin)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(contentHeight, availableHeight / 2))
        // iOS draws buttons in the accent color, the highlight, which is for small marks of state
        // only (decision 0041).
        .tint(.white)
        // Floats as the tool panel does (decision 0082).
        .background(Color.toolPanel, in: ConcentricRectangle(corners: .concentric(minimum: 28), isUniform: true))
        .padding([.horizontal, .bottom], 8)
        .ignoresSafeArea(edges: .bottom)
    }
}
