import ProofKit
import ProofUI
import SwiftUI

/// Masks' controls on iPhone (#288): the editor's own tool panel, with Light, Color and Finish in
/// its tab bar, changing the selected mask rather than the whole photo, so a mask is edited as the
/// photo is. Each tab shows only the sliders a mask has. A brush mask adds a Brush tab where Looks
/// would be, and a radial gradient a Radial tab with its Feather. Masks are chosen by their pins
/// on the photo or from the title menu (`PhoneMaskMenu`), and moved, shaped, painted and removed
/// on the photo itself (`MaskOverlay`). With no masks it offers New Mask. Adding and subtracting
/// areas and range masks are left to the Mac and iPad; masks made with them there still render
/// and their adjustments change here.
struct PhoneMaskPanel: View {
    let library: Library
    let renderer: RAWRenderer?
    /// The height the editor gives the photo and the panel together.
    let availableHeight: CGFloat
    /// Hides the panel, leaving the photo to paint on.
    let hide: () -> Void

    @State private var tab = MaskTab.light

    var body: some View {
        Group {
            if library.selectedMaskID != nil {
                tabView
            } else {
                empty
            }
        }
        // iOS draws the selected tab and buttons in the accent color, the highlight, which marks
        // only switches and selection (decision 0041).
        .tint(.white)
        // Sized, dragged and hidden as the tool panel is (decision 0082).
        .modifier(PhonePanelHeight(availableHeight: availableHeight, label: "Mask Controls", hide: hide))
        // A new brush mask opens on its brush, ready to paint; a mask without that tab on Light.
        .onChange(of: library.selectedLayer, initial: true) {
            if MaskPress.paints(library) && library.shownLayer.map({ $0.isUnpainted }) == true {
                tab = .shape
            } else if !Self.tabs(for: library.shownMask?.shape).contains(tab) {
                tab = .light
            }
        }
    }

    private var tabView: some View {
        let shape = library.shownMask?.shape
        return TabView(selection: $tab) {
            ForEach(Self.tabs(for: shape), id: \.self) { tab in
                Tab(tab.title(for: shape), systemImage: tab.systemImage(for: shape), value: tab) {
                    MaskTabContent(library: library, tab: tab, shape: shape)
                }
            }
        }
        // Shrinks out of the way as the sliders scroll down, as the tool panel's does.
        .tabBarMinimizeBehavior(.onScrollDown)
    }

    private static func tabs(for shape: Mask.Shape?) -> [MaskTab] {
        switch shape {
        case .brush?, .radial?: [.shape, .light, .color, .finish]
        default: [.light, .color, .finish]
        }
    }

    /// While there are none, or Vision is still finding the subject.
    private var empty: some View {
        VStack(spacing: 16) {
            Text("A mask applies adjustments to part of the photo.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Menu {
                PhoneMaskKinds(library: library, renderer: renderer)
            } label: {
                Label(library.isFindingSubject ? "Finding Subject…" : "New Mask", systemImage: "plus")
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .disabled(library.isFindingSubject)
        }
        .padding(GroupedStyle.sheetMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension Layer {
    /// A brush mask nothing has been painted on yet, which opens on its brush.
    var isUnpainted: Bool {
        if case let .brush(brush) = masks.first?.shape { brush.strokes.isEmpty } else { false }
    }
}

/// One tab's controls under a bar with its name and Reset, as the tool panel's tools have.
private struct MaskTabContent: View {
    let library: Library
    let tab: MaskTab
    let shape: Mask.Shape?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GroupedStyle.rowSpacing) {
                switch tab {
                case .shape:
                    if case .brush? = shape {
                        MaskBrushControls(library: library)
                    } else if let id = library.selectedMaskID {
                        RadialFeatherSlider(library: library, id: id)
                    }
                default:
                    MaskAdjustmentSliders(library: library, adjustments: tab.adjustments)
                }
            }
            .padding(.horizontal, GroupedStyle.sheetMargin)
            .padding(.top, 16)
            .padding(.bottom, GroupedStyle.sheetMargin)
        }
        // A bar laid out as the tool panel's is, with the sliders fading under it.
        .safeAreaBar(edge: .top) { header }
        .softTopScrollEdge()
        .background(Color.toolPanel)
    }

    private var header: some View {
        ZStack {
            Text(tab.title(for: shape))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Spacer()
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    library.changeAdjustments { adjustments in
                        for keyPath in tab.adjustments { adjustments[keyPath: keyPath] = 0 }
                    }
                }
                .disabled(!canReset)
                // The brush's and feather's settings have their own resets, on each slider.
                .opacity(tab.adjustments.isEmpty ? 0 : 1)
                .accessibilityHidden(tab.adjustments.isEmpty)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
        }
        .padding(.horizontal, GroupedStyle.sheetMargin)
        // Below the grabber, which sits over the bar.
        .padding(.top, PhonePanelHeight.grabberHeight)
        .padding(.bottom, 4)
    }

    private var canReset: Bool {
        guard let adjustments = library.shownLayer?.adjustments else { return false }
        return tab.adjustments.contains { adjustments[keyPath: $0] != 0 }
    }
}

/// The Masks panel's tabs: the selected mask's own settings, for a brush or radial mask, then its
/// adjustments under the names of the editor's tools that hold the same sliders for the photo.
private enum MaskTab: Hashable {
    case shape, light, color, finish

    var adjustments: [WritableKeyPath<LocalAdjustments, Double>] {
        switch self {
        case .shape: []
        case .light: [\.exposure, \.contrast, \.highlights, \.shadows, \.whites, \.blacks]
        case .color: [\.temperature, \.tint, \.saturation]
        case .finish: [\.texture, \.clarity, \.dehaze]
        }
    }

    func title(for shape: Mask.Shape?) -> String {
        switch self {
        case .shape: if case .brush? = shape { "Brush" } else { "Radial" }
        case .light: PhoneTool.light.title
        case .color: PhoneTool.color.title
        case .finish: PhoneTool.finish.title
        }
    }

    func systemImage(for shape: Mask.Shape?) -> String {
        switch self {
        case .shape: if case .brush? = shape { MasksInspector.symbol(of: .brush) } else { MasksInspector.symbol(of: .radial) }
        case .light: PhoneTool.light.systemImage
        case .color: PhoneTool.color.systemImage
        case .finish: PhoneTool.finish.systemImage
        }
    }
}

/// The kinds of mask the phone adds, each adding its mask and selecting it: in More, which opens
/// Masks first, the title menu's New Mask and the empty panel.
struct PhoneMaskKinds: View {
    let library: Library
    let renderer: RAWRenderer?
    /// Opens the Masks tool before adding, from More.
    var opensMasks = false

    private static let kinds: [Mask.Kind] = [.subject, .brush, .linear, .radial]

    var body: some View {
        ForEach(Self.kinds, id: \.self) { kind in
            Button(Self.title(of: kind), systemImage: MasksInspector.symbol(of: kind)) {
                if opensMasks && !library.isMasking { library.toggleMasks() }
                let library = library, renderer = renderer
                Task { await library.addMask(kind, with: renderer) }
            }
            .disabled(kind == .subject && (library.isFindingSubject || renderer == nil))
        }
    }

    /// Linear and Radial without "Gradient", as the design names them.
    private static func title(of kind: Mask.Kind) -> String {
        switch kind {
        case .linear: "Linear"
        case .radial: "Radial"
        default: kind.title
        }
    }
}

/// The title menu while Masks is open: the photo's masks, the selected one checked, New Mask, and
/// the selected mask's Invert, Hide, Duplicate, Rename and Delete. A mask's pin on the photo
/// selects it too.
struct PhoneMaskMenu: View {
    let library: Library
    let renderer: RAWRenderer?
    let rename: (Int) -> Void

    var body: some View {
        let layers = library.layers
        if !layers.isEmpty {
            Picker("Mask", selection: Binding(get: { library.selectedLayer }, set: { library.selectLayer($0) })) {
                ForEach(Array(layers.enumerated()), id: \.offset) { index, layer in
                    Label(layer.name, systemImage: MasksInspector.symbol(of: layer.masks[0].kind, combined: layer.parts.count > 1))
                        .tag(Optional(index))
                }
            }
            .pickerStyle(.inline)
        }
        // With none yet, the kinds themselves, a tap sooner.
        if layers.isEmpty {
            PhoneMaskKinds(library: library, renderer: renderer)
        } else {
            Menu("New Mask", systemImage: "plus") {
                PhoneMaskKinds(library: library, renderer: renderer)
            }
        }
        if let index = library.selectedLayer, let layer = library.shownLayer {
            Section {
                // A mask of several areas, made on the Mac or iPad, inverts area by area there.
                if layer.parts.count == 1 {
                    Button(layer.masks[0].isInverted ? "Don't Invert" : "Invert", systemImage: "circle.righthalf.filled") {
                        library.changeMask(MaskID(layer: index, mask: 0)) { $0.isInverted.toggle() }
                    }
                }
                // Tints the mask's area red on the photo. A new mask turns it on and moving a
                // slider turns it off, as on the Mac.
                Toggle("Show Overlay", systemImage: "circle.dashed.rectangle", isOn: Binding(
                    get: { library.showsMaskOverlay }, set: { library.showsMaskOverlay = $0 }))
                Button(layer.isEnabled ? "Hide" : "Show", systemImage: layer.isEnabled ? "eye.slash" : "eye") {
                    library.changeLayer(at: index) { $0.isEnabled.toggle() }
                }
                Button("Duplicate", systemImage: "plus.square.on.square") { library.duplicateLayer(at: index) }
                Button("Rename", systemImage: "pencil") { rename(index) }
                Button("Delete", systemImage: "trash", role: .destructive) { library.removeLayer(at: index) }
            }
        }
    }
}
