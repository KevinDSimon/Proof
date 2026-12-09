import ProofKit
import ProofUI
import SwiftUI

/// Edit on iPhone (decisions 0054, 0067, 0082 and 0089): the photo above a tool's panel, with Looks,
/// Light, Color, Finish and Crop in one glass group in the bottom toolbar, as in Photos (#509). It
/// opens on Looks, where most photos are done. The panel is part of the layout rather than a sheet,
/// so it stays up; it has two heights or is hidden, and the photo resizes to stay whole above it.
/// Crop turns the canvas into a crop mode (`PhoneCropToolbar`). Share, Undo, History, Copy and Paste,
/// the histogram and Reset are in the More menu, with Spot Removal and Masks, which like Crop are
/// modes of the canvas, each with its own panel (#288). It is pushed from the Edit button of the photo
/// selected in the grid (#292), and Back returns there. Turned to landscape, it shows only the
/// photo, and turning back brings the panel back as it was (#321). iPad keeps `PhotoView`.
struct PhoneEditor: View {
    @Bindable var library: Library
    let renderer: RAWRenderer?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The tool the panel shows.
    @State private var tool = PhoneTool.looks
    /// Whether the tool panel was put away, leaving no tool selected in the bottom toolbar.
    @State private var isPanelHidden = false
    /// The Masks panel put away, leaving the photo to paint on; shown again each time Masks opens.
    @State private var isMaskPanelHidden = false
    /// The Masks panel's tab.
    @State private var maskTab = MaskTab.light
    /// Whether the photo's opening tool has been chosen, once its edit was read.
    @State private var hasOpened = false
    /// Selective Color's range, kept as the tools change.
    @State private var range = ColorRange.red
    /// The height the photo and the panel share.
    @State private var availableHeight: CGFloat = 0
    @State private var isHistogramShown = false
    /// While cropping, whether the Transform sliders show in place of Straighten.
    @State private var isPerspective = false
    /// The mask being renamed from the title menu, by its place in the recipe's layers.
    @State private var renamingMask: Int?
    @State private var newMaskName = ""

    var body: some View {
        VStack(spacing: 0) {
            EditPhoto(library: library, renderer: renderer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(library.canvasColor.color)
                // A small floating panel, shown only while it is turned on in More, so it may sit
                // over the corner of the canvas as a temporary tool does.
                .overlay(alignment: .topLeading) {
                    if isHistogramShown && !library.isCropping && !isInTool && !isFullScreen {
                        HistogramView(histogram: library.selectedHistogram, height: 48)
                            .equatable()
                            .frame(width: 120)
                            .padding(10)
                            // Glass rather than the panel gray, which is close to the default
                            // canvas and lost the histogram's edge against it (#516).
                            .glassEffect(.regular, in: .rect(cornerRadius: 14))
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
            } else if library.isRemovingSpots && !isFullScreen {
                PhoneSpotPanel(library: library, availableHeight: availableHeight)
                    .transition(.move(edge: .bottom))
            } else if library.isMasking && !isFullScreen && !isMaskPanelHidden {
                PhoneMaskPanel(library: library, renderer: renderer, availableHeight: availableHeight,
                               tab: maskTab) {
                    isMaskPanelHidden = true
                }
                .transition(.move(edge: .bottom))
            } else if isPanelShown {
                PhoneToolPanel(library: library, renderer: renderer, tool: tool,
                               range: $range, availableHeight: availableHeight) {
                    // The panel lowers while the eyedropper is on the photo, and comes back after.
                    library.startSamplingWhiteBalance()
                } hide: {
                    isPanelHidden = true
                }
                .transition(.move(edge: .bottom))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .animation(.snappy(duration: 0.25), value: isHistogramShown)
        .animation(.snappy(duration: 0.3), value: isPanelShown)
        .animation(.snappy(duration: 0.3), value: library.isRemovingSpots)
        .animation(.snappy(duration: 0.3), value: library.isMasking)
        .animation(.snappy(duration: 0.3), value: isMaskPanelHidden)
        .onChange(of: library.isMasking) {
            isMaskPanelHidden = false
            if library.isMasking { maskTab = PhoneMaskPanel.tab(for: library, current: .light) }
        }
        .onChange(of: library.selectedLayer) { maskTab = PhoneMaskPanel.tab(for: library, current: maskTab) }
        .background(Color.interfaceBackground.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isInTool || isInCanvasMode)
        .toolbar(isFullScreen ? .hidden : .automatic, for: .navigationBar, .bottomBar)
        .statusBarHidden(isFullScreen)
        .persistentSystemOverlays(isFullScreen ? .hidden : .automatic)
        .errorAlert(library, presentedWhere: { library.isEditing })
        .sheet(isPresented: $library.isHistoryShown) { historySheet }
        .sheet(isPresented: library.exportSheet(presentedWhere: { library.isEditing })) { ExportSheet(library: library) }
        // Crop, the eyedropper, the touch tools and the sheets from More need their controls,
        // so they keep the phone in portrait.
        .onChange(of: allowsLandscape, initial: true) { AppDelegate.allowLandscape(allowsLandscape) }
        .onDisappear { AppDelegate.allowLandscape(false) }
        .onChange(of: library.isCropping) {
            // Crop opens on Straighten each time.
            isPerspective = false
        }
        .toolbar { toolbar }
        .toolbar { ToolbarItem(placement: .principal) { titleView } }
        .alert("Rename Mask", isPresented: Binding(get: { renamingMask != nil }, set: { if !$0 { renamingMask = nil } })) {
            TextField("Name", text: $newMaskName)
            Button("Rename") {
                let name = newMaskName.trimmingCharacters(in: .whitespaces)
                if let index = renamingMask, !name.isEmpty { library.changeLayer(at: index) { $0.name = name } }
                renamingMask = nil
            }
            Button("Cancel", role: .cancel) { renamingMask = nil }
        }
        // Editing starts on the look, or on Light for a photo edited without a film
        // without a LUT (decision 0067). Chosen once the photo's edit is read, as the Mac inspector's segment is.
        .onChange(of: openedEdit, initial: true) {
            guard !hasOpened, let edit = library.selectedEdit else { return }
            hasOpened = true
            tool = PhoneTool.opening(for: edit.recipe, unedited: edit.cameraEdit)
        }
    }

    private var openedEdit: PhotoReference? {
        library.selectedEdit == nil ? nil : photo
    }

    private var title: String {
        if library.isCropping { return "Crop" }
        if library.isSamplingWhiteBalance { return "White Balance" }
        if library.isRemovingSpots { return "Spot Removal" }
        if library.isMasking { return library.shownLayer?.name ?? "Masks" }
        // A copy's own name, with the file's under it, so both fit.
        return photo.flatMap(library.copyName(of:)) ?? library.windowTitle
    }

    /// The title, always centered, with its subtitle under it. The system's own title moves to the
    /// leading edge when it doesn't fit beside the bar's buttons, so the title jumped between the
    /// two as names changed. While Masks is open it opens a menu of the masks and what can be done
    /// to the selected one (#288); otherwise one of the photo's versions (#137).
    @ViewBuilder private var titleView: some View {
        let hasMenu = library.isMasking || (isEditable && !isInTool && !isInCanvasMode && photo != nil)
        let label = VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if hasMenu {
                    Image(systemName: "chevron.down.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .imageScale(.medium)
                }
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .foregroundStyle(.primary)
        if hasMenu {
            Menu {
                if library.isMasking {
                    PhoneMaskMenu(library: library, renderer: renderer) { index in
                        newMaskName = library.layers.indices.contains(index) ? library.layers[index].name : ""
                        renamingMask = index
                    }
                } else if let photo {
                    VersionsMenu(library: library, photo: photo)
                }
            } label: { label }
            .accessibilityLabel(subtitle.isEmpty ? title : "\(title), \(subtitle)")
            .accessibilityHint(library.isMasking ? "Shows the masks" : "Shows the photo's versions")
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var subtitle: String {
        if library.browse.isShowingOriginal && !isInCanvasMode { return "Original" }
        if !isInTool, !isInCanvasMode, let photo, photo.copy != nil { return library.displayName(of: photo.original) }
        return ""
    }

    // MARK: Modes

    /// A tool that draws on the photo, with Undo and Done in the bar.
    private var isInTool: Bool { library.isRemovingSpots || library.isMasking }

    /// Crop and the white balance eyedropper are modes of the canvas, with their own bars.
    private var isInCanvasMode: Bool { library.isCropping || library.isSamplingWhiteBalance }

    /// A phone in landscape, which shows only the photo.
    private var isFullScreen: Bool { verticalSizeClass == .compact }

    /// The tool panel, for a photo that can be edited, outside the canvas's modes and landscape.
    private var isPanelShown: Bool {
        isEditable && !isPanelHidden && !isInCanvasMode && !isInTool && !isFullScreen
    }

    private var allowsLandscape: Bool {
        !isInTool && !isInCanvasMode && !library.isHistoryShown
            && library.photosToExport.isEmpty && !library.exports.isVisible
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
        // The other tool sheets' gray.
        .presentationBackground(Color.sheetBackground)
        .presentationDetents([.medium, .large])
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if library.isCropping {
            PhoneCropToolbar(library: library, isPerspective: $isPerspective)
        } else if library.isSamplingWhiteBalance {
            PhoneWhiteBalanceToolbar(library: library) { tool = .color }
        } else if isInTool {
            // More is hidden in a tool, so Undo has its own button.
            ToolbarItem(placement: .topBarLeading) {
                Button("Undo", systemImage: "arrow.uturn.backward") { library.undoEdit() }
                    .disabled(!library.canUndoEdit)
            }
            ToolbarItem(placement: .topBarTrailing) {
                // The filled checkmark that ends a temporary mode, as Select's does (decision 0041).
                Button("Done", systemImage: "checkmark", role: .confirm) {
                    if library.isRemovingSpots { library.finishRemovingSpots() } else { library.finishMasking() }
                }
                .tint(.highlight)
            }
            if library.isMasking && library.selectedMaskID != nil {
                maskToolbar
            } else if library.isMasking && isMaskPanelHidden {
                // With no mask selected there are no tabs to bring the panel back.
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Show Mask Controls", systemImage: "slider.horizontal.3") {
                        isMaskPanelHidden = false
                    }
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
            }
        } else {
            // Share and More as separate buttons, each on its own glass, rather than one group.
            // Share is its own button, as in Photos, so More fits without scrolling.
            ToolbarItem(placement: .topBarTrailing) {
                Button("Share", systemImage: "square.and.arrow.up") {
                    if let photo { library.requestExport(of: [photo]) }
                }
                .disabled(!isEditable || library.exports.isVisible)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
            if isEditable {
                toolToolbar
            }
        }
    }

    /// The tools in one glass group (#509). The chosen one is filled while its panel shows, and
    /// tapping it again puts the panel away. Crop is a mode of the canvas rather than a panel, so
    /// it is a button.
    @ToolbarContentBuilder private var toolToolbar: some ToolbarContent {
        // On its own at the leading edge: it acts on the photo at once rather than opening a tool.
        ToolbarItem(placement: .bottomBar) { autoMenu }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
            ForEach(PhoneTool.allCases.filter(\.hasSheet)) { item in
                toolToggle(item.title, systemImage: item.systemImage, isOn: Binding(
                    get: { tool == item && !isPanelHidden },
                    set: { isOn in
                        tool = item
                        isPanelHidden = !isOn
                    }))
            }
            Button(PhoneTool.crop.title, systemImage: PhoneTool.crop.systemImage) { library.startCropping() }
                .disabled(library.selectedEdit == nil)
        }
    }

    /// With a film, a menu of the metering patterns, as on the Mac (#458).
    private var autoMenu: some View {
        AutoMenu(library: library, renderer: renderer) {
            Label("Auto", systemImage: "wand.and.sparkles")
        }
        .tint(.white)
        .accessibilityLabel("Auto Tone")
        .accessibilityHint(library.selectedEdit?.recipe.film != nil && library.isOn(.film)
                           ? "Sets white balance and Exposure for the film"
                           : "Sets white balance, Exposure, Contrast, Highlights, Shadows, Whites and Blacks from the photo")
    }

    /// The selected mask's tabs, grouped and put away as the photo's tools are.
    @ToolbarContentBuilder private var maskToolbar: some ToolbarContent {
        let shape = library.shownMask?.shape
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
            ForEach(PhoneMaskPanel.tabs(for: shape), id: \.self) { item in
                toolToggle(item.title(for: shape), systemImage: item.systemImage(for: shape), isOn: Binding(
                    get: { maskTab == item && !isMaskPanelHidden },
                    set: { isOn in
                        maskTab = item
                        isMaskPanelHidden = !isOn
                    }))
            }
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
    }

    private func toolToggle(_ title: String, systemImage: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, systemImage: systemImage, isOn: isOn)
            // The selected tool is filled white, not the highlight color (decision 0041).
            .tint(.white)
    }

    private var moreMenu: some View {
        Menu {
            // The canvas's two tools side by side in one row, so the menu fits without scrolling (#288).
            ControlGroup {
                Button("Spot Removal", systemImage: "bandage") { library.toggleSpotRemoval() }
                    .disabled(!isEditable || library.selectedEdit == nil)
                // With no masks yet, the kinds straight away, so choosing one opens Masks with it.
                if library.layers.isEmpty {
                    Menu {
                        PhoneMaskKinds(library: library, renderer: renderer, opensMasks: true)
                    } label: {
                        Label("Masks", systemImage: "circle.lefthalf.filled")
                    }
                    .disabled(!isEditable || library.selectedEdit == nil)
                } else {
                    Button("Masks", systemImage: "circle.lefthalf.filled") { library.toggleMasks() }
                        .disabled(!isEditable || library.selectedEdit == nil)
                }
            }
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

    private var photo: PhotoReference? { library.browse.selectedPhoto }

    private var isEditable: Bool { photo?.isEditable != false }
}


/// The photo's title menu in Edit on iPhone and iPad: its versions, the one shown checked, to move
/// between them, then Create Virtual Copy, and Rename Copy… and Delete Copy… for a copy (#137,
/// #538, decision 0091).
struct VersionsMenu: View {
    let library: Library
    let photo: PhotoReference

    var body: some View {
        let versions = library.versions(of: photo)
        if versions.count > 1 {
            Picker("Versions", selection: Binding(get: { photo }, set: { library.showVersion($0) })) {
                ForEach(versions, id: \.self) { version in
                    Text(library.copyName(of: version) ?? library.displayName(of: version)).tag(version)
                }
            }
            .pickerStyle(.inline)
        }
        Section {
            Button("Create Virtual Copy", systemImage: "plus.square.on.square") { library.createVirtualCopy(of: photo) }
                .disabled(!library.canCreateVirtualCopy(of: photo))
            if photo.copy != nil {
                Button("Rename Copy…", systemImage: "pencil") { library.requestRenameCopy(photo) }
                Button("Delete Copy…", systemImage: "trash", role: .destructive) { library.requestDeleteCopy(photo) }
            }
        }
    }
}
