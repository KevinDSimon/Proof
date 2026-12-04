import ProofKit
import ProofUI
import SwiftUI

/// The heights of the iPhone editor's tool panel (#475): the tool's first controls, or about half
/// the screen. It never lowers to the tab bar alone, so a tool's controls are always in reach.
enum PhonePanelHeight: CaseIterable {
    case compact, medium
}

/// The iPhone editor's tools (#475), laid out as Find My's sheet is: Looks, Light, Color and Finish
/// in a tab bar, and the chosen tool's controls above it. It is part of the editor's layout rather
/// than a presented sheet, so it stays up, nothing can swipe it away, and the photo sits whole above
/// it. Dragging the grabber or the tool's title moves it between its heights, and dragging it below
/// the lower one hides it, leaving the photo the screen and Show Tools in the bottom toolbar.
struct PhoneToolPanel: View {
    let library: Library
    let renderer: RAWRenderer?
    @Binding var tool: PhoneTool
    @Binding var height: PhonePanelHeight
    /// The segment each tool shows, kept as the tabs change.
    @Binding var sections: [PhoneTool: PhoneToolSection]
    @Binding var range: ColorRange
    /// The height the editor gives the photo and the panel together.
    let availableHeight: CGFloat
    let openEyedropper: () -> Void
    /// Hides the panel and its tab bar.
    let hide: () -> Void

    /// The tab bar's height, with the home indicator's space below it, as the tabs' content reports
    /// it. Kept at its largest, since it can read less while the tab is changing.
    @State private var tabBarInset: CGFloat?
    /// How far the panel has been dragged, upward positive.
    @GestureState private var dragDistance: CGFloat = 0
    /// The tool's first controls: its title, a segmented control and a slider at the default text
    /// size, taller at larger sizes so the slider still shows.
    @ScaledMetric(relativeTo: .body) private var compactContent: CGFloat = 190

    var body: some View {
        VStack(spacing: 0) {
            grabber
            TabView(selection: selection) {
                ForEach(PhoneTool.allCases.filter(\.hasSheet)) { tool in
                    Tab(tool.title, systemImage: tool.systemImage, value: tool) {
                        PhoneToolContent(library: library, renderer: renderer, tool: tool,
                                         section: section(of: tool), range: $range,
                                         dragToResize: drag,
                                         openEyedropper: openEyedropper)
                            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: {
                                if $0 > 0 { tabBarInset = max(tabBarInset ?? 0, $0) }
                            }
                    }
                }
            }
            // iOS draws the selected tab in the accent color, the highlight, which marks only
            // switches and selection (decision 0041).
            .tint(.white)
        }
        .frame(height: shownHeight, alignment: .top)
        .background(Color.toolPanel)
        // Floats inset from the screen's edges, its corners following the screen's, as a sheet
        // below its full height does in iOS 27.
        .clipShape(ConcentricRectangle(corners: .concentric(minimum: 28), isUniform: true))
        .padding([.horizontal, .bottom], Self.inset)
        .ignoresSafeArea(edges: .bottom)
        .animation(.snappy(duration: 0.3), value: height)
        // The curve's graph has no room at the compact height.
        .onChange(of: section(of: tool).wrappedValue) { _, section in
            if section?.needsMediumHeight == true && height != .medium { height = .medium }
        }
    }

    private var selection: Binding<PhoneTool> {
        Binding(get: { tool }, set: { tool = $0 })
    }

    private func section(of tool: PhoneTool) -> Binding<PhoneToolSection?> {
        Binding(get: { sections[tool] ?? tool.sections.first }, set: { sections[tool] = $0 })
    }

    private var grabber: some View {
        Capsule()
            .fill(.secondary)
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .frame(height: Self.grabberHeight)
            .contentShape(.rect)
            .gesture(drag)
            .accessibilityElement()
            .accessibilityLabel("Tool Panel")
            .accessibilityValue(height == .compact ? "Small" : "Half")
            .accessibilityHint("Swipe up or down to resize")
            .accessibilityAdjustableAction { direction in
                let all = PhonePanelHeight.allCases
                let index = all.firstIndex(of: height) ?? 1
                switch direction {
                case .increment: height = all[min(index + 1, all.count - 1)]
                case .decrement: height = all[max(index - 1, 0)]
                @unknown default: break
                }
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($dragDistance) { value, distance, _ in distance = -value.translation.height }
            .onEnded { value in
                // The height nearest where a flick would carry the panel, or away well below the
                // lower one.
                let target = points(for: height) - value.predictedEndTranslation.height
                if target < points(for: .compact) - Self.hidingDistance {
                    hide()
                    return
                }
                height = PhonePanelHeight.allCases.min { abs(points(for: $0) - target) < abs(points(for: $1) - target) } ?? height
            }
    }

    private var shownHeight: CGFloat {
        let resting = points(for: height)
        // Follows the finger below the lower height, down to the tab bar, so hiding it is felt
        // coming.
        return min(max(resting + dragDistance, tabBarHeight), points(for: .medium))
    }

    private func points(for height: PhonePanelHeight) -> CGFloat {
        let tabBar = tabBarHeight
        // Never more than half the space, so the photo keeps the rest at the largest text sizes.
        let compact = tabBar + min(compactContent, availableHeight / 2 - tabBar)
        switch height {
        case .compact: return compact
        case .medium: return max(compact, availableHeight * 0.58)
        }
    }

    /// The grabber and the tab bar, close to the tab bar's own height until the tabs report it.
    private var tabBarHeight: CGFloat { Self.grabberHeight + (tabBarInset ?? 90) }

    private static let grabberHeight: CGFloat = 16
    /// How far below the lower height a drag or flick has to carry the panel to hide it.
    private static let hidingDistance: CGFloat = 80
    /// The space between the panel and the screen's edges.
    private static let inset: CGFloat = 8
}

/// One tool's controls in the panel: its title with Auto and Reset, then its segments and sliders,
/// or for Looks the film simulations. Light, Color and Finish have segments, named for the Mac's
/// cards or, for Light, the Basic card's Tone heading and the Curve card, above their controls, and
/// Reset then resets the segment shown.
private struct PhoneToolContent<Drag: Gesture>: View {
    let library: Library
    let renderer: RAWRenderer?
    let tool: PhoneTool
    @Binding var section: PhoneToolSection?
    /// The color range Selective Color shows.
    @Binding var range: ColorRange
    let dragToResize: Drag
    let openEyedropper: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if tool == .looks {
                            PhoneLookControls(library: library, renderer: renderer)
                        } else if let section {
                            VStack(alignment: .leading, spacing: GroupedStyle.groupSpacing) {
                                Picker("Section", selection: $section) {
                                    ForEach(tool.sections) { Text($0.title).tag(Optional($0)) }
                                }
                                .segmentedPicker()
                                .labelsHidden()
                                sectionContent(section)
                            }
                        } else {
                            PhoneToolSliders(library: library, tool: tool, renderer: renderer)
                        }
                    }
                    .padding(.horizontal, GroupedStyle.sheetMargin)
                    .padding(.top, 8)
                    .padding(.bottom, GroupedStyle.sheetMargin)
                    .disabled(library.selectedEdit == nil)
                }
                // The title row is a bar the controls scroll under, fading softly beneath it as
                // they do under a navigation bar (decision 0060).
                .safeAreaBar(edge: .top) { header }
                .softTopScrollEdge()
                // Scrolls on under the glass tab bar, its content inset above it.
                .ignoresSafeArea(.container, edges: .bottom)
                // A chosen stock in a lower group would start below the panel's height.
                .onAppear {
                    if tool == .looks, let stock = library.selectedEdit?.recipe.film?.stock {
                        proxy.scrollTo(Optional(stock), anchor: .center)
                    }
                }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.toolPanel)
        // iOS draws buttons and menus in the accent color, the highlight, which is for small marks
        // of state only (decision 0041).
        .tint(.white)
    }

    /// The tool's name with its buttons on the right, as Find My's sheet has them. Dragging it
    /// resizes the panel, as the grabber does.
    private var header: some View {
        HStack(spacing: 12) {
            Text(tool.title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if tool.hasAuto {
                // With a film, a menu of the metering patterns, as on the Mac (#458).
                AutoMenu(library: library, renderer: renderer) {
                    Label("Auto", systemImage: "wand.and.sparkles")
                }
                .accessibilityLabel("Auto Tone")
                .accessibilityHint(library.selectedEdit?.recipe.film != nil && library.isOn(.film)
                                   ? "Sets Exposure for the film"
                                   : "Sets Exposure, Contrast, Highlights, Shadows, Whites and Blacks from the photo")
            }
            Button("Reset", systemImage: "arrow.counterclockwise") { reset() }
                .disabled(!canReset)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .padding(.horizontal, GroupedStyle.sheetMargin)
        .padding(.bottom, 8)
        .contentShape(.rect)
        .gesture(dragToResize)
    }

    /// The segment's groups in the grouped style (#470): a small heading over its controls and
    /// sliders, and space rather than lines between groups, so what belongs together shows without
    /// indenting sliders. The parent stack sets the space between groups.
    @ViewBuilder private func sectionContent(_ section: PhoneToolSection) -> some View {
        let recipe = library.selectedEdit?.recipe ?? EditRecipe()
        let groups = section.groups(in: recipe, range: range, isRAW: library.selectedEdit?.isRAW ?? true)
        ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            VStack(alignment: .leading, spacing: GroupedStyle.headingSpacing) {
                if let title = group.title {
                    Text(title)
                        .groupHeading()
                }
                // Switches and menus keep the sliders' spacing, so a group of rows reads as evenly
                // as a group of sliders.
                VStack(alignment: .leading, spacing: GroupedStyle.rowSpacing) {
                    ForEach(group.controls, id: \.self) { control($0) }
                    if !group.sliders.isEmpty {
                        PhoneToolSliders(library: library, adjustments: group.sliders, renderer: renderer)
                    }
                }
            }
        }
    }

    @ViewBuilder private func control(_ control: PhoneSheetControl) -> some View {
        switch control {
        case .blackAndWhite: PhoneBlackAndWhiteRow(library: library, renderer: renderer)
        case .profile: PhoneProfileRow(library: library)
        // The presets and eyedropper above Temperature and Tint (#298).
        case .whiteBalance: PhoneWhiteBalanceRow(library: library, renderer: renderer, openEyedropper: openEyedropper)
        case .colorRanges: PhoneColorRangePicker(library: library, selected: $range)
        case .lensSwitches: PhoneLensSwitches(library: library, renderer: renderer)
        case .diffusion: PhoneDiffusionRow(library: library)
        // The iPad's curve editor, as wide as the panel and short enough to show whole at the
        // medium height (#380). Moving it switches the Curve card on, as a slider switches its card on.
        case .curve: CurveEditor(library: library, isPhoneSheet: true)
        }
    }

    private var canReset: Bool {
        guard let recipe = library.selectedEdit?.recipe else { return false }
        return section?.isChanged(in: recipe) ?? tool.isChanged(in: recipe)
    }

    private func reset() {
        library.changeEdit(label: "Reset \(section?.title ?? tool.title)") { recipe in
            if let section {
                section.reset(in: &recipe)
            } else {
                tool.reset(in: &recipe)
            }
        }
    }
}

extension Color {
    /// The tool panel's and histogram's gray: the system's tertiary background, which in the app's
    /// dark interface is about 18% gray, a step lighter than the 13% canvas and close to the
    /// inspector cards' gray on the Mac and iPad.
    static let toolPanel = Color(uiColor: .tertiarySystemBackground)
}
