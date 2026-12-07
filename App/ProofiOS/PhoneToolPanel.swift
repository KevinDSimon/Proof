import ProofKit
import ProofUI
import SwiftUI

/// The iPhone editor's tools (#475), laid out as Find My's sheet is: Looks, Light, Color and Finish
/// in a tab bar, and the chosen tool's controls above it. On Looks, with a film, the tab bar's
/// accessory holds the film's Character. It is part of the editor's layout rather
/// than a presented sheet, so nothing modal sits over the photo, which stays whole above it. It has
/// two heights, half the space and three quarters, and can be put away: a tap on the grabber steps
/// from half to three quarters to hidden, and dragging moves between the heights or, from half,
/// hides it, leaving the photo the screen and Show Tools in the bottom toolbar.
struct PhoneToolPanel: View {
    let library: Library
    let renderer: RAWRenderer?
    @Binding var tool: PhoneTool
    /// The segment each tool shows, kept as the tabs change.
    @Binding var sections: [PhoneTool: PhoneToolSection]
    @Binding var range: ColorRange
    /// The height the editor gives the photo and the panel together.
    let availableHeight: CGFloat
    let openEyedropper: () -> Void
    /// Hides the panel and its tab bar.
    let hide: () -> Void

    var body: some View {
        TabView(selection: $tool) {
            ForEach(PhoneTool.allCases.filter(\.hasSheet)) { tool in
                Tab(tool.title, systemImage: tool.systemImage, value: tool) {
                    PhoneToolContent(library: library, renderer: renderer, tool: tool,
                                     section: section(of: tool), range: $range,
                                     openEyedropper: openEyedropper)
                }
            }
        }
        // Film Character stays in reach above the tabs while the stocks scroll (#488): only on
        // Looks, and only with a film whose texture it scales.
        .tabViewBottomAccessory(isEnabled: tool == .looks && library.selectedEdit?.recipe.offersFilmCharacter == true) {
            PhoneFilmCharacterAccessory(library: library)
        }
        // iOS draws the selected tab in the accent color, the highlight, which marks only
        // switches and selection (decision 0041).
        .tint(.white)
        // Shrinks out of the way as the controls scroll down and back as they scroll up, as in
        // Music, so more of them show.
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(PhonePanelHeight(availableHeight: availableHeight, label: "Tools", hide: hide))
    }

    private func section(of tool: PhoneTool) -> Binding<PhoneToolSection?> {
        Binding(get: { sections[tool] ?? tool.sections.first }, set: { sections[tool] = $0 })
    }

    static let grabberHeight = PhonePanelHeight.grabberHeight
}

/// The bottom panel's heights and grabber, shared by the tools and Masks: half the space or three
/// quarters, floating inset from the screen's edges. A tap on the grabber steps from half to three
/// quarters to hidden, and dragging moves between the heights or, from half, hides it.
struct PhonePanelHeight: ViewModifier {
    /// The height the editor gives the photo and the panel together.
    let availableHeight: CGFloat
    /// The grabber's name for VoiceOver.
    let label: String
    let hide: () -> Void

    /// Three quarters of the space rather than half. Shown again, the panel starts at half.
    @State private var isTall = false
    /// How far the panel has been dragged, upward positive.
    @GestureState private var dragDistance: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Over the controls rather than above them, so they scroll up to the panel's top edge
            // under the soft fade, as under a sheet's grabber.
            .overlay(alignment: .top) { grabber }
            .frame(height: shownHeight, alignment: .top)
            .background(Color.toolPanel)
            // Floats inset from the screen's edges, its corners following the screen's, as a sheet
            // below its full height does in iOS 27.
            .clipShape(ConcentricRectangle(corners: .concentric(minimum: 28), isUniform: true))
            .padding([.horizontal, .bottom], Self.inset)
            .ignoresSafeArea(edges: .bottom)
            .animation(.snappy(duration: 0.3), value: isTall)
    }

    /// A tap steps through the heights and then hides the panel; a drag moves it. A taller strip
    /// than the capsule, so it is easy to hit.
    private var grabber: some View {
        Capsule()
            .fill(.secondary)
            .frame(width: 36, height: 5)
            .frame(maxWidth: .infinity)
            .frame(height: Self.grabberHeight)
            .contentShape(.rect)
            .onTapGesture { if isTall { hide() } else { isTall = true } }
            .gesture(drag)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(isTall ? "Three quarters" : "Half")
            .accessibilityAddTraits(.isButton)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: isTall = true
                case .decrement: if isTall { isTall = false } else { hide() }
                @unknown default: break
                }
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($dragDistance) { value, distance, _ in distance = -value.translation.height }
            .onEnded { value in
                // The height nearest where a flick would carry the panel, or away once carried
                // well below half.
                let target = height(isTall: isTall) - value.predictedEndTranslation.height
                if target < height(isTall: false) - Self.hidingDistance {
                    hide()
                } else {
                    isTall = abs(target - height(isTall: true)) < abs(target - height(isTall: false))
                }
            }
    }

    /// Follows the finger between the heights, and below half so hiding it is felt coming.
    private var shownHeight: CGFloat {
        min(max(height(isTall: isTall) + dragDistance, Self.grabberHeight), height(isTall: true))
    }

    private func height(isTall: Bool) -> CGFloat {
        availableHeight * (isTall ? 0.75 : 0.5)
    }

    static let grabberHeight: CGFloat = 22
    /// How far below half a drag or flick has to carry the panel to hide it.
    private static let hidingDistance: CGFloat = 100
    /// The space between the panel and the screen's edges.
    private static let inset: CGFloat = 8
}

/// One tool's controls in the panel under a bar with its name, Reset and Auto, then its
/// segments and sliders, or for Looks the film simulations. Light, Color and Finish have segments,
/// named for the Mac's cards or, for Light, the Basic card's Tone heading and the Curve card, above
/// their controls, and Reset then resets the segment shown.
private struct PhoneToolContent: View {
    let library: Library
    let renderer: RAWRenderer?
    let tool: PhoneTool
    @Binding var section: PhoneToolSection?
    /// The color range Selective Color shows.
    @Binding var range: ColorRange
    let openEyedropper: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if tool == .looks {
                        PhoneLookControls(library: library, renderer: renderer)
                    } else if let section {
                        VStack(alignment: .leading, spacing: 0) {
                            Picker("Section", selection: $section) {
                                ForEach(tool.sections) { Text($0.title).tag(Optional($0)) }
                            }
                            .segmentedPicker()
                            .labelsHidden()
                            VStack(alignment: .leading, spacing: GroupedStyle.groupSpacing) {
                                sectionContent(section)
                            }
                            .padding(.top, spaceBelowSegments(section))
                        }
                    } else {
                        PhoneToolSliders(library: library, tool: tool, renderer: renderer)
                    }
                }
                .padding(.horizontal, GroupedStyle.sheetMargin)
                // Space between the bar and the first control.
                .padding(.top, 16)
                .padding(.bottom, GroupedStyle.sheetMargin)
                .disabled(library.selectedEdit == nil)
            }
            // A bar laid out as an inline navigation bar. A NavigationStack can't give it: one
            // inside the editor's own stack stops the app when the editor opens. The bar keeps its
            // height clear at the top of the scroll view, and the controls fade under it.
            .safeAreaBar(edge: .top) { header }
            .softTopScrollEdge()
            // A chosen stock in a lower group would start below the panel's height.
            .onAppear {
                if tool == .looks, let stock = library.selectedEdit?.recipe.film?.stock {
                    proxy.scrollTo(Optional(stock), anchor: .center)
                }
            }
        }
        .background(Color.toolPanel)
        // iOS draws buttons and menus in the accent color, the highlight, which is for small marks
        // of state only (decision 0041).
        .tint(.white)
    }

    /// The tool's name in the middle, and Auto and Reset on the right, as an inline navigation bar
    /// has its buttons.
    private var header: some View {
        ZStack {
            Text(tool.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack {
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
                if tool == .finish {
                    // Here rather than in the editor's top bar, which keeps Share and More (#288).
                    Button("Crop", systemImage: PhoneTool.crop.systemImage) { library.startCropping() }
                        .disabled(library.selectedEdit == nil)
                }
                // Icons rather than words in the bar, as the tool sheets had them (#383).
                Button("Reset", systemImage: "arrow.counterclockwise") { reset() }
                    .disabled(!canReset)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
        }
        .padding(.horizontal, GroupedStyle.sheetMargin)
        // Below the grabber, which sits over the bar.
        .padding(.top, PhoneToolPanel.grabberHeight)
        .padding(.bottom, 4)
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

    /// The Curve's channel picker sits close under the segments, so the two rows of segments read
    /// as one header for the graph; anything else keeps the space between groups.
    private func spaceBelowSegments(_ section: PhoneToolSection) -> CGFloat {
        let recipe = library.selectedEdit?.recipe ?? EditRecipe()
        let first = section.groups(in: recipe, range: range, isRAW: library.selectedEdit?.isRAW ?? true).first
        return first?.title == nil && first?.controls.first == .curve ? 12 : GroupedStyle.groupSpacing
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
        // The iPad's curve editor, as wide as the panel (#380). Moving it switches the Curve card on, as a slider switches its card on.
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
