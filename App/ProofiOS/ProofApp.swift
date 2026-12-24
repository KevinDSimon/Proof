import ProofKit
import ProofUI
import SwiftUI

@main
struct ProofApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var library: Library
    private let backgroundExport: BackgroundExport

    init() {
        let library = Library(platform: .iOS)
        _library = State(initialValue: library)
        backgroundExport = BackgroundExport(exports: library.exports)
    }

    var body: some Scene {
        // One window, as on the Mac. The interface is dark in both system appearances through
        // UIUserInterfaceStyle in the Info.plist, so launch, sheets and alerts follow too.
        WindowGroup {
            ContentView(library: library)
        }
        .commands { ProofCommands(library: library) }
        .onChange(of: scenePhase) { backgroundExport.isInBackground = scenePhase == .background }
    }
}

/// The library beside the grid on iPad; on iPhone and in a narrow iPad window, one stack of
/// library, grid and photo, as in Notes, with the standard back button and edge swipe
/// (decision 0048).
struct ContentView: View {
    @Bindable var library: Library
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// In compact width, the grids pushed onto the library: the row's, then each subfolder opened
    /// from it (#313). The last is the selection.
    @State private var compactPath: [BrowseScreen] = []
    @State private var renderer = try? RAWRenderer()
    @State private var columnVisibility = NavigationSplitViewVisibility.automatic
    /// The sidebar's visibility in Browse, restored when Edit ends.
    @State private var browseColumnVisibility = NavigationSplitViewVisibility.automatic

    var body: some View {
        Group {
            if sizeClass == .compact { compactStack } else { splitView }
        }
        .modifier(EditsCopiedConfirmation(library: library))
        // Inside the folder picker's view: two presentations on one view can keep one from opening.
        .revertConfirmation(library)
        .removalConfirmation(library)
        .deletionConfirmation(library)
        .virtualCopyDialogs(library)
        .fileImporter(isPresented: $library.isChoosingFolder, allowedContentTypes: [.folder],
                      allowsMultipleSelection: library.folderPickerAllowsSeveral) { result in
            switch result {
            case .success(let urls): library.chose(urls)
            case .failure(let error): library.errorMessage = error.localizedDescription
            }
        }
        .fileDialogMessage(Text(library.folderPickerMessage))
        .fileDialogConfirmationLabel(Text(library.folderPickerConfirmation))
        // Edit presents it itself, as a tool's sheet may be up.
        .errorAlert(library, presentedWhere: { !library.isEditing })
        .linkNoticeAlert(library)
        .sheet(isPresented: Binding(get: { library.infoSheetPhoto != nil },
                                    set: { if !$0 { library.infoSheetPhoto = nil } })) {
            if let photo = library.infoSheetPhoto {
                PhotoInfoSheet(library: library, photo: photo)
            }
        }
        .sheet(isPresented: library.exportSheet(presentedWhere: { !library.isEditing })) {
            ExportSheet(library: library)
        }
        // Select ends on another row, and on opening a photo from the menu.
        .onChange(of: library.selection) {
            library.isSelectingPhotos = false
            library.isSelectionFromKeyboard = false
        }
        .onChange(of: library.isEditing) {
            if library.isEditing { library.isSelectingPhotos = false }
            // Edit is pushed in over the library, as a photo is in Photos: the sidebar is hidden
            // with its button, and Back is the way out to another folder.
            if library.isEditing {
                browseColumnVisibility = columnVisibility
                columnVisibility = .detailOnly
            } else {
                columnVisibility = browseColumnVisibility
            }
        }
        // An edge swipe can still bring the sidebar in.
        .onChange(of: columnVisibility) {
            if library.isEditing, columnVisibility != .detailOnly { columnVisibility = .detailOnly }
        }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            FolderSidebar(library: library)
                .navigationTitle("Library")
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbar(removing: library.isEditing ? .sidebarToggle : nil)
        } detail: {
            NavigationStack {
                grid
                    // A grid of its own for each row, so a row picked while another's grid is
                    // showing loads its thumbnails.
                    .id(library.selection)
            }
        }
    }

    /// A split view collapsed to a stack would keep the grid in a stack of its own inside it,
    /// where its large title doesn't follow its scrolling and its thumbnails don't load; one
    /// stack has neither problem. Picking a row pushes its grid, and a subfolder's tile in it
    /// pushes the subfolder's, as in Files (#313). Going back selects the grid below, and from the
    /// first clears the row, so picking it again opens it again.
    private var compactStack: some View {
        NavigationStack(path: $compactPath) {
            Group {
                // With no folders and no linked photos there is nothing to list, so the empty state
                // shows instead. Linked photos alone still list All Photos and Photos Library, and
                // keep the list's Add button within reach (#365).
                if library.locations.isEmpty && !library.hasLinkedPhotos {
                    PhotoBrowser(library: library)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.interfaceBackground.ignoresSafeArea())
                } else {
                    FolderSidebar(library: library)
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: BrowseScreen.self) { screen in
                if case .grid(let item) = screen { compactGrid(item) }
            }
        }
        .environment(\.openSubfolder, EnvironmentAction { compactPath.append(.grid(.folder($0))) })
        .environment(\.foldersFollowFiles, true)
        // A row picked, or the selection changed by Proof itself, such as a removed folder's.
        .onChange(of: library.selection, initial: true) { _, selection in
            guard let selection else { compactPath = []; return }
            if compactPath.last != .grid(selection) { compactPath = [.grid(selection)] }
        }
        .onChange(of: compactPath) { _, path in
            guard case .grid(let item) = path.last else { library.selection = nil; return }
            if library.selection != item { library.selection = item }
        }
    }

    /// One grid of the compact stack. Only the top one is the selection; one under it, seen while
    /// going back, shows its own folder's photos, so the swipe doesn't reveal the subfolder's.
    @ViewBuilder private func compactGrid(_ item: SidebarItem) -> some View {
        if item == library.selection {
            grid
        } else {
            let photos = item.folder.map { ListedPhoto.photos(of: $0, in: library.contents) } ?? []
            ThumbnailGrid(library: library, photos: library.activeFilter.filter(photos), allPhotos: photos,
                          folders: item.folder.map(library.subfolders) ?? [])
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.interfaceBackground.ignoresSafeArea())
                .navigationTitle(library.title(of: item))
                .navigationBarTitleDisplayMode(.large)
        }
    }

    /// The selected row's photos, with Browse's toolbar, pushing the photo in Edit.
    private var grid: some View {
        PhotoBrowser(library: library)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.interfaceBackground.ignoresSafeArea())
            .navigationTitle(browseTitle)
            // A large title, as in Notes and Photos, that shrinks into the bar on scrolling.
            .navigationBarTitleDisplayMode(.large)
            .toolbar { browseToolbar }
            // Select All takes the back button's place while selecting, as in Files.
            .navigationBarBackButtonHidden(library.isSelectingPhotos)
            .navigationDestination(isPresented: isEditing) {
                // iPhone has its own editor of a few tools, opened from the selected photo's toolbar
                // (decision 0054, #292); iPad keeps the inspector.
                if library.tapSelectsPhoto {
                    PhoneEditor(library: library, renderer: renderer)
                } else {
                    PhotoView(library: library, renderer: renderer)
                }
            }
    }

    /// Browse has one More menu, with Select and the filter, so the bar stays clear on iPhone.
    /// While selecting, the bar has Select All, the filter and Done, and a bottom toolbar rates and
    /// flags the selected photos, as in Notes. On iPhone a photo selected by a tap gets a bottom
    /// toolbar of its own (#292).
    @ToolbarContentBuilder private var browseToolbar: some ToolbarContent {
        if library.isSelectingPhotos {
            let allSelected = library.browse.selectedPhotos.count == library.shownPhotos.count
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? "Deselect All" : "Select All") {
                    if allSelected { library.deselectAll() } else { library.browse.selectAll(library.shownPhotos) }
                }
            }
            // The filter stays at hand while selecting; photos it hides are deselected, so Rating
            // and Flag never reach photos out of sight.
            ToolbarItem {
                Menu {
                    FilterMenu(library: library)
                } label: {
                    Image(systemName: "line.3.horizontal.decrease").filterBadge(library.filter)
                }
                .accessibilityLabel("Filter")
                .accessibilityValue(library.filter.filtersOnDescription)
            }
            ToolbarSpacer(.fixed)
            // The one filled use of the highlight color: the button that ends selecting, as in Notes.
            ToolbarItem {
                Button("Done", systemImage: "checkmark", role: .confirm) { library.isSelectingPhotos = false }
                    .tint(.highlight)
            }
            let photos = library.selectedPhotosInOrder
            ToolbarItemGroup(placement: .bottomBar) {
                // Leading, as in Photos. Opens the export sheet for the photos selected.
                Button("Share", systemImage: "square.and.arrow.up") { library.requestExport(of: photos) }
                    .disabled(!photos.contains(where: \.isEditable) || library.exports.isVisible)
                Spacer()
                Menu("Rating", systemImage: "star") {
                    RatingPicker(library: library, photos: photos).pickerStyle(.inline)
                }
                .disabled(photos.isEmpty)
                Spacer()
                Menu("Flag", systemImage: "flag") {
                    FlagPicker(library: library, photos: photos).pickerStyle(.inline)
                }
                .disabled(photos.isEmpty)
                Spacer()
                // Copy Edits starts from one photo, in its touch-and-hold menu; the paste goes
                // to every photo selected.
                Button("Paste Edits", systemImage: "doc.on.clipboard") { library.pasteSettings(to: photos) }
                    .disabled(library.copiedSettings == nil || !photos.contains(where: \.isEditable))
                // Trailing, as Delete in Photos. Photos linked from Photos are removed from Proof;
                // with both kinds selected it does neither.
                Spacer()
                let canRemove = library.canRemoveFromProof(photos)
                Button(canRemove ? "Remove" : "Delete", systemImage: "trash") {
                    if canRemove { library.requestRemoval(of: photos) } else { library.requestDeletion(of: photos) }
                }
                .disabled(!canRemove && !library.canDeletePhotos(photos))
            }
        } else if library.selection != nil, !library.isEditing {
            ToolbarItem {
                Menu {
                    Button("Select", systemImage: "checkmark.circle") { library.isSelectingPhotos = true }
                        .disabled(library.visiblePhotos.isEmpty)
                    Menu {
                        FilterMenu(library: library)
                    } label: {
                        Label("Filter", systemImage: "line.3.horizontal.decrease")
                        if !library.filter.isEmpty { Text(library.filter.summary) }
                    }
                } label: {
                    Image(systemName: "ellipsis").filterBadge(library.filter)
                }
                .accessibilityLabel("More")
                .accessibilityValue(library.filter.filtersOnDescription)
            }
            if library.tapSelectsPhoto, let photo = library.browse.selectedPhoto {
                selectedPhotoToolbar(photo)
            }
        }
    }

    /// iPhone: the photo a tap selected, with Share, Rating, Info and Edit, each its own Liquid Glass
    /// button (#292). Share leads, as in Photos and Select, and Edit ends the bar; the flexible
    /// spacers keep the buttons apart rather than one grouped control.
    @ToolbarContentBuilder private func selectedPhotoToolbar(_ photo: PhotoReference) -> some ToolbarContent {
        let isEditable = photo.isEditable
        let rating = library.selectedPhotoMetadata?.rating ?? 0
        ToolbarItem(placement: .bottomBar) {
            Button("Share", systemImage: "square.and.arrow.up") { library.requestExport(of: [photo]) }
                .disabled(!isEditable || library.exports.isVisible)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Menu {
                // Written to the photo's XMP sidecar, as the touch-and-hold menu's Rating is.
                RatingPicker(library: library, photos: [photo]).pickerStyle(.inline)
            } label: {
                Label("Rating", systemImage: rating > 0 ? "star.fill" : "star")
            }
            .accessibilityValue(RatingBadges.title(ofRating: rating))
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Button("Info", systemImage: "info.circle") { library.infoSheetPhoto = photo }
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Button("Edit", systemImage: "slider.horizontal.3") { library.browse.edit() }
                .disabled(!isEditable)
        }
    }

    /// Going back from the photo, by the back button or the edge swipe, returns to Browse.
    private var isEditing: Binding<Bool> {
        Binding(get: { library.isEditing },
                set: { if !$0, library.isEditing { library.browse.finishEditing() } })
    }

    // The grid's title stays the row's while the photo is pushed, so the back button names it.
    private var browseTitle: String {
        guard library.isSelectingPhotos else { return library.rowTitle }
        let count = library.browse.selectedPhotos.count
        // As in Notes.
        return count == 0 ? "Select Photos" : "\(count) Selected"
    }
}

extension View {
    /// The alert that shows `Library.errorMessage`, where `presents` says it is presented from.
    /// An alert presented from a view under an open sheet first closes the sheet (#267), so while
    /// a sheet is up the alert is presented from the sheet instead, as History is.
    func errorAlert(_ library: Library, presentedWhere presents: @escaping () -> Bool) -> some View {
        alert("Something Went Wrong", isPresented: Binding(
            get: { library.errorMessage != nil && presents() },
            set: { if !$0 { library.errorMessage = nil } }
        )) {
            Button("OK") { library.errorMessage = nil }
        } message: {
            Text(library.errorMessage ?? "")
        }
    }
}

private extension View {
    /// A single photo reverts without asking, as Undo in Edit brings it back. Several may never be
    /// opened again, so they ask first, as on the Mac.
    func revertConfirmation(_ library: Library) -> some View {
        @Bindable var library = library
        return confirmationDialog("Revert \(library.photosPendingRevert.count) photos to their originals?",
                                  isPresented: $library.isConfirmingRevert, titleVisibility: .visible) {
            Button("Revert \(library.photosPendingRevert.count) Photos", role: .destructive) { library.revertPendingPhotos() }
        } message: {
            Text("Their edits are removed. To bring one back, open it in Edit and choose Undo before quitting Proof.")
        }
    }

    /// A yellow badge counting the filter parts that are set, on the button that holds the
    /// filter. The system's toolbar badge is always red (decision 0041).
    func filterBadge(_ filter: FilterCriteria) -> some View {
        overlay(alignment: .topTrailing) {
            if !filter.isEmpty {
                Text("\(filter.setParts)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.black)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Color.highlight, in: .circle)
                    .offset(x: 12, y: -12)
            }
        }
    }
}

private extension FilterCriteria {
    /// How many parts are set; a filter that matches nothing counts as one.
    var setParts: Int { max(activeCount, 1) }

    var filtersOnDescription: String {
        isEmpty ? "" : "\(setParts) \(setParts == 1 ? "filter" : "filters") on"
    }
}

/// What compact width pushes onto the library.
private enum BrowseScreen: Hashable {
    case grid(SidebarItem)
}

/// The photo in Edit on iPad, centered on the canvas with a margin, with the filmstrip under it.
/// The adjustments are in the trailing inspector in regular width, and in a sheet below the photo
/// in a narrow window, as `.inspector` presents there. Undo and Redo lead the toolbar, as in
/// Photos. iPhone has `PhoneEditor` instead (decision 0054).
private struct PhotoView: View {
    @Bindable var library: Library
    let renderer: RAWRenderer?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheetHeight = PresentationDetent.inspectorSmall
    /// The top of the inspector's sheet, in global coordinates, while it is up.
    @State private var sheetTop: CGFloat?
    /// The bottom of the space the photo and filmstrip are laid out in, in global coordinates.
    @State private var photoAreaBottom: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            photo
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(library.canvasColor.color)
            if library.isFilmstripShown {
                Filmstrip(library: library, photos: library.shownPhotos)
                    // With Reduce Motion it fades rather than sliding up.
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        // The photo and filmstrip fit above the sheet, so it never covers them.
        .padding(.bottom, sheetInset)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { photoAreaBottom = $0 }
        .animation(.snappy(duration: 0.25), value: library.isFilmstripShown)
        .background(Color.interfaceBackground.ignoresSafeArea())
        // As on iPhone: a copy's own name, with its photo's under it, and the title opens a menu
        // of the photo's versions, with Create, Rename and Delete (#538).
        .navigationTitle(selectedPhoto.flatMap(library.copyName(of:)) ?? library.windowTitle)
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(VersionsTitleMenu(library: library, photo: hasVersionsMenu ? selectedPhoto : nil))
        .navigationBarBackButtonHidden(library.isCropping || library.isRemovingSpots || library.isMasking)
        .inspector(isPresented: $library.isInspectorShown) {
            Group {
                if library.isCropping {
                    CropInspector(library: library, renderer: renderer)
                } else if library.isRemovingSpots {
                    SpotRemovalInspector(library: library)
                } else if library.isMasking {
                    MasksInspector(library: library, renderer: renderer)
                } else if isEditable {
                    AdjustmentsInspector(library: library, renderer: renderer, tools: .all)
                }
            }
            // Wider than the Mac's: iOS switches are larger, and the longest header, "Lens
            // Corrections" beside Reset and its switch, needs the room.
            .inspectorColumnWidth(min: 360, ideal: 380, max: 460)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            // In compact width the inspector is a sheet. These apply to it only there.
            .environment(\.isInspectorSheet, sizeClass == .compact)
            .presentationBackground(Color.sheetBackground)
            .presentationDetents(sheetHeights, selection: $sheetHeight)
            .presentationBackgroundInteraction(.enabled)
            .presentationContentInteraction(.scrolls)
            // The tools' controls are only here, so the sheet stays up until the tool is closed.
            .interactiveDismissDisabled(library.isCropping || library.isRemovingSpots || library.isMasking)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                if sizeClass == .compact { sheetTop = top }
            }
            .onDisappear { sheetTop = nil }
            // Presented from the sheet, which is the top presentation while it is up.
            .errorAlert(library, presentedWhere: { library.isEditing && sheetTop != nil })
            .sheet(isPresented: compactHistory(whileSheetIsUp: true)) { historySheet }
            .sheet(isPresented: export(whileSheetIsUp: true)) { ExportSheet(library: library) }
        }
        // While the inspector's sheet is down, History and Export present from here.
        .errorAlert(library, presentedWhere: { library.isEditing && sheetTop == nil })
        .sheet(isPresented: compactHistory(whileSheetIsUp: false)) { historySheet }
        .sheet(isPresented: export(whileSheetIsUp: false)) { ExportSheet(library: library) }
        .onChange(of: sizeClass) { if sizeClass != .compact { sheetTop = nil } }
        // A phone in landscape has room for the photo only above a small sheet.
        .onChange(of: verticalSizeClass, initial: true) {
            if verticalSizeClass == .compact { sheetHeight = .inspectorSmall }
        }
        .toolbar {
            if library.isCropping {
                // Cancel and Done stand in for the rest, so the tool is left only one of two ways.
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { library.cancelCropping() }
                }
                // Plain, not a confirming button: that takes the highlight as a fill.
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { library.finishCropping() }
                }
            } else if library.isRemovingSpots {
                // Undo and Redo stay, since each spot is a step; Done leaves the tool.
                undoItems
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { library.finishRemovingSpots() }
                }
            } else if library.isMasking {
                // As in Spot Removal: each change to a mask is a step.
                undoItems
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { library.finishMasking() }
                }
            } else {
                editToolbar
            }
        }
    }

    @ToolbarContentBuilder private var undoItems: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button("Undo", systemImage: "arrow.uturn.backward") { library.undoEdit() }
                .disabled(!library.canUndoEdit)
            Button("Redo", systemImage: "arrow.uturn.forward") { library.redoEdit() }
                .disabled(!library.canRedoEdit)
        }
    }

    /// Undo, Redo and History share a group, since all three are the edit's steps. The
    /// filmstrip's button is apart from them, and the tools that change the photo apart from
    /// the inspector's button, as on the Mac. Each group is its own glass.
    @ToolbarContentBuilder private var editToolbar: some ToolbarContent {
        undoItems
        ToolbarItem(placement: .topBarLeading) {
            Button(library.isHistoryShown ? "Hide History" : "Show History",
                   systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90") {
                library.isHistoryShown.toggle()
            }
            .disabled(!isEditable)
            .popover(isPresented: Binding(get: { sizeClass == .regular && library.isHistoryShown },
                                          set: { library.isHistoryShown = $0 })) {
                history
                    // As tall as its steps, up to most of the screen, where it scrolls.
                    .frame(width: 320, height: min(CGFloat(HistorySidebar.rowCount(for: library)) * 52 + 100, 600))
                    .presentationCompactAdaptation(.popover)
            }
        }
        ToolbarSpacer(.fixed, placement: .topBarLeading)
        ToolbarItem(placement: .topBarLeading) {
            Button(library.isFilmstripShown ? "Hide Filmstrip" : "Show Filmstrip",
                   systemImage: "rectangle.bottomthird.inset.filled") {
                library.isFilmstripShown.toggle()
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Share", systemImage: "square.and.arrow.up") {
                if let photo = library.browse.selectedPhoto { library.requestExport(of: [photo]) }
            }
            .disabled(!isEditable || library.exports.isVisible)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            // The crop controls take the adjustments' place, so they come up with the tool.
            Button("Crop", systemImage: "crop") {
                library.startCropping()
                library.isInspectorShown = true
            }
            .disabled(!isEditable || library.selectedEdit == nil)
            // Size, Feather and Opacity take the adjustments' place, as Crop's controls do.
            Button("Spot Removal", systemImage: "bandage") {
                library.toggleSpotRemoval()
                library.isInspectorShown = true
            }
            .disabled(!isEditable || library.selectedEdit == nil)
            // The masks and their adjustments take the adjustments' place, as Crop's controls do.
            Button("Masks", systemImage: "circle.lefthalf.filled") {
                library.toggleMasks()
                library.isInspectorShown = true
            }
            .disabled(!isEditable || library.selectedEdit == nil)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button(library.isInspectorShown ? "Hide Adjustments" : "Show Adjustments",
                   systemImage: "sidebar.trailing") {
                library.isInspectorShown.toggle()
            }
        }
    }

    private var history: some View {
        NavigationStack {
            HistorySidebar(library: library)
                .navigationTitle("History")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if sizeClass == .compact {
                        // Close, not Done: a confirming button takes the highlight as a fill.
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(role: .close) { library.isHistoryShown = false }
                        }
                    }
                }
        }
        // The iPhone inspector sheet's gray, rather than glass, as a sheet and as a popover.
        .scrollContentBackground(.hidden)
        .presentationBackground(Color.sheetBackground)
    }

    private var historySheet: some View {
        history.presentationDetents([.medium, .large])
    }

    /// History is a sheet in compact width, presented from the inspector's sheet while it is up,
    /// since a view under a presented sheet can't present another.
    private func compactHistory(whileSheetIsUp: Bool) -> Binding<Bool> {
        Binding(get: { sizeClass == .compact && library.isHistoryShown && (sheetTop != nil) == whileSheetIsUp },
                set: { library.isHistoryShown = $0 })
    }

    private func export(whileSheetIsUp: Bool) -> Binding<Bool> {
        library.exportSheet(presentedWhere: { library.isEditing && (sheetTop != nil) == whileSheetIsUp })
    }

    /// The sheet's heights: small and medium, or only small in landscape on a phone.
    private var sheetHeights: Set<PresentationDetent> {
        verticalSizeClass == .compact ? [.inspectorSmall] : [.inspectorSmall, .medium]
    }

    /// How much of the photo's space the inspector's sheet takes from the bottom.
    private var sheetInset: CGFloat {
        guard let sheetTop else { return 0 }
        return max(0, photoAreaBottom - sheetTop)
    }

    private var isEditable: Bool { library.browse.selectedPhoto?.isEditable != false }

    private var selectedPhoto: PhotoReference? { library.browse.selectedPhoto }

    private var subtitle: String {
        if library.browse.isShowingOriginal { return "Original" }
        guard let photo = selectedPhoto, photo.copy != nil else { return "" }
        return library.displayName(of: photo.original)
    }

    /// Not while a tool is open, since its Done or Cancel must end it first.
    private var hasVersionsMenu: Bool {
        isEditable && !library.isCropping && !library.isRemovingSpots && !library.isMasking
    }

    private var photo: some View { EditPhoto(library: library, renderer: renderer) }
}

/// The title menu only when there is a photo to show the versions of: an empty
/// `toolbarTitleMenu` still draws its chevron beside the title.
private struct VersionsTitleMenu: ViewModifier {
    let library: Library
    let photo: PhotoReference?

    func body(content: Content) -> some View {
        if let photo {
            content.toolbarTitleMenu { VersionsMenu(library: library, photo: photo) }
        } else {
            content
        }
    }
}

/// The photo in Edit, or why it can't be shown.
struct EditPhoto: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        if let renderer, let url = library.selectedPhotoURL {
            if library.isSelectedPhotoInCloud {
                CloudPhotoPreview(library: library, url: url)
                    .padding()
            } else {
                EditCanvas(library: library, url: url, renderer: renderer)
                    .padding()
            }
        } else if renderer == nil {
            ContentUnavailableView("Metal Isn't Available", systemImage: "exclamationmark.triangle",
                                   description: Text("Proof needs a device with a Metal GPU to show photos."))
        }
    }
}

/// The photo being edited, rendered with its current edit. A view of its own so it reads the
/// edit in its own body, and redraws on every change to it.
struct EditCanvas: View {
    let library: Library
    let url: URL
    let renderer: RAWRenderer
    /// The photo has neither its render nor a cached thumbnail to show yet.
    @State private var isWaiting = false

    var body: some View {
        PhotoCanvas(url: url, renderer: renderer, recipe: shownRecipe, lutGeneration: library.looks.generation,
                    backdrop: library.canvasColor,
                    angle: library.isCropping ? library.selectedCrop.angle : 0,
                    viewport: library.zoom.viewport, zoom: library.zoom, previews: ThumbnailCache.shared,
                    actions: actions) { error in
            library.errorMessage = "The photo couldn't be shown. (\(error))"
        } onHistogram: { histogram, url in
            library.showHistogram(histogram, of: url)
        } onWaiting: { isWaiting = $0 }
        // A temporary indicator, so it may sit where the photo will appear.
        .overlay {
            if isWaiting {
                ProgressView()
                    .accessibilityLabel("Loading photo")
            }
        }
        .overlay {
            if library.isCropping, let frame = library.selectedCropFrame {
                // iPhone's crop mode keeps the thirds grid up, as Photos does (#287).
                CropOverlay(library: library, frame: frame, aspect: library.selectedCrop.aspect,
                           backdrop: library.canvasColor.color,
                           showsThirds: UIDevice.current.userInterfaceIdiom == .phone)
            } else if library.isRemovingSpots, let size = library.selectedEdit?.size {
                SpotOverlay(library: library, renderer: renderer, zoom: library.zoom, crop: shownRecipe.crop, photoSize: size)
            } else if library.isMasking, let size = library.selectedEdit?.size {
                MaskOverlay(library: library, renderer: renderer, zoom: library.zoom, crop: shownRecipe.crop, photoSize: size)
            } else if library.isSamplingWhiteBalance {
                // iPhone's eyedropper mode (#298), which keeps the loupe until Done or Cancel.
                PhoneWhiteBalancePicker(library: library, renderer: renderer)
            } else if library.isPickingWhiteBalance {
                WhiteBalancePicker(library: library, renderer: renderer)
            } else if library.isDrawingGuides, let size = library.selectedEdit?.size {
                GuideOverlay(library: library, zoom: library.zoom, transform: shownRecipe.transform, crop: shownRecipe.crop,
                             photoSize: size)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(library.windowTitle)
        .accessibilityValue(library.browse.isShowingOriginal ? "Original" : "")
        .accessibilityAddTraits(.isImage)
        .accessibilityAction(named: library.browse.isShowingOriginal ? "Show Edited" : "Show Original") {
            library.browse.toggleOriginal()
        }
        .accessibilityAction(named: "Next Photo") { step(.right) }
        .accessibilityAction(named: "Previous Photo") { step(.left) }
        // Each photo opens at Fit.
        .onAppear { library.zoom.reset() }
        .onChange(of: url) {
            library.zoom.reset()
            library.zoom.preview = nil
        }
        // The crop tool shows the whole photo and takes every touch on it, so the canvas's
        // zoom, swipes and hold for the original are off while it's open.
        .onChange(of: library.isCropping, initial: true) { _, isCropping in
            library.zoom.isEnabled = !isCropping
            if isCropping { library.zoom.reset() }
        }
    }

    /// While cropping, the whole photo, turned and flipped: the canvas tilts it and the overlay
    /// marks the rectangle, so a drag doesn't wait for a render.
    private var shownRecipe: EditRecipe {
        var recipe = library.selectedEdit?.recipe ?? EditRecipe()
        if library.browse.isShowingOriginal { return recipe.original }
        if library.isCropping { recipe.crop = recipe.crop?.turnedOnly }
        recipe.maskOverlay = library.overlaidLayer
        return recipe
    }

    private var actions: PhotoCanvasActions {
        PhotoCanvasActions(canSwipe: true) { isHeld in
            if isHeld != library.browse.isShowingOriginal { library.browse.toggleOriginal() }
        } swipe: { direction in
            step(direction == .left ? .right : .left)
        }
    }

    /// A copy in a collapsed stack comes after its photo, and showing it opens the stack, so the
    /// filmstrip and the grid show it selected (#538).
    private func step(_ move: BrowseState.Move) {
        let photos = library.swipedPhotos
        var browse = library.browse
        browse.move(move, in: photos, columns: photos.count)
        if let photo = browse.selectedPhoto, photo != library.browse.selectedPhoto { library.showVersion(photo) }
    }
}

private extension PresentationDetent {
    /// The inspector sheet's small height on iPhone: the histogram and the start of the next card,
    /// taller at larger text sizes.
    static let inspectorSmall = PresentationDetent.custom(InspectorSmallDetent.self)
}

private struct InspectorSmallDetent: CustomPresentationDetent {
    static func height(in context: Context) -> CGFloat? {
        PresentationDetent.scaledHeight(220, in: context)
    }
}
