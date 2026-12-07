import ProofKit
import ProofUI
import SwiftUI

/// Edit on iPhone (decisions 0054, 0067 and 0082): the photo above a panel with Looks, Light, Color
/// and Finish in a tab bar, as Find My's sheet has its tabs (#475). It opens on Looks, where most
/// photos are done. The panel is part of the layout rather than a sheet, so it stays up; it has
/// three heights, and the photo resizes to stay whole above it. Crop, in the navigation bar, turns
/// the canvas into a crop mode (`PhoneCropToolbar`). Share, Undo, History, Copy and Paste, Compare,
/// the histogram and Reset are in the More menu, with Spot Removal, which like Crop is a mode of the
/// canvas with its own panel (#288). It is pushed from the Edit button of the photo
/// selected in the grid (#292), and Back returns there. Turned to landscape, it shows only the
/// photo, and turning back brings the panel back as it was (#321). iPad keeps `PhotoView`.
struct PhoneEditor: View {
    @Bindable var library: Library
    let renderer: RAWRenderer?
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The tool the panel shows.
    @State private var tool = PhoneTool.looks
    /// Whether the tool panel was dragged away, leaving Show Tools in the bottom toolbar.
    @State private var isPanelHidden = false
    /// Whether the photo's opening tool has been chosen, once its edit was read.
    @State private var hasOpened = false
    /// Each tool's segment, and Selective Color's range, kept as the tabs change.
    @State private var sections: [PhoneTool: PhoneToolSection] = [:]
    @State private var range = ColorRange.red
    /// The height the photo and the panel share.
    @State private var availableHeight: CGFloat = 0
    /// The top of the touch tools' sheet, in global coordinates, while it is up.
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
                    if isHistogramShown && !library.isCropping && !isInTool && !isFullScreen {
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
            } else if library.isRemovingSpots && !isFullScreen {
                PhoneSpotPanel(library: library, availableHeight: availableHeight)
                    .transition(.move(edge: .bottom))
            } else if isPanelShown {
                PhoneToolPanel(library: library, renderer: renderer, tool: $tool,
                               sections: $sections, range: $range, availableHeight: availableHeight) {
                    // The panel lowers while the eyedropper is on the photo, and comes back after.
                    library.startSamplingWhiteBalance()
                } hide: {
                    isPanelHidden = true
                }
                .transition(.move(edge: .bottom))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        // The photo fits above the touch tools' sheet, so it never covers it.
        .padding(.bottom, sheetInset)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { photoAreaBottom = $0 }
        .animation(.snappy(duration: 0.25), value: isHistogramShown)
        .animation(.snappy(duration: 0.3), value: isPanelShown)
        .animation(.snappy(duration: 0.3), value: library.isRemovingSpots)
        .background(Color.interfaceBackground.ignoresSafeArea())
        .navigationTitle(title)
        .navigationSubtitle(library.browse.isShowingOriginal && !isInCanvasMode ? "Original" : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isInTool || isInCanvasMode)
        .toolbar(isFullScreen ? .hidden : .automatic, for: .navigationBar, .bottomBar)
        .statusBarHidden(isFullScreen)
        .persistentSystemOverlays(isFullScreen ? .hidden : .automatic)
        .sheet(isPresented: isSheetUp) {
            MasksInspector(library: library, renderer: renderer)
                // Masks keeps the controls it had in the iPhone inspector sheet (#228) until
                // it has its own panel (#288), with the iPad inspector's cards on the canvas gray.
                .presentationBackground(Color.interfaceBackground)
                .presentationDetents([.toolCompact, .medium])
                .presentationBackgroundInteraction(.enabled)
                .presentationContentInteraction(.scrolls)
                // Its controls are only here, so the sheet stays up until Done.
                .interactiveDismissDisabled()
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
        .onChange(of: library.isCropping) {
            // Crop opens on Straighten each time.
            isPerspective = false
        }
        .toolbar { toolbar }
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
        return library.windowTitle
    }

    // MARK: Sheets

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

    private var isSheetUp: Binding<Bool> {
        Binding(get: { library.isMasking && !isFullScreen }, set: { _ in })
    }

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
        // The other tool sheets' gray.
        .presentationBackground(Color.sheetBackground)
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
            PhoneWhiteBalanceToolbar(library: library) { tool = .color }
        } else if isInTool {
            // More is hidden in a tool, so Undo has its own button. Masks isn't in More yet
            // (#288), but a keyboard's shortcut still opens it.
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
        } else {
            // Crop and More as separate buttons, each on its own glass, rather than one group.
            ToolbarItem(placement: .topBarTrailing) {
                Button("Crop", systemImage: PhoneTool.crop.systemImage) { library.startCropping() }
                    .disabled(!isEditable || library.selectedEdit == nil)
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
            if isPanelHidden && isEditable {
                // Where the tab bar was, so the tools come back from where they went.
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    Button("Show Tools", systemImage: "slider.horizontal.3") {
                        isPanelHidden = false
                    }
                    .accessibilityHint("Shows \(tool.title) and the other tools below the photo")
                }
                ToolbarSpacer(.flexible, placement: .bottomBar)
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            // Side by side in one row, so the menu fits without scrolling (#288).
            ControlGroup {
                Button("Spot Removal", systemImage: "bandage") { library.toggleSpotRemoval() }
                    .disabled(!isEditable || library.selectedEdit == nil)
                Button("Share", systemImage: "square.and.arrow.up") {
                    if let photo { library.requestExport(of: [photo]) }
                }
                .disabled(!isEditable || library.exports.isVisible)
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

    private var photo: PhotoReference? { library.browse.selectedPhoto }

    private var isEditable: Bool { photo?.isEditable != false }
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

