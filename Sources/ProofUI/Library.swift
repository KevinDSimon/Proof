import CoreGraphics
import Foundation
import Observation
import Photos
import ProofKit
import SwiftUI

/// What the sidebar can select: All Photos, the photos across folders that pass one filter, or
/// one folder.
public enum SidebarItem: Codable, Hashable {
    case allPhotos
    case filtered(PhotoFilter)
    case folder(FileReference)

    public var folder: FileReference? {
        if case .folder(let folder) = self { folder } else { nil }
    }

    /// The filter of a filter row.
    public var filter: PhotoFilter? {
        if case .filtered(let filter) = self { filter } else { nil }
    }

    /// All Photos and the filter rows show photos from every available location.
    public var isAcrossFolders: Bool { folder == nil }
}

/// One photo's edit while Proof runs. Kept for every photo opened in Edit until Proof quits, so
/// each photo has its own undo history.
public struct PhotoEdit {
    /// Why the current edit isn't on disk.
    public enum Unsaved {
        /// The folder, or a photo saved on its own, was saved before Proof could write and
        /// hasn't been granted again.
        case noAccess
        /// The sidecar couldn't be read, so it isn't written over.
        case unreadable
        case failed
    }

    /// What the canvas and controls show. Ahead of `history.recipe` while a change is being made.
    public var recipe: EditRecipe
    public var history: EditHistory
    /// The sidecar as last read or written; `nil` when there is none.
    public var sidecar: Sidecar?
    /// The edit the photo has with no sidecar: neutral, with the crop and perspective correction
    /// the camera saved in the file (see `CameraSettings`). Revert returns to it.
    public var cameraEdit = EditRecipe()
    /// ISO, focal length, aperture and shutter speed, shown under the histogram. Read once the
    /// photo is opened.
    public var captureSettings: CaptureSettings?
    public var unsaved: Unsaved?
    /// The color profiles the photo offers, with what the decoder gives under each. `nil` until
    /// they have been read from the photo.
    public var profiles: CameraProfiles?
    /// The camera's white balance under the edit's profile, which the white balance controls show
    /// for As Shot. `nil` until it has been read from the photo.
    public var asShot: WhiteBalance? { profiles?.defaults(for: recipe.profile)?.asShot }
    /// The camera's sharpening and noise reduction under the edit's profile, which the Detail
    /// sliders show where the edit has none. `nil` until it has been read from the photo.
    public var cameraDetail: CameraDetail? { profiles?.defaults(for: recipe.profile)?.detail }
    /// The lens and whether the file has a correction profile, which the Lens Corrections card
    /// shows. `nil` until it has been read from the photo.
    public var cameraLens: CameraLens?
    /// The photo's size in pixels as the camera oriented it, under the edit's profile, which the
    /// crop tool lays out by. `nil` until it has been read from the photo.
    public var size: CGSize? { profiles?.defaults(for: recipe.profile)?.orientedSize }
    /// Whether the photo is RAW. A JPEG or HEIC has no Detail, lens profile, camera profile or
    /// light-source white balance presets, which need RAW data, so they aren't shown.
    public var isRAW = true
}

/// The saved folders, what has been read of them, which folder, filter and photo are chosen, and
/// whether that photo is being edited. Shared by the sidebar, the grid, the toolbar and the menus.
@Observable @MainActor
public final class Library {
    /// Why the folder picker is open.
    public enum FolderRequest {
        case add
        case locate(SavedLocation)
        /// A folder saved with a read-only grant, chosen again so Proof can write sidecars in it.
        case grantWrite(SavedLocation)
        /// Mac: the folder linked photos are moved to (Move to Folder…).
        case moveLinked([PhotoReference])
        /// Mac: the memory card, chosen once so Proof may read it (#586).
        case allowCard(Card)
    }

    public private(set) var locations: [SavedLocation] = []
    public private(set) var statuses: [UUID: LocationStatus] = [:]
    /// Folders read so far. A folder that couldn't be read is stored empty.
    public private(set) var contents: [FileReference: FolderContents] = [:]
    /// Folders whose last read failed, such as a saved folder on iPad or iPhone whose Files
    /// provider no longer grants access though its bookmark still resolves (#324).
    public private(set) var unreadable: Set<FileReference> = []
    public var selection: SidebarItem? {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(selection), forKey: Self.selectionKey)
            if selection != oldValue {
                if selection == .folder(LinkedPhotoStore.folder) { askForPhotosAccessIfNeeded() }
                changedPhotos = []
                browse = BrowseState()
                readAllPhotos()
                readEmbeddedMetadata()
            }
        }
    }
    /// While All Photos or a filter row is selected, whether folders under the saved locations are
    /// still being read.
    public private(set) var isReadingAllPhotos = false
    /// The toolbar filter, which narrows the selected folder, All Photos or filter row. A filter
    /// row's own criteria apply first, and this narrows them further (#182).
    /// The filmstrip's filter menu changes it too, so the two stay the same (#160).
    public var filter = FilterCriteria.none {
        didSet {
            // In Edit the photo shown stays until the person moves on, even if it doesn't match.
            changedPhotos = isEditing ? Set(browse.selectedPhoto.map { [$0] } ?? []) : []
            browse.keep(only: visiblePhotos)
        }
    }
    public var browse = BrowseState() {
        didSet {
            guard browse.selectedPhoto != oldValue.selectedPhoto || browse.mode != oldValue.mode else { return }
            if isEditing, oldValue.mode != .editing {
                undoManager?.removeAllActions(withTarget: self)
                undoSteps += 1
            }
            // Moving to another photo in Edit lets the photos that stopped matching leave the filmstrip.
            if isEditing, oldValue.mode == .editing, !changedPhotos.isEmpty {
                changedPhotos = changedPhotos.filter { $0 == browse.selectedPhoto }
                browse.keep(only: visiblePhotos)
            }
            // Leaving the photo any way but Done or Cancel keeps the crop.
            if isCropping, let previous = oldValue.selectedPhoto { endCropping(of: previous) }
            if isSamplingWhiteBalance, let previous = oldValue.selectedPhoto {
                endSamplingWhiteBalance()
                commitEdit(of: previous)
            }
            isPickingWhiteBalance = false
            isDrawingGuides = false
            finishRemovingSpots()
            finishMasking()
            if let previous = oldValue.selectedPhoto { commitEdit(of: previous) }
            openSelectedEdit()
            if isEditing, let photo = browse.selectedPhoto { downloadAround(photo) }
        }
    }

    /// The selected photo is in iCloud and not on this device yet, so Edit waits for its download.
    public var isSelectedPhotoInCloud: Bool {
        guard let photo = browse.selectedPhoto else { return false }
        return contents[photo.folder]?.photos.first { $0.name == photo.name }?.isInCloud == true
    }

    /// The selected photo was linked on another device and isn't in this device's Photos library,
    /// so Edit has nothing to download.
    public var isSelectedPhotoMissing: Bool {
        guard let photo = browse.selectedPhoto else { return false }
        return contents[photo.folder]?.photos.first { $0.name == photo.name }?.isMissing == true
    }

    /// Whether the grid and filmstrip mark a photo as in iCloud and not on this device. A linked
    /// photo's original may be on the device in Photos, which PhotoKit doesn't say, so it is
    /// marked only while it downloads.
    public func showsInCloud(_ photo: ListedPhoto) -> Bool {
        photo.photo.isInCloud && photo.folder != LinkedPhotoStore.folder
    }

    /// What Edit shows while the selected photo downloads: where from, and how far it has come
    /// where that is known.
    public var selectedDownload: (label: String, progress: Double?) {
        guard let photo = browse.selectedPhoto, photo.folder == LinkedPhotoStore.folder else {
            return ("Downloading from iCloud…", nil)
        }
        return ("Downloading from Photos…", downloadProgress[photo] ?? 0)
    }

    /// Photos in iCloud being downloaded because they were opened.
    public private(set) var downloadingPhotos: Set<PhotoReference> = []
    /// How far the download of each of `downloadingPhotos` has come, from 0 to 1, where the
    /// system reports it: for linked photos, from Photos.
    public private(set) var downloadProgress: [PhotoReference: Double] = [:]

    /// Downloads the opened photo if it is in iCloud and not on this device, and the photos before
    /// and after it, so moving to them is quick. No other photo is downloaded (decision 0050).
    private func downloadAround(_ photo: PhotoReference) {
        downloadIfInCloud(photo, reportingFailure: true)
        let shown = shownPhotos.map(\.id)
        guard let index = shown.firstIndex(of: photo) else { return }
        for neighbor in [index - 1, index + 1] where shown.indices.contains(neighbor) {
            downloadIfInCloud(shown[neighbor], reportingFailure: false)
        }
    }

    /// Downloads a photo that is in iCloud and not on this device, then reads its folder again so
    /// its thumbnail and metadata show.
    private func downloadIfInCloud(_ photo: PhotoReference, reportingFailure: Bool) {
        guard let listed = contents[photo.folder]?.photos.first(where: { $0.name == photo.name }),
              !listed.isMissing, !downloadingPhotos.contains(photo), listed.isInCloud,
              let url = url(ofPhoto: photo.name, in: photo.folder) else { return }
        downloadingPhotos.insert(photo)
        Task {
            let downloaded = await CloudDownload.download(url) { fraction in
                Task { @MainActor in
                    guard self.downloadingPhotos.contains(photo) else { return }
                    self.downloadProgress[photo] = fraction
                }
            }
            downloadingPhotos.remove(photo)
            downloadProgress[photo] = nil
            if downloaded, photo.folder == LinkedPhotoStore.folder {
                await load(photo.folder, force: true)
                // Edit waited for the original to read the camera's profiles and lens.
                // The edit was read before the original was here, without the crop or perspective
                // its camera saved; read it again unless it has been changed or saved since.
                if let edit = edits[photo], edit.sidecar == nil, edit.unsaved == nil,
                   edit.recipe == edit.cameraEdit, edit.history.recipe == edit.cameraEdit {
                    edits[photo] = nil
                }
                if browse.selectedPhoto == photo { openSelectedEdit() }
            } else if downloaded {
                refresh(photo.folder)
            } else if reportingFailure {
                errorMessage = photo.folder == LinkedPhotoStore.folder
                    ? "“\(displayName(of: photo))” couldn't be downloaded from Photos."
                    : "“\(displayName(of: photo))” couldn't be downloaded from iCloud."
            }
        }
    }
    /// The edits of photos opened in Edit since Proof started.
    public private(set) var edits: [PhotoReference: PhotoEdit] = [:]
    /// Thumbnails of photos edited since Proof started, showing their current edit. The grid and
    /// the filmstrip show these over the thumbnails they loaded.
    public private(set) var editedThumbnails: [PhotoReference: CGImage] = [:]

    /// Whether the edit renders `group`'s adjustments. Only edits saved while the inspector's cards
    /// had switches leave a group out (decision 0046).
    public func isOn(_ group: AdjustmentGroup) -> Bool {
        selectedEdit?.recipe.switchedOff.contains(group) != true
    }

    /// Puts back a group the edit was saved without, as its own undo step, so a change to it shows.
    public func switchOn(_ group: AdjustmentGroup) {
        showEdited()
        guard let photo = browse.selectedPhoto, edits[photo]?.recipe.switchedOff.contains(group) == true else { return }
        stepCommitter.cancel()
        commitEdit(of: photo)
        edits[photo]!.recipe.switchedOff.remove(group)
        commitEdit(of: photo)
    }

    /// A control is being dragged. The change becomes one undo step, and is saved, when it ends.
    public var isAdjusting = false {
        didSet {
            stepCommitter.cancel()
            if !isAdjusting, let photo = browse.selectedPhoto { commitEdit(of: photo) }
        }
    }
    /// The Distortion slider or a Transform slider is being dragged, which shows a grid over the photo.
    public var isAdjustingGeometry = false
    public var isInspectorShown = true
    /// The History panel on the leading side in Edit (#56).
    public var isHistoryShown = false
    /// The filmstrip under the photo in Edit (#159), remembered across launches.
    public var isFilmstripShown = UserDefaults.standard.object(forKey: Library.filmstripKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(isFilmstripShown, forKey: Self.filmstripKey) }
    }
    private static let filmstripKey = "filmstripShown"
    /// The color around the photo in Edit (#42), remembered across photos and launches.
    public var canvasColor = CanvasColor(stored: UserDefaults.standard.data(forKey: Library.canvasColorKey)) {
        didSet { UserDefaults.standard.set(canvasColor.encoded, forKey: Self.canvasColorKey) }
    }
    private static let canvasColorKey = "canvasColor"
    /// The Info panel beside the grid in Browse (#151).
    public var isInfoShown = false
    /// iPad and iPhone: the photo whose Info sheet is open, from its touch-and-hold menu (#233).
    public var infoSheetPhoto: PhotoReference?
    /// iPad and iPhone: Select in the toolbar is on, so a tap adds or removes a photo instead of
    /// opening it. It starts and ends with nothing selected, as in Photos, except when it ends by
    /// opening a photo, which stays selected.
    public var isSelectingPhotos = false {
        didSet {
            if isSelectingPhotos != oldValue, !isEditing { browse.selectedPhoto = nil }
            isSelectionFromKeyboard = false
        }
    }
    /// iPad with a keyboard: the arrow keys moved the selection in Browse, so the grid outlines it
    /// and the keyboard's commands act on it (#235). A tap on a photo, Select or Esc ends it.
    public var isSelectionFromKeyboard = false
    /// The Info panel's width when last open, so the grid can lay out for the width it will have
    /// once the panel has slid in or out.
    public var infoPanelWidth: CGFloat = 320
    /// The Mac's Info panel in Edit, which takes History's place beside the photo (#473). iPad has
    /// `infoSheetPhoto`.
    public var isEditInfoShown = false
    /// The inspector's tab on the Mac and iPad (#605): Looks the first time, then the one used last,
    /// from photo to photo and across launches.
    public var inspectorTab = UserDefaults.standard.string(forKey: Library.inspectorTabKey).flatMap(InspectorTab.init)
        ?? .looks {
        didSet {
            UserDefaults.standard.set(inspectorTab.rawValue, forKey: Self.inspectorTabKey)
            // Its button is under Color, so it isn't left open with nothing showing that it is.
            if inspectorTab != .color { isPickingWhiteBalance = false }
        }
    }
    private static let inspectorTabKey = "inspectorTab"

    /// Whether the inspector shows its tabs: in Edit, with no tool's controls in their place.
    var canShowInspectorTab: Bool {
        isEditing && !usesPhoneEditor && selectedEdit != nil && !isCropping && !isRemovingSpots && !isMasking
            && browse.selectedPhoto?.isEditable != false
    }

    /// Shows `tab` from its key or the menu bar, opening the inspector if it is hidden.
    func show(_ tab: InspectorTab) {
        guard canShowInspectorTab else { return }
        inspectorTab = tab
        isInspectorShown = true
    }

    /// How far the photo in Edit is zoomed and where; back to Fit for each photo and for the crop tool.
    public let zoom = CanvasZoom()
    /// The LUT library's names, for edits saved with a LUT (#467).
    public let looks = LookBrowser()
    /// Previews of the photo in Edit on each film stock, for the iPhone's Film sheet.
    public let filmPreviews = FilmPreviews()
    public var isChoosingFolder = false
    /// Kept apart from `isChoosingFolder`, which SwiftUI clears before the picker's result arrives.
    public private(set) var folderRequest: FolderRequest = .add
    public var errorMessage: String?
    /// The histogram of the latest render shown on the canvas, and the photo it was measured from.
    private var histogram: (url: URL, value: Histogram)?

    /// The histogram of the selected photo. Nil until its first render has been measured, so
    /// another photo's histogram is never shown in its place.
    public var selectedHistogram: Histogram? {
        guard let histogram, histogram.url == selectedPhotoURL else { return nil }
        return histogram.value
    }

    public func showHistogram(_ histogram: Histogram, of url: URL) {
        self.histogram = (url, histogram)
    }

    private let fileAccess: FileAccess?
    /// Photos linked from the Photos library (decision 0062). `nil` if its folders couldn't be made.
    public let linkedPhotos: LinkedPhotoStore?
    /// Saved export destinations (decision 0032). `nil` if their file couldn't be read.
    public let exportDestinations: ExportDestinations?
    private var metadataTask: Task<Void, Never>?
    private var allPhotosTask: Task<Void, Never>?
    /// Watches the available saved folders on local disks.
    private var watcher: FolderWatcher?
    /// Available saved locations on network volumes, which are rescanned instead of watched.
    private var networkLocations: Set<UUID> = []
    /// Commits a change made without a drag, such as a double-click reset, once the controls are idle.
    private let stepCommitter = StepCommitter()
    /// Saved locations Proof has asked once this session to grant again for writing.
    private var askedForWriteAccess: Set<UUID> = []
    /// Photos whose rating or flag was changed since the filter or folder last changed. They stay
    /// visible even if the filter no longer matches, so a photo doesn't vanish while it's rated. In
    /// Edit they stay only until another photo is shown.
    private var changedPhotos: Set<PhotoReference> = []
    /// Photos whose rating or flag couldn't be saved yet because their folder has a read-only grant.
    public private(set) var unsavedMetadata: Set<PhotoReference> = []
    /// The latest XMP write. Each waits for the one before, so quick changes land in order.
    private var metadataWrite: Task<Void, Never>?
    private static let selectionKey = "selectedFolder"

    private let platform: LibraryPlatform
    /// The touch drag the grid selects photos with (`LibraryPlatform.sidewaysDrag`).
    var sidewaysDrag: (@MainActor (AnyView, SidewaysDragActions) -> AnyView)? { platform.sidewaysDrag }
    /// The touch drag that moves a tone curve point (`LibraryPlatform.curvePointDrag`).
    var curvePointDrag: (@MainActor (AnyView, CurvePointDragActions) -> AnyView)? { platform.curvePointDrag }
    /// Whether Reduce Motion is on, for animations started outside a view's environment.
    var reducesMotion: Bool { platform.reducesMotion() }
    /// iPhone: a tap in the grid selects a photo rather than opening it (#292).
    public var tapSelectsPhoto: Bool { platform.tapSelectsPhoto() }
    /// An iPad window too narrow for the inspector, which has the iPhone's editor (#605). What the
    /// other editor has no controls for ends as the window changes; Crop, Spot Removal and Masks
    /// are in both and stay open.
    public var isWindowNarrow = false {
        didSet {
            guard isWindowNarrow != oldValue else { return }
            isPickingWhiteBalance = false
            isDrawingLevelLine = false
            isDrawingGuides = false
            finishSamplingWhiteBalance()
            // An open tool's controls are in the inspector once the window is wide.
            if !isWindowNarrow, isCropping || isRemovingSpots || isMasking { isInspectorShown = true }
        }
    }
    /// Edit is the iPhone's editor of a few tools rather than the inspector.
    public var usesPhoneEditor: Bool { tapSelectsPhoto || isWindowNarrow }
    /// The folder's name for Info where the system names it rather than by path (#274).
    func folderName(of folder: URL) -> String? { platform.folderName?(folder) }

    public init(platform: LibraryPlatform) {
        self.platform = platform
        fileAccess = try? FileAccess(storeURL: URL.applicationSupportDirectory
            .appendingPathComponent("Proof/locations.json"))
        if fileAccess == nil { errorMessage = "Proof couldn't load its saved folders." }
        exportDestinations = fileAccess.flatMap {
            try? ExportDestinations(storeURL: URL.applicationSupportDirectory
                .appendingPathComponent("Proof/export-destinations.json"), fileAccess: $0)
        }
        linkedPhotos = Self.makeLinkedPhotoStore(platform: platform)
        refreshLocations()
        observeSystem()
        refreshCards()
        looks.onChange = { [weak self] in self?.refreshEditedThumbnails() }
        // Before All Photos, the selection was saved as a folder reference.
        selection = UserDefaults.standard.data(forKey: Self.selectionKey).flatMap { data in
            (try? JSONDecoder().decode(SidebarItem.self, from: data))
                ?? (try? JSONDecoder().decode(FileReference.self, from: data)).map(SidebarItem.folder)
        }
        useCloudSidecarFolder()
    }

    private static func makeLinkedPhotoStore(platform: LibraryPlatform) -> LinkedPhotoStore {
        let support = URL.applicationSupportDirectory.appendingPathComponent("Proof")
        let store = LinkedPhotoStore(
            storeURL: support.appendingPathComponent("linked-photos.json"),
            originalsDirectory: URL.cachesDirectory.appendingPathComponent("Proof/Linked Originals", isDirectory: true),
            sidecarDirectory: support.appendingPathComponent("Photos Library", isDirectory: true),
            source: PhotosLibrarySource(makeThumbnail: platform.photosThumbnail))
        store.register()
        return store
    }

    /// Finds Proof's iCloud container off the main thread, as the system asks, and keeps linked
    /// photos' sidecars there; without iCloud they stay in Application Support on this device.
    /// Linked photos are listed only once the folder is known, so no sidecar is written to the
    /// wrong one.
    private func useCloudSidecarFolder() {
        guard let linkedPhotos else { return }
        Task {
            let folder = await Task.detached {
                let cloud = FileManager.default.url(forUbiquityContainerIdentifier: nil)?
                    .appendingPathComponent("Documents/Photos Library", isDirectory: true)
                let folder = cloud ?? linkedPhotos.sidecarDirectory
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return folder
            }.value
            linkedPhotos.useSidecarDirectory(folder)
            isSidecarFolderKnown = true
            await load(LinkedPhotoStore.folder, force: true)
            if selection?.isAcrossFolders == true { readAllPhotos() }
            if selection == .folder(LinkedPhotoStore.folder) { askForPhotosAccessIfNeeded() }
            linkSharedPhotos()
        }
    }

    public func status(of id: UUID) -> LocationStatus {
        statuses[id] ?? .missing
    }

    /// Whether Locate… is offered for a saved folder: one whose bookmark leads nowhere, and on iPad
    /// and iPhone also one that's offline or can't be read, since there a Files provider being
    /// connected often isn't something the person can see or fix, and choosing the folder again
    /// in the picker gives Proof a fresh grant (#324).
    public func offersLocate(_ id: UUID) -> Bool {
        switch status(of: id) {
        case .missing: true
        #if os(iOS)
        case .offline: true
        case .available: unreadable.contains(FileReference(locationID: id, relativePath: []))
        #else
        case .offline, .available: false
        #endif
        }
    }

    /// The selected folder's photos, or for All Photos every photo read so far under the available
    /// locations, in sidebar order.
    public var listedPhotos: [ListedPhoto] {
        switch selection {
        case .folder(let folder): ListedPhoto.photos(of: folder, in: contents)
        case .allPhotos, .filtered: allListedPhotos
        case nil: []
        }
    }

    /// Linked photos first, as the Photos Library row is above the saved folders.
    private var allListedPhotos: [ListedPhoto] {
        ListedPhoto.photos(of: LinkedPhotoStore.folder, in: contents)
            + availableRoots.flatMap { ListedPhoto.photos(under: $0, in: contents) }
    }

    /// The filter that applies: a filter row's narrowed by the toolbar's, or the toolbar's.
    public var activeFilter: FilterCriteria {
        selection?.filter.map { $0.criteria.narrowed(by: filter) } ?? filter
    }

    /// The listed photos that pass the filter.
    public var visiblePhotos: [ListedPhoto] {
        activeFilter.filter(listedPhotos, keeping: changedPhotos)
    }

    /// The stacks of `visiblePhotos`, such as a RAW and its JPEG (decision 0049).
    public var stackMarks: [PhotoReference: StackMark] { StackMark.marks(in: visiblePhotos) }

    /// The stacks opened since Proof started, by their first photo. Stacks start collapsed.
    public private(set) var openStacks: Set<PhotoReference> = []

    /// `visiblePhotos` without the photos hidden in collapsed stacks: what the grid and the
    /// filmstrip show, and what arrow keys and Select All move through.
    public var shownPhotos: [ListedPhoto] {
        StackMark.shown(visiblePhotos, marks: stackMarks, open: openStacks)
    }

    /// `shownPhotos` with the copies a collapsed stack hides, in order: what swiping in Edit on iPad
    /// and iPhone moves through (#538).
    public var swipedPhotos: [ListedPhoto] {
        StackMark.shownWithCopies(visiblePhotos, marks: stackMarks, open: openStacks)
    }

    /// The photos after `photo` in its stack, in order, when `photo` is the first photo of a
    /// collapsed stack; otherwise none.
    public func hiddenStackPhotos(of photo: PhotoReference) -> [PhotoReference] {
        let marks = stackMarks
        guard case .first = marks[photo], !openStacks.contains(photo) else { return [] }
        let visible = visiblePhotos
        guard let index = visible.firstIndex(where: { $0.id == photo }) else { return [] }
        return visible[(index + 1)...].prefix { marks[$0.id] == .member }.map(\.id)
    }

    /// Whether `photo` is the first photo of a stack, and that stack is open.
    public func isStackOpen(_ photo: PhotoReference) -> Bool { openStacks.contains(photo) }

    /// Opens or collapses the stack `photo` is in. Collapsing it selects its first photo in place
    /// of any it hides.
    public func toggleStack(of photo: PhotoReference) {
        let visible = visiblePhotos, marks = stackMarks
        guard let first = StackMark.first(of: photo, in: visible, marks: marks) else { return }
        if openStacks.remove(first) == nil {
            openStacks.insert(first)
            return
        }
        let shown = StackMark.shown(visible, marks: marks, open: openStacks)
        if let selected = browse.selectedPhoto, !shown.contains(where: { $0.id == selected }) {
            browse.selectedPhoto = first
        }
        browse.keep(only: shown)
    }

    /// How many photos read so far under the available locations each filter row matches.
    public var filterCounts: [PhotoFilter: Int] {
        PhotoFilter.counts(of: allListedPhotos.lazy.map(\.photo))
    }

    /// Saved locations All Photos leaves out because their drive isn't connected or they can't be found.
    public var unavailableLocations: [SavedLocation] {
        locations.filter { !isAvailable($0) }
    }

    private var availableRoots: [FileReference] {
        locations.filter(isAvailable)
            .map { FileReference(locationID: $0.id, relativePath: []) }
    }

    private func isAvailable(_ location: SavedLocation) -> Bool {
        isAvailable(location.id)
    }

    /// Linked photos are always available, though each may have to be downloaded.
    private func isAvailable(_ id: UUID) -> Bool {
        if id == LinkedPhotoStore.folder.locationID { return true }
        if case .available = status(of: id) { return true } else { return false }
    }

    /// A folder's name as the sidebar shows it: its own name, or the saved location's.
    public func name(of folder: FileReference) -> String {
        if folder == LinkedPhotoStore.folder { return Self.photosLibraryName }
        return folder.relativePath.last ?? locations.first { $0.id == folder.locationID }?.name ?? ""
    }

    public static let photosLibraryName = "Photos Library"

    /// The subfolders of `folder`, in Finder's order, once `folder` has been read.
    public func subfolders(of folder: FileReference) -> [FileReference] {
        FolderContents.subfolders(of: folder, in: contents)
    }

    /// Where a folder sits under its saved location, as in "NAS › Albums › Coast".
    public func path(of folder: FileReference) -> String {
        if folder == LinkedPhotoStore.folder { return Self.photosLibraryName }
        let location = locations.first { $0.id == folder.locationID }?.name
        return ([location].compactMap { $0 } + folder.relativePath).joined(separator: " › ")
    }

    /// Reads a folder off the main thread. Already-read folders are read again only when `force` is
    /// set. Where Proof can write, sidecars left behind by a renamed photo are renamed to follow it
    /// first, and edits whose sidecar changed on disk are reloaded after (decision 0007).
    public func load(_ folder: FileReference, force: Bool = false) async {
        guard force || contents[folder] == nil else { return }
        let read: FolderContents?
        if folder == LinkedPhotoStore.folder {
            guard let linkedPhotos else { return }
            read = await Task.detached { linkedPhotos.contents() }.value
        } else {
            guard let fileAccess, let url = fileAccess.url(for: folder) else { return }
            // Asking for access isn't worth it for relinking, so folders that can't be written are skipped.
            let canRelink = fileAccess.canWrite(to: url)
            read = await Task.detached {
                if canRelink { _ = try? Sidecar.relink(in: url) }
                return try? FolderContents.read(at: url)
            }.value
        }
        contents[folder] = (read ?? FolderContents(subfolders: [], photos: [])).keepingMetadata(from: contents[folder])
        if read == nil { unreadable.insert(folder) } else { unreadable.remove(folder) }
        if .folder(folder) == selection {
            browse.keep(only: visiblePhotos)
            readEmbeddedMetadata()
        }
        if force { await reloadChangedEdits(in: folder) }
    }

    /// Shows the edit now on disk for each photo in `folder` whose sidecar changed since Proof last
    /// read or wrote it, as one undo step. Proof's own writes match what it last wrote, so they
    /// change nothing. A photo with a change in progress, or one Proof couldn't save, keeps its
    /// edit: the most recent write wins, and that one hasn't been written yet.
    private func reloadChangedEdits(in folder: FileReference) async {
        for photo in edits.keys where photo.folder == folder {
            guard let url = url(ofPhoto: photo.name, in: photo.folder) else { continue }
            let read = await Task.detached { Result { try Sidecar.read(for: url) } }.value
            // Only this photo's part counts: a save of another copy changes the file too.
            guard case .success(let sidecar) = read, var edit = edits[photo], edit.unsaved == nil, edit.recipe == edit.history.recipe,
                  sidecar?.recipe(for: photo.copy) != edit.sidecar?.recipe(for: photo.copy) else { continue }
            // A copy deleted elsewhere keeps its edit in memory until the folder's listing drops it.
            if photo.copy != nil, sidecar?.recipe(for: photo.copy) == nil { continue }
            let recipe = sidecar?.recipe(for: photo.copy) ?? edit.cameraEdit
            edit.sidecar = sidecar
            edit.history.record(recipe, label: "Changed Elsewhere")
            edit.recipe = recipe
            edits[photo] = edit
            refreshThumbnail(of: photo, at: url)
        }
    }

    /// For All Photos and the filter rows, reads every folder under the available locations, one at
    /// a time and in sidebar order, so the grid fills in folder by folder. Folders the sidebar
    /// already read are not read again. Reading stops when another item is selected.
    private func readAllPhotos() {
        allPhotosTask?.cancel()
        isReadingAllPhotos = false
        guard selection?.isAcrossFolders == true else { return }
        isReadingAllPhotos = true
        let roots = availableRoots
        allPhotosTask = Task {
            await load(LinkedPhotoStore.folder)
            for root in roots { await loadTree(root) }
            guard !Task.isCancelled else { return }
            isReadingAllPhotos = false
            browse.keep(only: visiblePhotos)
            readEmbeddedMetadata()
        }
    }

    private func loadTree(_ folder: FileReference) async {
        guard !Task.isCancelled else { return }
        await load(folder)
        for subfolder in contents[folder]?.subfolders ?? [] {
            await loadTree(FileReference(locationID: folder.locationID, relativePath: folder.relativePath + [subfolder]))
        }
    }

    /// Reads ratings from inside the listed photos that have no XMP sidecar, folder by folder.
    /// Only what is selected is read, because the sidebar loads every visible folder and opening
    /// each photo on a NAS is slow.
    private func readEmbeddedMetadata() {
        metadataTask?.cancel()
        let shown = selection
        // Photos in iCloud would be downloaded to be read, so they wait until they are opened.
        let missing = Dictionary(grouping: listedPhotos.filter { $0.photo.metadata == nil && !$0.photo.isInCloud },
                                 by: \.folder)
        let folders = listedPhotos.map(\.folder).reduce(into: [FileReference]()) { order, folder in
            if missing[folder] != nil, order.last != folder { order.append(folder) }
        }
        guard !folders.isEmpty else { return }
        metadataTask = Task {
            for folder in folders {
                let photos = (missing[folder] ?? []).compactMap { photo in
                    url(ofPhoto: photo.name, in: folder).map { (name: photo.name, url: $0) }
                }
                for await batch in FolderContents.embeddedMetadata(of: photos) {
                    contents[folder]?.setMetadata(batch)
                    createSidecars(for: batch, in: folder)
                    if shown == selection { browse.keep(only: visiblePhotos) }
                }
                if Task.isCancelled { return }
            }
        }
    }

    /// Gives each photo whose embedded XMP holds a rating, flag or label a sidecar of its own, so
    /// a rating set in the camera reaches apps and devices that read only the sidecar (#485).
    /// Only where Proof can already write: browsing never asks for access. Linked photos are left
    /// out, since their sidecar folder may not be known yet. The writes queue behind rating
    /// changes one at a time, so a large import reaches iCloud gradually.
    private func createSidecars(for batch: [String: PhotoMetadata], in folder: FileReference) {
        for (name, metadata) in batch where metadata != .unrated {
            // A rating set in Proof while the folder was read has its own write queued.
            guard contents[folder]?.photos.first(where: { $0.name == name })?.metadata == metadata,
                  let url = url(ofPhoto: name, in: folder),
                  linkedPhotos?.sidecarPhotoURL(forOriginal: url) == nil,
                  fileAccess?.canWrite(to: url) == true
            else { continue }
            let previous = metadataWrite
            metadataWrite = Task {
                await previous?.value
                // Not reported: the person didn't ask for this write, and the rating still shows
                // from inside the photo.
                _ = await Task.detached { try? XMPSidecar.create(metadata, for: url) }.value
            }
        }
    }

    public var isEditing: Bool { browse.mode == .editing }

    /// What other apps recorded in XMP for the selected photo; `nil` until it has been read.
    public var selectedPhotoMetadata: PhotoMetadata? {
        browse.selectedPhoto.flatMap(metadata(of:))
    }

    /// Sets the stars of `photos`, every selected photo by default, and saves them to their XMP sidecars.
    public func setRating(_ rating: Int, of photos: [PhotoReference]? = nil) {
        changeMetadata(of: photos ?? Array(browse.selectedPhotos)) { $0.rating = rating }
    }

    /// Sets the flag of `photos`, every selected photo by default, and saves it to their XMP sidecars.
    public func setFlag(_ flag: PhotoMetadata.Flag, of photos: [PhotoReference]? = nil) {
        changeMetadata(of: photos ?? Array(browse.selectedPhotos)) { $0.flag = flag }
    }

    /// The rating all `photos` share, or `nil` when they differ.
    public func commonRating(of photos: [PhotoReference]) -> Int? {
        let ratings = Set(photos.map { metadata(of: $0)?.rating ?? 0 })
        return ratings.count == 1 ? ratings.first : nil
    }

    /// The flag all `photos` share, or `nil` when they differ.
    public func commonFlag(of photos: [PhotoReference]) -> PhotoMetadata.Flag? {
        let flags = Set(photos.map { metadata(of: $0)?.flag ?? .unflagged })
        return flags.count == 1 ? flags.first : nil
    }

    private func metadata(of photo: PhotoReference) -> PhotoMetadata? {
        guard let listing = listing(of: photo), let listed = contents[photo.folder]?.photos[listing.index] else { return nil }
        return listing.copy.map { listed.copies[$0].metadata } ?? listed.metadata
    }

    private func changeMetadata(of photos: [PhotoReference], _ change: (inout PhotoMetadata) -> Void) {
        for photo in photos {
            guard let listing = listing(of: photo) else { continue }
            var metadata = metadata(of: photo) ?? .unrated
            change(&metadata)
            if let copy = listing.copy {
                contents[photo.folder]?.photos[listing.index].copies[copy].metadata = metadata
            } else {
                contents[photo.folder]?.photos[listing.index].metadata = metadata
            }
            changedPhotos.insert(photo)
            saveMetadata(of: photo)
        }
    }

    /// Writes the photo's rating and flag to its XMP sidecar off the main thread (decision 0022),
    /// or a copy's to the `.proof` sidecar it is kept in (decision 0091).
    /// Without write access the change stays in memory, and is saved once the folder is granted.
    private func saveMetadata(of photo: PhotoReference) {
        guard let url = url(ofPhoto: photo.name, in: photo.folder), let metadata = metadata(of: photo) else { return }
        guard ensureCanWrite(nextTo: url) else {
            unsavedMetadata.insert(photo)
            return
        }
        unsavedMetadata.remove(photo)
        let previous = metadataWrite
        let copy = photo.copy
        metadataWrite = Task {
            await previous?.value
            let result = await Task.detached {
                if let copy {
                    try Sidecar.update(for: url) { contents in
                        if let index = contents.copies.firstIndex(where: { $0.id == copy }) { contents.copies[index].metadata = metadata }
                    }
                } else {
                    try XMPSidecar.save(metadata, for: url)
                }
            }.result
            if case .failure(let error) = result {
                errorMessage = "The rating and flag of “\(displayName(of: photo))” couldn't be saved. (\(error.localizedDescription))"
            }
        }
    }

    /// Mac: whether the photo's info is in view, in Browse's panel or Edit's.
    public var isShowingInfo: Bool {
        isEditing ? isEditInfoShown : isInfoShown
    }

    /// Shows or hides the photo's info, for ⌘I.
    public func toggleInfo() {
        if isEditing {
            isEditInfoShown.toggle()
        } else {
            isInfoShown.toggle()
        }
    }

    /// The photo the Info panel describes: the only selected one. With several selected it shows none.
    public var infoPhoto: PhotoReference? {
        browse.selectedPhotos.count == 1 ? browse.selectedPhotos.first : nil
    }

    /// Saves a photo's title, caption, keywords, creator, copyright and location to its XMP
    /// sidecar, after any rating or flag still being written to it. Returns whether it was saved.
    public func saveDescription(_ description: PhotoDescription, of photo: PhotoReference) async -> Bool {
        guard let url = url(ofPhoto: photo.name, in: photo.folder) else { return false }
        guard ensureCanWrite(nextTo: url) else {
            errorMessage = "The description of “\(displayName(of: photo))” couldn't be saved, because Proof can't write to its folder yet."
            return false
        }
        let metadata = metadata(of: photo) ?? .unrated
        let previous = metadataWrite
        let write = Task {
            await previous?.value
            let result = await Task.detached { try XMPSidecar.save(description, keeping: metadata, for: url) }.result
            if case .failure(let error) = result {
                errorMessage = "The description of “\(displayName(of: photo))” couldn't be saved. (\(error.localizedDescription))"
                return false
            }
            return true
        }
        metadataWrite = Task { _ = await write.value }
        return await write.value
    }

    // MARK: Edits

    /// The edit of the photo open in Edit.
    public var selectedEdit: PhotoEdit? {
        browse.selectedPhoto.flatMap { edits[$0] }
    }

    /// Changes the selected photo's edit. Outside a drag, the change is committed once the
    /// controls are idle, so a burst of key presses is one undo step.
    /// `label` names the step in the History panel, for a change whose sliders don't say what
    /// made it, such as Auto Tone. Without it the step says what changed.
    public func changeEdit(label: String? = nil, _ change: (inout EditRecipe) -> Void) {
        guard let photo = browse.selectedPhoto, edits[photo] != nil else { return }
        showEdited()
        let previous = edits[photo]!.recipe
        // Changed as a copy, so a change that reads the library, such as Size reading the photo's
        // size, doesn't read `edits` while it is being written, which stops the app.
        var recipe = previous
        change(&recipe)
        // The inspector and the iPhone's sheets have no switches, so a change to a group an edit
        // switched off switches it back on, in the same undo step (#535).
        recipe.switchedOff.subtract(recipe.switchedOffGroupsChanged(from: previous))
        edits[photo]!.recipe = recipe
        // A later change before the step is made gets the step named by what changed.
        pendingStepLabel = label
        stepCommitter.cancel()
        guard !isAdjusting else { return }
        stepCommitter.schedule { [weak self] in self?.commitEdit(of: photo) }
    }

    /// The name `changeEdit` was given for the step it is about to make.
    @ObservationIgnored private var pendingStepLabel: String?

    public var canUndoEdit: Bool {
        guard let edit = selectedEdit else { return false }
        return edit.history.canUndo || edit.recipe != edit.history.recipe
    }

    public var canRedoEdit: Bool {
        selectedEdit?.history.canRedo == true
    }

    public func undoEdit() {
        stepEdit { $0.undo() }
    }

    public func redoEdit() {
        stepEdit { $0.redo() }
    }

    /// Clicking a step in the History panel: the photo as it was then. Undo and Redo move on
    /// from there, and a new change drops the steps after it.
    public func goToHistoryStep(_ index: Int) {
        stepEdit { $0.go(to: index) }
    }

    private func stepEdit(_ step: (inout EditHistory) -> EditRecipe?) {
        guard let photo = browse.selectedPhoto else { return }
        commitEdit(of: photo)
        guard var edit = edits[photo], let recipe = step(&edit.history) else { return }
        showEdited()
        edit.recipe = recipe
        edits[photo] = edit
        save(photo)
    }

    // MARK: Copy and paste settings

    /// What Edit › Copy last took, kept until Proof quits.
    public private(set) var copiedSettings: CopiedSettings?
    /// The Copy Settings sheet is open.
    public var isChoosingSettingsToCopy = false
    /// Counts Copy Edits on iPad and iPhone, so each copy can be confirmed.
    public private(set) var editsCopiedCount = 0

    /// The selected photos in the order shown, for the menu bar's actions on the selection.
    public var selectedPhotosInOrder: [PhotoReference] {
        browse.selected(in: visiblePhotos)
    }

    /// The photos a right-click on `photo` acts on: the whole selection when the photo is in it,
    /// as in Finder, and otherwise only that photo.
    public func menuTargets(for photo: PhotoReference) -> [PhotoReference] {
        browse.selectedPhotos.contains(photo) ? selectedPhotosInOrder : [photo]
    }

    // MARK: Export

    public let exports = ExportQueue()
    /// The photos the export sheet is open for; empty while it is closed.
    public var photosToExport: [PhotoReference] = []

    /// One export at a time: its progress sheet stays open until it ends.
    public var canExport: Bool { !isCropping && !exports.isVisible && browse.selectedPhotos.contains(where: \.isEditable) }

    /// File › Export…: opens the export sheet for `photos`, every selected photo by default.
    public func requestExport(of photos: [PhotoReference]? = nil) {
        guard !isCropping, !exports.isVisible else { return }
        photosToExport = (photos ?? selectedPhotosInOrder).filter(\.isEditable)
    }

    /// Queues `photos` with the edits Proof has for them now; photos without one in memory are
    /// exported with their sidecar's.
    public func export(_ photos: [PhotoReference], settings: ExportSettings, to folder: URL) {
        exports.start(exportItems(photos), settings: settings, folder: folder)
        // The export sheet, if it is open, shows the export's progress instead.
        photosToExport = []
    }

    /// iPad and iPhone: queues `photos` for the share sheet, Save to Files or Photos.
    public func export(_ photos: [PhotoReference], settings: ExportSettings, delivery: ExportQueue.Delivery) {
        exports.start(exportItems(photos), settings: settings, delivery: delivery)
        photosToExport = []
    }

    /// The touch-and-hold menu's Export To on iPad and iPhone: exports `photos` right away with
    /// the last export's settings.
    public func export(_ photos: [PhotoReference]? = nil, delivery: ExportQueue.Delivery) {
        guard !isCropping, !exports.isVisible else { return }
        let photos = (photos ?? selectedPhotosInOrder).filter(\.isEditable)
        guard !photos.isEmpty else { return }
        export(photos, settings: .remembered(), delivery: delivery)
    }

    /// The photos with the edits Proof has for them now, saved first.
    private func exportItems(_ photos: [PhotoReference]) -> [ExportQueue.Item] {
        stepCommitter.cancel()
        for photo in photos where edits[photo] != nil { commitEdit(of: photo) }
        return photos.compactMap { photo in
            url(ofPhoto: photo.name, in: photo.folder).map {
                ExportQueue.Item(url: $0, recipe: edits[photo]?.recipe ?? listedRecipe(of: photo), rating: metadata(of: photo)?.rating ?? 0,
                                 copyName: copyName(of: photo))
            }
        }
    }

    /// A thumbnail of `photo` with the edit it would export with, for the export sheet's border preview.
    public func exportPreview(of photo: PhotoReference) async -> CGImage? {
        guard let url = url(ofPhoto: photo.name, in: photo.folder) else { return nil }
        let recipe = edits[photo]?.recipe ?? listedRecipe(of: photo)
        return await Task.detached {
            await ThumbnailCache.shared.thumbnail(for: url, edit: recipe ?? (try? Sidecar.read(for: url))??.recipe)
        }.value
    }

    /// File › Export To: exports `photos`, the selected photos by default, to a saved destination
    /// with its settings. When its folder can't be found, the export sheet opens on it instead, to
    /// show why and let the person choose the folder again.
    public func export(_ photos: [PhotoReference]? = nil, to destinationID: UUID) {
        guard !isCropping, !exports.isVisible, let destination = exportDestinations?.destination(destinationID) else { return }
        let photos = (photos ?? selectedPhotosInOrder).filter(\.isEditable)
        guard !photos.isEmpty else { return }
        UserDefaults.standard.set(destinationID.uuidString, forKey: ExportQueue.destinationKey)
        guard let folder = exportDestinations?.folder(of: destinationID) else {
            photosToExport = photos
            return
        }
        export(photos, settings: destination.settings, to: folder)
    }

    /// Copies from the photo Edit shows, in Browse too, or from a right-clicked photo.
    public var canCopySettings: Bool {
        !isCropping && browse.selectedPhoto?.isEditable == true && (!isEditing || selectedEdit != nil)
    }

    public var canPasteSettings: Bool {
        canCopySettings && copiedSettings != nil
    }

    /// The photo the Copy Settings sheet copies from.
    private var copySource: PhotoReference?

    /// Edit › Copy Settings…: opens the sheet for `photo`, the photo Edit shows by default, after
    /// reading its edit if it hasn't been opened.
    public func chooseSettingsToCopy(from photo: PhotoReference? = nil) {
        guard !isCropping, let photo = photo ?? browse.selectedPhoto, photo.isEditable, loadEdit(of: photo) else { return }
        copySource = photo
        isChoosingSettingsToCopy = true
    }

    /// Copy Edits on iPad and iPhone: copies the default items of `photo`, the photo Edit shows by
    /// default, with no sheet. Choosing the items is left to the Mac (#331).
    public func copyEdits(from photo: PhotoReference? = nil) {
        guard !isCropping, let photo = photo ?? browse.selectedPhoto, photo.isEditable, loadEdit(of: photo),
              let edit = edits[photo] else { return }
        copiedSettings = CopiedSettings(from: edit.recipe, items: SettingsItem.defaultItems)
        editsCopiedCount += 1
    }

    /// Copies `items` of the edit as the canvas shows it.
    public func copySettings(_ items: Set<SettingsItem>) {
        guard let photo = copySource ?? browse.selectedPhoto, let edit = edits[photo] else { return }
        copiedSettings = CopiedSettings(from: edit.recipe, items: items)
    }

    /// Edit › Paste: replaces the copied items of the edit of `photos`, every selected photo by
    /// default, as one undo step in each photo's own history, and saves them. When the photo in
    /// Edit is among them, it turns on the switches of the cards it changed.
    public func pasteSettings(to photos: [PhotoReference]? = nil) {
        guard !isCropping, let copied = copiedSettings else { return }
        let photos = photos ?? selectedPhotosInOrder
        stepCommitter.cancel()
        showEdited()
        var measuring: [PhotoReference] = []
        for photo in photos where photo.isEditable && loadEdit(of: photo) {
            if copied.uprightMode != nil {
                measuring.append(photo)
                continue
            }
            commitEdit(of: photo)
            edits[photo]!.recipe = edits[photo]!.recipe.pasting(copied)
            commitEdit(of: photo, label: "Paste Settings")
        }
        if !measuring.isEmpty { pasteUpright(copied, to: measuring) }
    }

    /// Photos waiting for Paste to find their lines for Upright.
    public private(set) var photosAwaitingUpright: Set<PhotoReference> = []
    /// Finds lines for pasted Upright, one photo after another, so the canvas's renderer stays free.
    @ObservationIgnored private var pasteRenderer: RAWRenderer?
    /// The latest paste finding lines; a later one waits for it, so steps keep their order.
    @ObservationIgnored private var uprightPasting: Task<Void, Never>?

    /// Pastes `copied` onto each of `photos` once its own lines are found, so Upright straightens
    /// each by what is in it (#534), as one undo step, as other pastes are. About a second a photo.
    private func pasteUpright(_ copied: CopiedSettings, to photos: [PhotoReference]) {
        photosAwaitingUpright.formUnion(photos)
        let previous = uprightPasting
        uprightPasting = Task {
            await previous?.value
            if pasteRenderer == nil { pasteRenderer = try? RAWRenderer() }
            var failed = 0
            for photo in photos {
                defer { photosAwaitingUpright.remove(photo) }
                guard loadEdit(of: photo), let recipe = edits[photo]?.recipe,
                      let url = url(ofPhoto: photo.name, in: photo.folder) else { continue }
                var found: (segments: [LineSegment], size: CGSize) = ([], .zero)
                do {
                    guard let pasteRenderer else { throw RAWRendererError.renderFailed }
                    try await pasteRenderer.open(url)
                    // With the pasted lens corrections, which change where lines run.
                    found = try await pasteRenderer.uprightSegments(recipe: recipe.pasting(copied))
                } catch {
                    failed += 1
                }
                // The edit may have changed while the lines were found.
                guard let current = edits[photo]?.recipe else { continue }
                commitEdit(of: photo)
                edits[photo]!.recipe = current.pasting(copied, segments: found.segments, size: found.size)
                commitEdit(of: photo, label: "Paste Settings")
            }
            if failed > 0 {
                errorMessage = failed == 1
                    ? "Upright couldn't look for lines in one photo, which kept its own Transform."
                    : "Upright couldn't look for lines in \(failed) photos, which kept their own Transform."
            }
        }
    }

    /// Those of `photos`, every selected photo by default, that have an edit to revert, whatever
    /// their undo history. Photos not opened since Proof started count when they have a sidecar.
    public func photosToRevert(among photos: [PhotoReference]? = nil) -> [PhotoReference] {
        guard !isCropping else { return [] }
        return (photos ?? selectedPhotosInOrder).filter { photo in
            if let edit = edits[photo] { return !edit.recipe.isAsShot(edit.cameraEdit) || edit.sidecar != nil }
            return contents[photo.folder]?.photos.first { $0.name == photo.name }?.isEdited == true
        }
    }

    /// The photos the revert confirmation is asking about.
    public private(set) var photosPendingRevert: [PhotoReference] = []
    /// Revert to Original asks first when it would revert more than one photo.
    public var isConfirmingRevert = false {
        didSet { if !isConfirmingRevert { photosPendingRevert = [] } }
    }

    /// Photo › Revert to Original, or the right-click menu's: reverts at once for one photo, and
    /// asks first for several.
    public func requestRevert(of photos: [PhotoReference]? = nil) {
        let photos = photosToRevert(among: photos)
        if photos.count > 1 {
            photosPendingRevert = photos
            isConfirmingRevert = true
        } else {
            revertEdit(of: photos)
        }
    }

    /// The confirmation's Revert button.
    public func revertPendingPhotos() {
        revertEdit(of: photosPendingRevert)
    }

    /// Returns the edit of each photo to the one it opens with, as one undo step in its own
    /// history, and deletes its sidecar (decision 0007). Undo writes the edit back as a new sidecar.
    private func revertEdit(of photos: [PhotoReference]) {
        stepCommitter.cancel()
        showEdited()
        for photo in photos where loadEdit(of: photo) {
            commitEdit(of: photo)
            guard var edit = edits[photo] else { continue }
            edit.history.record(edit.cameraEdit, label: "Revert")
            edit.recipe = edit.cameraEdit
            edits[photo] = edit
            save(photo, reverting: true)
        }
    }

    // MARK: Virtual copies

    /// Where `photo` is listed in its folder's contents: its photo's index, and for a copy, its
    /// place among the photo's copies. `nil` when it isn't listed.
    private func listing(of photo: PhotoReference) -> (index: Int, copy: Int?)? {
        guard let photos = contents[photo.folder]?.photos,
              let index = photos.firstIndex(where: { $0.name == photo.name }) else { return nil }
        guard let id = photo.copy else { return (index, nil) }
        return photos[index].copies.firstIndex { $0.id == id }.map { (index, $0) }
    }

    /// The listed copy `photo` is, `nil` for an original.
    private func listedCopy(_ photo: PhotoReference) -> (copy: VirtualCopy, place: Int)? {
        guard let listing = listing(of: photo), let place = listing.copy,
              let copy = contents[photo.folder]?.photos[listing.index].copies[place] else { return nil }
        return (copy, place)
    }

    /// The name a virtual copy is shown and exported with, `nil` for an original (decision 0091).
    public func copyName(of photo: PhotoReference) -> String? {
        listedCopy(photo).map { $0.copy.displayName(place: $0.place) }
    }

    /// `photo`'s versions: the photo itself, then its copies, in order.
    public func versions(of photo: PhotoReference) -> [PhotoReference] {
        guard let index = listing(of: photo.original)?.index, let listed = contents[photo.folder]?.photos[index] else { return [photo] }
        return [photo.original] + listed.copies.map { PhotoReference(folder: photo.folder, name: photo.name, copy: $0.id) }
    }

    /// Shows `photo`, one of the versions of the photo shown, opening its stack so the filmstrip
    /// and swipes reach it.
    public func showVersion(_ photo: PhotoReference) {
        if photo.copy != nil, let first = StackMark.first(of: photo, in: visiblePhotos, marks: stackMarks) { openStacks.insert(first) }
        browse.selectedPhoto = photo
    }

    /// The name `photo` would have without one given with Rename Copy.
    public func generatedCopyName(of photo: PhotoReference) -> String? {
        listedCopy(photo).map { listed in
            var copy = listed.copy
            copy.name = nil
            return copy.displayName(place: listed.place)
        }
    }

    /// The edit a photo or copy has on disk as Proof last listed it, for a copy not opened yet.
    private func listedRecipe(of photo: PhotoReference) -> EditRecipe? {
        listedCopy(photo)?.copy.recipe
    }

    /// Photo › Create Virtual Copy can act on `photo`.
    public func canCreateVirtualCopy(of photo: PhotoReference?) -> Bool {
        guard let photo, photo.isEditable, !isCropping, !isRemovingSpots, !isMasking else { return false }
        return listing(of: photo) != nil
    }

    /// Photo › Create Virtual Copy: adds a copy of the edit `photo` has now, the selected photo by
    /// default, after the photo's other copies, and selects it, so Edit shows it when open. Its
    /// stack opens to show it. The original file is never written to.
    public func createVirtualCopy(of photo: PhotoReference? = nil) {
        guard let photo = photo ?? browse.selectedPhoto, canCreateVirtualCopy(of: photo) else { return }
        stepCommitter.cancel()
        guard loadEdit(of: photo) else { return }
        commitEdit(of: photo)
        guard let edit = edits[photo] else { return }
        let copy = VirtualCopy(recipe: edit.history.recipe)
        guard changeSidecar(of: photo, asShot: edit.cameraEdit, failure: "A copy of “\(displayName(of: photo))” couldn't be made.",
                            { $0.copies.append(copy) }) else { return }
        let reference = PhotoReference(folder: photo.folder, name: photo.name, copy: copy.id)
        changedPhotos.insert(reference)
        if let image = editedThumbnails[photo] { editedThumbnails[reference] = image }
        if let first = StackMark.first(of: reference, in: visiblePhotos, marks: stackMarks) { openStacks.insert(first) }
        browse.selectedPhoto = reference
    }

    /// The copy Rename Copy is asking a name for.
    public var copyBeingRenamed: PhotoReference?

    /// The name given to `photo` with Rename Copy, or empty when it is named after its edit.
    public func givenName(of photo: PhotoReference) -> String {
        listedCopy(photo)?.copy.name ?? ""
    }

    /// Photo › Rename Copy: asks for a name for `photo`, the selected photo by default, when it is a copy.
    public func requestRenameCopy(_ photo: PhotoReference? = nil) {
        guard let photo = photo ?? browse.selectedPhoto, listedCopy(photo) != nil else { return }
        copyBeingRenamed = photo
    }

    /// Names the copy `name`. An empty name names it after its edit again.
    public func renameCopy(_ photo: PhotoReference, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = photo.copy, listedCopy(photo)?.copy.name ?? "" != name else { return }
        changeSidecar(of: photo, failure: "“\(displayName(of: photo))” couldn't be renamed.") { contents in
            if let index = contents.copies.firstIndex(where: { $0.id == id }) { contents.copies[index].name = name.isEmpty ? nil : name }
        }
    }

    /// The copy the delete confirmation is asking about.
    public private(set) var copyPendingDeletion: PhotoReference?
    public var isConfirmingCopyDeletion = false {
        didSet { if !isConfirmingCopyDeletion { copyPendingDeletion = nil } }
    }

    /// Photo › Delete Copy: asks before deleting `photo`, the selected photo by default, when it is a copy.
    public func requestDeleteCopy(_ photo: PhotoReference? = nil) {
        guard let photo = photo ?? browse.selectedPhoto, listedCopy(photo) != nil, !isCropping else { return }
        copyPendingDeletion = photo
        isConfirmingCopyDeletion = true
    }

    /// The confirmation's Delete button: removes the copy's edit, rating and flag, and nothing
    /// else. The selection moves to its original.
    public func deletePendingCopy() {
        guard let photo = copyPendingDeletion, let id = photo.copy else { return }
        stepCommitter.cancel()
        guard changeSidecar(of: photo, failure: "“\(displayName(of: photo))” couldn't be deleted.", {
            $0.copies.removeAll { $0.id == id }
        }) else { return }
        edits[photo] = nil
        editedThumbnails[photo] = nil
        openedPhotos.remove(photo)
        changedPhotos.remove(photo)
        if browse.selectedPhoto == photo { browse.selectedPhoto = photo.original }
        browse.keep(only: shownPhotos)
    }

    /// Photo › Make This the Original: swaps `photo`'s edit, rating and flag with its original's,
    /// so the original has the version chosen and the copy the one it had, and selects the
    /// original. The copy is named after its edit. Each keeps its own undo history.
    public func makeOriginal(_ photo: PhotoReference? = nil) {
        guard let photo = photo ?? browse.selectedPhoto, let id = photo.copy, listedCopy(photo) != nil, !isCropping else { return }
        let original = photo.original
        stepCommitter.cancel()
        guard loadEdit(of: original), loadEdit(of: photo) else { return }
        commitEdit(of: original)
        commitEdit(of: photo)
        let originalMetadata = metadata(of: original) ?? .unrated, copyMetadata = metadata(of: photo) ?? .unrated
        guard changeSidecar(of: photo, asShot: edits[original]?.cameraEdit ?? EditRecipe(),
                            failure: "“\(displayName(of: photo))” couldn't be made the original.", { contents in
            guard let index = contents.copies.firstIndex(where: { $0.id == id }) else { return }
            (contents.recipe, contents.copies[index].recipe) = (contents.copies[index].recipe, contents.recipe)
            contents.copies[index].metadata = PhotoMetadata(rating: originalMetadata.rating, flag: originalMetadata.flag)
            contents.copies[index].name = nil
        }) else { return }
        (edits[original], edits[photo]) = (edits[photo], edits[original])
        (editedThumbnails[original], editedThumbnails[photo]) = (editedThumbnails[photo], editedThumbnails[original])
        changeMetadata(of: [original]) {
            $0.rating = copyMetadata.rating
            $0.flag = copyMetadata.flag
        }
        if let index = listing(of: original)?.index { contents[original.folder]?.photos[index].isEdited = true }
        browse.selectedPhoto = original
    }

    /// Changes the `.proof` sidecar of `photo`'s original as it is on disk (`Sidecar.update`), and
    /// lists the copies it has afterward. Every edit of the photo in memory takes the sidecar now
    /// on disk, so the change isn't taken for one made elsewhere. Returns whether it was saved;
    /// when it wasn't, `errorMessage` begins with `failure`.
    @discardableResult
    private func changeSidecar(of photo: PhotoReference, asShot: EditRecipe = EditRecipe(), failure: String,
                               _ change: (inout Sidecar.Contents) -> Void) -> Bool {
        guard let url = url(ofPhoto: photo.name, in: photo.folder) else { return false }
        guard ensureCanWrite(nextTo: url) else {
            errorMessage = "\(failure) Proof doesn't have permission to save in its folder."
            return false
        }
        do {
            let sidecar = try Sidecar.update(for: url, asShot: edits[photo.original]?.cameraEdit ?? asShot, change)
            didWrite(sidecar, of: photo)
            return true
        } catch {
            errorMessage = "\(failure) (\(error.localizedDescription))"
            return false
        }
    }

    /// Takes `sidecar`, just written for `photo`'s original, as the one on disk: in each edit of the
    /// photo in memory, and in the listing of its copies.
    private func didWrite(_ sidecar: Sidecar?, of photo: PhotoReference) {
        for key in edits.keys where key.original == photo.original { edits[key]?.sidecar = sidecar }
        guard let index = listing(of: photo.original)?.index else { return }
        contents[photo.folder]?.photos[index].copies = sidecar?.copies ?? []
        contents[photo.folder]?.photos[index].isEdited = sidecar != nil
    }

    // MARK: Removing linked photos

    /// The window's undo manager, through which Browse's Undo puts removed photos back (#347):
    /// Edit › Undo on the Mac, ⌘Z and shaking on iPad and iPhone. Each app sets it from its window.
    /// Edit keeps its own undo history per photo, so opening Edit drops Browse's steps.
    @ObservationIgnored public weak var undoManager: UndoManager?
    /// Changes with Browse's undo steps, so menus follow them; `UndoManager` isn't observed.
    private var undoSteps = 0

    public var canUndoInBrowse: Bool {
        _ = undoSteps
        return !isEditing && undoManager?.canUndo == true
    }

    public var canRedoInBrowse: Bool {
        _ = undoSteps
        return !isEditing && undoManager?.canRedo == true
    }

    /// As in "Undo Remove from Proof".
    public var undoInBrowseTitle: String {
        _ = undoSteps
        return undoManager?.undoMenuItemTitle ?? "Undo"
    }

    public var redoInBrowseTitle: String {
        _ = undoSteps
        return undoManager?.redoMenuItemTitle ?? "Redo"
    }

    public func undoInBrowse() {
        guard canUndoInBrowse else { return }
        undoManager?.undo()
        undoSteps += 1
    }

    public func redoInBrowse() {
        guard canRedoInBrowse else { return }
        undoManager?.redo()
        undoSteps += 1
    }

    /// Whether Remove from Proof… applies to `photos`: all of them are linked from Photos, and
    /// Browse is showing. Edit is about the photo open in it.
    public func canRemoveFromProof(_ photos: [PhotoReference]) -> Bool {
        // A copy is deleted with Delete Copy; removing its photo would take every version.
        !isEditing && !photos.isEmpty && photos.allSatisfy { $0.folder == LinkedPhotoStore.folder && $0.copy == nil }
    }

    /// The photos the removal confirmation is asking about.
    public private(set) var photosPendingRemoval: [PhotoReference] = []
    public var isConfirmingRemoval = false {
        didSet { if !isConfirmingRemoval { photosPendingRemoval = [] } }
    }

    /// The menu item's title for `count` photos.
    public static func removeTitle(count: Int) -> String {
        count > 1 ? "Remove \(count) Photos from Proof…" : "Remove from Proof…"
    }

    /// Remove from Proof…: asks whether to remove the photos from Proof only, or delete them
    /// from Photos too.
    public func requestRemoval(of photos: [PhotoReference]? = nil) {
        let photos = photos ?? selectedPhotosInOrder
        guard canRemoveFromProof(photos) else { return }
        photosPendingRemoval = photos
        isConfirmingRemoval = true
    }

    /// Whether any of the photos being asked about is in this device's library, so Delete from
    /// Photos has something to delete there.
    public var canDeletePendingFromPhotos: Bool {
        guard let linkedPhotos else { return false }
        return pendingLinks.contains { !linkedPhotos.isMissing($0) }
    }

    private var pendingLinks: [LinkedPhoto] {
        photosPendingRemoval.compactMap { linkedPhotos?.link(named: $0.name) }
    }

    /// The confirmation's Remove from Proof: unlinks the photos and moves their sidecars to the
    /// Trash, as one undo step. Photos is unchanged.
    public func removePendingPhotos() {
        let photos = pendingLinks
        guard let linkedPhotos, !photos.isEmpty else { return }
        Task {
            let removed = await Task.detached { Result { try linkedPhotos.remove(photos) } }.value
            switch removed {
            case .success(let removal):
                registerUndo(of: removal)
            case .failure(let error):
                errorMessage = "Proof couldn't remove the photos. (\(error.localizedDescription))"
            }
            await didChangeLinks(photos)
        }
    }

    /// The confirmation's Delete from Photos: the system asks to delete the photos from Photos,
    /// and only when allowed are they removed from Proof too. They can't be put back with Undo;
    /// they are in Recently Deleted in Photos.
    public func deletePendingPhotosFromLibrary() {
        let photos = pendingLinks
        guard let linkedPhotos, !photos.isEmpty else { return }
        Task {
            do {
                try await linkedPhotos.deleteFromLibrary(photos)
            } catch let error as PHPhotosError where error.code == .userCancelled {
                return
            } catch {
                errorMessage = "Proof couldn't delete the photos. (\(error.localizedDescription))"
            }
            await didChangeLinks(photos)
        }
    }

    private func registerUndo(of removal: LinkedPhotoStore.Removal) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { library in
            library.registerRedo(of: removal.photos)
            library.restore(removal)
        }
        undoManager.setActionName("Remove from Proof")
        undoSteps += 1
    }

    private func registerRedo(of photos: [LinkedPhoto]) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { library in
            library.photosPendingRemoval = photos.map { PhotoReference(folder: LinkedPhotoStore.folder, name: $0.name) }
            library.removePendingPhotos()
            library.photosPendingRemoval = []
        }
        undoManager.setActionName("Remove from Proof")
    }

    private func restore(_ removal: LinkedPhotoStore.Removal) {
        guard let linkedPhotos else { return }
        Task {
            if case .failure(let error) = await Task.detached(operation: { Result { try linkedPhotos.restore(removal) } }).value {
                errorMessage = "Proof couldn't put the photos back. (\(error.localizedDescription))"
            }
            await didChangeLinks(removal.photos)
            let restored = Set(removal.photos.map(\.name))
            browse.selectAll(visiblePhotos.filter { $0.id.folder == LinkedPhotoStore.folder && restored.contains($0.id.name) })
        }
    }

    /// Lists linked photos again after some were removed or put back, forgetting what was read of
    /// their edits so a restored photo reads its sidecar anew.
    private func didChangeLinks(_ photos: [LinkedPhoto]) async {
        for photo in photos { edits[PhotoReference(folder: LinkedPhotoStore.folder, name: photo.name)] = nil }
        await load(LinkedPhotoStore.folder, force: true)
        browse.keep(only: visiblePhotos)
        undoSteps += 1
    }

    // MARK: Deleting photos in folders

    /// Whether Delete Photo… applies to `photos`: all of them are in folders, and Browse is showing.
    /// Linked photos have Remove from Proof…, and a selection of both kinds offers neither. A
    /// virtual copy has Delete Copy…, and counts here only when its original is selected too.
    public func canDeletePhotos(_ photos: [PhotoReference]) -> Bool {
        guard !isEditing, !photos.isEmpty, fileAccess != nil, !exports.isVisible else { return false }
        let selected = Set(photos)
        return photos.allSatisfy { $0.folder != LinkedPhotoStore.folder && ($0.copy == nil || selected.contains($0.original)) }
    }

    /// The menu item's title for `photos`. Copies aren't counted, as they go with their photo.
    public static func deleteTitle(_ photos: [PhotoReference]) -> String {
        let count = photos.count { $0.copy == nil }
        return count > 1 ? "Delete \(count) Photos…" : "Delete Photo…"
    }

    /// What the delete confirmation is asking about.
    public private(set) var pendingDeletion: PendingDeletion?
    public var isConfirmingDeletion = false {
        didSet { if !isConfirmingDeletion { pendingDeletion = nil } }
    }
    /// Photos to ask about again once their folder is granted for writing.
    private var photosAwaitingWriteAccess: [PhotoReference] = []
    /// Folders found to have no Trash only when a file was moved there.
    private var foldersWithoutTrash: Set<FileReference> = []

    /// Delete Photo…: asks before deleting `photos`, every selected photo by default, with their
    /// sidecars and the photos hidden in their collapsed stacks. A folder Proof can only read is
    /// asked for first, every time, since nothing can be kept in memory to do later.
    public func requestDeletion(of photos: [PhotoReference]? = nil) {
        let selected = photos ?? selectedPhotosInOrder
        guard canDeletePhotos(selected), let fileAccess else { return }
        let all = StackMark.deleted(with: Set(selected), in: visiblePhotos, marks: stackMarks, open: openStacks)
        for folder in Set(all.map(\.folder)) {
            guard let photo = all.first(where: { $0.folder == folder }), let url = url(ofPhoto: photo.name, in: folder),
                  !fileAccess.canWrite(to: url), let location = fileAccess.location(containing: url) else { continue }
            requestFolder(.grantWrite(location))
            photosAwaitingWriteAccess = selected
            return
        }
        Task { await confirmDeletion(of: all, hiddenCount: all.count - selected.count { $0.copy == nil }) }
    }

    /// Finds out which photos have no Trash to go to, then shows the confirmation.
    private func confirmDeletion(of photos: [PhotoReference], hiddenCount: Int) async {
        guard let first = photos.first else { return }
        let folders = Set(photos.map(\.folder)).compactMap { folder in
            photos.first { $0.folder == folder }.flatMap { url(ofPhoto: $0.name, in: folder) }
                .map { (folder, $0.deletingLastPathComponent()) }
        }
        let known = foldersWithoutTrash
        let permanent = await Task.detached {
            Set(folders.filter { known.contains($0.0) || !PhotoDeletion.hasTrash(for: $0.1) }.map(\.0))
        }.value
        let listed = photos.compactMap { photo in contents[photo.folder]?.photos.first { $0.name == photo.name } }
        pendingDeletion = PendingDeletion(photos: photos, name: displayName(of: first), hiddenCount: hiddenCount,
                                          copyCount: listed.reduce(0) { $0 + $1.copies.count }, permanentFolders: permanent,
                                          filtered: StackMark.hiddenByFilter(besides: photos, in: listedPhotos, visible: visiblePhotos))
        isConfirmingDeletion = true
    }

    /// The confirmation's Delete buttons, given what it asked about, since `pendingDeletion` is
    /// cleared as the confirmation closes. `includingFiltered` deletes the JPEG and HEIC photos the
    /// filter hides too. Photos that couldn't be deleted stay, and stay selected. If
    /// a folder turns out to have no Trash, its photos stay until the person confirms again.
    public func delete(_ pending: PendingDeletion, includingFiltered: Bool = false) {
        stepCommitter.cancel()
        let shownBefore = shownPhotos
        let batches = Dictionary(grouping: pending.photos + (includingFiltered ? pending.filtered : []), by: \.folder).compactMap { folder, photos in
            url(ofPhoto: photos[0].name, in: folder).map {
                (folder: folder, names: photos.map(\.name), url: $0.deletingLastPathComponent(),
                 permanently: pending.permanentFolders.contains(folder))
            }
        }
        // Queued with the rating writes: one still waiting would write a sidecar for a deleted photo.
        let previous = metadataWrite
        let deletion = Task {
            await previous?.value
            return await Task.detached {
                batches.map { ($0.folder, PhotoDeletion().delete($0.names, in: $0.url, permanently: $0.permanently)) }
            }.value
        }
        metadataWrite = Task { _ = await deletion.value }
        Task { await didDelete(await deletion.value, shownBefore: shownBefore) }
    }

    private func didDelete(_ results: [(folder: FileReference, result: PhotoDeletion.Result)], shownBefore: [ListedPhoto]) async {
        var deleted: Set<PhotoReference> = [], withoutTrash: [PhotoReference] = []
        var failures: [(photo: PhotoReference, reason: String)] = [], sidecarsLeft: [String] = []
        for (folder, result) in results {
            deleted.formUnion(result.deleted.map { PhotoReference(folder: folder, name: $0) })
            sidecarsLeft += result.sidecarsLeft
            for left in result.left {
                let photo = PhotoReference(folder: folder, name: left.name)
                switch left.reason {
                case .noTrash:
                    foldersWithoutTrash.insert(folder)
                    withoutTrash.append(photo)
                case .failed(let reason):
                    failures.append((photo, reason))
                }
            }
        }
        let next = browse.next(afterDeleting: deleted, in: shownBefore)
        let isSelectionDeleted = browse.selectedPhoto.map { deleted.contains($0.original) } ?? false
        forget(deleted)
        for folder in Set(deleted.map(\.folder)) {
            contents[folder]?.photos.removeAll { deleted.contains(PhotoReference(folder: folder, name: $0.name)) }
        }
        browse.keep(only: shownPhotos)
        // While selecting on iPad and iPhone, a photo ticked by Proof could be deleted by a second tap.
        if isSelectionDeleted, browse.selectedPhotos.isEmpty, !isSelectingPhotos { browse.selectedPhoto = next }
        for (folder, _) in results { await load(folder, force: true) }
        guard !failures.isEmpty || !sidecarsLeft.isEmpty || !withoutTrash.isEmpty else { return }
        // The confirmation is still closing when deleting fails at once, and iOS drops a dialog or
        // an alert shown meanwhile.
        try? await Task.sleep(for: .milliseconds(700))
        if let message = PendingDeletion.failureMessage(failures.map { (displayName(of: $0.photo), $0.reason) },
                                                        sidecarsLeft: sidecarsLeft) {
            errorMessage = message
        } else if !withoutTrash.isEmpty {
            await confirmDeletion(of: withoutTrash, hiddenCount: 0)
        }
    }

    /// Drops what Proof holds in memory of deleted photos and their copies, so a photo added later
    /// with the same name starts anew.
    private func forget(_ deleted: Set<PhotoReference>) {
        edits = edits.filter { !deleted.contains($0.key.original) }
        editedThumbnails = editedThumbnails.filter { !deleted.contains($0.key.original) }
        openedPhotos = openedPhotos.filter { !deleted.contains($0.original) }
        changedPhotos = changedPhotos.filter { !deleted.contains($0.original) }
        unsavedMetadata = unsavedMetadata.filter { !deleted.contains($0.original) }
        openStacks.subtract(deleted)
    }

    // MARK: Moving linked photos

    /// Whether Move to Folder… applies to `photos`: as Remove from Proof…, all linked and in Browse.
    public func canMoveToFolder(_ photos: [PhotoReference]) -> Bool {
        canRemoveFromProof(photos) && moving == nil
    }

    public static func moveTitle(count: Int) -> String {
        count > 1 ? "Move \(count) Photos to Folder…" : "Move to Folder…"
    }

    /// Move to Folder… (Mac): asks for the folder, then moves the photos there.
    public func requestMove(of photos: [PhotoReference]? = nil) {
        let photos = photos ?? selectedPhotosInOrder
        guard canMoveToFolder(photos) else { return }
        requestFolder(.moveLinked(photos))
    }

    /// A move under way or just finished, which the Mac shows in a sheet until Done.
    public struct Moving: Sendable {
        public var folderName: String
        public var total: Int
        public var fractionDone: Double = 0
        /// `nil` until the move ends.
        public var result: LinkedPhotoStore.Move?
        /// The names of the photos, as their files are named in the folder.
        public var skippedNames: [String] { result?.skipped.map(\.originalName) ?? [] }
        public var failedNames: [String] { result?.failed.map(\.originalName) ?? [] }
        public var movedCount: Int { result?.moved.count ?? 0 }
    }

    public var moving: Moving?

    /// Writes the photos to `folder` with their edits and ratings and unlinks them, then shows the
    /// folder in the sidebar, which `chose(_:)` has added to Proof if it wasn't there.
    private func move(_ photos: [PhotoReference], to folder: URL) {
        guard let linkedPhotos else { return }
        let links = photos.compactMap { linkedPhotos.link(named: $0.name) }
        guard !links.isEmpty else { return }
        for photo in photos where edits[photo] != nil { save(photo) }
        moving = Moving(folderName: folder.lastPathComponent, total: links.count)
        let pendingMetadata = metadataWrite
        Task {
            await pendingMetadata?.value
            // The picker's grant covers the folder even when it sits in a saved folder Proof
            // could only read.
            let accessing = folder.startAccessingSecurityScopedResource()
            let result = await Task.detached {
                await Result {
                    try await linkedPhotos.move(links, to: folder) { fraction in
                        Task { @MainActor in self.moving?.fractionDone = fraction }
                    }
                }
            }.value
            if accessing { folder.stopAccessingSecurityScopedResource() }
            switch result {
            case .success(let move):
                moving?.result = move
                moving?.fractionDone = 1
            case .failure(let error):
                moving = nil
                errorMessage = "Proof couldn't finish moving the photos. (\(error.localizedDescription))"
            }
            await didChangeLinks(links)
            if let reference = fileAccess?.reference(for: folder) {
                contents[reference] = nil
                selection = .folder(reference)
                await load(reference, force: true)
            }
        }
    }

    /// The moving sheet's Delete from Photos: the system asks to delete the moved photos from
    /// Photos, into Recently Deleted. Declining keeps them there.
    public func deleteMovedPhotosFromLibrary() {
        guard let linkedPhotos, let moved = moving?.result?.moved, !moved.isEmpty else { return }
        moving = nil
        Task {
            do {
                try await linkedPhotos.deleteMovedFromLibrary(moved)
            } catch let error as PHPhotosError where error.code == .userCancelled {
            } catch {
                errorMessage = "Proof couldn't delete the photos from Photos. (\(error.localizedDescription))"
            }
        }
    }

    // MARK: File to Archive

    /// File to Archive's sheet, while it is open (#585).
    public var archiving: ArchiveSession?

    private static let archiveKey = "archiveFolder"
    /// An archive picked in the sheet, saved only when the person files into it, so a wrong pick
    /// leaves nothing in the sidebar. Its access is held until then.
    private var pendingArchive: URL?
    private var isAccessingPendingArchive = false

    /// The archive's top folder, picked once. Inside a saved folder, or saved as one when picked.
    private var archiveFolder: FileReference? {
        get { UserDefaults.standard.data(forKey: Self.archiveKey).flatMap { try? JSONDecoder().decode(FileReference.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.archiveKey) }
    }

    /// Whether `folder` is the archive or inside it, where filing has nothing to do. A saved folder
    /// inside the archive counts too.
    public func isInArchive(_ folder: FileReference) -> Bool {
        guard let archiveFolder, locations.contains(where: { $0.id == archiveFolder.locationID }) else { return false }
        if archiveFolder.contains(folder) { return true }
        guard folder.locationID != archiveFolder.locationID, let archive = url(of: archiveFolder),
              let url = url(of: folder) else { return false }
        return url.standardizedFileURL.pathComponents.starts(with: archive.standardizedFileURL.pathComponents)
    }

    /// Whether File to Archive… applies to `photos`: photos in folders, none already in the archive.
    public func canFileToArchive(_ photos: [PhotoReference]) -> Bool {
        !isEditing && !photos.isEmpty && archiving == nil && fileAccess != nil
            && Set(photos.map(\.folder)).allSatisfy { $0 != LinkedPhotoStore.folder && !isInArchive($0) }
    }

    /// Whether File to Archive… applies to the photos directly in `folder`.
    public func canFileFolderToArchive(_ folder: FileReference) -> Bool {
        !isEditing && archiving == nil && fileAccess != nil && folder != LinkedPhotoStore.folder && !isInArchive(folder)
            && contents[folder]?.photos.isEmpty != true
    }

    /// File › File to Archive…: the selected photos, or the folder's when none is selected.
    public func requestFileToArchive(_ photos: [PhotoReference]? = nil) {
        let photos = photos ?? selectedPhotosInOrder
        if photos.isEmpty, let folder = selection?.folder {
            requestFileFolderToArchive(folder)
        } else if canFileToArchive(photos) {
            startArchiving(photos)
        }
    }

    /// A folder's File to Archive…, from the sidebar: the photos directly in it.
    public func requestFileFolderToArchive(_ folder: FileReference) {
        guard canFileFolderToArchive(folder) else { return }
        Task {
            await load(folder)
            let photos = (contents[folder]?.photos ?? []).map { PhotoReference(folder: folder, name: $0.name) }
            if canFileToArchive(photos) { startArchiving(photos) }
        }
    }

    public var canFileSelectionToArchive: Bool {
        let photos = selectedPhotosInOrder
        if photos.isEmpty, let folder = selection?.folder { return canFileFolderToArchive(folder) }
        return canFileToArchive(photos)
    }

    private func startArchiving(_ photos: [PhotoReference]) {
        guard let fileAccess else { return }
        // A virtual copy files with its photo, in the photo's `.proof` sidecar.
        var names: [FileReference: [String]] = [:]
        for photo in photos.map(\.original) where names[photo.folder]?.contains(photo.name) != true {
            names[photo.folder, default: []].append(photo.name)
        }
        for photo in photos where edits[photo] != nil { save(photo) }
        var sources: [(url: URL, reference: FileReference)] = []
        var canRemove = true
        for (folder, folderNames) in names {
            guard let photoURL = url(ofPhoto: folderNames[0], in: folder) else { continue }
            let url = photoURL.deletingLastPathComponent()
            sources.append((url, folder))
            canRemove = canRemove && ArchiveFiler.canRemoveOriginals(from: url) && fileAccess.canWrite(to: photoURL)
        }
        guard !sources.isEmpty else { return }
        let session = ArchiveSession(photoCount: names.values.reduce(0) { $0 + $1.count }, sources: sources,
                                     canRemoveOriginals: canRemove)
        archiving = session
        let reading = sources.map { source in (source.url, names[source.reference] ?? []) }
        Task {
            await pendingMetadataWrites()
            let items = await Task.detached { reading.flatMap { ArchiveItem.items(named: $0.1, in: $0.0) } }.value
            guard archiving === session else { return }
            session.items = items
            await checkArchive(for: session)
        }
    }

    private func pendingMetadataWrites() async {
        await metadataWrite?.value
    }

    /// The archive picked in the sheet. The Trash and recycle bins are refused; any other folder is
    /// saved, and shows in the sidebar.
    public func chooseArchive(_ url: URL) {
        guard let session = archiving, fileAccess != nil else { return }
        guard !ArchiveDestinationCheck.isInBin(url) else {
            session.refusal = "“\(url.lastPathComponent)” is in the Trash or a recycle bin, which holds old copies. Choose the archive’s folder."
            return
        }
        if let card = Card.containing(url) {
            session.refusal = "“\(url.lastPathComponent)” is on the memory card “\(card.name)”, and Proof never writes to a card. Choose the archive’s folder."
            return
        }
        releasePendingArchive()
        isAccessingPendingArchive = url.startAccessingSecurityScopedResource()
        pendingArchive = url
        session.refusal = nil
        Task { await checkArchive(for: session) }
    }

    private func releasePendingArchive() {
        if isAccessingPendingArchive { pendingArchive?.stopAccessingSecurityScopedResource() }
        isAccessingPendingArchive = false
        pendingArchive = nil
    }

    /// The archive the sheet files into: the one just picked, or the saved one. `nil` when none is
    /// picked; `url` is `nil` when the saved one isn't available.
    private var currentArchive: (name: String, url: URL?)? {
        if let pendingArchive { return (pendingArchive.lastPathComponent, pendingArchive) }
        // An archive whose saved folder was removed from the sidebar is picked again.
        guard let archiveFolder, locations.contains(where: { $0.id == archiveFolder.locationID }) else { return nil }
        let name = archiveFolder.relativePath.last ?? locations.first { $0.id == archiveFolder.locationID }?.name ?? ""
        return (name, url(of: archiveFolder))
    }

    /// Reads the archive's folders and every photo in it, then which of the session's photos are new.
    private func checkArchive(for session: ArchiveSession) async {
        guard let items = session.items else { return }
        guard let archive = currentArchive else {
            session.destinationName = nil
            return
        }
        session.destinationName = archive.name
        session.newItems = nil
        session.check = nil
        guard let url = archive.url else {
            session.check = .unavailable
            return
        }
        let cacheURL = Self.archiveIndexURL(for: url)
        let checked = await Task.detached {
            let layout = ArchiveLayout.read(at: url)
            let check = ArchiveDestinationCheck.check(url, layout: layout)
            var index = ArchiveIndex.read(at: url, keeping: ArchiveIndex.load(from: cacheURL))
            let new = items.filter { !index.contains($0, root: url) }
            try? index.save(to: cacheURL)
            return (layout, check, index, new)
        }.value
        guard archiving === session, currentArchive?.url == url else { return }
        session.layout = checked.0
        session.check = checked.1
        if checked.1 == .refused { return }
        session.index = checked.2
        session.newItems = checked.3
        session.archivedCount = items.count - checked.3.count
        if let card = session.card { updateCard(card.id) { $0.newCount = checked.3.count } }
        session.pattern = checked.0.detected?.pattern ?? session.pattern
        session.makeRows()
    }

    /// Where the index of the archive at `url` is kept, named for its path, which stays the same
    /// while a share is mounted at the same place.
    private static func archiveIndexURL(for url: URL) -> URL {
        let name = url.standardizedFileURL.path.replacingOccurrences(of: "/", with: "_")
        return URL.applicationSupportDirectory.appendingPathComponent("Proof/Archive/\(name).json")
    }

    /// The sheet's Copy or Move: files the new photos, then reads the folders again and shows the
    /// folder filed into.
    public func fileToArchive() {
        guard let session = archiving, session.isReady, let fileAccess else { return }
        if let pendingArchive {
            do {
                try fileAccess.add(pendingArchive)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            refreshLocations()
            archiveFolder = fileAccess.reference(for: pendingArchive)
            releasePendingArchive()
        }
        guard let archiveFolder, let root = url(of: archiveFolder) else { return }
        session.rememberRemoving()
        session.archiveURL = root
        let plan = session.plan
        let removing = session.removesOriginals && session.canRemoveOriginals
        session.phase = .filing(fractionDone: 0)
        Task {
            let result = await Task.detached {
                await ArchiveFiler().file(plan, into: root, removingOriginals: removing) { fraction in
                    Task { @MainActor in
                        if case .filing = session.phase { session.phase = .filing(fractionDone: fraction) }
                    }
                }
            }.value
            session.phase = .done(result)
            if var index = session.index {
                for (items, path) in plan {
                    for item in items where !result.left.contains(where: { $0.item == item }) { index.add(item, at: path) }
                }
                let cacheURL = Self.archiveIndexURL(for: root)
                await Task.detached { try? index.save(to: cacheURL) }.value
            }
            await didFile(result, from: session, into: archiveFolder)
        }
    }

    /// Reads the source folders and the archive's changed folders again, and shows the first folder filed into.
    private func didFile(_ result: ArchiveFiler.Result, from session: ArchiveSession, into archiveFolder: FileReference) async {
        for source in session.sources {
            for item in result.moved where item.folder == source.url {
                for name in item.files { edits[PhotoReference(folder: source.reference, name: name)] = nil }
            }
            await load(source.reference, force: true)
        }
        var changed: Set<FileReference> = [archiveFolder]
        for path in result.folders {
            // A path is empty when the photos went straight into the archive.
            for depth in stride(from: 1, to: path.count, by: 1) { changed.insert(FileReference(locationID: archiveFolder.locationID,
                                                                       relativePath: archiveFolder.relativePath + path.prefix(depth))) }
        }
        for folder in changed.sorted(by: { $0.relativePath.count < $1.relativePath.count }) {
            await load(folder, force: true)
        }
        if let first = result.folders.first, !first.isEmpty {
            let folder = FileReference(locationID: archiveFolder.locationID, relativePath: archiveFolder.relativePath + first)
            await load(folder, force: true)
            selection = .folder(folder)
        }
        browse.keep(only: visiblePhotos)
    }

    /// Cancel before filing, or Done after.
    public func endArchiving() {
        if case .filing = archiving?.phase { return }
        releasePendingArchive()
        let card = archiving?.card
        archiving = nil
        // The archive may be new, or have the photos just filed.
        if let card { Task { await count(card) } }
    }

    // MARK: Memory cards

    /// A memory card plugged in now, with what Proof knows of its photos (#586).
    public struct CardStatus: Identifiable {
        public let card: Card
        /// Whether the person has let Proof read the card.
        public var isAllowed = false
        /// Every photo on the card, once read.
        public var photoCount: Int?
        /// The photos not in the archive yet, once checked. `nil` with no archive chosen.
        public var newCount: Int?

        public var id: String { card.id }

        /// “86 new photos, 412 already archived”, or the photos on the card while there is no archive.
        public var countText: String? {
            guard let photoCount else { return nil }
            guard let newCount else { return photoCount == 1 ? "1 photo" : "\(photoCount) photos" }
            if newCount == 0 { return photoCount == 1 ? "Already archived" : "All \(photoCount) photos archived" }
            let new = newCount == 1 ? "1 new photo" : "\(newCount) new photos"
            return newCount == photoCount ? new : "\(new), \(photoCount - newCount) already archived"
        }

        /// The same, shorter, for a narrow sidebar: “86 new, 412 archived”.
        public var shortCountText: String? {
            guard let photoCount, let newCount, newCount != photoCount else { return countText }
            if newCount == 0 { return "All archived" }
            return "\(newCount) new, \(photoCount - newCount) archived"
        }

        /// Whether Import has anything to do, as far as is known.
        public var hasNewPhotos: Bool { newCount != 0 && photoCount != 0 }
    }

    public private(set) var cards: [CardStatus] = []
    /// Each allowed card's photos, read once while it is plugged in.
    private var cardItems: [Card.ID: [ArchiveItem]] = [:]
    /// The folder each plugged-in card was allowed through, held while the card is plugged in.
    private var cardAccess: [Card.ID: URL] = [:]

    private let cardGrants = CardGrants()

    /// Finds the cards plugged in now, and reads the photos of those the person allowed.
    private func refreshCards() {
        guard let volumes = platform.connectedVolumes?() else { return }
        let found = volumes.compactMap { Card.at($0) }
        for (id, url) in cardAccess where !found.contains(where: { $0.id == id }) {
            cardGrants.close(url)
            cardAccess[id] = nil
            cardItems[id] = nil
        }
        for card in found where cardAccess[card.id] == nil {
            cardAccess[card.id] = cardGrants.open(card)
        }
        cards = found.map { card in
            cards.first { $0.id == card.id } ?? CardStatus(card: card, isAllowed: cardAccess[card.id] != nil)
        }
        recountCards()
    }

    /// Counts each allowed card's new photos again, as when the archive's drive comes or goes or
    /// its folder is removed from the sidebar.
    private func recountCards() {
        for status in cards where status.isAllowed {
            Task { await count(status.card) }
        }
    }

    /// Keeps the folder the person chose on the card, and goes on to import from it.
    private func allow(_ card: Card, with url: URL) throws {
        guard let granted = try cardGrants.grant(card, url: url) else {
            errorMessage = "Choose “\(card.name)” to import from it."
            return
        }
        if let held = cardAccess[card.id] { cardGrants.close(held) }
        cardAccess[card.id] = granted
        cardItems[card.id] = nil
        updateCard(card.id) { $0.isAllowed = true }
        importCard(card)
    }

    private func updateCard(_ id: Card.ID, _ change: (inout CardStatus) -> Void) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        change(&cards[index])
    }

    /// The card's photos, read once.
    private func items(on card: Card) async -> [ArchiveItem]? {
        if let items = cardItems[card.id] { return items }
        guard let url = cardAccess[card.id] else { return nil }
        let items = await Task.detached { Card.items(in: url) }.value
        guard cardAccess[card.id] == url else { return nil }
        cardItems[card.id] = items
        updateCard(card.id) { $0.photoCount = items.count }
        return items
    }

    /// Reads the card's photos and how many of them the archive doesn't have yet.
    private func count(_ card: Card) async {
        guard let items = await items(on: card) else { return }
        guard let archive = currentArchive, let root = archive.url else {
            updateCard(card.id) { $0.newCount = nil }
            return
        }
        let cacheURL = Self.archiveIndexURL(for: root)
        let newCount = await Task.detached {
            var index = ArchiveIndex.read(at: root, keeping: ArchiveIndex.load(from: cacheURL))
            let count = items.filter { !index.contains($0, root: root) }.count
            try? index.save(to: cacheURL)
            return count
        }.value
        updateCard(card.id) { $0.newCount = newCount }
    }

    public var canImportCards: Bool { !isEditing && archiving == nil && fileAccess != nil }

    /// The card's Import: File to Archive's sheet for the photos on the card not yet archived. The
    /// first time, the person allows Proof to read the card.
    public func importCard(_ card: Card) {
        guard canImportCards else { return }
        guard cardAccess[card.id] != nil else {
            requestFolder(.allowCard(card))
            return
        }
        let session = ArchiveSession(photoCount: cardItems[card.id]?.count ?? 0, sources: [],
                                     canRemoveOriginals: false, card: card)
        archiving = session
        Task {
            guard let items = await items(on: card), archiving === session else { return }
            session.photoCount = items.count
            session.items = items
            await checkArchive(for: session)
        }
    }

    /// Photo › Show Original (backslash): the photo without its edit, to compare. Any change to
    /// the edit, and the crop tool and eyedropper, show the edited photo again, so a change is
    /// never made out of sight.
    public func toggleOriginal() {
        guard isEditing, !isCropping, !isPickingWhiteBalance, !isSamplingWhiteBalance, !isRemovingSpots, !isMasking,
              selectedEdit != nil else { return }
        browse.toggleOriginal()
    }

    private func showEdited() {
        if browse.isShowingOriginal { browse.showEdited() }
    }

    /// Reads the photo's sidecar, and the settings its camera saved in the file, the first time it
    /// is opened in Edit, or copied from, pasted to or reverted in Browse. Later the edit and its undo history are kept in memory. Returns
    /// whether the photo has an edit in `edits`; a photo whose file can't be found has none.
    @discardableResult private func loadEdit(of photo: PhotoReference) -> Bool {
        if edits[photo] != nil { return true }
        guard let url = url(ofPhoto: photo.name, in: photo.folder) else { return false }
        do {
            let sidecar = try Sidecar.read(for: url)
            let cameraEdit = EditRecipe(asShot: CameraSettings(contentsOf: url))
            // A copy deleted on another device has no edit to open.
            if photo.copy != nil, sidecar?.recipe(for: photo.copy) == nil { return false }
            let recipe = sidecar?.recipe(for: photo.copy) ?? cameraEdit
            edits[photo] = PhotoEdit(recipe: recipe, history: EditHistory(recipe, original: cameraEdit), sidecar: sidecar, cameraEdit: cameraEdit,
                                     isRAW: photo.isRAW)
        } catch {
            edits[photo] = PhotoEdit(recipe: EditRecipe(), history: EditHistory(EditRecipe()), unsaved: .unreadable,
                                     isRAW: photo.isRAW)
        }
        return true
    }

    /// A click on a thumbnail in the grid or the filmstrip: ⌘ adds or removes the photo, ⇧ selects
    /// a range, and a plain click selects only that photo.
    public func click(_ photo: PhotoReference, in photos: [ListedPhoto]) {
        let modifiers = platform.clickModifiers()
        if modifiers.contains(.command) {
            browse.toggle(photo, in: photos)
        } else if modifiers.contains(.shift) {
            browse.extend(to: photo, in: photos)
        } else {
            browse.selectedPhoto = photo
        }
    }

    /// ⌘A selects the photos shown in the grid or the filmstrip.
    public var canSelectPhotos: Bool {
        selection != nil && !isCropping && !visiblePhotos.isEmpty
    }

    /// Edit › Deselect All: in Browse, deselects every photo; in Edit, all but the photo shown.
    public func deselectAll() {
        if isEditing { browse.selectOnlyCurrent() } else { browse.selectedPhoto = nil }
    }

    /// Photos whose camera details have been read, which happens the first time Edit shows them.
    private var openedPhotos: Set<PhotoReference> = []

    /// Opens the photo Edit shows: reads its edit, and what the camera recorded, the first time.
    private func openSelectedEdit() {
        guard isEditing, let photo = browse.selectedPhoto, photo.isEditable, let url = selectedPhotoURL,
              !openedPhotos.contains(photo), loadEdit(of: photo) else { return }
        // A linked photo's original isn't on the device until its download ends, which opens it
        // again to read what the camera recorded.
        if photo.folder == LinkedPhotoStore.folder, isSelectedPhotoInCloud { return }
        openedPhotos.insert(photo)
        // Off the main thread: it opens the RAW file, which can be slow on a network volume.
        Task {
            let (profiles, cameraLens, settings) = await Task.detached {
                (CameraProfiles.of(url), CameraLens.of(url), CaptureSettings.read(from: url))
            }.value
            edits[photo]?.profiles = profiles
            edits[photo]?.cameraLens = cameraLens
            edits[photo]?.captureSettings = settings
        }
    }

    // MARK: Spot Removal

    /// The Spot Removal tool is open: a click on the photo covers a spot, such as sensor dust.
    public private(set) var isRemovingSpots = false
    /// The spot the tool's controls change and Delete removes, by its place in the recipe's `spots`.
    public var selectedSpot: Int?
    /// The mode, size, feather and opacity the next spot gets: the last ones set, as in Lightroom.
    public private(set) var nextSpot = Spot(x: 0, y: 0, sourceX: 0, sourceY: 0)
    /// A source is being looked for, for the spot at this place in `spots`.
    public private(set) var findingSourceFor: Int?
    /// Size or Feather is being dragged: the photo shows the area the spot covers, tinted as a
    /// mask's overlay is, so its size and edge can be seen before a spot is placed.
    public var isPreviewingSpot = false

    /// Opens or closes the Spot Removal tool.
    public func toggleSpotRemoval() {
        if isRemovingSpots {
            finishRemovingSpots()
            return
        }
        guard isEditing, !isCropping, selectedEdit != nil else { return }
        showEdited()
        isPickingWhiteBalance = false
        isDrawingGuides = false
        finishMasking()
        selectedSpot = nil
        isRemovingSpots = true
    }

    public func finishRemovingSpots() {
        isRemovingSpots = false
        selectedSpot = nil
        isPreviewingSpot = false
    }

    /// The spot the controls show: the selected one, or the settings the next one gets.
    public var shownSpot: Spot {
        selectedSpot.flatMap { index in selectedEdit?.recipe.spots.indices.contains(index) == true
            ? selectedEdit?.recipe.spots[index] : nil } ?? nextSpot
    }

    /// Selects the spot at `index`, or none. The next spot takes its settings, but not a stroke's path.
    public func selectSpot(_ index: Int?) {
        selectedSpot = index
        if let index, let spots = selectedEdit?.recipe.spots, spots.indices.contains(index) {
            nextSpot = spots[index]
            nextSpot.points = []
        }
    }

    /// Changes the selected spot's settings, and the next spot's.
    public func changeSpot(_ change: (inout Spot) -> Void) {
        change(&nextSpot)
        nextSpot.points = []
        guard let index = selectedSpot else { return }
        changeEdit { recipe in
            guard recipe.spots.indices.contains(index) else { return }
            change(&recipe.spots[index])
        }
    }

    /// Covers a spot at `center`, in `Spot`'s coordinates, with the next spot's settings, and
    /// selects it. It shows at once, taking from beside it; the source Proof chooses replaces that
    /// when it has been found, in the same undo step.
    public func addSpot(at center: CGPoint, with renderer: RAWRenderer) async {
        guard let photo = browse.selectedPhoto, let url = selectedPhotoURL, let size = selectedEdit?.size else { return }
        var spot = nextSpot
        spot.center = center
        spot.source = Self.besideSpot(center: center, radius: spot.radius, photoSize: size)
        changeEdit { $0.addSpot(spot) }
        guard let index = selectedEdit?.recipe.spots.indices.last, let recipe = selectedEdit?.recipe else { return }
        selectedSpot = index
        // Held until the source is in, so adding a spot is one step.
        stepCommitter.cancel()
        findingSourceFor = index
        defer { if findingSourceFor == index { findingSourceFor = nil } }
        var before = recipe
        before.spots.removeLast()
        let found: CGPoint?
        do {
            try await renderer.open(url)
            found = try await renderer.spotSource(center: center, radius: spot.radius, mode: spot.mode, recipe: before)
        } catch {
            found = nil
        }
        // The spot keeps the source beside it if it was moved, removed or replaced meanwhile.
        guard browse.selectedPhoto == photo, let found else {
            if browse.selectedPhoto == photo { changeEdit { _ in } }
            return
        }
        changeEdit { recipe in
            guard recipe.spots.indices.contains(index), recipe.spots[index] == spot else { return }
            recipe.spots[index].source = found
        }
    }

    /// Starts painting a stroke at `point`, in `Spot`'s coordinates, with the next spot's settings,
    /// and selects it. It takes from itself, changing nothing, until it is finished.
    public func beginStroke(at point: CGPoint) {
        guard selectedEdit != nil else { return }
        var spot = nextSpot
        spot.center = point
        spot.source = point
        spot.points = [point.x, point.y]
        // Painting, and choosing the source after it, is one undo step.
        isAdjusting = true
        changeEdit { $0.addSpot(spot) }
        selectedSpot = selectedEdit?.recipe.spots.indices.last
    }

    /// Adds `point` to the stroke being painted, the selected spot.
    public func extendStroke(to point: CGPoint) {
        guard let index = selectedSpot else { return }
        changeEdit { recipe in
            guard recipe.spots.indices.contains(index), !recipe.spots[index].points.isEmpty else { return }
            recipe.spots[index].append(point)
        }
    }

    /// Finishes the stroke being painted: it takes from beside it at once, then from the area
    /// Proof chooses when that has been found, in the same undo step. A stroke too short to be
    /// one becomes a circle.
    public func finishStroke(with renderer: RAWRenderer) async {
        defer { isAdjusting = false }
        guard let photo = browse.selectedPhoto, let url = selectedPhotoURL, let size = selectedEdit?.size,
              let index = selectedSpot, let recipe = selectedEdit?.recipe, recipe.spots.indices.contains(index)
        else { return }
        var spot = recipe.spots[index].smoothedStroke(photoSize: size)
        if !spot.isStroke { spot.points = [] }
        spot.source = Self.besideStroke(spot, photoSize: size)
        changeEdit { $0.spots[index] = spot }
        findingSourceFor = index
        defer { if findingSourceFor == index { findingSourceFor = nil } }
        var before = recipe
        before.spots.remove(at: index)
        let found: CGPoint?
        do {
            try await renderer.open(url)
            found = try await renderer.spotSource(center: spot.center, radius: spot.radius, mode: spot.mode,
                                                  path: spot.path, recipe: before)
        } catch {
            found = nil
        }
        guard browse.selectedPhoto == photo, let found else { return }
        changeEdit { recipe in
            guard recipe.spots.indices.contains(index), recipe.spots[index] == spot else { return }
            recipe.spots[index].source = found
        }
    }

    /// Off to the side of the stroke, square to the line from its first point to its last, as
    /// far as Proof's own choice at its nearest; a circle as `besideSpot` places it.
    public static func besideStroke(_ spot: Spot, photoSize: CGSize) -> CGPoint {
        let path = spot.path
        guard spot.isStroke, let first = path.first, let last = path.last else {
            return besideSpot(center: spot.center, radius: spot.radius, photoSize: photoSize)
        }
        let width = max(photoSize.width, 1), height = max(photoSize.height, 1), long = max(width, height)
        // In pixels of the photo, so the turn is square on the photo.
        let dx = (last.x - first.x) * width, dy = (last.y - first.y) * height
        let length = hypot(dx, dy)
        let across = spot.radius * 2.4 * long
        let nx = length > 0 ? -dy / length : 0, ny = length > 0 ? dx / length : 1
        let side = CGPoint(x: spot.center.x + nx * across / width, y: spot.center.y + ny * across / height)
        // The other side when that one is off the photo.
        guard (0...1).contains(side.x), (0...1).contains(side.y) else {
            return CGPoint(x: spot.center.x - nx * across / width, y: spot.center.y - ny * across / height)
        }
        return side
    }

    /// The same distance away as Proof's own choice at its nearest, to the right or, near the
    /// photo's right edge, to the left.
    public static func besideSpot(center: CGPoint, radius: Double, photoSize: CGSize) -> CGPoint {
        let across = radius * 2.4 * max(photoSize.width, photoSize.height) / max(photoSize.width, 1)
        let x = center.x + across + radius <= 1 ? center.x + across : center.x - across
        return CGPoint(x: x, y: center.y)
    }

    /// Moves the spot at `index`, keeping its source where it was, or its source alone.
    public func moveSpot(at index: Int, to center: CGPoint? = nil, source: CGPoint? = nil) {
        changeEdit { recipe in
            guard recipe.spots.indices.contains(index) else { return }
            if let center { recipe.spots[index].center = center }
            if let source { recipe.spots[index].source = source }
        }
    }

    /// Takes back a press on the tool that a second finger turned into a zoom: the stroke it was
    /// painting or the spot it was moving. The spots return to `spots`, with no undo step.
    public func cancelSpotPress(restoring spots: [Spot], selected: Int?) {
        changeEdit { $0.spots = spots }
        selectedSpot = selected
        isAdjusting = false
    }

    public func removeSpot(at index: Int) {
        selectedSpot = nil
        changeEdit { recipe in
            guard recipe.spots.indices.contains(index) else { return }
            recipe.spots.remove(at: index)
        }
    }

    public func clearSpots() {
        selectedSpot = nil
        changeEdit { $0.spots = [] }
    }

    // MARK: Masks

    /// The Masks tool is open: the inspector lists the photo's masks and the photo shows the
    /// selected one's handles.
    public private(set) var isMasking = false
    /// The layer the tool's adjustments change and Delete removes, by its place in the recipe's `layers`.
    public var selectedLayer: Int? {
        didSet {
            if selectedLayer != oldValue {
                selectedMask = 0
                pickingFor = nil
                selectedSample = nil
            }
        }
    }
    /// The mask of the selected layer whose shape the tool's controls change, by its place in the layer.
    public private(set) var selectedMask = 0 {
        didSet {
            if selectedMask != oldValue {
                pickingFor = nil
                selectedSample = nil
            }
        }
    }
    /// A color picked for a color range, selected by clicking its swatch: the eyedropper then
    /// picks again in its place, and Delete removes it.
    public private(set) var selectedSample: SampleID?

    /// Selects one of a color range's colors, or with the same one selected, none.
    public func selectSample(_ id: SampleID) {
        selectedSample = selectedSample == id ? nil : id
    }

    /// Removes one of a color range's picked colors.
    public func removeSample(_ id: SampleID) {
        if selectedSample?.mask == id.mask { selectedSample = nil }
        changeMask(id.mask) { mask in
            guard case var .color(range) = mask.shape, range.samples.indices.contains(id.index) else { return }
            range.samples.remove(at: id.index)
            mask.shape = .color(range)
        }
    }
    /// Tints the selected mask red on the photo (O).
    public var showsMaskOverlay = false
    /// The size, feather and flow of the next brush stroke, as last set.
    public var nextStroke = BrushStroke()
    /// The brush takes away from the mask rather than adding to it. Option inverts it while held.
    public var isErasing = false
    /// Vision is looking for the subject, for a new Subject mask.
    public private(set) var isFindingSubject = false
    /// The range mask a click or tap on the photo picks a color or brightness for: the selected
    /// mask, or one of the selected layer's limits.
    public private(set) var pickingFor: MaskID?

    /// A click or tap on the photo picks a color or brightness. Turned on, it picks for the
    /// selected mask when that is a range, and otherwise for the selected layer's color limit.
    public var isPickingMaskColor: Bool {
        get { pickingFor != nil }
        set {
            guard newValue else { pickingFor = nil; return }
            guard let id = selectedMaskID, let layer = shownLayer else { return }
            switch layer.masks[id.mask].shape {
            case .color, .luminance:
                pickingFor = id
                return
            default:
                pickingFor = layer.limit(.color).map { MaskID(layer: id.layer, mask: $0) }
            }
        }
    }

    /// Starts or stops picking for the range mask `id`.
    public func togglePickingColor(for id: MaskID) {
        pickingFor = pickingFor == id ? nil : id
    }

    public var layers: [Layer] { selectedEdit?.recipe.layers ?? [] }

    public var shownLayer: Layer? {
        selectedLayer.flatMap { layers.indices.contains($0) ? layers[$0] : nil }
    }

    /// The selected mask, within the selected layer.
    public var selectedMaskID: MaskID? {
        guard let layer = selectedLayer, let shown = shownLayer, shown.masks.indices.contains(selectedMask) else { return nil }
        return MaskID(layer: layer, mask: selectedMask)
    }

    public var shownMask: Mask? {
        selectedMaskID.map { layers[$0.layer].masks[$0.mask] }
    }

    /// The layer the canvas tints red: the selected one, while Show Overlay is on. A new mask
    /// turns it on, so the mask can be seen as it is drawn, and moving one of the layer's
    /// sliders turns it off, so the change can be seen.
    public var overlaidLayer: Int? {
        guard isMasking, showsMaskOverlay, let index = selectedLayer, shownLayer != nil else { return nil }
        return index
    }

    /// Opens or closes the Masks tool.
    public func toggleMasks() {
        if isMasking {
            finishMasking()
            return
        }
        guard isEditing, !isCropping, selectedEdit != nil else { return }
        showEdited()
        isPickingWhiteBalance = false
        isDrawingGuides = false
        finishRemovingSpots()
        selectedLayer = layers.indices.last
        isMasking = true
    }

    public func finishMasking() {
        isMasking = false
        pickingFor = nil
        selectedSample = nil
        selectedLayer = nil
    }

    /// Adds a new mask and selects it: as a new layer, or with `operation`, to the selected layer.
    /// A gradient appears at once where it is most often wanted, to move and shape on the photo:
    /// a linear one fading down from the top, over the sky, and a radial one in the middle. A
    /// brush mask is empty, to paint on. A subject mask is added once Vision has found the
    /// subject. A luminance range covers the brighter half, and a color range nothing until a
    /// color is picked, so the color picker opens.
    public func addMask(_ kind: Mask.Kind, operation: Mask.Operation? = nil, with renderer: RAWRenderer?) async {
        let shape: Mask.Shape
        switch kind {
        case .linear:
            shape = .linear(LinearMask(start: CGPoint(x: 0.5, y: 0), end: CGPoint(x: 0.5, y: 0.4)))
        case .radial:
            let size = selectedEdit?.size ?? CGSize(width: 3, height: 2)
            let short = min(size.width, size.height) / max(size.width, size.height, 1)
            shape = .radial(RadialMask(center: CGPoint(x: 0.5, y: 0.5), radiusX: short * 0.4, radiusY: short * 0.3))
        case .brush:
            shape = .brush(BrushMask())
        case .subject:
            guard let found = await findSubject(with: renderer) else { return }
            shape = .subject(found)
        case .luminance:
            shape = .luminance(LuminanceRangeMask())
        case .color:
            shape = .color(ColorRangeMask())
        }
        if let operation, let index = selectedLayer, layers.indices.contains(index) {
            // Before the layer's limits, so they limit the new mask too.
            let place = layers[index].limitsStart
            changeLayer(at: index) { $0.masks.insert(Mask(shape, operation: operation), at: place) }
            selectMask(MaskID(layer: index, mask: place))
        } else {
            selectLayer(appendLayer(Mask(shape)))
        }
        showsMaskOverlay = true
        if kind == .color, renderer != nil { isPickingMaskColor = true }
    }

    /// The selected layer's range mask, which limits all its areas: luminance, color, or `nil`
    /// for Off.
    public var rangeMask: Mask.Kind? {
        guard let layer = shownLayer else { return nil }
        return layer.masks[layer.limitsStart...].first?.kind
    }

    /// Sets the selected layer's range mask, as the Range Mask menu does, replacing the one it
    /// had; `nil` turns it off. A luminance range starts on the brighter half; a color range
    /// limits nothing until a color is picked with its eyedropper.
    public func setRangeMask(_ kind: Mask.Kind?, with renderer: RAWRenderer?) {
        guard let index = selectedLayer, let layer = shownLayer, kind != rangeMask else { return }
        let shape: Mask.Shape?
        switch kind {
        case .luminance: shape = .luminance(LuminanceRangeMask())
        case .color: shape = .color(ColorRangeMask())
        default: shape = nil
        }
        pickingFor = nil
        selectedSample = nil
        let start = layer.limitsStart
        changeLayer(at: index) { layer in
            layer.masks.removeSubrange(start...)
            if let shape { layer.masks.append(Mask(shape, operation: .intersect)) }
        }
    }

    /// Adds `mask` as a new layer, named for its place, and returns its index.
    @discardableResult
    public func appendLayer(_ mask: Mask) -> Int? {
        let names = Set(layers.map(\.name))
        let number = ((layers.count + 1)...).first { !names.contains("Mask \($0)") }!
        changeEdit { $0.layers.append(Layer(name: "Mask \(number)", mask: mask)) }
        return layers.indices.last
    }

    /// The selected photo's subject, for a Subject mask; `nil` when there is none, or the photo
    /// or tool changed while Vision looked.
    private func findSubject(with renderer: RAWRenderer?) async -> SubjectMask? {
        guard let renderer, let photo = browse.selectedPhoto, let url = selectedPhotoURL,
              let recipe = selectedEdit?.recipe else { return nil }
        isFindingSubject = true
        defer { isFindingSubject = false }
        do {
            try await renderer.open(url)
            let found = try await renderer.subjectMask(recipe: recipe)
            guard browse.selectedPhoto == photo, isMasking else { return nil }
            if found == nil { errorMessage = "No subject was found in this photo." }
            return found
        } catch {
            if browse.selectedPhoto == photo { errorMessage = "The subject couldn't be found. (\(error))" }
            return nil
        }
    }

    public func selectLayer(_ index: Int?) {
        selectedLayer = index
    }

    public func selectMask(_ id: MaskID) {
        selectedLayer = id.layer
        selectedMask = id.mask
    }

    public func changeLayer(at index: Int, _ change: (inout Layer) -> Void) {
        changeEdit { recipe in
            guard recipe.layers.indices.contains(index) else { return }
            change(&recipe.layers[index])
        }
    }

    public func changeMask(_ id: MaskID, _ change: (inout Mask) -> Void) {
        changeLayer(at: id.layer) { layer in
            guard layer.masks.indices.contains(id.mask) else { return }
            change(&layer.masks[id.mask])
        }
    }

    /// Changes the selected layer's adjustments.
    public func changeAdjustments(_ change: (inout LocalAdjustments) -> Void) {
        guard let index = selectedLayer else { return }
        showsMaskOverlay = false
        changeLayer(at: index) { change(&$0.adjustments) }
    }

    public func removeLayer(at index: Int) {
        changeEdit { recipe in
            guard recipe.layers.indices.contains(index) else { return }
            recipe.layers.remove(at: index)
        }
        selectedLayer = layers.isEmpty ? nil : min(index, layers.count - 1)
    }

    /// Removes one mask from its layer, or the layer with its adjustments when it is the only one
    /// left apart from the layer's limits. The second mask becomes the first when the first is
    /// removed, and then adds, as a first does.
    public func removeMask(_ id: MaskID) {
        guard layers.indices.contains(id.layer), layers[id.layer].masks.indices.contains(id.mask) else { return }
        guard layers[id.layer].parts.count > 1 || layers[id.layer].masks[id.mask].isLimit else {
            removeLayer(at: id.layer)
            return
        }
        pickingFor = nil
        selectedSample = nil
        changeLayer(at: id.layer) { layer in
            layer.masks.remove(at: id.mask)
            if id.mask == 0 { layer.masks[0].operation = .add }
        }
        selectMask(MaskID(layer: id.layer, mask: min(id.mask, layers[id.layer].limitsStart - 1)))
    }

    /// Removes the selected color, as Delete does, or with none selected, the selected mask.
    public func removeSelectedMask() {
        if let sample = selectedSample {
            removeSample(sample)
            return
        }
        guard let id = selectedMaskID else { return }
        removeMask(id)
    }

    public func duplicateLayer(at index: Int) {
        guard layers.indices.contains(index) else { return }
        var copy = layers[index]
        copy.name += " Copy"
        changeEdit { $0.layers.insert(copy, at: index + 1) }
        selectedLayer = index + 1
    }

    public func clearMasks() {
        selectedLayer = nil
        changeEdit { $0.layers = [] }
    }

    /// Starts a brush stroke at `point` on the selected brush mask, with the next stroke's settings.
    public func startStroke(at point: CGPoint, erasing: Bool) {
        guard let id = selectedMaskID, case .brush = shownMask?.shape else { return }
        var stroke = nextStroke
        stroke.points = []
        stroke.append(point)
        stroke.erases = erasing
        changeMask(id) { mask in
            guard case var .brush(brush) = mask.shape else { return }
            brush.strokes.append(stroke)
            mask.shape = .brush(brush)
        }
    }

    /// Carries the stroke being painted on to `point`.
    public func continueStroke(to point: CGPoint) {
        guard let id = selectedMaskID else { return }
        changeMask(id) { mask in
            guard case var .brush(brush) = mask.shape, !brush.strokes.isEmpty else { return }
            brush.strokes[brush.strokes.count - 1].append(point)
            mask.shape = .brush(brush)
        }
    }

    /// Picks the color at `point` of the uncropped photo, from 0 to 1, for the range mask being
    /// picked for, measured as the mask measures it. A color range adds the color, and one past
    /// the most it keeps beeps; a luminance range is set around the color's brightness. Picking
    /// ends with the pick, so each press of the eyedropper picks one.
    public func pickMaskColor(at point: CGPoint, with renderer: RAWRenderer) async {
        guard let id = pickingFor, layers.indices.contains(id.layer), layers[id.layer].masks.indices.contains(id.mask),
              let photo = browse.selectedPhoto, let url = selectedPhotoURL, let recipe = selectedEdit?.recipe else { return }
        let shape = layers[id.layer].masks[id.mask].shape
        // With one of its colors selected, a color range picks again in its place.
        let replacing = selectedSample?.mask == id ? selectedSample?.index : nil
        if case let .color(range) = shape, replacing == nil, range.samples.count >= ColorRangeMask.maxSamples {
            platform.beep()
            return
        }
        do {
            try await renderer.open(url)
            guard let color = try await renderer.maskColor(at: point, recipe: recipe),
                  browse.selectedPhoto == photo, pickingFor == id else { return }
            changeMask(id) { mask in
                switch mask.shape {
                case var .color(range):
                    let sample = ColorSample(red: color.x, green: color.y, blue: color.z, at: point)
                    if let replacing, range.samples.indices.contains(replacing) {
                        range.samples[replacing] = sample
                    } else if range.samples.count < ColorRangeMask.maxSamples {
                        range.samples.append(sample)
                    }
                    mask.shape = .color(range)
                case let .luminance(range):
                    mask.shape = .luminance(.picked(color, smoothness: range.smoothness))
                default:
                    break
                }
            }
            pickingFor = nil
        } catch {
            if browse.selectedPhoto == photo { errorMessage = "The color couldn't be read. (\(error))" }
        }
    }

    // MARK: Crop

    /// The crop tool is open on the selected photo.
    public private(set) var isCropping = false
    /// The straighten slider is being dragged, which shows a finer grid over the photo.
    public var isStraightening = false
    /// The edit when the crop tool opened, which Cancel returns to.
    private var recipeBeforeCrop: EditRecipe?
    /// Counts Cancel, so lines Upright was still looking for then don't change the photo after it.
    @ObservationIgnored private var cancelledCrops = 0
    /// The rectangle as it was before straightening shrank it, so it grows back as the angle
    /// returns toward zero.
    private var unstraightenedFrame: CropFrame?
    /// Drags on the photo draw a line to level the photo along, instead of moving the rectangle.
    /// The line stays, with its ends draggable, until the ruler is turned off.
    public var isDrawingLevelLine = false {
        didSet { if isDrawingLevelLine { isDrawingGuides = false } else { keptLevelLine = nil } }
    }
    /// The last line drawn with the ruler, and the turn and flips it was drawn on.
    private var keptLevelLine: (line: LevelLine, turn: Crop)?
    /// Auto is looking for the horizon.
    public private(set) var isFindingHorizon = false
    /// Auto found nothing to level by, which the crop tool shows for a moment.
    public private(set) var foundNoHorizon = false
    /// Auto white balance or Auto Tone is measuring the photo.
    public private(set) var isAutoAdjusting = false
    /// The White Balance eyedropper is waiting for a click on something neutral in the photo.
    public var isPickingWhiteBalance = false

    /// The selected photo's crop. A photo without one starts locked to its own shape (Original).
    public var selectedCrop: Crop {
        selectedEdit?.recipe.crop ?? Crop.uncropped(photoSize: selectedEdit?.size)
    }

    /// The selected photo turned and flipped, in pixels: the space the crop rectangle is in.
    /// `nil` until the photo's size has been read.
    public var turnedPhotoSize: CGSize? {
        selectedEdit?.size.map { selectedCrop.turnedSize(of: $0) }
    }

    /// The crop rectangle of the selected photo, in the units of `turnedPhotoSize`.
    public var selectedCropFrame: CropFrame? {
        turnedPhotoSize.map { CropFrame(selectedCrop, imageSize: $0) }
    }

    public func startCropping() {
        guard isEditing, !isCropping, let photo = browse.selectedPhoto, let edit = edits[photo] else { return }
        stepCommitter.cancel()
        commitEdit(of: photo)
        recipeBeforeCrop = edit.recipe
        showEdited()
        unstraightenedFrame = nil
        isPickingWhiteBalance = false
        isDrawingGuides = false
        finishRemovingSpots()
        finishMasking()
        isCropping = true
    }

    /// Done: keeps the crop and closes the tool.
    public func finishCropping() {
        guard isCropping, let photo = browse.selectedPhoto else { return }
        endCropping(of: photo)
        commitEdit(of: photo)
    }

    /// Cancel: returns to the edit from when the tool opened, as one undo step.
    public func cancelCropping() {
        guard isCropping, let photo = browse.selectedPhoto else { return }
        stepCommitter.cancel()
        cancelledCrops += 1
        if let recipeBeforeCrop { edits[photo]?.recipe = recipeBeforeCrop }
        endCropping(of: photo)
        commitEdit(of: photo)
    }

    /// Closes the tool. A crop that changes nothing is removed, so it doesn't keep the ratio alone.
    private func endCropping(of photo: PhotoReference) {
        if edits[photo]?.recipe.crop?.isIdentity == true { edits[photo]?.recipe.crop = nil }
        isCropping = false
        isStraightening = false
        isDrawingLevelLine = false
        isDrawingGuides = false
        foundNoHorizon = false
        recipeBeforeCrop = nil
        unstraightenedFrame = nil
    }

    /// Sets the rectangle from a drag on the photo. It becomes the size straightening starts from.
    public func setCropFrame(_ frame: CropFrame) {
        unstraightenedFrame = frame
        changeCrop { frame.applied(to: $0) }
    }

    /// Sets the straighten angle, shrinking the rectangle as needed to keep it on the photo.
    public func setStraighten(_ angle: Double) {
        guard let current = selectedCropFrame else { return }
        // The kept rectangle applies only while nothing else, such as undo, has changed the crop.
        var base = current
        if let kept = unstraightenedFrame, kept.imageSize == current.imageSize,
           kept.straightened(current.angle).isClose(to: current) {
            base = kept
        }
        unstraightenedFrame = base
        changeCrop { base.straightened(angle).applied(to: $0) }
    }

    /// The line drawn with the ruler, while the photo is still turned and flipped as it was drawn.
    public var levelLine: LevelLine? {
        guard let kept = keptLevelLine else { return nil }
        let crop = selectedCrop
        guard kept.turn.rotation == crop.rotation, kept.turn.flipHorizontal == crop.flipHorizontal,
              kept.turn.flipVertical == crop.flipVertical else { return nil }
        return kept.line
    }

    /// Removes the drawn line, keeping the angle it set.
    public func clearLevelLine() {
        keptLevelLine = nil
    }

    /// Keeps `line` on the photo and straightens so it becomes level or upright.
    public func level(along line: LevelLine) {
        keptLevelLine = (line, selectedCrop)
        guard let angle = line.straightenAngle else { return }
        setStraighten(angle)
    }

    /// Sets the selected photo's white balance to the one Auto estimates, labelled Auto.
    public func autoWhiteBalance(with renderer: RAWRenderer) async {
        await autoAdjust(with: renderer, what: "white balance") { renderer, recipe in
            let found = try await renderer.autoWhiteBalance(recipe: recipe)
            return { $0.basic.setAuto(found) }
        }
    }

    // MARK: Film and Auto exposure

    /// Auto exposure is metering the selected photo, which its switch shows as on meanwhile.
    public private(set) var isMetering = false

    /// Chooses `stock` as the selected photo's film, or no film for `nil`, taking the stock's
    /// current version; the stock already chosen keeps the version it was saved with.
    /// Choosing a stock switches the film on, so the choice shows. A stock chosen with Auto
    /// off turns Auto exposure on, Center-weighted, for a photo without a film whatever its
    /// Exposure, or with a film still at Exposure 0, so the photo's middle tones reach the film at
    /// middle gray (decision 0068, #437, #447). The metered value lands
    /// on the Exposure slider, in the same Undo step however long metering takes. With Auto on
    /// Camera, another stock is matched to the camera's preview again (decision 0072).
    public func chooseFilm(_ stock: FilmStock?, with renderer: RAWRenderer?) {
        guard let recipe = selectedEdit?.recipe else { return }
        let current = recipe.film
        let metering = recipe.metering(onChoosing: stock)
        // The film previews metered this photo as choosing the stock would; taking their Exposure
        // sets the film and it in one change, so the canvas renders once and nothing decodes again.
        var chosen = recipe
        chosen.chooseFilm(stock)
        chosen.switchedOff.remove(.film)
        let previewed = metering == .default ? selectedPhotoURL.flatMap { filmPreviews.meteredExposure(on: $0, for: chosen) } : nil
        if stock != current?.stock {
            changeEdit(label: "Film") { recipe in
                recipe.chooseFilm(stock)
                if let previewed { recipe.basic.setMetered(previewed, by: .default) }
            }
        }
        if stock != nil, !isOn(.film) { switchOn(.film) }
        guard previewed == nil, let metering, let renderer else { return }
        Task { await stepCommitter.holding { await meter(metering, with: renderer, label: "Film") } }
    }

    /// Sets the Color | Black & White switch (`EditRecipe.setBlackAndWhite`), switching on what
    /// renders it: the film, or Basic without one. A stock it switches to is metered as choosing
    /// it in the Look card would be.
    public func setBlackAndWhite(_ isOn: Bool, with renderer: RAWRenderer?) {
        guard let recipe = selectedEdit?.recipe, recipe.isBlackAndWhite != isOn else { return }
        var changed = recipe
        changed.setBlackAndWhite(isOn)
        let label = isOn ? "Black & White" : "Color"
        changeEdit(label: label) { $0.setBlackAndWhite(isOn) }
        let group: AdjustmentGroup = changed.film != nil ? .film : .basic
        switchOn(group)
        guard let stock = changed.film?.stock, let metering = recipe.metering(onChoosing: stock),
              let renderer else { return }
        Task { await stepCommitter.holding { await meter(metering, with: renderer, label: label) } }
    }

    /// Chooses the filter for the Black & White swatches (`EditRecipe.chooseBlackAndWhiteFilter`).
    public func chooseBlackAndWhiteFilter(_ filter: FilmFilter?) {
        guard let recipe = selectedEdit?.recipe,
              filter != recipe.blackAndWhiteFilter || recipe.hasCustomBlackAndWhiteMix else { return }
        changeEdit(label: "Filter") { $0.chooseBlackAndWhiteFilter(filter) }
    }

    /// Auto with `metering`, from the Auto menu: sets white balance (#520), meters the selected
    /// photo and sets Exposure to the result, with Auto on, and the other Tone sliders for the photo
    /// at that Exposure (#464).
    public func chooseMetering(_ metering: Metering, with renderer: RAWRenderer) {
        Task { await meter(metering, with: renderer, label: "Auto Tone", setsTone: true) }
    }

    /// Sets Exposure to what `metering` measures. A change made meanwhile to Exposure or the
    /// stock, such as Undo of the film being metered for, or another photo chosen, drops it.
    /// Camera's refusal leaves Exposure and Auto as they were and says why (`cameraMatchRefusal`).
    /// One metering runs at a time; a stock chosen meanwhile is metered once it finishes, so
    /// stepping through stocks ends with the Exposure of the last one (`LatestRequestRunner`).
    /// With `setsTone`, as Auto does, it first sets white balance and meters the photo with it, then
    /// sets Contrast, Highlights, Shadows, Whites and Blacks for the photo at the metered Exposure,
    /// all in the same step; choosing a film meters only Exposure.
    private func meter(_ metering: Metering, with renderer: RAWRenderer, label: String, setsTone: Bool = false) async {
        guard selectedEdit != nil else { return }
        await meteringRunner.run(metering) { metering in
            isMetering = true
            return await meterOnce(metering, with: renderer, label: label, setsTone: setsTone)
        }
        isMetering = meteringRunner.isRunning
    }

    @ObservationIgnored private let meteringRunner = LatestRequestRunner<Metering>()

    /// Meters once, returning whether the result was dropped because another stock was chosen
    /// meanwhile, which `meteringRunner` meters again.
    private func meterOnce(_ metering: Metering, with renderer: RAWRenderer, label: String,
                           setsTone: Bool) async -> Bool {
        refusedCameraMatch = nil
        let photo = browse.selectedPhoto
        var metersAgain = false
        await autoAdjust(with: renderer, what: "exposure", label: label) { renderer, measured in
            let lut = metering == .camera ? await LUTLibrary.shared.lut(for: measured.look) : nil
            // White balance comes before the film, so it is set first and the rest measured with it.
            let whiteBalance = setsTone ? try? await renderer.autoWhiteBalance(recipe: measured) : nil
            var balanced = measured
            balanced.setAutoWhiteBalance(whiteBalance)
            let stops: Double
            do {
                stops = try await renderer.meteredExposure(recipe: balanced, metering: metering, lut: lut)
            } catch let refusal as CameraMatch.Refusal {
                if let photo { refusedCameraMatch = (photo, measured.basic.exposure, refusal) }
                return { $0.setAutoWhiteBalance(whiteBalance) }
            }
            let tone = setsTone ? try await renderer.autoTone(recipe: balanced, exposure: stops) : nil
            return { recipe in
                if recipe.setMetered(stops, by: metering, measuredFor: measured) {
                    recipe.setAutoWhiteBalance(whiteBalance)
                    tone?.applyBesidesExposure(to: &recipe.basic)
                } else {
                    metersAgain = recipe.metersAgain(afterDropping: measured)
                }
            }
        }
        return metersAgain
    }

    /// Why Match Camera Brightness last couldn't match the selected photo, while its Exposure is
    /// still the one it kept.
    public var cameraMatchRefusal: CameraMatch.Refusal? {
        guard let refused = refusedCameraMatch, refused.photo == browse.selectedPhoto,
              refused.exposure == selectedEdit?.recipe.basic.exposure else { return nil }
        return refused.refusal
    }

    private var refusedCameraMatch: (photo: PhotoReference, exposure: Double, refusal: CameraMatch.Refusal)?

    /// Opens or closes the White Balance eyedropper.
    public func toggleWhiteBalancePicker() {
        guard isEditing, !isCropping, selectedEdit?.asShot != nil else { return }
        inspectorTab = .color
        showEdited()
        finishRemovingSpots()
        finishMasking()
        isPickingWhiteBalance.toggle()
    }

    /// Sets the white balance that makes `patch` of the selected photo neutral gray, as Custom,
    /// and closes the eyedropper, as Lightroom's closes after one click. A patch too dark to tell
    /// its color beeps and leaves the eyedropper open for another try.
    public func pickWhiteBalance(in patch: CGRect, with renderer: RAWRenderer) async {
        let photo = browse.selectedPhoto
        var isTooDark = false
        await autoAdjust(with: renderer, what: "white balance") { renderer, recipe in
            let found = try await renderer.whiteBalance(neutralIn: patch, recipe: recipe)
            isTooDark = found == nil
            return { recipe in
                guard let found else { return }
                recipe.basic.setTemperature(found.temperature)
                recipe.basic.setTint(found.tint)
            }
        }
        guard browse.selectedPhoto == photo else { return }
        if isTooDark {
            platform.beep()
        } else {
            switchOn(.whiteBalance)
            isPickingWhiteBalance = false
        }
    }

    /// The iPhone's eyedropper mode (#298): a loupe stays on the photo and Temperature and Tint
    /// follow the spot under it, until Done keeps them or Cancel returns to the white balance from
    /// when it opened. The iPad and Mac pick with one tap or click instead (`isPickingWhiteBalance`).
    public private(set) var isSamplingWhiteBalance = false
    private var whiteBalanceSampling: (photo: PhotoReference, sampling: WhiteBalanceSampling)?
    /// The latest patch asked for while another was being measured. Only it is measured next, so
    /// a drag's samples don't queue up behind each other.
    @ObservationIgnored private var pendingWhiteBalanceSample: (patch: CGRect, renderer: RAWRenderer)?
    /// Done was pressed while a spot was being measured: the mode has closed, and the white
    /// balance is kept once the spot last asked for has been measured, so a quick tap and Done
    /// keep that spot.
    @ObservationIgnored private var keepsWhiteBalanceWhenMeasured = false

    public func startSamplingWhiteBalance() {
        guard isEditing, !isCropping, !isSamplingWhiteBalance, !keepsWhiteBalanceWhenMeasured, let photo = browse.selectedPhoto,
              let edit = edits[photo], edit.asShot != nil else { return }
        stepCommitter.cancel()
        commitEdit(of: photo)
        showEdited()
        isPickingWhiteBalance = false
        isDrawingGuides = false
        finishRemovingSpots()
        finishMasking()
        whiteBalanceSampling = (photo, WhiteBalanceSampling(from: edit.recipe))
        isSamplingWhiteBalance = true
    }

    /// Sets Temperature and Tint so `patch` of the selected photo is neutral gray, as the
    /// eyedropper's pick does, but keeps the mode open and makes no undo step until Done. A patch
    /// too dark to tell its color leaves the last sample's white balance.
    public func sampleWhiteBalance(in patch: CGRect, with renderer: RAWRenderer) async {
        guard isSamplingWhiteBalance else { return }
        guard !isAutoAdjusting else {
            pendingWhiteBalanceSample = (patch, renderer)
            return
        }
        var next: (patch: CGRect, renderer: RAWRenderer)? = (patch, renderer)
        while let sample = next, isSamplingWhiteBalance || keepsWhiteBalanceWhenMeasured {
            await measureWhiteBalanceSample(in: sample.patch, with: sample.renderer)
            next = pendingWhiteBalanceSample
            pendingWhiteBalanceSample = nil
        }
        if keepsWhiteBalanceWhenMeasured, let photo = whiteBalanceSampling?.photo {
            endSamplingWhiteBalance()
            commitEdit(of: photo)
        }
    }

    private func measureWhiteBalanceSample(in patch: CGRect, with renderer: RAWRenderer) async {
        guard let (photo, sampling) = whiteBalanceSampling, browse.selectedPhoto == photo,
              let url = selectedPhotoURL, let recipe = edits[photo]?.recipe else { return }
        isAutoAdjusting = true
        defer { isAutoAdjusting = false }
        let found: WhiteBalance?
        do {
            try await renderer.open(url)
            found = try await renderer.whiteBalance(neutralIn: patch, recipe: recipe)
        } catch {
            errorMessage = "Auto couldn't measure the white balance of this photo. (\(error))"
            return
        }
        // Done or Cancel may have closed the mode while it measured.
        guard let found, isSamplingWhiteBalance || keepsWhiteBalanceWhenMeasured, whiteBalanceSampling?.photo == photo, edits[photo] != nil else { return }
        sampling.sample(found, into: &edits[photo]!.recipe)
    }

    /// Done: keeps the sampled white balance as one undo step.
    public func finishSamplingWhiteBalance() {
        guard isSamplingWhiteBalance, let photo = whiteBalanceSampling?.photo else { return }
        if isAutoAdjusting {
            isSamplingWhiteBalance = false
            keepsWhiteBalanceWhenMeasured = true
            return
        }
        endSamplingWhiteBalance()
        commitEdit(of: photo)
    }

    /// Cancel: the white balance from when the mode opened.
    public func cancelSamplingWhiteBalance() {
        guard isSamplingWhiteBalance, let (photo, sampling) = whiteBalanceSampling else { return }
        if edits[photo] != nil { sampling.restore(in: &edits[photo]!.recipe) }
        endSamplingWhiteBalance()
        commitEdit(of: photo)
    }

    private func endSamplingWhiteBalance() {
        isSamplingWhiteBalance = false
        keepsWhiteBalanceWhenMeasured = false
        whiteBalanceSampling = nil
        pendingWhiteBalanceSample = nil
    }

    /// Basic's Auto (#445). Sets white balance, then tone for the photo with it, as one undo step
    /// (#520). With a film, meters Exposure for it, with the metering last chosen or
    /// Center-weighted, and sets the other Tone sliders for the photo at that Exposure (#464).
    /// Without a film, sets the six Tone sliders to the values Auto estimates.
    public func autoTone(with renderer: RAWRenderer) async {
        if let recipe = selectedEdit?.recipe, recipe.film != nil, isOn(.film) {
            await meter(recipe.basic.metering ?? .default, with: renderer, label: "Auto Tone", setsTone: true)
            return
        }
        await autoAdjust(with: renderer, what: "tone", label: "Auto Tone") { renderer, recipe in
            let found = try await renderer.autoAdjustments(recipe: recipe)
            return { found.apply(to: &$0) }
        }
    }

    /// Remove Chromatic Aberration is measuring the selected photo. Its switch shows on meanwhile,
    /// with a spinner, so turning it on answers at once.
    public private(set) var isMeasuringChromaticAberration = false

    /// Turns Remove Chromatic Aberration on, measuring the selected photo's fringes, or off.
    public func setRemovesChromaticAberration(_ isOn: Bool, with renderer: RAWRenderer) async {
        guard isOn else {
            changeEdit { $0.lens.chromaticAberration = nil }
            return
        }
        guard !isAutoAdjusting else { return }
        isMeasuringChromaticAberration = true
        defer { isMeasuringChromaticAberration = false }
        await autoAdjust(with: renderer, what: "chromatic aberration") { renderer, recipe in
            let found = try await renderer.chromaticAberration(recipe: recipe)
            return { $0.lens.chromaticAberration = found }
        }
    }

    // MARK: Transform

    /// Upright is looking for lines in the selected photo.
    public private(set) var isFindingLines = false
    /// The mode Upright is looking for lines for, which the menu shows meanwhile.
    public private(set) var findingMode: UprightMode?
    /// Upright found no lines to go by, which the Transform card shows for a moment.
    public private(set) var foundNoLines = false
    /// Guided is open in the crop tool: a drag on the photo draws a line to make upright or level,
    /// and the guides show in the crop rectangle's place.
    public var isDrawingGuides = false {
        didSet {
            selectedGuide = nil
            if isDrawingGuides { isDrawingLevelLine = false }
        }
    }
    /// The crop tool is drawing the level line or guides, so Return and Esc end that first.
    public var isDrawingInCrop: Bool { isDrawingLevelLine || isDrawingGuides }
    /// The guide chosen last on the guide tool, by its place in the photo's guides, which Delete
    /// Guide removes.
    public var selectedGuide: Int?
    /// The lines found in a photo, kept while its lens corrections stay the same, so trying
    /// each Upright mode in turn doesn't look again.
    private var foundLines: (photo: PhotoReference, lens: LensCorrections, segments: [LineSegment], size: CGSize)?

    /// The most guides Guided keeps, as in Lightroom: two each way pin every slider it sets.
    public static let maximumGuides = 4

    /// Sets the Transform sliders as Upright `mode` chooses them, or returns them to none for
    /// `nil` (Off). Aspect, Scale and the offsets are kept. Guided opens the guide tool instead,
    /// keeping guides drawn before. Upright straightens the photo itself, so the crop's
    /// straighten angle goes back to zero, as Lightroom resets it.
    public func setUpright(_ mode: UprightMode?, with renderer: RAWRenderer) async {
        guard let photo = browse.selectedPhoto, let recipe = selectedEdit?.recipe else { return }
        switchOn(.transform)
        switch mode {
        case nil:
            isDrawingGuides = false
            changeEdit { recipe in
                recipe.transform = recipe.transform.with(vertical: 0, horizontal: 0, rotate: 0)
                recipe.transform.upright = nil
                recipe.transform.guides = []
            }
        case .guided:
            finishRemovingSpots()
            finishMasking()
            isDrawingGuides = true
            let size = selectedEdit?.size
            changeEdit { recipe in
                recipe.transform.upright = .guided
                recipe.transform = Self.solveGuides(recipe.transform, size: size)
            }
        case let mode?:
            isDrawingGuides = false
            guard !isFindingLines, let url = selectedPhotoURL else { return }
            let cancelled = cancelledCrops
            isFindingLines = true
            findingMode = mode
            defer { isFindingLines = false }
            if foundLines?.photo != photo || foundLines?.lens != recipe.lens {
                do {
                    try await renderer.open(url)
                    let lines = try await renderer.uprightSegments(recipe: recipe)
                    foundLines = (photo, recipe.lens, lines.segments, lines.size)
                } catch {
                    errorMessage = "Upright couldn't look for lines in this photo. (\(error))"
                    return
                }
            }
            // Another photo may have been chosen meanwhile, or the crop tool cancelled.
            guard browse.selectedPhoto == photo, cancelled == cancelledCrops, let found = foundLines, found.photo == photo else { return }
            // With no lines to go by, the mode is still the one chosen, so the menu shows it, but
            // it corrects nothing.
            let solved = Upright.solve(mode, segments: found.segments, size: found.size, from: recipe.transform)
            changeEdit { recipe in
                if let solved {
                    recipe.transform = solved
                    recipe.crop?.angle = 0
                } else {
                    recipe.transform = recipe.transform.with(vertical: 0, horizontal: 0, rotate: 0)
                    recipe.transform.upright = mode
                    recipe.transform.guides = []
                }
            }
            if solved == nil {
                foundNoLines = true
                try? await Task.sleep(for: .seconds(2))
                foundNoLines = false
            }
        }
    }

    /// Adds a guide, from 0 to 1 on each axis of the uncorrected photo, replacing the oldest once
    /// there are `maximumGuides`, and straightens to the guides.
    public func addGuide(_ guide: GuideLine) {
        let size = selectedEdit?.size
        selectedGuide = nil
        changeEdit { recipe in
            recipe.transform.guides = Array((recipe.transform.guides + [guide]).suffix(Self.maximumGuides))
            recipe.transform.upright = .guided
            recipe.transform = Self.solveGuides(recipe.transform, size: size)
            recipe.crop?.angle = 0
        }
    }

    /// Replaces the guide at `index`, moved by an end or as a whole, and straightens to the
    /// guides again.
    public func setGuide(at index: Int, to guide: GuideLine) {
        let size = selectedEdit?.size
        changeEdit { recipe in
            guard recipe.transform.guides.indices.contains(index) else { return }
            recipe.transform.guides[index] = guide
            recipe.transform = Self.solveGuides(recipe.transform, size: size)
        }
    }

    /// Removes the guide at `index` and straightens to the ones left.
    public func removeGuide(at index: Int) {
        let size = selectedEdit?.size
        selectedGuide = nil
        changeEdit { recipe in
            guard recipe.transform.guides.indices.contains(index) else { return }
            recipe.transform.guides.remove(at: index)
            recipe.transform = Self.solveGuides(recipe.transform, size: size)
        }
    }

    /// Removes the guides and the correction they made.
    public func clearGuides() {
        selectedGuide = nil
        changeEdit { recipe in
            recipe.transform.guides = []
            recipe.transform = recipe.transform.with(vertical: 0, horizontal: 0, rotate: 0)
        }
    }

    /// `transform` straightened to its guides, on a photo of `size`, or with no tilt or turn
    /// while it has none. Static, since it runs inside `changeEdit`, which holds the edits.
    private static func solveGuides(_ transform: PerspectiveTransform, size: CGSize?) -> PerspectiveTransform {
        guard let size,
              let solved = Upright.solve(.guided, segments: [], size: size, from: transform)
        else { return transform.with(vertical: 0, horizontal: 0, rotate: 0) }
        return solved
    }

    /// Measures the selected photo with `estimate` and applies the change it returns as one edit,
    /// unless another photo was chosen meanwhile. Takes about a second for white balance.
    private func autoAdjust(with renderer: RAWRenderer, what: String, label: String? = nil,
                            estimate: (RAWRenderer, EditRecipe) async throws -> (inout EditRecipe) -> Void) async {
        guard !isAutoAdjusting, let photo = browse.selectedPhoto, let url = selectedPhotoURL,
              let recipe = selectedEdit?.recipe else { return }
        isAutoAdjusting = true
        defer { isAutoAdjusting = false }
        let change: (inout EditRecipe) -> Void
        do {
            try await renderer.open(url)
            change = try await estimate(renderer, recipe)
        } catch {
            errorMessage = "Auto couldn't measure the \(what) of this photo. (\(error))"
            return
        }
        guard browse.selectedPhoto == photo else { return }
        changeEdit(label: label, change)
    }

    /// Straightens by the straight edges or the horizon in the selected photo
    /// (`Horizon.correction(in:)`). When neither settles it, the angle stays as it was and `foundNoHorizon` is set for two seconds.
    public func autoStraighten(with renderer: RAWRenderer) async {
        guard isCropping, !isFindingHorizon, let photo = browse.selectedPhoto, let url = selectedPhotoURL,
              let recipe = selectedEdit?.recipe else { return }
        isFindingHorizon = true
        foundNoHorizon = false
        let correction: Double?
        do {
            try await renderer.open(url)
            // About the size of the photo on screen: enough for Vision, quick to render.
            let lut = await LUTLibrary.shared.lut(for: recipe.look)
            correction = try await renderer.horizonCorrection(fitting: CGSize(width: 1024, height: 1024), recipe: recipe,
                                                              lut: lut)
        } catch {
            isFindingHorizon = false
            errorMessage = "The horizon couldn't be found. (\(error))"
            return
        }
        isFindingHorizon = false
        // The photo or the tool may have changed while Vision looked.
        guard isCropping, browse.selectedPhoto == photo else { return }
        if let correction {
            setStraighten(correction)
        } else {
            foundNoHorizon = true
            try? await Task.sleep(for: .seconds(2))
            foundNoHorizon = false
        }
    }

    /// Locks the rectangle to `aspect`, or unlocks it for `nil`, taking the largest rectangle of
    /// that shape around the current center.
    public func setCropAspect(_ aspect: AspectRatio?) {
        guard let current = selectedCropFrame else { return }
        unstraightenedFrame = nil
        changeCrop { crop in
            var crop = crop
            crop.aspect = aspect
            return current.withAspect(aspect).applied(to: crop)
        }
    }

    /// Locks the rectangle to a menu choice. A preset keeps the rectangle's orientation, so 4:5
    /// on a portrait crop stays portrait. Custom keeps the current shape, for its fields to change.
    public func setCropAspect(_ choice: AspectChoice) {
        let portrait = selectedCropFrame.map { $0.size.height > $0.size.width } ?? false
        switch choice {
        case .freeform: setCropAspect(nil)
        case .original: setCropAspect(originalAspect)
        case .custom:
            // Starts from the rectangle's own shape, rounded to something that can be typed.
            let shape = selectedCrop.aspect ?? selectedCropFrame.map { AspectRatio($0.size.width, $0.size.height) }
            if let shape { setCropAspect(AspectRatio((shape.value * 100).rounded() / 100, 1)) }
        default: setCropAspect(choice.ratio?.oriented(portrait: portrait))
        }
    }

    /// Switches the rectangle between landscape and portrait. Freeform stays freeform.
    public func swapCropOrientation() {
        guard let current = selectedCropFrame else { return }
        let shape = selectedCrop.aspect ?? AspectRatio(current.size.width, current.size.height)
        unstraightenedFrame = nil
        changeCrop { crop in
            var crop = crop
            if crop.aspect != nil { crop.aspect = shape.swapped }
            return current.withAspect(shape.swapped).applied(to: crop)
        }
    }

    /// The selected photo's own shape, as the crop is turned: what Original locks to.
    public var originalAspect: AspectRatio? {
        turnedPhotoSize.map { AspectRatio($0.width, $0.height) }
    }

    public func rotate(clockwise: Bool) {
        keptLevelLine = nil
        unstraightenedFrame = nil
        changeCrop { var crop = $0; crop.rotate(clockwise: clockwise); return crop }
    }

    public func flipHorizontally() {
        keptLevelLine = nil
        unstraightenedFrame = nil
        changeCrop { var crop = $0; crop.flipHorizontally(); return crop }
    }

    public func flipVertically() {
        keptLevelLine = nil
        unstraightenedFrame = nil
        changeCrop { var crop = $0; crop.flipVertically(); return crop }
    }

    /// Removes the rectangle and straighten and locks the ratio to Original, keeping the turn and flips.
    public func resetCropRectangle() {
        unstraightenedFrame = nil
        let original = originalAspect
        changeCrop { Crop(rotation: $0.rotation, flipHorizontal: $0.flipHorizontal, flipVertical: $0.flipVertical,
                          aspect: original) }
    }

    /// Whether the crop differs from where the crop tool starts: the whole photo, locked to Original.
    public var canResetCropRectangle: Bool {
        let crop = selectedCrop
        guard let original = originalAspect, let aspect = crop.aspect else { return crop.hasRectangle || crop.aspect == nil }
        return crop.hasRectangle || !aspect.matches(original)
    }

    /// Undoes the turn and flips, keeping the rectangle on the same part of the photo.
    public func resetCropTurn() {
        keptLevelLine = nil
        unstraightenedFrame = nil
        changeCrop { crop in
            var crop = crop
            if crop.flipHorizontal { crop.flipHorizontally() }
            if crop.flipVertical { crop.flipVertically() }
            while crop.rotation != 0 { crop.rotate(clockwise: false) }
            return crop
        }
    }

    /// Outside the crop tool, such as a menu's rotate, a crop that ends up changing nothing is removed.
    private func changeCrop(_ change: (Crop) -> Crop) {
        // Read before `changeEdit`: reading the edit while it is being changed stops the app.
        let uncropped = Crop.uncropped(photoSize: selectedEdit?.size)
        changeEdit { recipe in
            let crop = change(recipe.crop ?? uncropped)
            recipe.crop = !isCropping && crop.isIdentity ? nil : crop
        }
    }

    /// Makes the photo's current change one undo step and saves it. `label` names the step in
    /// the History panel; without it the step says what changed.
    private func commitEdit(of photo: PhotoReference, label: String? = nil) {
        defer { pendingStepLabel = nil }
        guard var edit = edits[photo], edit.history.record(edit.recipe, label: label ?? pendingStepLabel) else { return }
        edits[photo] = edit
        save(photo)
    }

    /// Writes the photo's edit to its sidecar, or deletes the sidecar when the edit is neutral
    /// (decision 0007). `reverting` deletes the sidecar whatever it holds.
    /// When Proof can't write there, the edit stays in memory and `unsaved` says why.
    private func save(_ photo: PhotoReference, reverting: Bool = false) {
        guard var edit = edits[photo], let url = url(ofPhoto: photo.name, in: photo.folder) else { return }
        // Runs last: the thumbnail follows the edit whether or not it could be saved.
        defer { refreshThumbnail(of: photo, at: url) }
        defer { edits[photo] = edit }
        guard edit.unsaved != .unreadable else { return }
        // Back to what's on disk: nothing to write, and no reason to ask for access.
        if edit.history.recipe == edit.sidecar?.recipe(for: photo.copy) ?? edit.cameraEdit, !(reverting && edit.sidecar != nil) {
            edit.unsaved = nil
            return
        }
        guard ensureCanWrite(nextTo: url) else {
            edit.unsaved = .noAccess
            return
        }
        do {
            // Reverting the original deletes the sidecar, unless its copies are kept in it.
            if reverting, photo.copy == nil, try Sidecar.read(for: url)?.copies.isEmpty != false {
                try Sidecar.delete(for: url)
                edit.sidecar = nil
            } else {
                edit.sidecar = try Sidecar.save(edit.history.recipe, copy: photo.copy, for: url, asShot: edit.cameraEdit)
            }
            edit.unsaved = nil
        } catch {
            edit.unsaved = .failed
            errorMessage = reverting
                ? "The edit to “\(displayName(of: photo))” couldn't be removed. (\(error.localizedDescription))"
                : "The edit to “\(displayName(of: photo))” couldn't be saved. (\(error.localizedDescription))"
        }
        if edit.unsaved == nil {
            edits[photo] = edit
            didWrite(edit.sidecar, of: photo)
        }
        // Like a rating change, an edit doesn't make the photo vanish from the Edited filter.
        changedPhotos.insert(photo)
    }

    /// Renders the thumbnails of photos edited since Proof started again, after the LUT library
    /// changes: a look whose LUT appeared or went missing shows differently.
    private func refreshEditedThumbnails() {
        for photo in editedThumbnails.keys {
            if let url = url(ofPhoto: photo.name, in: photo.folder) { refreshThumbnail(of: photo, at: url) }
        }
    }

    /// Renders the photo's thumbnail with its current edit off the main thread. A result that
    /// arrives after a newer change is dropped.
    private func refreshThumbnail(of photo: PhotoReference, at url: URL) {
        guard let recipe = edits[photo]?.history.recipe else { return }
        Task {
            let image = await Task.detached { await ThumbnailCache.shared.thumbnail(for: url, edit: recipe) }.value
            guard let image, edits[photo]?.history.recipe == recipe else { return }
            editedThumbnails[photo] = image
        }
    }

    /// The file of the selected photo.
    public var selectedPhotoURL: URL? {
        guard let photo = browse.selectedPhoto else { return nil }
        return url(ofPhoto: photo.name, in: photo.folder)
    }

    /// The file for a photo listed in `folder`. A saved location that is a single photo is its own folder.
    public func url(ofPhoto name: String, in folder: FileReference) -> URL? {
        if folder == LinkedPhotoStore.folder {
            // Where its original is kept once downloaded. Its sidecars are elsewhere (`SidecarLocation`).
            guard let linkedPhotos, let photo = linkedPhotos.link(named: name) else { return nil }
            return linkedPhotos.originalURL(of: photo)
        }
        guard let fileAccess, let folderURL = fileAccess.url(for: folder) else { return nil }
        let isDirectory = (try? folderURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        guard isDirectory else { return folderURL }
        return fileAccess.url(for: FileReference(locationID: folder.locationID,
                                                 relativePath: folder.relativePath + [name]))
    }

    /// Whether Proof may write a sidecar next to `photo`. When it can't, the person is asked
    /// to grant the photo's saved folder again, once (decision 0007), and this returns `false`;
    /// the caller keeps its change in memory until a later call returns `true`.
    public func ensureCanWrite(nextTo photo: URL) -> Bool {
        // A linked photo's sidecars are in Proof's own folder.
        if linkedPhotos?.sidecarPhotoURL(forOriginal: photo) != nil { return true }
        guard let fileAccess else { return false }
        if fileAccess.canWrite(to: photo) { return true }
        // The picker opens by itself once per folder; after that the inspector offers it. A
        // location that is a single photo is granted through its folder (decision 0008).
        if let location = fileAccess.location(containing: photo), !isChoosingFolder,
           askedForWriteAccess.insert(location.id).inserted {
            requestFolder(.grantWrite(location))
        }
        return false
    }

    /// Opens the folder picker to grant the selected photo's folder again, for the inspector's button.
    public func grantWriteAccessForSelectedPhoto() {
        guard let photo = browse.selectedPhoto,
              let location = locations.first(where: { $0.id == photo.folder.locationID }) else { return }
        requestFolder(.grantWrite(location))
    }

    /// Where the folder picker opens: the folder being granted again, otherwise the system default.
    public var folderPickerDirectory: URL? {
        switch folderRequest {
        case .grantWrite(let location): FileAccess.writeGrantFolder(for: location.lastKnownURL)
        case .allowCard(let card): card.url
        default: nil
        }
    }

    public var folderPickerMessage: String {
        switch folderRequest {
        case .add: ""
        case .locate(let location): "Choose where “\(location.name)” is now."
        case .grantWrite(let location) where !photosAwaitingWriteAccess.isEmpty:
            "Proof needs permission to delete photos in “\(FileAccess.writeGrantFolder(for: location.lastKnownURL).lastPathComponent)”. It asks again before deleting anything."
        case .grantWrite(let location):
            "Proof needs permission to save edits in “\(FileAccess.writeGrantFolder(for: location.lastKnownURL).lastPathComponent)”. Your photos are never changed."
        case .moveLinked(let photos):
            photos.count == 1
                ? "Choose a folder for “\(displayName(of: photos[0]))”. Its edit and rating go with it."
                : "Choose a folder for \(photos.count) photos. Their edits and ratings go with them."
        case .allowCard(let card):
            "Proof needs permission to read “\(card.name)”. Proof only copies from the card and never changes it."
        }
    }

    public var folderPickerConfirmation: String {
        switch folderRequest {
        case .grantWrite: "Grant Access"
        case .moveLinked: "Move"
        case .allowCard: "Allow"
        default: "Open"
        }
    }

    public func requestFolder(_ request: FolderRequest) {
        photosAwaitingWriteAccess = []
        folderRequest = request
        isChoosingFolder = true
    }

    /// Whether the folder picker lets several folders be chosen at once: only when adding.
    public var folderPickerAllowsSeveral: Bool {
        if case .add = folderRequest { true } else { false }
    }

    /// The folders chosen in a picker that allows several. Locate and Grant Access take the first.
    public func chose(_ urls: [URL]) {
        guard case .add = folderRequest else {
            if let url = urls.first { chose(url) }
            return
        }
        guard let fileAccess, !urls.isEmpty else { return }
        do {
            let added = try fileAccess.add(urls)
            refreshLocations()
            selection = added.first.flatMap { fileAccess.reference(for: $0.lastKnownURL) }.map(SidebarItem.folder)
        } catch {
            refreshLocations()
            errorMessage = error.localizedDescription
        }
    }

    public func chose(_ url: URL) {
        guard let fileAccess else { return }
        do {
            switch folderRequest {
            case .add:
                try fileAccess.add(url)
                refreshLocations()
                selection = fileAccess.reference(for: url).map(SidebarItem.folder)
            case .locate(let location):
                try fileAccess.relink(location.id, to: url)
                contents = contents.filter { $0.key.locationID != location.id }
                unreadable = unreadable.filter { $0.locationID != location.id }
                refreshLocations()
                if selection?.isAcrossFolders == true { readAllPhotos() }
            case .grantWrite(let location):
                try fileAccess.grantWriteAccess(location.id, with: url)
                refreshLocations()
                // A single photo became its folder: list the folder's photos, as with Locate.
                if location.lastKnownURL.standardizedFileURL != url.standardizedFileURL {
                    contents = contents.filter { $0.key.locationID != location.id }
                    Task { await load(FileReference(locationID: location.id, relativePath: []), force: true) }
                    if selection?.isAcrossFolders == true { readAllPhotos() }
                }
                for (photo, edit) in edits where photo.folder.locationID == location.id && edit.unsaved == .noAccess {
                    save(photo)
                }
                for photo in unsavedMetadata where photo.folder.locationID == location.id {
                    saveMetadata(of: photo)
                }
                let toDelete = photosAwaitingWriteAccess
                photosAwaitingWriteAccess = []
                if !toDelete.isEmpty {
                    Task {
                        await waitForPickerToDismiss()
                        requestDeletion(of: toDelete)
                    }
                }
            case .moveLinked(let photos):
                try fileAccess.add(url)
                refreshLocations()
                move(photos, to: url)
            case .allowCard(let card):
                try allow(card, with: url)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Forgets a saved folder. Photos and edits on disk are not touched.
    public func remove(_ location: SavedLocation) {
        do {
            try fileAccess?.remove(location.id)
        } catch {
            errorMessage = error.localizedDescription
        }
        contents = contents.filter { $0.key.locationID != location.id }
        if selection?.folder?.locationID == location.id { selection = nil }
        refreshLocations()
        if selection?.isAcrossFolders == true { readAllPhotos() }
        // The archive may have been in it.
        recountCards()
    }

    /// Reads every folder already read again, on local disks and network volumes, after checking
    /// which saved folders are available. For View › Reload Folders.
    public func refresh() {
        recheckLocations()
        reload(contents.keys.filter { isAvailable($0.locationID) })
    }

    /// Reads `folder` and the subfolders of it already read again, for the sidebar's Refresh.
    public func refresh(_ folder: FileReference) {
        recheckLocations()
        guard isAvailable(folder.locationID) else { return }
        reload(contents.keys.filter { folder.contains($0) } + [folder])
    }

    /// The files of the selected photos, or of the selected folder when no photo is selected, for the menu
    /// bar's Show in Finder and Copy Path. Photos or folders that can't be reached are left out.
    public var selectedFileURLs: [URL] {
        let photos = selectedPhotosInOrder
        if !photos.isEmpty { return urls(of: photos) }
        if case .folder(let folder) = selection, let url = fileAccess?.url(for: folder) { return [url] }
        return []
    }

    /// Whether a photo or a folder is selected, without looking up their files, for the menu bar.
    public var hasSelectedFiles: Bool {
        if !browse.selectedPhotos.isEmpty { return true }
        if case .folder = selection { return true }
        return false
    }

    public func urls(of photos: [PhotoReference]) -> [URL] {
        photos.compactMap { url(ofPhoto: $0.name, in: $0.folder) }
    }

    public func url(of folder: FileReference) -> URL? {
        fileAccess?.url(for: folder)
    }

    /// Opens a Finder window with the files selected, so their location is visible.
    public func showInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        platform.revealFiles(urls)
    }

    /// Puts the paths on the pasteboard, one per line, as Finder's Copy as Pathname does.
    public func copyPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        platform.copyString(urls.map(\.path).joined(separator: "\n"))
    }

    /// Follows changes Proof is told about: drives and shares connecting and disconnecting, and
    /// Proof becoming the active app, when folders that aren't watched are read again.
    private func observeSystem() {
        platform.observe { [weak self] event in
            guard let self else { return }
            switch event {
            case .volumesChanged:
                recheckLocations()
                refreshCards()
            case .becameActive:
                // Coming back from the Finder, where the LUT library may have changed.
                looks.reload()
                becameActive()
            case .willTerminate:
                // A change made just before quitting hasn't been committed yet.
                if let photo = browse.selectedPhoto { commitEdit(of: photo) }
            }
        }
    }

    private func becameActive() {
        recheckLocations()
        linkSharedPhotos()
        // Folders that aren't watched: those on network volumes, and on iOS every folder.
        reload(contents.keys.filter { !FolderWatcher.reportsChanges || networkLocations.contains($0.locationID) })
    }

    /// Resolves the saved locations again, so a folder whose drive connected becomes available
    /// and one whose drive went away shows as offline.
    private func recheckLocations() {
        guard let fileAccess else { return }
        let before = statuses
        statuses = Dictionary(uniqueKeysWithValues: locations.map { ($0.id, fileAccess.recheck($0.id)) })
        // A folder found again after it was moved or renamed has a new name.
        if locations != fileAccess.locations { locations = fileAccess.locations }
        guard statuses != before else { return }
        // What was read on a drive that went away is forgotten, so it is read fresh when it returns.
        contents = contents.filter { isAvailable($0.key.locationID) }
        watchLocalFolders()
        browse.keep(only: visiblePhotos)
        if selection?.isAcrossFolders == true { readAllPhotos() }
        // The sidebar reads the folders it shows, but a selected subfolder may be collapsed out of view.
        if let folder = selection?.folder, isAvailable(folder.locationID) {
            Task { await load(folder) }
        }
    }

    /// Watches the available saved folders on local disks with FSEvents. Locations that are a
    /// single photo aren't watched.
    private func watchLocalFolders() {
        var local: [URL] = []
        networkLocations = []
        for location in locations {
            guard case .available(let url) = status(of: location.id) else { continue }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .volumeIsLocalKey])
            if values?.volumeIsLocal == false {
                networkLocations.insert(location.id)
            } else if values?.isDirectory == true {
                local.append(url)
            }
        }
        watcher = FolderWatcher(folders: local) { [weak self] changes in self?.foldersChanged(changes) }
    }

    /// Reads again the folders FSEvents reported, if they've been read.
    private func foldersChanged(_ changes: [FolderWatcher.Change]) {
        guard let fileAccess else { return }
        let changed = changes.compactMap { change in
            fileAccess.reference(for: change.folder).map { (folder: $0, includesSubfolders: change.includesSubfolders) }
        }
        reload(contents.keys.filter { folder in
            changed.contains { change in
                change.folder.locationID == folder.locationID
                    && (change.includesSubfolders ? folder.relativePath.starts(with: change.folder.relativePath)
                                                  : folder.relativePath == change.folder.relativePath)
            }
        })
    }

    /// Reads `folders` again in sidebar order. For All Photos, new subfolders are read afterwards.
    private func reload(_ folders: [FileReference]) {
        guard !folders.isEmpty else { return }
        let ordered = folders.sorted { $0.relativePath.count < $1.relativePath.count }
        Task {
            for folder in ordered { await load(folder, force: true) }
            if selection?.isAcrossFolders == true { readAllPhotos() }
        }
    }

    // MARK: Photos Library

    /// Something to tell the person after picking photos to link (decision 0062).
    public struct LinkNotice: Equatable {
        public var title: String
        public var message: String
        /// Proof has Limited access, and the system can let it see more photos.
        public var offersMorePhotos = false
    }

    public var linkNotice: LinkNotice?

    /// Whether the system's photo picker is open to link photos (decision 0062).
    public var isPickingPhotos = false

    /// Photos linked on another device are listed from their records before Proof may see the
    /// library (#345). Access is asked for when Photos Library is first shown, then they are listed
    /// again, with those not in this library marked missing.
    private func askForPhotosAccessIfNeeded() {
        guard isSidecarFolderKnown, linkedPhotos?.links.isEmpty == false, PhotosLink.isAccessUndetermined else { return }
        Task {
            _ = await PhotosLink.requestAccess()
            await load(LinkedPhotoStore.folder, force: true)
        }
    }

    /// Whether any photos are linked, so the sidebar shows Photos Library.
    public var hasLinkedPhotos: Bool {
        contents[LinkedPhotoStore.folder]?.photos.isEmpty == false
    }

    /// How a photo is named to the person: a linked photo by its original's file name, since its
    /// name in Proof is made from its cloud identifier.
    public func displayName(of photo: PhotoReference) -> String {
        let name = photo.folder == LinkedPhotoStore.folder
            ? linkedPhotos?.link(named: photo.name)?.originalName ?? photo.name : photo.name
        return copyName(of: photo).map { "\(name) (\($0))" } ?? name
    }

    /// Links the photos picked in the system's photo picker, by their identifiers in the Photos
    /// library, and shows Photos Library. Access to the library is asked for the first time. A photo
    /// Proof isn't allowed to see, or in a format it doesn't edit, is left out and the person is told.
    public func linkPhotos(_ identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        await link(afterPicker: true) { PhotosLink.photos(for: identifiers) }
    }

    /// Whether linked photos' sidecar folder is known yet (`useCloudSidecarFolder`). Shared photos
    /// wait for it, so none of their sidecars is written to the wrong folder.
    private var isSidecarFolderKnown = false

    /// Links the photos shared to Proof from the Photos app's share sheet since it was last active
    /// (#351). The share extension noted each one's file name and capture time, by which it is
    /// found in the library; one that can't be found is reported.
    private func linkSharedPhotos() {
        guard isSidecarFolderKnown, let inbox = SharedPhotoInbox.directory else { return }
        Task {
            let shared = await Task.detached { SharedPhotoInbox.take(from: inbox) }.value
            guard !shared.isEmpty else { return }
            await link(fromShare: true) {
                let matched = PhotosLink.identifiers(matching: shared)
                var found = PhotosLink.photos(for: matched)
                found.unmatched = shared.count - matched.count
                return found
            }
        }
    }

    /// Asks for access to the Photos library the first time, then links what `find` finds, shows
    /// Photos Library and says what was left out. Shared photos also end Edit, as sharing opens
    /// Proof to show them (#519).
    private func link(afterPicker: Bool = false, fromShare: Bool = false, _ find: @escaping @Sendable () -> PhotosLink.Found) async {
        guard let linkedPhotos else { return }
        let access = await PhotosLink.requestAccess()
        guard access == .authorized || access == .limited else {
            linkNotice = LinkNotice(title: "Proof isn't allowed to see your photos",
                                    message: Self.photosAccessSetting)
            return
        }
        let found = await Task.detached { find() }.value
        do {
            try linkedPhotos.link(found.photos)
        } catch {
            errorMessage = "Proof couldn't add the photos. (\(error.localizedDescription))"
            return
        }
        await load(LinkedPhotoStore.folder, force: true)
        if afterPicker { await waitForPickerToDismiss() }
        if !found.photos.isEmpty {
            selection = .folder(LinkedPhotoStore.folder)
            if fromShare { browse.finishEditing() }
        }
        linkNotice = Self.notice(for: found, limited: access == .limited)
    }

    /// The photo picker's sheet is still sliding away for a moment after it closes. A grid pushed or
    /// an alert shown meanwhile leaves the grid's large title blank on iPhone (#487), so both wait.
    private func waitForPickerToDismiss() async {
        #if os(iOS)
        while isPickingPhotos { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(700))
        #endif
    }

    #if os(macOS)
    static let photosAccessSetting = "You can allow it in System Settings › Privacy & Security › Photos."
    #else
    static let photosAccessSetting = "You can allow it in Settings › Apps › Proof › Photos."
    #endif

    static func notice(for found: PhotosLink.Found, limited: Bool) -> LinkNotice? {
        let picked = found.photos.count + found.unavailable + found.unsupported + found.unmatched
        func count(_ n: Int) -> String { picked == 1 ? "this photo" : n == 1 ? "1 photo" : "\(n) photos" }
        // Under Limited access a shared photo that isn't found may be one Proof isn't allowed to see.
        if found.unavailable + found.unmatched > 0, limited {
            let missing = found.unavailable + found.unmatched
            return LinkNotice(title: "Proof can't see \(count(missing))",
                              message: "You allowed Proof to see only some of your photos. Allow it to see more, then add \(missing == 1 ? "it" : "them") again.",
                              offersMorePhotos: true)
        }
        if found.unmatched > 0 {
            return LinkNotice(title: "Proof couldn't find \(count(found.unmatched)) in your library",
                              message: "Add \(found.unmatched == 1 ? "it" : "them") with Add from Photos… instead.")
        }
        if found.unavailable > 0, limited {
            return LinkNotice(title: "Proof can't see \(count(found.unavailable))",
                              message: "You allowed Proof to see only some of your photos. Allow it to see more, then add \(found.unavailable == 1 ? "it" : "them") again.",
                              offersMorePhotos: true)
        }
        if found.unavailable > 0 {
            return LinkNotice(title: "Proof couldn't add \(count(found.unavailable))",
                              message: "It may have been deleted from your library.")
        }
        if found.unsupported > 0 {
            return LinkNotice(title: "Proof couldn't add \(count(found.unsupported))",
                              message: "Proof edits RAW, JPEG and HEIC photos. Photos in other formats, such as PNG, aren't added.")
        }
        return nil
    }

    /// With Limited access, the system's sheet for choosing more photos Proof may see.
    public func allowMorePhotos() {
        platform.allowMorePhotos?()
    }

    private func refreshLocations() {
        guard let fileAccess else { return }
        // Resolving never mounts a volume, so this doesn't wait on a disconnected NAS. It follows
        // folders that were moved or renamed, so the locations are read after it.
        statuses = Dictionary(uniqueKeysWithValues: fileAccess.locations.map { ($0.id, fileAccess.resolve($0.id)) })
        locations = fileAccess.locations
        watchLocalFolders()
    }
}

