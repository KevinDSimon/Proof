import ProofKit
import ProofUI
import SwiftUI

/// Masks' controls on iPhone (#288), in a panel below the photo where the tool tabs were, as Spot
/// Removal's are. With no masks, Subject, Brush, Linear and Radial each add one in a tap; after
/// that the masks are a row, with New at its end. A tap selects a mask, and a tap on the selected
/// one opens Invert, Hide, Duplicate, Rename and Delete. Below the row, the selected mask's sliders
/// in segments: its brush or feather, when it has one, then Light, Color and Presence. Adding and
/// subtracting areas and range masks are left to the Mac and iPad; masks made with them there
/// still render and their adjustments change here. Masks are moved, shaped, painted and removed on
/// the photo itself (`MaskOverlay`).
struct PhoneMaskPanel: View {
    let library: Library
    let renderer: RAWRenderer?
    /// The height the editor gives the photo and the panel together.
    let availableHeight: CGFloat

    @State private var contentHeight: CGFloat = 0
    @State private var segment = MaskSegment.light
    @State private var renaming: Int?
    @State private var newName = ""

    /// The kinds of mask the phone adds, in the order they are offered.
    private static let kinds: [Mask.Kind] = [.subject, .brush, .linear, .radial]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GroupedStyle.groupSpacing) {
                if library.layers.isEmpty {
                    addButtons
                } else {
                    maskRow
                }
                if let id = library.selectedMaskID {
                    let segments = MaskSegment.segments(for: library.shownMask?.shape)
                    VStack(alignment: .leading, spacing: GroupedStyle.groupSpacing) {
                        Picker("Section", selection: Binding(get: { segments.contains(segment) ? segment : .light },
                                                             set: { segment = $0 })) {
                            ForEach(segments, id: \.self) { Text($0.title(for: library.shownMask?.shape)).tag($0) }
                        }
                        .segmentedPicker()
                        .labelsHidden()
                        VStack(alignment: .leading, spacing: GroupedStyle.rowSpacing) {
                            sliders(segments.contains(segment) ? segment : .light, id)
                        }
                    }
                }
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
        // A new brush mask opens on its brush, ready to paint; any other mask on Light.
        .onChange(of: library.selectedLayer) {
            segment = MaskPress.paints(library) ? .shape : .light
        }
        .alert("Rename Mask", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if let index = renaming, !name.isEmpty { library.changeLayer(at: index) { $0.name = name } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    // MARK: Masks

    /// The four kinds side by side, each adding its mask in one tap, while there are none.
    private var addButtons: some View {
        VStack(alignment: .leading, spacing: GroupedStyle.headingSpacing) {
            Text(library.isFindingSubject ? "Finding Subject…" : "New Mask")
                .groupHeading()
            HStack(spacing: 8) {
                ForEach(Self.kinds, id: \.self) { kind in
                    Button {
                        add(kind)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: MasksInspector.symbol(of: kind))
                                .font(.title3)
                                .frame(height: 24)
                            Text(Self.title(of: kind))
                                .font(.footnote)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.1), in: .rect(cornerRadius: 12))
                        .contentShape(.rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled(kind))
                    .accessibilityLabel("Add \(kind.title) Mask")
                }
            }
        }
    }

    /// The photo's masks in a row, the selected one outlined, and New at the end.
    private var maskRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(library.layers.enumerated()), id: \.offset) { index, layer in
                        maskButton(index, layer)
                            .id(index)
                    }
                    newMenu
                }
                .padding(2)
            }
            .scrollIndicators(.hidden)
            .onChange(of: library.selectedLayer) {
                if let index = library.selectedLayer { withAnimation { proxy.scrollTo(index) } }
            }
        }
    }

    /// One mask: a tap selects it, and on the selected one opens its menu.
    @ViewBuilder
    private func maskButton(_ index: Int, _ layer: Layer) -> some View {
        let isSelected = index == library.selectedLayer
        let label = maskLabel(layer, isSelected: isSelected)
        if isSelected {
            Menu {
                maskMenu(index, layer)
            } label: {
                label
            }
            .menuIndicator(.hidden)
            .accessibilityLabel(layer.name)
            .accessibilityAddTraits(.isSelected)
            .accessibilityHint("Shows Invert, Hide, Duplicate, Rename and Delete")
        } else {
            Button {
                library.selectLayer(index)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityLabel(layer.name)
        }
    }

    private func maskLabel(_ layer: Layer, isSelected: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: MasksInspector.symbol(of: layer.masks[0].kind, combined: layer.parts.count > 1))
            Text(layer.name)
                .lineLimit(1)
            if !layer.isEnabled {
                Image(systemName: "eye.slash")
                    .foregroundStyle(.secondary)
            }
            if layer.masks[0].isInverted && layer.parts.count == 1 {
                Image(systemName: "circle.righthalf.filled")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(minHeight: 36)
        .background(Color.white.opacity(isSelected ? 0.14 : 0.06), in: .capsule)
        // Selection is an outline, not a fill (decision 0041).
        .overlay {
            if isSelected { Capsule().strokeBorder(Color.highlight, lineWidth: 1.5) }
        }
        .contentShape(.capsule)
    }

    @ViewBuilder
    private func maskMenu(_ index: Int, _ layer: Layer) -> some View {
        // A mask of several areas, made on the Mac or iPad, inverts area by area there.
        if layer.parts.count == 1 {
            Button(layer.masks[0].isInverted ? "Don't Invert" : "Invert", systemImage: "circle.righthalf.filled") {
                library.changeMask(MaskID(layer: index, mask: 0)) { $0.isInverted.toggle() }
            }
        }
        Button(layer.isEnabled ? "Hide" : "Show", systemImage: layer.isEnabled ? "eye.slash" : "eye") {
            library.changeLayer(at: index) { $0.isEnabled.toggle() }
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicateLayer(at: index) }
        Button("Rename", systemImage: "pencil") {
            newName = layer.name
            renaming = index
        }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { library.removeLayer(at: index) }
    }

    private var newMenu: some View {
        Menu {
            ForEach(Self.kinds, id: \.self) { kind in
                Button(Self.title(of: kind), systemImage: MasksInspector.symbol(of: kind)) { add(kind) }
                    .disabled(isDisabled(kind))
            }
        } label: {
            Label(library.isFindingSubject ? "Finding…" : "New", systemImage: "plus")
                .font(.subheadline)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(Color.white.opacity(0.06), in: .capsule)
                .contentShape(.capsule)
        }
        .menuIndicator(.hidden)
        .disabled(library.isFindingSubject)
        .accessibilityLabel("New Mask")
    }

    /// The kind's name, short enough for four buttons across: Linear and Radial without "Gradient".
    private static func title(of kind: Mask.Kind) -> String {
        switch kind {
        case .linear: "Linear"
        case .radial: "Radial"
        default: kind.title
        }
    }

    private func add(_ kind: Mask.Kind) {
        let library = library, renderer = renderer
        Task { await library.addMask(kind, with: renderer) }
    }

    private func isDisabled(_ kind: Mask.Kind) -> Bool {
        kind == .subject && (library.isFindingSubject || renderer == nil)
    }

    // MARK: Sliders

    @ViewBuilder
    private func sliders(_ segment: MaskSegment, _ id: MaskID) -> some View {
        switch segment {
        case .shape:
            if MaskPress.paints(library) {
                MaskBrushControls(library: library)
            } else {
                RadialFeatherSlider(library: library, id: id)
            }
        case .light:
            MaskAdjustmentSliders(library: library, adjustments: [\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks])
        case .color:
            MaskAdjustmentSliders(library: library, adjustments: [\.temperature, \.tint, \.saturation])
        case .presence:
            MaskAdjustmentSliders(library: library, adjustments: [\.texture, \.clarity, \.dehaze])
        }
    }
}

/// The segments of the Masks panel: the selected mask's own settings, for a brush or radial mask,
/// then its adjustments in the groups the Light and Color tools use.
private enum MaskSegment: Hashable {
    case shape, light, color, presence

    static func segments(for shape: Mask.Shape?) -> [MaskSegment] {
        switch shape {
        case .brush?, .radial?: [.shape, .light, .color, .presence]
        default: [.light, .color, .presence]
        }
    }

    func title(for shape: Mask.Shape?) -> String {
        switch self {
        case .shape: if case .brush? = shape { "Brush" } else { "Feather" }
        case .light: "Light"
        case .color: "Color"
        case .presence: "Presence"
        }
    }
}
