import ProofKit
import ProofUI
import SwiftUI

/// The iPhone editor's tools (#475, #509): the controls of the tool chosen in the bottom toolbar's
/// glass group, in a panel above it. It is part of the editor's layout rather than a presented
/// sheet, so nothing modal sits over the photo, which stays whole above it. It has two heights,
/// half the space and three quarters, and can be put away: tapping the chosen
/// tool again hides it, as does dragging it down from half, or a second tap on the grabber.
struct PhoneToolPanel: View {
    let library: Library
    let renderer: RAWRenderer?
    let tool: PhoneTool
    @Binding var range: ColorRange
    /// The height the editor gives the photo and the panel together.
    let availableHeight: CGFloat
    let openEyedropper: () -> Void
    /// Hides the panel.
    let hide: () -> Void

    var body: some View {
        PhoneToolContent(library: library, renderer: renderer, tool: tool,
                         range: $range,
                         openEyedropper: openEyedropper)
            // Each tool scrolls on its own, from its top.
            .id(tool)
            .modifier(PhonePanelHeight(availableHeight: availableHeight, label: "Tools", hide: hide))
    }

    static let grabberHeight = PhonePanelHeight.grabberHeight
}

/// The bottom panel's heights and grabber, shared by the tools and Masks: half the space or three
/// quarters, floating inset from the screen's sides, above the bottom toolbar. A tap on the grabber steps from half to three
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
            // Over the controls rather than above them, so they scroll up and out of sight under it.
            .overlay(alignment: .top) { grabber }
            .frame(height: shownHeight, alignment: .top)
            .background(Color.toolPanel)
            // Floats inset from the screen's edges, as a sheet below its full height does in iOS 27.
            .clipShape(ConcentricRectangle(corners: .concentric(minimum: 28), isUniform: true))
            .padding([.horizontal, .bottom], Self.inset)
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
            // Opaque, so controls scrolling up don't show through the handle.
            .background(Color.toolPanel)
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

/// One tool's controls in the panel, in one list under the grabber (#509): Light's tone sliders then
/// the curve, Color's basics then Selective Color, Finish's detail then effects, or for Looks the film
/// simulations. There is no title, Hide or Reset: the toolbar's chosen tool names the panel and hides
/// it, a double-tap resets a slider, and More has Undo and Reset for the photo.
private struct PhoneToolContent: View {
    let library: Library
    let renderer: RAWRenderer?
    let tool: PhoneTool
    /// The color range Selective Color shows.
    @Binding var range: ColorRange
    let openEyedropper: () -> Void
    /// Whether Looks shows the chosen film's page (#576).
    @State private var showsFilmPage = false

    var body: some View {
        ZStack {
            // Looks pushes the chosen film's page over the films, in the panel, so nothing modal
            // goes over the photo (#576). Not a NavigationStack: the editor is already on the app's
            // stack, and SwiftUI stops the app when a second stack is nested inside it.
            if tool == .looks && showsFilmPage {
                PhoneFilmPage(library: library, back: { withAnimation(.snappy) { showsFilmPage = false } })
                    .transition(.move(edge: .trailing))
            } else {
                scroll
                    .transition(.move(edge: .leading))
            }
        }
        .clipped()
        .background(Color.toolPanel)
        // iOS draws buttons and menus in the accent color, the highlight, which is for small marks
        // of state only (decision 0041).
        .tint(.white)
    }

    private var scroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if tool == .looks {
                        PhoneLookControls(library: library, renderer: renderer,
                                          openFilm: { withAnimation(.snappy) { showsFilmPage = true } })
                    } else {
                        VStack(alignment: .leading, spacing: GroupedStyle.sheetGroupSpacing) {
                            ForEach(tool.sections) { sectionContent($0) }
                        }
                    }
                }
                .padding(.horizontal, GroupedStyle.sheetMargin)
                // Space between the grabber and the first control.
                .padding(.top, 8)
                .padding(.bottom, GroupedStyle.sheetMargin)
                .disabled(library.selectedEdit == nil)
            }
            // Keeps the grabber's height clear at the top of the scroll view; the controls fade
            // under it.
            .safeAreaBar(edge: .top) { Color.clear.frame(height: PhoneToolPanel.grabberHeight) }
            .softTopScrollEdge()
            // A chosen stock in a lower group would start below the panel's height. The edit may
            // still be loading as the panel appears; choosing a stock afterwards doesn't scroll.
            .task(id: library.selectedEdit != nil) {
                guard tool == .looks, let stock = library.selectedEdit?.recipe.film?.stock else { return }
                // The grids need a pass of layout before they can be scrolled.
                try? await Task.sleep(for: .milliseconds(50))
                // The stock's own identity in its `ForEach`.
                proxy.scrollTo(stock, anchor: .center)
            }
        }
    }

    /// A part's groups in the grouped style (#470): a small heading over its controls and
    /// sliders, and space rather than lines between groups, so what belongs together shows without
    /// indenting sliders. The parent stack sets the space between groups.
    @ViewBuilder private func sectionContent(_ section: PhoneToolSection) -> some View {
        let recipe = library.selectedEdit?.recipe ?? EditRecipe()
        let groups = section.groups(in: recipe, range: range, isRAW: library.selectedEdit?.isRAW ?? true)
        ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            VStack(alignment: .leading, spacing: GroupedStyle.sheetHeadingSpacing) {
                if let title = group.title {
                    Text(title)
                        .groupHeading()
                }
                // Switches and menus keep the sliders' spacing, so a group of rows reads as evenly
                // as a group of sliders.
                VStack(alignment: .leading, spacing: GroupedStyle.sheetRowSpacing) {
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
        // The iPad's curve editor, as wide as the panel (#380). Moving it switches the Curve card on, as a slider switches its card on.
        case .curve: CurveEditor(library: library, isPhoneSheet: true)
        }
    }
}

extension Color {
    /// The tool panel's and histogram's gray: the system's tertiary background, which in the app's
    /// dark interface is about 18% gray, a step lighter than the 13% canvas and close to the
    /// inspector cards' gray on the Mac and iPad.
    static let toolPanel = Color(uiColor: .tertiarySystemBackground)
}
