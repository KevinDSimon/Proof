import ProofKit
import SwiftUI

/// One row of thumbnails under the photo in Edit, showing the photos that pass the filter, each
/// with its name under it, so a photo's versions can be told apart (#137). The
/// current photo is marked with an outline. A click or tap, or on the Mac the left and right
/// arrow keys, switch to another photo without leaving Edit. On the Mac, ⌘-click and ⇧-click
/// select several photos to paste settings to or rate together, keeping the photo shown.
public struct Filmstrip: View {
    @Bindable var library: Library
    let photos: [ListedPhoto]

    public init(library: Library, photos: [ListedPhoto]) {
        self.library = library
        self.photos = photos
    }

    @State private var images: [PhotoReference: CGImage] = [:]
    @State private var finished: Set<PhotoReference> = []
    /// The LUT library's generation the thumbnails were loaded at.
    @State private var lutGeneration = 0
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public static let height: CGFloat = 108
    private static let spacing: CGFloat = 4
    /// A thumbnail's room, wider than tall so a landscape photo and most names fit.
    private static let thumbnailSize = CGSize(width: 96, height: 72)

    public var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                LazyHStack(spacing: Self.spacing) {
                    let stacks = library.stackMarks
                    ForEach(photos) { photo in
                        cell(for: photo, stack: stacks[photo.id])
                            .id(photo.id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.never)
            .onChange(of: library.browse.selectedPhoto) { _, photo in
                guard let photo else { return }
                withAnimation(reduceMotion ? nil : .default) { scroller.scrollTo(photo, anchor: .center) }
            }
            .onAppear {
                if let photo = library.browse.selectedPhoto { scroller.scrollTo(photo, anchor: .center) }
            }
        }
        .frame(height: Self.height)
        #if os(macOS)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onMoveCommand { direction in
            // A single row: left and right step through the photos and stop at the ends.
            let move: BrowseState.Move? = switch direction {
            case .left: .left
            case .right: .right
            default: nil
            }
            if let move { library.browse.move(move, in: photos, columns: photos.count) }
        }
        .onAppear { isFocused = true }
        #endif
        // Loaded again when the LUT library changes, since edited thumbnails show looks.
        // The photos collapsed stacks hide too, which peek out above them.
        .task(id: ThumbnailLoad(photos: library.visiblePhotos, lutGeneration: library.looks.generation)) {
            if lutGeneration != library.looks.generation {
                lutGeneration = library.looks.generation
                finished = []
            }
            await ThumbnailGrid.loadThumbnails(of: library.visiblePhotos, images: $images, finished: $finished, library: library)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filmstrip")
    }

    @ViewBuilder private func thumbnail(for photo: ListedPhoto, stack: StackMark?) -> some View {
        ZStack {
            if let image = library.editedThumbnails[photo.id] ?? images[photo.id] {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(.rect(cornerRadius: SelectionOutline.photoCornerRadius))
                    .ratingBadges(photo.photo.metadata, isEdited: photo.photo.isEdited, isInCloud: library.showsInCloud(photo),
                                  isDownloading: library.downloadingPhotos.contains(photo.id), stack: stack,
                                  isStackOpen: library.isStackOpen(photo.id),
                                  toggleStack: { library.toggleStackAnimated(of: photo.id) }, size: 8)
                    .stackLayers(library.hiddenStackPhotos(of: photo.id).map { library.editedThumbnails[$0] ?? images[$0] },
                                     inStack: stack != nil, step: 3)
            } else if photo.photo.isMissing {
                RoundedRectangle(cornerRadius: SelectionOutline.photoCornerRadius)
                    .fill(.quaternary)
                    .overlay { LinkedPhotoTile.missing(size: .body) }
            } else if finished.contains(photo.id) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .help("This photo couldn't be read.")
            } else {
                RoundedRectangle(cornerRadius: SelectionOutline.photoCornerRadius)
                    .fill(.quaternary)
            }
        }
    }

    private func cell(for photo: ListedPhoto, stack: StackMark?) -> some View {
        let isCurrent = library.browse.selectedPhoto == photo.id
        let isSelected = library.browse.selectedPhotos.contains(photo.id)
        return VStack(spacing: 6) {
            thumbnail(for: photo, stack: stack)
                .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
            // A copy's own name, as in the grid; the tooltip gives the file's too.
            Text(photo.copyName ?? library.displayName(of: photo.id))
                .font(.tileName)
                .foregroundStyle(isCurrent ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.thumbnailSize.width)
        }
        .selectionOutline(isSelected, padding: 4)
        .contentShape(Rectangle())
        .onTapGesture {
            library.click(photo.id, in: photos)
            isFocused = true
        }
        .contextMenu { PhotoContextMenu(library: library, photo: photo.id) }
        .help(library.displayName(of: photo.id))
        .accessibilityElement()
        .accessibilityLabel(RatingBadges.accessibilityLabel(name: library.displayName(of: photo.id), metadata: photo.photo.metadata,
                                                                 isEdited: photo.photo.isEdited, stack: stack,
                                                                 isInCloud: library.showsInCloud(photo)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(isCurrent && library.browse.hasMultipleSelection ? "Shown" : "")
        .accessibilityAction(named: isSelected ? "Remove from Selection" : "Add to Selection") {
            library.browse.toggle(photo.id, in: photos)
        }
        .accessibilityActions {
            if case .first = stack {
                Button(library.isStackOpen(photo.id) ? "Collapse Stack" : "Open Stack") {
                    library.toggleStackAnimated(of: photo.id)
                }
            }
        }
    }
}
