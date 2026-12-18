import PhotosUI
import ProofKit
import SwiftUI

/// All Photos and the filter rows, Photos Library, then the saved folders and their subfolders,
/// exactly as they are on disk.
public struct FolderSidebar: View {
    @Bindable var library: Library
    @State private var removing: SavedLocation?
    /// Photos picked in the system's photo picker to link (decision 0062).
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @Environment(\.foldersFollowFiles) private var foldersFollowFiles

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        List(selection: $library.selection) {
            rows
                #if os(iOS)
                // The iPad sidebar's lighter row gray, the inspector cards' own, where the grouped
                // style would draw iPhone's rows darker than the gray behind them (#335). Only
                // where a tap opens the row: a row background replaces the iPad sidebar's
                // selection highlight.
                .listRowBackground(foldersFollowFiles ? Color.sheetBackground : nil)
                #endif
        }
        // Made anew when Photos Library appears or goes. The Mac's outline otherwise keeps drawing
        // the row selected after the selection moves on when it appears already selected, as
        // when Proof opens with it selected or right after the first photos are linked.
        .id(library.hasLinkedPhotos)
        // The same plain color as the grid and the photo's canvas, instead of the sidebar material,
        // so the window reads as one surface.
        .scrollContentBackground(.hidden)
        #if os(iOS)
        // Rows on grouped cards, as on iPhone. The iPad sidebar's own style draws them
        // flat on the interface gray, where they don't read as rows (#335).
        .listStyle(.insetGrouped)
        // The grouped style leaves a header's height above the first section, which has none.
        .contentMargins(.top, 0, for: .scrollContent)
        #endif
        .softTopScrollEdge()
        .background(Color.interfaceBackground.ignoresSafeArea())
        #if os(iOS)
        // iOS has no FSEvents, so each saved folder and the folders already read in it are read
        // again here, as on returning to Proof. A drive plugged in or unplugged since is found too.
        .refreshable { library.refresh() }
        #endif
        #if os(macOS)
        .onDeleteCommand {
            removing = library.locations.first {
                library.selection == .folder(FileReference(locationID: $0.id, relativePath: []))
            }
        }
        #endif
        .toolbar {
            // The sidebar is hidden while editing, and so is its button.
            if !library.isEditing {
                #if os(iOS)
                // One button for both places photos come from: a folder in Files, or photos
                // linked from the Photos library (decision 0062).
                Menu("Add", systemImage: "plus") {
                    Button("Add Folder…", systemImage: "folder") { library.requestFolder(.add) }
                    Button("Add from Photos…", systemImage: "photo.on.rectangle") { library.isPickingPhotos = true }
                }
                #else
                Menu("Add", systemImage: "plus") {
                    Button("Add Folder…") { library.requestFolder(.add) }
                    Button("Add from Photos…") { library.isPickingPhotos = true }
                }
                .help("Add a folder of photos, or photos from your Photos library")
                #endif
            }
        }
        // The photo library is passed so each picked photo has its identifier there, which is how
        // it is linked rather than copied.
        .photosPicker(isPresented: $library.isPickingPhotos, selection: $pickedPhotos, matching: .images,
                      preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: pickedPhotos) {
            let identifiers = pickedPhotos.compactMap(\.itemIdentifier)
            guard !identifiers.isEmpty else { return }
            pickedPhotos = []
            Task { await library.linkPhotos(identifiers) }
        }
        .confirmationDialog("Remove “\(removing?.name ?? "")” from Proof?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible,
                            presenting: removing) { location in
            Button("Remove", role: .destructive) { library.remove(location) }
        } message: { _ in
            Text("The photos and edits in this folder are not deleted. You can add it again later.")
        }
    }

    @ViewBuilder private var rows: some View {
        if !library.locations.isEmpty || library.hasLinkedPhotos {
            SidebarLabel(name: "All Photos", systemImage: "photo.on.rectangle")
                .help("Photos from every saved folder and its subfolders, and from Photos Library")
                .tag(SidebarItem.allPhotos)
            let counts = library.filterCounts
            ForEach(PhotoFilter.allCases, id: \.self) { filter in
                FilterLabel(filter: filter, count: counts[filter] ?? 0)
                    .tag(SidebarItem.filtered(filter))
            }
        }
        // A group of its own: it holds photos, like the folders, rather than narrowing them.
        if library.hasLinkedPhotos {
            Section {
                SidebarLabel(name: Library.photosLibraryName, systemImage: "photo.stack")
                    .help("Photos added from the Photos library")
                    .tag(SidebarItem.folder(LinkedPhotoStore.folder))
            }
        }
        // Mac: memory cards while they are plugged in, to import from rather than browse (#586).
        if !library.cards.isEmpty {
            Section("Cards") {
                ForEach(library.cards) { status in
                    CardRow(library: library, status: status)
                }
            }
        }
        if !library.locations.isEmpty {
            Section("Folders") {
                ForEach(library.locations) { location in
                    LocationRow(library: library, location: location) { removing = $0 }
                }
            }
        }
    }
}

/// A memory card with how many of its photos are new, and its Import button. It has no tag, so it
/// isn't selected: the card is imported from, not browsed.
private struct CardRow: View {
    let library: Library
    let status: Library.CardStatus

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                // Import on the name's line leaves the count the row's whole width.
                HStack {
                    Text(status.card.name)
                    Spacer()
                    if status.hasNewPhotos {
                        // Link text, as a missing folder's Locate…, so the sidebar's row actions read alike.
                        Button { library.importCard(status.card) } label: {
                            Text("Import").minimumTouchTarget()
                        }
                            .buttonStyle(.borderless)
                            .disabled(!library.canImportCards)
                            .help("Copy the photos on this card that aren't in the archive yet. The card isn't changed.")
                    }
                }
                if let count = status.countText, let short = status.shortCountText {
                    // The Mac's sidebar rows don't grow to wrap a line, so a narrow sidebar
                    // shows the shorter count rather than cutting it off.
                    ViewThatFits(in: .horizontal) {
                        Text(count)
                        Text(short)
                    }
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: "sdcard")
                .foregroundStyle(.secondary)
        }
    }
}

/// A saved folder. When it can't be reached it is dimmed and doesn't expand.
private struct LocationRow: View {
    let library: Library
    let location: SavedLocation
    let remove: (SavedLocation) -> Void
    @Environment(\.foldersFollowFiles) private var foldersFollowFiles

    var body: some View {
        let root = FileReference(locationID: location.id, relativePath: [])
        switch library.status(of: location.id) {
        case .available:
            FolderRow(library: library, folder: root, name: location.name, remove: remove)
        case .offline where !library.offersLocate(location.id):
            folderLabel(location.name)
                .foregroundStyle(.secondary)
                .help("The drive or network volume this folder is on isn't connected.")
                .tag(SidebarItem.folder(root))
                .contextMenu { FolderContextMenu(library: library, folder: root, remove: remove) }
                .removeSwipe(library: library, folder: root, remove: remove)
        case .offline, .missing:
            HStack {
                folderLabel(location.name)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { library.requestFolder(.locate(location)) } label: {
                    Text("Locate…").minimumTouchTarget()
                }
                    // Reads as a link and, on iPad and iPhone, takes its own tap instead of selecting the row.
                    .buttonStyle(.borderless)
            }
            .help("Proof can't find this folder. It was last at \(location.lastKnownURL.path).")
            .tag(SidebarItem.folder(root))
            .contextMenu { FolderContextMenu(library: library, folder: root, remove: remove) }
            .removeSwipe(library: library, folder: root, remove: remove)
        }
    }
}

extension LocationRow {
    /// A saved folder that can't be reached, lined up with the others on iPad and iPhone.
    @ViewBuilder func folderLabel(_ name: String) -> some View {
        if FolderRow.arrowLeads {
            PhoneFolderLabel(name: name, isDimmed: true) { DisclosureArrow.placeholder }
        } else {
            SidebarLabel(name: name, isDimmed: true)
        }
    }
}

/// A folder with its photo count. Its subfolders are read when it first appears,
/// so the disclosure triangle shows only for folders that have subfolders.
private struct FolderRow: View {
    let library: Library
    let folder: FileReference
    let name: String
    let remove: (SavedLocation) -> Void
    @State private var isExpanded = false
    @State private var hasExpandedFirst = false
    /// How far each level of subfolders is indented on iPad and iPhone: about one icon column.
    @ScaledMetric private var indent: CGFloat = 40
    /// Set on iPhone (#313). There the tree starts expanded, so subfolders are seen without
    /// finding the disclosure arrow.
    @Environment(\.foldersFollowFiles) private var foldersFollowFiles

    /// iPad and iPhone lay folder rows out as in Files, with the disclosure arrow leading the row
    /// (#313, #365). The Mac keeps the standard sidebar outline.
    static var arrowLeads: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if Self.arrowLeads {
                phoneRows
            } else if let contents = library.contents[folder], !contents.subfolders.isEmpty {
                DisclosureGroup(isExpanded: $isExpanded) {
                    ForEach(contents.subfolders, id: \.self) { subfolder in
                        FolderRow(library: library,
                                  folder: FileReference(locationID: folder.locationID,
                                                        relativePath: folder.relativePath + [subfolder]),
                                  name: subfolder, remove: remove)
                    }
                } label: {
                    label
                }
            } else {
                label
            }
        }
        .task { await library.load(folder) }
        .onAppear {
            if foldersFollowFiles, !hasExpandedFirst {
                hasExpandedFirst = true
                isExpanded = true
            }
            revealSelection()
        }
        // A subfolder opened from the grid's tiles is selected; its folder expands so its row shows.
        .onChange(of: library.selection) { revealSelection() }
    }

    private func revealSelection() {
        if let selected = library.selection?.folder, selected != folder, folder.contains(selected) {
            isExpanded = true
        }
    }

    private var label: some View {
        SidebarLabel(name: name, count: library.contents[folder]?.photos.count ?? 0)
            .tag(SidebarItem.folder(folder))
            .contextMenu { FolderContextMenu(library: library, folder: folder, remove: remove) }
    }

    /// iPad's and iPhone's rows, as in Files: the disclosure arrow leads the row, in the icon column the rows
    /// above use, and the folder's symbol sits where their names start. A folder without
    /// subfolders leaves the arrow's place empty, so every row lines up, and each level is
    /// indented by one column. `DisclosureGroup` puts the arrow at the trailing end on iPhone,
    /// where it reads as the arrow that opens the row.
    @ViewBuilder private var phoneRows: some View {
        let subfolders = library.subfolders(of: folder)
        PhoneFolderLabel(name: name, count: library.contents[folder]?.photos.count ?? 0) {
            if subfolders.isEmpty {
                DisclosureArrow.placeholder
            } else {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    DisclosureArrow(isExpanded: isExpanded)
                        // A 44-point target around the arrow.
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .padding(-12)
                }
                // Takes its own tap instead of selecting the row.
                .buttonStyle(.borderless)
                .accessibilityLabel(isExpanded ? "Collapse \(name)" : "Expand \(name)")
            }
        }
        .padding(.leading, CGFloat(folder.relativePath.count) * indent)
        .tag(SidebarItem.folder(folder))
        .contextMenu { FolderContextMenu(library: library, folder: folder, remove: remove) }
        .removeSwipe(library: library, folder: folder, remove: remove)
        if isExpanded {
            ForEach(subfolders, id: \.self) { subfolder in
                FolderRow(library: library, folder: subfolder, name: library.name(of: subfolder), remove: remove)
            }
        }
    }
}

extension View {
    /// Swiping a saved folder's row offers Remove on iOS. Its subfolders' rows offer nothing,
    /// since they are part of the saved folder and removing it from one of them would remove
    /// the folder it is in (#365).
    @ViewBuilder fileprivate func removeSwipe(library: Library, folder: FileReference,
                                              remove: @escaping (SavedLocation) -> Void) -> some View {
        #if os(iOS)
        if folder.relativePath.isEmpty, let location = library.locations.first(where: { $0.id == folder.locationID }) {
            swipeActions {
                Button("Remove", systemImage: "minus.circle", role: .destructive) { remove(location) }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// The disclosure arrow that leads a folder row on iPad and iPhone (#313), gray rather than the
/// button's tint, since the highlight is for marks of state only.
private struct DisclosureArrow: View {
    let isExpanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.secondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
    }

    /// The arrow's place in a row that can't expand, kept so the row lines up with the others.
    static var placeholder: some View {
        DisclosureArrow(isExpanded: false).hidden().accessibilityHidden(true)
    }
}

/// A folder row's label on iPhone: `disclosure` in the label's icon column, so it lines up with
/// the icons of All Photos and the filter rows, then the folder symbol and name in the title,
/// so the symbol lines up with their names.
private struct PhoneFolderLabel<Disclosure: View>: View {
    let name: String
    var count = 0
    var isDimmed = false
    @ViewBuilder let disclosure: Disclosure

    var body: some View {
        Label {
            HStack(spacing: 10) {
                FolderIcon(isDimmed: isDimmed)
                Text(name)
            }
        } icon: {
            disclosure
        }
        .badge(count == 0 ? nil : Text(count, format: .number))
    }
}

/// The right-click menu of a folder in the sidebar. Remove Folder… and Locate… are for saved
/// folders only, since subfolders are part of the saved folder they're in.
private struct FolderContextMenu: View {
    let library: Library
    let folder: FileReference
    let remove: (SavedLocation) -> Void

    var body: some View {
        let url = library.url(of: folder)
        #if os(macOS)
        Button("Show in Finder") { if let url { library.showInFinder([url]) } }
            .disabled(url == nil)
        #endif
        Button("Copy Path") { if let url { library.copyPaths([url]) } }
            .disabled(url == nil)
        Button("Refresh") { library.refresh(folder) }
            .disabled(url == nil)
        #if os(macOS)
        Button("File to Archive…") { library.requestFileFolderToArchive(folder) }
            .disabled(url == nil || !library.canFileFolderToArchive(folder))
        #endif
        if folder.relativePath.isEmpty, let location = library.locations.first(where: { $0.id == folder.locationID }) {
            Divider()
            if library.offersLocate(location.id) {
                Button("Locate…") { library.requestFolder(.locate(location)) }
            }
            Button("Remove Folder…") { remove(location) }
        }
    }
}

/// A row's name with a gray symbol instead of the accent-colored one a sidebar gives it, so the
/// sidebar stays neutral.
/// A filter row: its symbol and name, with stars drawn as star glyphs, and how many photos match,
/// zero included.
private struct FilterLabel: View {
    let filter: PhotoFilter
    let count: Int
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Label {
            if let rating = filter.rating {
                HStack(spacing: 1) {
                    ForEach(0..<rating, id: \.self) { _ in Image(systemName: "star.fill") }
                }
                .imageScale(.small)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(filter.title)
            } else {
                Text(filter.title)
            }
        } icon: {
            Image(systemName: Self.symbol(for: filter))
                .foregroundStyle(prominence == .increased ? AnyShapeStyle(.foreground) : AnyShapeStyle(.secondary))
        }
        .badge(Text(count, format: .number))
        .help(help)
    }

    private var help: String {
        switch filter {
        case .flagged: "Flagged photos from every saved folder"
        case .rejected: "Rejected photos from every saved folder"
        case .edited: "Edited photos from every saved folder"
        default: "Photos rated exactly \(filter.title.lowercased()) from every saved folder, except rejected ones"
        }
    }

    static func symbol(for filter: PhotoFilter) -> String {
        switch filter {
        case .flagged: "flag"
        case .rejected: "flag.slash"
        case .edited: "slider.horizontal.3"
        default: "star"
        }
    }
}

private struct SidebarLabel: View {
    let name: String
    /// A symbol, or none for a folder, which shows the manila folder.
    var systemImage: String?
    /// The number of photos, shown as the row's badge. Zero shows none.
    var count = 0
    var isDimmed = false
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Label {
            Text(name)
        } icon: {
            if let systemImage {
                // In a selected row the symbol takes the row's text color.
                Image(systemName: systemImage)
                    .foregroundStyle(prominence == .increased ? AnyShapeStyle(.foreground) : AnyShapeStyle(.secondary))
            } else {
                FolderIcon(isDimmed: isDimmed)
            }
        }
        .badge(count == 0 ? nil : Text(count, format: .number))
    }
}

extension View {
    /// What Proof tells the person after photos are picked to link (`Library.linkNotice`). Apply it
    /// where it stays on screen once Photos Library is shown, since linking opens it.
    public func linkNoticeAlert(_ library: Library) -> some View {
        alert(library.linkNotice?.title ?? "", isPresented: Binding(get: { library.linkNotice != nil },
                                                                   set: { if !$0 { library.linkNotice = nil } }),
              presenting: library.linkNotice) { notice in
            if notice.offersMorePhotos {
                Button("Allow More Photos…") { library.allowMorePhotos() }
                Button("Not Now", role: .cancel) {}
            } else {
                Button("OK") {}
            }
        } message: { notice in
            Text(notice.message)
        }
    }
}
