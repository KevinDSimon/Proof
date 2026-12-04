import ProofKit
import ProofUI
import SwiftUI
import UniformTypeIdentifiers

/// Edit on iPhone (decisions 0054 and 0067): the photo with Looks, Fine-tune and Crop in the bottom
/// toolbar. It opens on the Looks sheet, where most photos are done. Fine-tune is a menu of Light,
/// Color and Finish (#454). Each sheet has a compact and a medium height, and the photo resizes to
/// stay whole above it. Crop turns the canvas into a crop mode (`PhoneCropToolbar`).
/// Undo, History, Copy and Paste, Compare, the histogram and Reset are in the More menu. It is
/// pushed from the Edit button of the photo selected in the grid (#292), and Back returns there.
/// Turned to landscape, it shows only the photo, and turning back brings the tool and its sheet
/// back as they were (#321). iPad keeps `PhotoView`.
struct PhoneEditor: View {
    @Bindable var library: Library
    let renderer: RAWRenderer?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The tool whose sheet is open.
    @State private var tool: PhoneTool?
    @State private var sheetHeight = PresentationDetent.toolCompact
    /// The open tool's segment and Selective Color range, kept here so they come back after
    /// landscape, which closes the sheet.
    @State private var section: PhoneToolSection?
    @State private var range = ColorRange.red
    /// The phone turned to landscape while a sheet was up, which holds it in portrait, so the
    /// sheet lowers before the editor turns.
    @State private var isTurning = false
    /// The tool whose sheet landscape closed, to open again in portrait.
    @State private var landscapeTool: PhoneTool?
    /// The top of the sheet, in global coordinates, while one is up.
    @State private var sheetTop: CGFloat?
    /// The bottom of the space the photo is laid out in, in global coordinates.
    @State private var photoAreaBottom: CGFloat = 0
    @State private var isHistogramShown = false
    /// While cropping, whether the Transform sliders show in place of Straighten.
    @State private var isPerspective = false

    var body: some View {
        VStack(spacing: 0) {
            EditPhoto(library: library, renderer: renderer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(library.canvasColor.color)
                // A small floating panel, shown only while it is turned on in More, so it may sit
                // over the corner of the canvas as a temporary tool does.
                .overlay(alignment: .topLeading) {
                    if isHistogramShown && !library.isCropping && !isFullScreen {
                        HistogramView(histogram: library.selectedHistogram, height: 48)
                            .equatable()
                            .frame(width: 120)
                            .padding(10)
                            .background(Color.toolPanel, in: .rect(cornerRadius: 14))
                            // 12 points inside the photo's 16-point margin, so it stays clear of the
                            // photo's edge while zoomed.
                            .padding(28)
                            .transition(.opacity)
                    }
                }
            // No filmstrip (#286), so the photo has the room.
            if library.isCropping {
                if isPerspective {
                    PhonePerspectiveSliders(library: library)
                } else {
                    PhoneStraightenSlider(library: library)
                }
            }
        }
        // The photo fits above the sheet, so it never covers it.
        .padding(.bottom, sheetInset)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { photoAreaBottom = $0 }
        .animation(.snappy(duration: 0.25), value: isHistogramShown)
        .background(Color.interfaceBackground.ignoresSafeArea())
        .navigationTitle(library.isCropping ? "Crop" : library.isSamplingWhiteBalance ? "White Balance" : library.windowTitle)
        .navigationSubtitle(library.browse.isShowingOriginal && !isInCanvasMode ? "Original" : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isInTool || isInCanvasMode)
        .toolbar(isFullScreen ? .hidden : .automatic, for: .navigationBar, .bottomBar)
        .statusBarHidden(isFullScreen)
        .persistentSystemOverlays(isFullScreen ? .hidden : .automatic)
        .sheet(isPresented: isSheetUp) {
            sheet
                // Opaque rather than glass. The tool sheets are a step lighter than the canvas; the
                // touch tools' panels keep the iPad inspector's colors, cards on the canvas gray.
                .presentationBackground(isInTool ? Color.interfaceBackground : Color.toolPanel)
                .presentationDetents(sheetHeights, selection: $sheetHeight)
                .presentationBackgroundInteraction(.enabled)
                .presentationContentInteraction(.scrolls)
                // The touch tools' controls are only here, so their sheet stays up until Done.
                .interactiveDismissDisabled(isInTool)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { sheetTop = $0 }
                .onDisappear { sheetTop = nil }
                // Presented from the sheet, which is the top presentation while it is up.
                .errorAlert(library, presentedWhere: { library.isEditing && sheetTop != nil })
                .sheet(isPresented: history(whileSheetIsUp: true)) { historySheet }
                .sheet(isPresented: export(whileSheetIsUp: true)) { ExportSheet(library: library) }
        }
        .errorAlert(library, presentedWhere: { library.isEditing && sheetTop == nil })
        .sheet(isPresented: history(whileSheetIsUp: false)) { historySheet }
        .sheet(isPresented: export(whileSheetIsUp: false)) { ExportSheet(library: library) }
        // Crop, the eyedropper, the touch tools and the sheets from More need their controls,
        // so they keep the phone in portrait.
        .onChange(of: allowsLandscape, initial: true) { AppDelegate.allowLandscape(allowsLandscape) }
        .onDisappear { AppDelegate.allowLandscape(false) }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            let orientation = UIDevice.current.orientation
            if orientation.isLandscape && allowsLandscape && !isFullScreen && sheetTop != nil {
                landscapeTool = tool
                isTurning = true
            } else if orientation.isPortrait && isTurning {
                isTurning = false
                reopenTool()
            }
        }
        .onChange(of: sheetTop == nil) {
            if isTurning && sheetTop == nil { AppDelegate.turnToLandscape(UIDevice.current.orientation) }
        }
        .onChange(of: isFullScreen) {
            if isFullScreen {
                if !isTurning { landscapeTool = tool }
                isTurning = false
            } else {
                reopenTool()
            }
        }
        // The curve's graph has no room at the compact height.
        .onChange(of: section) {
            if section?.needsMediumHeight == true && sheetHeight == .toolCompact { sheetHeight = .medium }
        }
        .onChange(of: library.isCropping) {
            if library.isCropping { tool = nil }
            // Crop opens on Straighten each time.
            isPerspective = false
        }
        .toolbar { toolbar }
        // Editing starts on the look, or on Light for a photo edited without a film
        // without a LUT (decision 0067). Chosen once the photo's edit is read, as the Mac inspector's segment is.
        .onChange(of: openedEdit, initial: true) {
            guard tool == nil, isEditable, !library.isCropping, let edit = library.selectedEdit else { return }
            open(PhoneTool.opening(for: edit.recipe, unedited: edit.cameraEdit))
        }
    }

    /// The photo in Edit, once its edit has been read.
    private var openedEdit: PhotoReference? {
        library.selectedEdit == nil ? nil : photo
    }

    // MARK: Sheets

    @ViewBuilder private var sheet: some View {
        if isInTool {
            // Spot removal and masks keep the controls they had in the iPhone inspector sheet (#228).
            if library.isRemovingSpots {
                SpotRemovalInspector(library: library)
            } else {
                MasksInspector(library: library, renderer: renderer)
            }
        } else if let tool {
            ToolSheet(library: library, renderer: renderer, tool: tool, section: $section, range: $range,
                      close: { self.tool = nil }) {
                // The sheet lowers while the eyedropper is on the photo, and comes back after.
                self.tool = nil
                library.startSamplingWhiteBalance()
            }
            .id(tool)
        }
    }

    /// A touch tool whose controls are in a sheet. Crop has its controls around the photo instead.
    private var isInTool: Bool { library.isRemovingSpots || library.isMasking }

    /// Crop and the white balance eyedropper are modes of the canvas, with their own bars.
    private var isInCanvasMode: Bool { library.isCropping || library.isSamplingWhiteBalance }

    /// A phone in landscape, which shows only the photo.
    private var isFullScreen: Bool { verticalSizeClass == .compact }

    private var allowsLandscape: Bool {
        !isInTool && !isInCanvasMode && !library.isHistoryShown
            && library.photosToExport.isEmpty && !library.exports.isVisible
    }

    private var isSheetUp: Binding<Bool> {
        Binding(get: { ((tool != nil && !isInCanvasMode) || isInTool) && !isFullScreen && !isTurning },
                set: { if !$0 { tool = nil } })
    }

    /// Opens the tool landscape closed, at the height and segment it had.
    private func reopenTool() {
        if let landscapeTool { tool = landscapeTool }
        landscapeTool = nil
    }

    private let sheetHeights: Set<PresentationDetent> = [.toolCompact, .medium]

    private var sheetInset: CGFloat {
        guard let sheetTop else { return 0 }
        return max(0, photoAreaBottom - sheetTop)
    }

    private var historySheet: some View {
        NavigationStack {
            HistorySidebar(library: library)
                .navigationTitle("History")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) { library.isHistoryShown = false }
                    }
                }
        }
        // The panel's color, as History has beside the photo on the Mac.
        .presentationBackground(Color.interfaceBackground)
        .presentationDetents([.medium, .large])
    }

    /// History and Export present from the tool's sheet while it is up, since a
    /// view under a presented sheet can't present another.
    private func history(whileSheetIsUp: Bool) -> Binding<Bool> {
        Binding(get: { library.isHistoryShown && (sheetTop != nil) == whileSheetIsUp },
                set: { library.isHistoryShown = $0 })
    }

    private func export(whileSheetIsUp: Bool) -> Binding<Bool> {
        library.exportSheet(presentedWhere: { library.isEditing && (sheetTop != nil) == whileSheetIsUp })
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if library.isCropping {
            PhoneCropToolbar(library: library, isPerspective: $isPerspective)
        } else if library.isSamplingWhiteBalance {
            PhoneWhiteBalanceToolbar(library: library) { open(.color) }
        } else if library.isRemovingSpots || library.isMasking {
            // Not reachable from the iPhone's interface until #288, but a keyboard's shortcuts
            // still open them, so they can be left.
            ToolbarItem(placement: .topBarTrailing) {
                // The filled checkmark that ends a temporary mode, as Select's does (decision 0041).
                Button("Done", systemImage: "checkmark", role: .confirm) {
                    if library.isRemovingSpots { library.finishRemovingSpots() } else { library.finishMasking() }
                }
                .tint(.highlight)
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Share", systemImage: "square.and.arrow.up") {
                    if let photo { library.requestExport(of: [photo]) }
                }
                .disabled(!isEditable || library.exports.isVisible)
            }
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
            // Three buttons of their own, each on its own glass, rather than one grouped control.
            ToolbarItem(placement: .bottomBar) { toolButton(.looks) }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Menu {
                    ForEach(PhoneTool.fineTune) { tool in
                        Button(tool.title, systemImage: tool.systemImage) { open(tool) }
                    }
                } label: {
                    Label("Fine-tune", systemImage: "slider.horizontal.3")
                }
                .disabled(!isEditable || library.selectedEdit == nil)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { toolButton(.crop) }
        }
    }

    private func toolButton(_ tool: PhoneTool) -> some View {
        Button(tool.title, systemImage: tool.systemImage) { open(tool) }
            .disabled(!isEditable || library.selectedEdit == nil)
    }

    private var moreMenu: some View {
        Menu {
            Section {
                Button("Undo", systemImage: "arrow.uturn.backward") { library.undoEdit() }
                    .disabled(!library.canUndoEdit)
                Button("Redo", systemImage: "arrow.uturn.forward") { library.redoEdit() }
                    .disabled(!library.canRedoEdit)
                Button("History", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90") {
                    library.isHistoryShown = true
                }
                .disabled(!isEditable)
            }
            Section {
                Button("Copy Edits", systemImage: "doc.on.doc") { library.copyEdits() }
                    .disabled(!library.canCopySettings)
                Button("Paste Edits", systemImage: "doc.on.clipboard") {
                    if let photo { library.pasteSettings(to: [photo]) }
                }
                .disabled(!library.canPasteSettings)
            }
            Section {
                Toggle(isOn: Binding(get: { library.browse.isShowingOriginal }, set: { _ in library.toggleOriginal() })) {
                    Label("Compare", systemImage: "square.split.2x1")
                }
                .disabled(!isEditable || library.selectedEdit == nil)
                Toggle(isOn: $isHistogramShown) {
                    Label("Histogram", systemImage: "chart.bar.xaxis")
                }
            }
            Section {
                // One photo reverts without asking, as Undo brings it back. Not destructive, so
                // not red: the interface is black, white and gray.
                Button("Reset", systemImage: "arrow.counterclockwise") {
                    if let photo { library.requestRevert(of: [photo]) }
                }
                .disabled(photo.map { library.photosToRevert(among: [$0]).isEmpty } ?? true)
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }

    private func open(_ tool: PhoneTool) {
        if tool.hasSheet {
            // Looks, Color and Finish open taller: Looks for its rows, the others since their
            // segments and top rows leave no room for a slider at the compact height.
            sheetHeight = tool.opensAtMediumHeight ? .medium : .toolCompact
            // Each tool starts at its first segment.
            section = tool.sections.first
            range = .red
            self.tool = tool
        } else {
            library.startCropping()
        }
    }

    private var photo: PhotoReference? { library.browse.selectedPhoto }

    private var isEditable: Bool { photo?.isEditable != false }
}

/// One tool's sheet: its sliders, or for Looks the film simulations and the LUT library, under the tool's name with Reset and Close, on the tool panel's gray. Light, Color and Finish
/// have segments, named for the Mac's cards or, for Light, the Basic card's Tone heading and the
/// Curve card, above their controls, and Reset then resets the segment shown.
private struct ToolSheet: View {
    let library: Library
    let renderer: RAWRenderer?
    let tool: PhoneTool
    @Binding var section: PhoneToolSection?
    /// The color range Selective Color shows.
    @Binding var range: ColorRange
    let close: () -> Void
    let openEyedropper: () -> Void
    @State private var lookSource: LookSource?
    @State private var isAddingLooks = false

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if tool == .looks {
                        PhoneLookControls(library: library, renderer: renderer, source: $lookSource)
                    } else if let section {
                        VStack(alignment: .leading, spacing: 14) {
                            Picker("Section", selection: Binding(get: { section }, set: { self.section = $0 })) {
                                ForEach(tool.sections) { Text($0.title).tag($0) }
                            }
                            .segmentedPicker()
                            .labelsHidden()
                            .padding(.bottom, 4)
                            sectionContent(section)
                        }
                    } else {
                        PhoneToolSliders(library: library, tool: tool, renderer: renderer)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
                .disabled(library.selectedEdit == nil)
            }
            .softTopScrollEdge()
            .background(Color.toolPanel.ignoresSafeArea())
            .navigationTitle(tool.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // Icons rather than words in the bar, as the close button is (#383).
                    Button("Reset", systemImage: "arrow.counterclockwise") { reset() }
                        .disabled(!canReset)
                }
                if tool.hasAuto {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Auto", systemImage: "wand.and.sparkles") {
                            guard let renderer else { return }
                            // The sheet has no card switches, so Auto turns Basic on, as a slider does.
                            if !library.isOn(.basic) { library.setOn(.basic, true) }
                            Task { await library.autoTone(with: renderer) }
                        }
                        .disabled(renderer == nil || library.selectedEdit == nil || library.isAutoAdjusting)
                        .accessibilityLabel("Auto Tone")
                        .accessibilityHint(library.selectedEdit?.recipe.film != nil && library.isOn(.film)
                                           ? "Sets Exposure for the film"
                                           : "Sets Exposure, Contrast, Highlights, Shadows, Whites and Blacks from the photo")
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                if tool == .looks {
                    ToolbarItem(placement: .topBarTrailing) {
                        LooksMenu(library: library) { isAddingLooks = true }
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close, action: close)
                }
            }
        }
        // iOS draws buttons and menus in the accent color, the highlight, which is for small
        // marks of state only (decision 0041).
        .tint(.white)
        .fileImporter(isPresented: $isAddingLooks, allowedContentTypes: [Self.cubeType, .folder],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task {
                    if let message = await library.looks.importItems(urls) { library.errorMessage = message }
                    // Shows what was added, from either half.
                    lookSource = .luts
                }
            case .failure(let error): library.errorMessage = error.localizedDescription
            }
        }
    }

    private static let cubeType = UTType(filenameExtension: LUTLibrary.fileExtension, conformingTo: .data) ?? .data

    /// The segment's groups: a heading in the headline style over its controls and sliders, and a
    /// line between groups, so what belongs together shows without indenting sliders.
    @ViewBuilder private func sectionContent(_ section: PhoneToolSection) -> some View {
        let recipe = library.selectedEdit?.recipe ?? EditRecipe()
        let groups = section.groups(in: recipe, range: range, isRAW: library.selectedEdit?.isRAW ?? true)
        ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
            if index > 0 { Divider() }
            // The heading sits close to its controls; the line and the sheet's spacing set the
            // groups apart.
            VStack(alignment: .leading, spacing: 8) {
                if let title = group.title {
                    Text(title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                }
                // Switches and menus keep the sliders' spacing, so a group of rows reads as evenly
                // as a group of sliders.
                VStack(alignment: .leading, spacing: 14) {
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
        case .blackAndWhite: PhoneBlackAndWhiteRow(library: library)
        case .profile: PhoneProfileRow(library: library)
        // The presets and eyedropper above Temperature and Tint (#298).
        case .whiteBalance: PhoneWhiteBalanceRow(library: library, renderer: renderer, openEyedropper: openEyedropper)
        case .colorRanges: PhoneColorRangePicker(library: library, selected: $range)
        case .lensSwitches: PhoneLensSwitches(library: library, renderer: renderer)
        case .diffusion: PhoneDiffusionRow(library: library)
        // The iPad's curve editor, as wide as the sheet and short enough to show whole at the
        // medium height (#380). Moving it
        // switches the Curve card on, as a slider switches its card on.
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

private extension Color {
    /// The tool sheets' and histogram's gray: the system's tertiary background, which in the
    /// app's dark interface is about 18% gray, a step lighter than the 13% canvas and close to
    /// the inspector cards' gray on the Mac and iPad.
    static let toolPanel = Color(uiColor: .tertiarySystemBackground)
}

private extension PresentationDetent {
    /// A tool sheet's compact height: its title and the first two sliders, taller at larger text
    /// sizes so the sliders still show.
    static let toolCompact = PresentationDetent.custom(ToolCompactDetent.self)
}

private struct ToolCompactDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        PresentationDetent.scaledHeight(212, in: context)
    }
}

