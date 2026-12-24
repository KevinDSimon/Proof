import ProofKit
import SwiftUI

/// Perspective correction in the crop tool (#605), as in Lightroom's Transform panel: Upright sets
/// the sliders from lines in the photo, or from guides drawn on it, and the sliders stay editable.
/// While guides are drawn they take the crop rectangle's place on the photo.
struct TransformCard: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        let edit = library.selectedEdit
        let transform = edit?.recipe.transform ?? PerspectiveTransform()
        return InspectorCard(title: "Transform", canReset: !transform.isNeutral || !transform.guides.isEmpty,
                             reset: {
                                 library.isDrawingGuides = false
                                 library.changeEdit(label: "Reset Transform") { $0.transform = PerspectiveTransform() }
                             }) {
            // A pop-up, as Lightroom's Geometry panel has it, with its name above, as the sliders
            // have theirs. What Upright is doing shows on the name's line, so nothing below moves.
            InspectorField("Upright") {
                uprightStatus
            } content: {
                // The chosen mode at once, while Upright looks for lines for it.
                let shownMode = library.isFindingLines ? library.findingMode : transform.upright
                PopUpMenu(title: Self.title(of: shownMode), items: Array(Self.uprightGroups.map { group in
                    group.map { mode -> PopUpMenu.Item in
                        .action(Self.title(of: mode), isChecked: mode == transform.upright) {
                            guard let renderer else { return }
                            Task { await library.setUpright(mode, with: renderer) }
                        }
                    }
                }.joined(separator: [.separator])))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Upright")
                .disabled(renderer == nil || library.isFindingLines)
            }
            .help("Auto balances level and perspective. Guided follows lines you draw. Level turns the photo level, Vertical also makes upright lines parallel, Full also makes level lines parallel. Choose a mode again to undo changes to its sliders")
            if transform.upright == .guided && !library.isFindingLines { guidedButtons(transform) }
            // Under Upright, as in Lightroom Classic: Upright's corrections are the ones that leave
            // empty edges, and it sets how every slider below comes out.
            InspectorSwitch("Constrain Crop", isOn: Binding(
                get: { transform.constrainCrop },
                set: { value in library.changeEdit { $0.transform.constrainCrop = value } }),
                help: "Enlarges the corrected photo so it fills the frame, with no empty edges")
            // The sliders Upright sets, and the ones most often nudged by hand.
            transformSlider("Vertical", \.vertical, range: PerspectiveTransform.tiltRange,
                            help: "Tilts the photo top to bottom. Negative values straighten a building that leans back")
            transformSlider("Horizontal", \.horizontal, range: PerspectiveTransform.tiltRange,
                            help: "Tilts the photo side to side, to face a wall square on")
            transformSlider("Rotate", \.rotate, range: PerspectiveTransform.rotateRange, step: 0.1, fractionDigits: 1,
                            unit: "degrees", help: "Turns the photo, in degrees clockwise")
            transformSlider("Aspect", \.aspect, range: PerspectiveTransform.aspectRange,
                            help: "Stretches the photo across, or upward with negative values, to undo the stretch a correction leaves")
            transformSlider("Scale", \.scale, range: PerspectiveTransform.scaleRange, defaultValue: 100, showsSign: false,
                            unit: "percent", help: "Enlarges or shrinks the photo about its center")
            transformSlider("X Offset", \.xOffset, range: PerspectiveTransform.offsetRange,
                            help: "Moves the photo right, or left with negative values")
            transformSlider("Y Offset", \.yOffset, range: PerspectiveTransform.offsetRange,
                            help: "Moves the photo up, or down with negative values")
        }
        #if os(iOS)
        // A Mac button has a bezel of its own; on iOS a plain button is bare text.
        .buttonStyle(.bordered)
        #endif
        .disabled(edit == nil)
    }

    /// Upright's menu, grouped as in Lightroom: Off, then Auto and Guided, then the fixed
    /// corrections from least to most.
    private static let uprightGroups: [[UprightMode?]] = [[nil], [.auto, .guided], [.level, .vertical, .full]]

    private static func title(of mode: UprightMode?) -> String {
        switch mode {
        case nil: "Off"
        case .auto: "Auto"
        case .guided: "Guided"
        case .level: "Level"
        case .vertical: "Vertical"
        case .full: "Full"
        }
    }

    /// What Upright is doing, beside its name: looking for lines, or having found none.
    @ViewBuilder
    private var uprightStatus: some View {
        if library.isFindingLines || library.browse.selectedPhoto.map(library.photosAwaitingUpright.contains) == true {
            ProgressView()
                .accessibilityLabel("Finding lines")
            Text("Finding lines…")
        } else if library.foundNoLines {
            Text("No straight lines found")
        }
    }

    /// Guided's way in and out of drawing, with Clear All while drawing, so nothing covers the
    /// photo but the guides.
    private func guidedButtons(_ transform: PerspectiveTransform) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    library.isDrawingGuides.toggle()
                } label: {
                    Text(library.isDrawingGuides ? "Done" : transform.guides.isEmpty ? "Draw Guides" : "Edit Guides")
                        .frame(maxWidth: .infinity)
                }
                .help(library.isDrawingGuides ? "Stop drawing guides (Return or Esc)"
                                              : "Draw along edges that should be upright or level. Two each way set every slider")
                if library.isDrawingGuides {
                    Button {
                        library.clearGuides()
                    } label: {
                        Text("Clear All").frame(maxWidth: .infinity)
                    }
                    .disabled(transform.guides.isEmpty)
                    .accessibilityLabel("Clear All Guides")
                }
            }
            // The guide tapped or clicked last, which touch has no Delete key for.
            if library.isDrawingGuides, let index = library.selectedGuide, transform.guides.indices.contains(index) {
                Button {
                    library.removeGuide(at: index)
                } label: {
                    Text("Delete Guide").frame(maxWidth: .infinity)
                }
                .help("Remove the selected guide (Delete)")
            }
        }
    }

    private func transformSlider(_ title: String, _ keyPath: WritableKeyPath<PerspectiveTransform, Double>,
                                 range: ClosedRange<Double>, step: Double = 1, fractionDigits: Int = 0,
                                 defaultValue: Double = 0, showsSign: Bool = true, unit: String = "",
                                 help: String) -> some View {
        let transform = library.selectedEdit?.recipe.transform ?? PerspectiveTransform()
        return AdjustmentSlider(
            title: title,
            spokenTitle: "Transform \(title)",
            value: Binding(get: { transform[keyPath: keyPath] },
                           set: { new in library.changeEdit { $0.transform[keyPath: keyPath] = new } }),
            range: range, fineStep: step, step: step, coarseStep: step * 10, fractionDigits: fractionDigits,
            showsSign: showsSign, unit: unit,
            reset: { library.changeEdit { $0.transform[keyPath: keyPath] = defaultValue } },
            isAdjusting: { adjusting in
                library.isAdjusting = adjusting
                library.isAdjustingGeometry = adjusting
            })
            .help(help)
    }
}
