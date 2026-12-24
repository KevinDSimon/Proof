import Foundation

/// Identifies a photo by its folder and file name, so photos with the same name in different
/// folders are told apart when All Photos shows them together. A virtual copy is its photo's
/// reference with the copy's `id` (decision 0091).
public struct PhotoReference: Codable, Hashable, Sendable {
    public var folder: FileReference
    public var name: String
    /// The virtual copy's `id`, `nil` for the original's own edit.
    public var copy: String?

    public init(folder: FileReference, name: String, copy: String? = nil) {
        self.folder = folder
        self.name = name
        self.copy = copy
    }

    /// The photo itself, without the copy.
    public var original: PhotoReference { PhotoReference(folder: folder, name: name) }

    /// Every format Proof lists opens in Edit: RAW, JPEG and HEIC (#239).
    public var isEditable: Bool { FolderContents.isPhoto(name: name) }

    /// Whether the photo is RAW, judged by its extension. JPEG and HEIC photos have no RAW
    /// data, so the controls that need it, such as sharpening and the lens profile, aren't shown.
    public var isRAW: Bool { FolderContents.isRAW(name: name) }
}

/// A photo as the grid and filmstrip show it: what was read of it and the folder it is in. A
/// virtual copy is listed as a photo of its own, after its original, with its own rating and flag.
public struct ListedPhoto: Equatable, Identifiable, Sendable {
    public var folder: FileReference
    public var photo: FolderContents.Photo
    /// The virtual copy this is, `nil` for the original.
    public var copy: VirtualCopy?
    /// The name the copy is shown and exported with (`VirtualCopy.displayName(place:)`).
    public var copyName: String?

    public init(folder: FileReference, photo: FolderContents.Photo) {
        self.folder = folder
        self.photo = photo
    }

    /// `photo`'s copy at `place` among its copies, rated and flagged as the copy is.
    public init(folder: FileReference, photo: FolderContents.Photo, copyAt place: Int) {
        let copy = photo.copies[place]
        self.folder = folder
        self.photo = photo
        self.photo.metadata = copy.metadata
        self.photo.isEdited = true
        self.copy = copy
        copyName = copy.displayName(place: place)
    }

    public var id: PhotoReference { PhotoReference(folder: folder, name: photo.name, copy: copy?.id) }
    public var name: String { photo.name }

    /// The photo and then its copies.
    public static func listing(_ photo: FolderContents.Photo, in folder: FileReference) -> [ListedPhoto] {
        [ListedPhoto(folder: folder, photo: photo)] + photo.copies.indices.map { ListedPhoto(folder: folder, photo: photo, copyAt: $0) }
    }

    /// The photos of one folder, in its order, each followed by its copies.
    public static func photos(of folder: FileReference, in contents: [FileReference: FolderContents]) -> [ListedPhoto] {
        (contents[folder]?.photos ?? []).flatMap { listing($0, in: folder) }
    }

    /// Every photo under `root` that has been read, in sidebar order: a folder's own photos come
    /// before its subfolders', and subfolders follow in Finder's order. Folders not read yet are
    /// left out until they are.
    public static func photos(under root: FileReference, in contents: [FileReference: FolderContents]) -> [ListedPhoto] {
        guard let folder = contents[root] else { return [] }
        var result = photos(of: root, in: contents)
        for subfolder in folder.subfolders {
            let child = FileReference(locationID: root.locationID, relativePath: root.relativePath + [subfolder])
            result += photos(under: child, in: contents)
        }
        return result
    }
}

extension FilterCriteria {
    /// The photos that pass, in their order, with the photos in `kept` too. A photo is kept after
    /// its rating, flag or edit changes, so it doesn't vanish while it is being worked on.
    public func filter(_ photos: [ListedPhoto], keeping kept: Set<PhotoReference> = []) -> [ListedPhoto] {
        photos.filter { includes($0.photo) || kept.contains($0.id) }
    }
}

/// How a photo is marked as part of a stack: a RAW and the JPEG or HEIC of the same name beside it
/// (#157). An open stack shows every photo, side by side, as ordinary tiles; the first, the RAW,
/// also shows how many there are. A collapsed one shows only the first. A photo's virtual copies
/// follow it in its stack (decision 0091).
public enum StackMark: Equatable, Sendable {
    case first(count: Int)
    case member
}

extension StackMark {
    /// The stack marks of `photos`, in the order they are shown. A stack is a run of photos in one
    /// folder with the same name but for the extension, ignoring case, as `FolderContents` orders
    /// them, with their copies. It begins with a RAW, or with a JPEG or HEIC followed by its own
    /// copies. A JPEG whose RAW is filtered out, or a copy whose original is, starts none.
    public static func marks(in photos: [ListedPhoto]) -> [PhotoReference: StackMark] {
        var marks: [PhotoReference: StackMark] = [:]
        var start = photos.startIndex
        while start < photos.endIndex {
            let key = stackKey(photos[start])
            var end = start + 1
            while end < photos.endIndex, stackKey(photos[end]) == key { end += 1 }
            let first = photos[start].id
            if end - start > 1, first.copy == nil, first.isRAW || photos[start + 1].id.original == first {
                marks[photos[start].id] = .first(count: end - start)
                for photo in photos[(start + 1)..<end] { marks[photo.id] = .member }
            }
            start = end
        }
        return marks
    }

    /// `photos` without the photos after the first in each stack that isn't in `open`, which are
    /// collapsed. `marks` are `marks(in: photos)`.
    public static func shown(_ photos: [ListedPhoto], marks: [PhotoReference: StackMark],
                             open: Set<PhotoReference>) -> [ListedPhoto] {
        var first: PhotoReference?
        return photos.filter { photo in
            switch marks[photo.id] {
            case .first:
                first = photo.id
                return true
            case .member:
                return first.map(open.contains) ?? true
            case nil:
                return true
            }
        }
    }

    /// `shown`, with each shown photo's virtual copies after it even when its stack is collapsed:
    /// what swiping in Edit on iPad and iPhone moves through, so a photo's versions come one after
    /// another as photos do (#538). A JPEG or HEIC in a collapsed stack stays hidden.
    public static func shownWithCopies(_ photos: [ListedPhoto], marks: [PhotoReference: StackMark],
                                       open: Set<PhotoReference>) -> [ListedPhoto] {
        let shown = Set(shown(photos, marks: marks, open: open).map(\.id))
        return photos.filter { shown.contains($0.id) || ($0.copy != nil && shown.contains($0.id.original)) }
    }

    /// The photos that deleting `selected` deletes, in order, each without its copies, which go with
    /// it: the photos selected, and for the first photo of a collapsed stack every photo in the
    /// stack, such as the JPEG of a RAW (#604). `marks` are `marks(in: photos)`.
    public static func deleted(with selected: Set<PhotoReference>, in photos: [ListedPhoto],
                               marks: [PhotoReference: StackMark], open: Set<PhotoReference>) -> [PhotoReference] {
        var first: PhotoReference?
        return photos.compactMap { photo in
            switch marks[photo.id] {
            case .first: first = photo.id
            case .member: break
            case nil: first = nil
            }
            guard photo.copy == nil else { return nil }
            let isInDeletedStack = first.map { selected.contains($0) && !open.contains($0) } ?? false
            return selected.contains(photo.id) || isInDeletedStack ? photo.id : nil
        }
    }

    /// The JPEG and HEIC photos named like a RAW in `deleted` that the filter hides, so deleting the
    /// RAW would leave them unseen (#607). `photos` are the photos before the filter, `visible`
    /// those that pass it, whether or not their stack is collapsed.
    public static func hiddenByFilter(besides deleted: [PhotoReference], in photos: [ListedPhoto],
                                      visible: [ListedPhoto]) -> [PhotoReference] {
        let stacks = Set(deleted.filter(\.isRAW).map(stackKey))
        let kept = Set(visible.map(\.id)).union(deleted)
        return photos.filter { $0.copy == nil && !$0.id.isRAW && !kept.contains($0.id) && stacks.contains(stackKey($0)) }.map(\.id)
    }

    /// The first photo of the stack `photo` is in, `photo` itself if it is the first, or `nil`
    /// when it isn't in one. `marks` are `marks(in: photos)`.
    public static func first(of photo: PhotoReference, in photos: [ListedPhoto],
                             marks: [PhotoReference: StackMark]) -> PhotoReference? {
        guard marks[photo] != nil, let index = photos.firstIndex(where: { $0.id == photo }) else { return nil }
        return photos[...index].last { if case .first = marks[$0.id] { true } else { false } }?.id
    }

    private static func stackKey(_ photo: ListedPhoto) -> PhotoReference { stackKey(photo.id) }

    private static func stackKey(_ photo: PhotoReference) -> PhotoReference {
        PhotoReference(folder: photo.folder, name: (photo.name as NSString).deletingPathExtension.lowercased())
    }
}
