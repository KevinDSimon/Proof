import ProofKit
import SwiftUI

/// The Masks tool's controls, which take the inspector's place while the tool is open:
/// the photo's masks, the selected layer's masks with Add and Subtract under them, the selected
/// mask's shape, what limits the layer, and its adjustments (decision 0064).
public struct MasksInspector: View {
    let library: Library
    let renderer: RAWRenderer?

    @State private var renaming: Int?
    @State private var newName = ""

    public init(library: Library, renderer: RAWRenderer?) {
        self.library = library
        self.renderer = renderer
    }

    public var body: some View {
        let layers = library.layers
        InspectorPanel {
            InspectorCard(title: "Masking", canReset: !layers.isEmpty, reset: library.clearMasks) {
                if layers.isEmpty {
                    Text("A mask applies adjustments to part of the photo.")
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(Array(layers.enumerated()), id: \.offset) { index, layer in
                            layerCard(index, layer)
                        }
                    }
                }
                newMaskMenu
                if !layers.isEmpty {
                    Toggle("Show Overlay", isOn: Binding(get: { library.showsMaskOverlay }, set: { library.showsMaskOverlay = $0 }))
                        .toggleStyle(.switch)
                        .tint(.highlight)
                        .help("Tint the selected mask red on the photo (O). Moving a slider turns it off.")
                }
            }
            if let id = library.selectedMaskID, let layer = library.shownLayer {
                shapeCard(id, layer.masks[id.mask])
                rangeMaskCard(id.layer, layer)
                adjustmentsCard(layer.adjustments)
            }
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

    // MARK: Masks card

    /// One menu for every kind of mask, as Lightroom's Create New Mask, under the masks already
    /// made.
    private var newMaskMenu: some View {
        Menu {
            kindItems(nil)
        } label: {
            Label(library.isFindingSubject ? "Finding Subject…" : "New Mask", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(WideButtonStyle())
        .menuIndicator(.hidden)
        .disabled(library.isFindingSubject)
        .help("Add a mask with its own adjustments")
    }

    /// The kinds of mask an area can be: shapes, and the subject Vision finds; with `operation`,
    /// they add to or take away from the selected layer. Ranges of brightness and color are the
    /// Range Mask card's, which limits the whole mask.
    @ViewBuilder
    private func kindItems(_ operation: Mask.Operation?) -> some View {
        kindItem(.linear, operation)
        kindItem(.radial, operation)
        kindItem(.brush, operation)
        Divider()
        kindItem(.subject, operation)
    }

    private func kindItem(_ kind: Mask.Kind, _ operation: Mask.Operation?) -> some View {
        Button {
            Task { await library.addMask(kind, operation: operation, with: renderer) }
        } label: {
            Label(kind.title, systemImage: Self.symbol(of: kind))
        }
        .disabled((kind == .subject && library.isFindingSubject) || (renderer == nil && [.subject, .color].contains(kind)))
    }

    /// Add Area and Subtract Area, each a menu of the kinds of mask, under the selected layer's
    /// areas: a mask can be made of several, such as two gradients, or a gradient with a tree
    /// brushed out of it.
    private func addSubtractButtons(_ name: String) -> some View {
        // Stacked, so neither title is cut short in a narrow inspector.
        VStack(spacing: 6) {
            ForEach([Mask.Operation.add, .subtract], id: \.self) { operation in
                Menu {
                    kindItems(operation)
                } label: {
                    Label(operation == .add ? "Add Area" : "Subtract Area",
                          systemImage: operation == .add ? "plus" : "minus")
                }
                .menuStyle(.button)
                .buttonStyle(WideButtonStyle())
                .menuIndicator(.hidden)
                .help(operation == .add ? "Add another area to \(name), such as a second gradient"
                    : "Cut an area out of \(name), such as a tree brushed out of a sky gradient")
                .accessibilityLabel(operation == .add ? "Add an area to \(name)" : "Subtract an area from \(name)")
            }
        }
        .padding(.top, 2)
    }

    #if os(iOS)
    private static let pickVerb = "Tap"
    #else
    private static let pickVerb = "Click"
    #endif

    /// One mask as a card of its own, as in Lightroom: collapsed to its name, and opened when
    /// selected to show the areas it is made of and the buttons that add more. The open card is
    /// outlined; the area being edited inside it is the inverted row. A mask of one area shows
    /// no area rows, as the card itself is that area.
    private func layerCard(_ index: Int, _ layer: Layer) -> some View {
        let isSelected = index == library.selectedLayer
        return VStack(alignment: .leading, spacing: 2) {
            header(index, layer, isSelected: isSelected)
            if isSelected {
                if layer.parts.count > 1 {
                    ForEach(Array(layer.parts.enumerated()), id: \.offset) { number, mask in
                        partRow(MaskID(layer: index, mask: number), mask)
                            .padding(.leading, 14)
                    }
                }
                addSubtractButtons(layer.name)
                    .padding(.top, 4)
            }
        }
        .padding(6)
        .background(Color.white.opacity(isSelected ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            if isSelected { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5) }
        }
        .animation(.snappy(duration: 0.2), value: isSelected)
    }

    private func header(_ index: Int, _ layer: Layer, isSelected: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isSelected ? 90 : 0))
                .frame(width: 10)
                .accessibilityHidden(true)
            Image(systemName: Self.symbol(of: layer.masks[0].kind, combined: layer.parts.count > 1))
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(layer.name)
                .lineLimit(1)
            Spacer()
            if layer.parts.count == 1 {
                invertButton(MaskID(layer: index, mask: 0), layer.masks[0], name: layer.name)
            }
            Button {
                library.changeLayer(at: index) { $0.isEnabled.toggle() }
            } label: {
                Image(systemName: layer.isEnabled ? "eye" : "eye.slash")
                    .minimumTouchTarget()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(layer.isEnabled ? "Hide this mask's adjustments" : "Show this mask's adjustments")
            .accessibilityLabel(layer.isEnabled ? "Hide \(layer.name)" : "Show \(layer.name)")
            Button {
                library.removeLayer(at: index)
            } label: {
                Image(systemName: "trash")
                    .minimumTouchTarget()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Delete this mask and its adjustments")
            .accessibilityLabel("Delete \(layer.name)")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture { library.selectLayer(index) }
        .contextMenu {
            Button("Rename…") {
                newName = layer.name
                renaming = index
            }
            Button("Duplicate") { library.duplicateLayer(at: index) }
            Divider()
            Button("Delete") { library.removeLayer(at: index) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// A row for one of the selected layer's areas, inside its card, marked with whether it adds
    /// to or takes away from the areas above it. Selected, it is inverted.
    private func partRow(_ id: MaskID, _ mask: Mask) -> some View {
        let isSelected = id == library.selectedMaskID
        let title = mask.kind?.title ?? "Unknown Mask"
        return HStack(spacing: 6) {
            // How the area joins the ones above it; the first has nothing to join.
            Image(systemName: mask.operation == .subtract ? "minus" : "plus")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 12)
                .opacity(id.mask > 0 ? 1 : 0)
                .accessibilityHidden(true)
            Image(systemName: Self.symbol(of: mask.kind))
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(title)
                .lineLimit(1)
            Spacer()
            invertButton(id, mask, name: title, onLight: isSelected)
            Button {
                library.changeMask(id) { $0.isEnabled.toggle() }
            } label: {
                Image(systemName: mask.isEnabled ? "eye" : "eye.slash")
                    .minimumTouchTarget()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(mask.isEnabled ? "Leave this area out of the mask" : "Put this area back in the mask")
            .accessibilityLabel(mask.isEnabled ? "Hide \(title)" : "Show \(title)")
            Button {
                library.removeMask(id)
            } label: {
                Image(systemName: "trash")
                    .minimumTouchTarget()
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Delete this area")
            .accessibilityLabel("Delete \(title)")
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(isSelected ? Color.black : Color.primary)
        .background(isSelected ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { library.selectMask(id) }
        .contextMenu {
            if id.mask > 0 {
                Button(mask.operation == .add ? "Subtract Instead" : "Add Instead") {
                    library.changeMask(id) { $0.operation = $0.operation == .add ? .subtract : .add }
                }
                Divider()
            }
            Button("Delete") { library.removeMask(id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(id.mask > 0 && mask.operation != .add ? "\(mask.operation.title) \(title)" : title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// The symbol for a kind of mask; for a layer of several masks, one for combined masks.
    public static func symbol(of kind: Mask.Kind?, combined: Bool = false) -> String {
        if combined { return "square.on.square" }
        switch kind {
        case .linear: return "rectangle.tophalf.inset.filled"
        case .radial: return "circle.dashed"
        case .brush: return "paintbrush.pointed"
        case .subject: return "person.crop.rectangle"
        case .luminance: return "sun.max"
        case .color: return "eyedropper"
        case nil: return "questionmark.square.dashed"
        }
    }

    // MARK: Shape card

    /// The selected area's own settings, for the kinds that have any: a linear gradient and a
    /// subject are shaped on the photo alone, so they get no card. Invert and delete are on the
    /// area's row, or the mask's when it has one area.
    @ViewBuilder
    private func shapeCard(_ id: MaskID, _ mask: Mask) -> some View {
        switch mask.shape {
        case .linear, .subject:
            EmptyView()
        default:
            shapeControls(id, mask)
        }
    }

    private func shapeControls(_ id: MaskID, _ mask: Mask) -> some View {
        InspectorCard(title: mask.kind?.title ?? "Mask") {
            switch mask.shape {
            case .linear, .subject:
                EmptyView()
            case .radial:
                RadialFeatherSlider(library: library, id: id)
            case .brush:
                MaskBrushControls(library: library)
            case let .luminance(range):
                luminanceControls(id, range)
            case let .color(range):
                colorControls(id, range)
            case .unknown:
                Text("This mask was made by a newer version of Proof and has no effect here.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Inverts one area, beside its eye: marked in the highlight while on, as a switch is, or
    /// in black on the inverted row of the selected area, where yellow wouldn't show.
    private func invertButton(_ id: MaskID, _ mask: Mask, name: String, onLight: Bool = false) -> some View {
        Button {
            library.changeMask(id) { $0.isInverted.toggle() }
        } label: {
            Image(systemName: "circle.righthalf.filled")
                .minimumTouchTarget()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(mask.isInverted ? AnyShapeStyle(onLight ? Color.black : Color.highlight) : AnyShapeStyle(.secondary))
        .help(mask.isInverted ? "Stop inverting \(name)" : "Invert \(name): apply the adjustments where it doesn't cover")
        .accessibilityLabel("Invert \(name)")
        .accessibilityAddTraits(mask.isInverted ? .isSelected : [])
    }

    // MARK: Range Mask card

    /// Narrows the whole mask to a range of brightness or of colors picked from the photo, as
    /// Lightroom Classic's Range Mask does: off until its switch is turned on, which starts with
    /// Luminance and shows its controls.
    @ViewBuilder
    private func rangeMaskCard(_ index: Int, _ layer: Layer) -> some View {
        let kind = library.rangeMask
        InspectorCard(title: "Range Mask", isOn: Binding(get: { kind != nil },
                                                         set: { library.setRangeMask($0 ? .luminance : nil, with: renderer) })) {
            let start = layer.limitsStart
            let id = MaskID(layer: index, mask: start)
            let shape = layer.masks.indices.contains(start) ? layer.masks[start].shape : nil
            HStack(spacing: 8) {
                Picker("Range", selection: Binding(get: { kind ?? .luminance }, set: { library.setRangeMask($0, with: renderer) })) {
                    Text("Luminance").tag(Mask.Kind.luminance)
                    Text("Color").tag(Mask.Kind.color)
                }
                .segmentedPicker()
                .labelsHidden()
                // Flexible segments span the row, as the Curve card's channel picker does.
                .buttonSizing(.flexible)
                .frame(maxWidth: .infinity)
                    .help("Keep the mask to a range of brightness or to colors picked from the photo")
                if let shape { eyedropper(id, shape) }
            }
            switch shape {
            case let .luminance(range): luminanceControls(id, range, showsPicker: false)
            case let .color(range): colorControls(id, range, showsPicker: false)
            default: EmptyView()
            }
        }
    }

    // The sliders read the library as it is now, not the values their card was drawn with: a
    // slider sets its text from its value right after setting it, and a value captured when
    // the card was drawn would show the old number beside the thumb's new place.
    private func liveShape(_ id: MaskID) -> Mask.Shape? {
        let layers = library.layers
        guard layers.indices.contains(id.layer), layers[id.layer].masks.indices.contains(id.mask) else { return nil }
        return layers[id.layer].masks[id.mask].shape
    }

    private func liveLuminance(_ id: MaskID) -> LuminanceRangeMask? {
        if case let .luminance(range)? = liveShape(id) { range } else { nil }
    }

    private func liveColor(_ id: MaskID) -> ColorRangeMask? {
        if case let .color(range)? = liveShape(id) { range } else { nil }
    }

    private func changeLuminance(_ id: MaskID, _ change: (inout LuminanceRangeMask) -> Void) {
        library.changeMask(id) { mask in
            guard case var .luminance(range) = mask.shape else { return }
            change(&range)
            mask.shape = .luminance(range)
        }
    }

    private func changeColor(_ id: MaskID, _ change: (inout ColorRangeMask) -> Void) {
        library.changeMask(id) { mask in
            guard case var .color(range) = mask.shape else { return }
            change(&range)
            mask.shape = .color(range)
        }
    }

    /// The lightness the mask covers, from black at 0 to white at 100, as one range with a thumb
    /// for each end, and how far past it the mask fades. The eyedropper sets the range around a
    /// brightness picked from the photo, as Lightroom's does.
    @ViewBuilder
    private func luminanceControls(_ id: MaskID, _ range: LuminanceRangeMask, showsPicker: Bool = true) -> some View {
        if showsPicker { eyedropper(id, .luminance(range)) }
        RangeSlider(
            title: "Range",
            lower: Binding(get: { liveLuminance(id)?.lower ?? range.lower }, set: { value in changeLuminance(id) { $0.lower = value } }),
            upper: Binding(get: { liveLuminance(id)?.upper ?? range.upper }, set: { value in changeLuminance(id) { $0.upper = value } }),
            bounds: LuminanceRangeMask.range,
            // Black to white, as the range runs, so the dimmed ends show what it leaves out.
            track: [.black, .white],
            reset: { changeLuminance(id) { $0.lower = LuminanceRangeMask().lower; $0.upper = LuminanceRangeMask().upper } },
            isAdjusting: { library.isAdjusting = $0 })
            .help("The darkest and brightest parts of the photo the mask covers, from black at 0 to white at 100")
        AdjustmentSlider(
            title: "Smoothness",
            value: Binding(get: { liveLuminance(id)?.smoothness ?? range.smoothness }, set: { value in changeLuminance(id) { $0.smoothness = value } }),
            range: LuminanceRangeMask.smoothnessRange, fineStep: 1, step: 5, coarseStep: 20, fractionDigits: 0,
            reset: { changeLuminance(id) { $0.smoothness = LuminanceRangeMask.defaultSmoothness } },
            isAdjusting: { library.isAdjusting = $0 })
            .help("How gradually the mask fades out past the range")
    }

    /// The eyedropper for a range: it sets a luminance range around the brightness picked, and
    /// adds the color picked to a color range. Inverted while picking.
    private func eyedropper(_ id: MaskID, _ shape: Mask.Shape) -> some View {
        let isPicking = library.pickingFor == id
        let isFull: Bool
        let help: String
        if case let .color(range) = shape {
            // A selected color is picked again in its place, so a full range can still pick.
            isFull = range.samples.count >= ColorRangeMask.maxSamples && library.selectedSample?.mask != id
            help = "\(Self.pickVerb) a color in the photo to add it to the mask, up to \(ColorRangeMask.maxSamples)"
        } else {
            isFull = false
            help = "\(Self.pickVerb) the photo to cover the brightness there"
        }
        // The White Balance card's eyedropper, so the two look and work alike.
        return EyedropperButton(isOn: isPicking, title: shape.isColor ? "Pick Color" : "Pick Brightness", help: help) {
            library.togglePickingColor(for: id)
        }
        .disabled(renderer == nil || isFull && !isPicking)
    }

    /// The picked colors, the eyedropper that picks more, and how far from them the mask reaches.
    @ViewBuilder
    private func colorControls(_ id: MaskID, _ range: ColorRangeMask, showsPicker: Bool = true) -> some View {
        if showsPicker { eyedropper(id, .color(range)) }
        // The picked colors as Selective Color's swatches, the selected one ringed, without its track.
        if !range.samples.isEmpty {
            HStack(spacing: 0) {
                ForEach(Array(range.samples.enumerated()), id: \.offset) { index, sample in
                    let sampleID = SampleID(mask: id, index: index)
                    let isSelected = library.selectedSample == sampleID
                    Button {
                        library.selectSample(sampleID)
                    } label: {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color(.sRGBLinear, red: sample.red, green: sample.green, blue: sample.blue))
                            .frame(width: 14, height: 14)
                            .padding(4)
                            .overlay {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(.primary, lineWidth: 2)
                                }
                            }
                            .contentShape(.rect)
                            .minimumTouchTarget()
                    }
                    .buttonStyle(.plain)
                    .help(isSelected ? "The eyedropper picks this color again. Delete removes it."
                        : "Select this color, to pick it again or remove it")
                    .contextMenu {
                        Button("Remove Color") { library.removeSample(sampleID) }
                    }
                    .accessibilityLabel("Color \(index + 1)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityAction(named: "Remove") { library.removeSample(sampleID) }
                }
                Spacer(minLength: 0)
            }
        }
        AdjustmentSlider(
            title: "Refine",
            value: Binding(get: { liveColor(id)?.refine ?? range.refine }, set: { value in changeColor(id) { $0.refine = value } }),
            range: ColorRangeMask.refineRange, fineStep: 1, step: 5, coarseStep: 20, fractionDigits: 0,
            reset: { changeColor(id) { $0.refine = ColorRangeMask.defaultRefine } },
            isAdjusting: { library.isAdjusting = $0 })
            .help("How far from the picked colors the mask reaches")
    }

    // MARK: Adjustments card

    private func adjustmentsCard(_ adjustments: LocalAdjustments) -> some View {
        InspectorCard(title: "Adjustments", canReset: !adjustments.isNeutral,
                      reset: { library.changeAdjustments { $0 = LocalAdjustments() } }) {
            heading("Color")
            MaskAdjustmentSliders(library: library, adjustments: [\.temperature, \.tint])
            heading("Tone")
            MaskAdjustmentSliders(library: library, adjustments: [\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks])
            heading("Presence")
            MaskAdjustmentSliders(library: library, adjustments: [\.texture, \.clarity, \.dehaze, \.saturation])
        }
        #if os(macOS)
        // Its sliders reset with a double-click, as the photo's adjustments do (#535).
        .environment(\.showsCardControls, false)
        #endif
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .groupHeading()
    }
}

/// The masks panel's menu buttons, filling the width they are given. The system's button for a
/// menu keeps to the width of its title on the Mac, so New Mask and Add and Subtract Area draw
/// their own, in the panel's grays.
private struct WideButtonStyle: ButtonStyle {
    /// Inverted while on, such as an eyedropper picking, as a selected row is.
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .foregroundStyle(isOn ? Color.black : (isEnabled ? Color.primary : Color.secondary))
            .background(isOn ? Color.white.opacity(configuration.isPressed ? 0.8 : 1)
                        : Color.white.opacity(configuration.isPressed ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
    }
}

private extension Mask.Shape {
    var isColor: Bool {
        if case .color = self { true } else { false }
    }
}

/// The brush's Paint or Erase, Size, Feather and Flow, for the next stroke: strokes already painted
/// keep theirs, as in Lightroom. In the Mac's and iPad's Masks inspector and the iPhone's Masks
/// panel (#288).
public struct MaskBrushControls: View {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        let stroke = library.nextStroke
        Picker("Brush", selection: Binding(get: { library.isErasing }, set: { library.isErasing = $0 })) {
            Text("Paint").tag(false)
            Text("Erase").tag(true)
        }
        .segmentedPicker()
        .labelsHidden()
        .buttonSizing(.flexible)
        .frame(maxWidth: .infinity)
        .help("Paint adds to the mask; Erase takes away from it. Hold Option to switch while painting.")
        AdjustmentSlider(
            title: "Size",
            value: Binding(get: { stroke.radius * pixelsPerRadius }, set: { size in
                library.nextStroke.radius = min(max(size / pixelsPerRadius, BrushStroke.radiusRange.lowerBound),
                                                BrushStroke.radiusRange.upperBound)
            }),
            range: BrushStroke.radiusRange.lowerBound * pixelsPerRadius...BrushStroke.radiusRange.upperBound * pixelsPerRadius,
            fineStep: 1, step: 10, coarseStep: 100, fractionDigits: 0, unit: "pixels",
            // Even steps in ratio, so fine and broad brushes both get room on the track.
            position: { size in
                log(size / pixelsPerRadius / BrushStroke.radiusRange.lowerBound)
                    / log(BrushStroke.radiusRange.upperBound / BrushStroke.radiusRange.lowerBound)
            },
            valueAtPosition: { position in
                BrushStroke.radiusRange.lowerBound * pow(BrushStroke.radiusRange.upperBound / BrushStroke.radiusRange.lowerBound, position)
                    * pixelsPerRadius
            },
            reset: { library.nextStroke.radius = BrushStroke.defaultRadius })
            .help("The brush's width in pixels of the photo ([ and ] on the photo)")
        AdjustmentSlider(
            title: "Feather",
            value: Binding(get: { stroke.feather }, set: { library.nextStroke.feather = $0 }),
            range: BrushStroke.featherRange, fineStep: 1, step: 5, coarseStep: 20, fractionDigits: 0,
            reset: { library.nextStroke.feather = BrushStroke.defaultFeather })
        AdjustmentSlider(
            title: "Flow",
            value: Binding(get: { stroke.flow }, set: { library.nextStroke.flow = $0 }),
            range: BrushStroke.flowRange, fineStep: 1, step: 5, coarseStep: 20, fractionDigits: 0, unit: "%",
            reset: { library.nextStroke.flow = BrushStroke.defaultFlow })
            .help("How much one stroke adds. Painting over it again adds more.")
    }

    /// The photo's pixels across the brush per unit of its radius, so Size is its width in pixels
    /// of the whole photo. A photo whose size isn't known yet is taken as 6000 pixels long.
    var pixelsPerRadius: Double {
        let size = library.selectedEdit?.size ?? CGSize(width: 6000, height: 4000)
        return 2 * max(size.width, size.height, 1)
    }
}

/// A radial gradient's Feather, for the Mac's and iPad's Masks inspector and the iPhone's Masks
/// panel.
public struct RadialFeatherSlider: View {
    let library: Library
    let id: MaskID

    public init(library: Library, id: MaskID) {
        self.library = library
        self.id = id
    }

    public var body: some View {
        AdjustmentSlider(
            title: "Feather",
            // Read from the library as it is now, as the inspector's other sliders are.
            value: Binding(get: { radial?.feather ?? RadialMask.defaultFeather }, set: { value in change { $0.feather = value } }),
            range: RadialMask.featherRange, fineStep: 1, step: 5, coarseStep: 20, fractionDigits: 0,
            reset: { change { $0.feather = RadialMask.defaultFeather } },
            isAdjusting: { library.isAdjusting = $0 })
    }

    private var radial: RadialMask? {
        let layers = library.layers
        guard layers.indices.contains(id.layer), layers[id.layer].masks.indices.contains(id.mask),
              case let .radial(gradient) = layers[id.layer].masks[id.mask].shape else { return nil }
        return gradient
    }

    private func change(_ change: (inout RadialMask) -> Void) {
        library.changeMask(id) { mask in
            guard case var .radial(gradient) = mask.shape else { return }
            change(&gradient)
            mask.shape = .radial(gradient)
        }
    }
}

/// Sliders for the selected mask's adjustments, in the order given, for the Mac's and iPad's
/// Adjustments card and the iPhone's Masks panel, which group them differently.
public struct MaskAdjustmentSliders: View {
    let library: Library
    let adjustments: [WritableKeyPath<LocalAdjustments, Double>]

    public init(library: Library, adjustments: [WritableKeyPath<LocalAdjustments, Double>]) {
        self.library = library
        self.adjustments = adjustments
    }

    public var body: some View {
        ForEach(adjustments, id: \.self) { keyPath in
            slider(keyPath)
        }
    }

    @ViewBuilder private func slider(_ keyPath: WritableKeyPath<LocalAdjustments, Double>) -> some View {
        let value = Binding(get: { library.shownLayer?.adjustments[keyPath: keyPath] ?? 0 },
                            set: { value in library.changeAdjustments { $0[keyPath: keyPath] = value } })
        if keyPath == \.exposure {
            AdjustmentSlider(
                title: "Exposure", value: value,
                range: LocalAdjustments.exposureRange, fineStep: 0.01, step: 0.1, coarseStep: 1, fractionDigits: 2,
                showsSign: true, unit: "stops", track: AdjustmentSlider.exposureTrack,
                reset: { library.changeAdjustments { $0.exposure = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
        } else if let (title, track) = Self.slider[keyPath] {
            AdjustmentSlider(
                title: title, value: value,
                range: LocalAdjustments.range, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0,
                showsSign: true, track: track,
                reset: { library.changeAdjustments { $0[keyPath: keyPath] = 0 } },
                isAdjusting: { library.isAdjusting = $0 })
        }
    }

    private static let slider: [WritableKeyPath<LocalAdjustments, Double>: (String, [Color])] = [
        \.temperature: ("Temperature", AdjustmentSlider.temperatureTrack),
        \.tint: ("Tint", AdjustmentSlider.tintTrack),
        \.contrast: ("Contrast", AdjustmentSlider.contrastTrack),
        \.highlights: ("Highlights", AdjustmentSlider.highlightsTrack),
        \.shadows: ("Shadows", AdjustmentSlider.shadowsTrack),
        \.whites: ("Whites", AdjustmentSlider.whitesTrack),
        \.blacks: ("Blacks", AdjustmentSlider.blacksTrack),
        \.texture: ("Texture", AdjustmentSlider.textureTrack),
        \.clarity: ("Clarity", AdjustmentSlider.clarityTrack),
        \.dehaze: ("Dehaze", AdjustmentSlider.dehazeTrack),
        \.saturation: ("Saturation", AdjustmentSlider.saturationTrack),
    ]
}
