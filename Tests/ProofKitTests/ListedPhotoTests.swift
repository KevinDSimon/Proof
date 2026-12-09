import Foundation
import Testing
@testable import ProofKit

struct ListedPhotoTests {
    let location = UUID()

    func folder(_ path: String...) -> FileReference {
        FileReference(locationID: location, relativePath: path)
    }

    func contents(subfolders: [String], photos: [String]) -> FolderContents {
        FolderContents(subfolders: subfolders, photos: photos.map { FolderContents.Photo(name: $0, isEdited: false) })
    }

    @Test("A tree lists a folder's own photos, then each subfolder's in order, and skips folders not read yet")
    func treeOrder() {
        let read: [FileReference: FolderContents] = [
            folder(): contents(subfolders: ["Albums", "Unread"], photos: ["root.DNG"]),
            folder("Albums"): contents(subfolders: ["Coast", "Desert"], photos: []),
            folder("Albums", "Coast"): contents(subfolders: [], photos: ["IMG_1.DNG", "IMG_2.DNG"]),
            folder("Albums", "Desert"): contents(subfolders: [], photos: ["IMG_1.DNG"]),
        ]
        let photos = ListedPhoto.photos(under: folder(), in: read)
        #expect(photos.map(\.name) == ["root.DNG", "IMG_1.DNG", "IMG_2.DNG", "IMG_1.DNG"])
        #expect(photos[1].folder == folder("Albums", "Coast"))
        #expect(photos[3].folder == folder("Albums", "Desert"))
        #expect(Set(photos.map(\.id)).count == 4)
    }

    @Test("A folder's subfolders are references under it, in its order, and none before it is read")
    func subfolderReferences() {
        let read: [FileReference: FolderContents] = [
            folder("Albums"): contents(subfolders: ["Coast", "Desert"], photos: ["IMG_1.DNG"]),
        ]
        #expect(FolderContents.subfolders(of: folder("Albums"), in: read) == [folder("Albums", "Coast"), folder("Albums", "Desert")])
        #expect(FolderContents.subfolders(of: folder("Albums", "Coast"), in: read).isEmpty)
        #expect(folder("Albums").subfolder("Coast").locationID == location)
    }

    @Test("A tree whose top folder hasn't been read has no photos yet")
    func unreadRoot() {
        #expect(ListedPhoto.photos(under: folder(), in: [:]).isEmpty)
    }

    func listed(_ name: String, rating: Int? = nil, flag: PhotoMetadata.Flag = .unflagged,
                isEdited: Bool = false) -> ListedPhoto {
        let metadata = rating == nil && flag == .unflagged ? nil : PhotoMetadata(rating: rating ?? 0, flag: flag)
        return ListedPhoto(folder: folder(), photo: FolderContents.Photo(name: name, isEdited: isEdited, metadata: metadata))
    }

    @Test("Edited and Unedited split the photos by whether they have an edit")
    func editsFilter() {
        let photos = [listed("a", isEdited: true), listed("b"), listed("c", rating: 3, isEdited: true)]
        #expect(FilterCriteria(edits: .edited).filter(photos).map(\.name) == ["a", "c"])
        #expect(FilterCriteria(edits: .unedited).filter(photos).map(\.name) == ["b"])
        #expect(FilterCriteria(rating: 3, edits: .unedited).filter(photos).isEmpty)
        #expect(FilterCriteria(edits: .unedited).summary == "Unedited")
    }

    @Test("A kept photo stays in its place in the filtered list after it stops matching")
    func keptPhoto() {
        let photos = [listed("a", flag: .flagged), listed("b"), listed("c", flag: .flagged)]
        let flagged = FilterCriteria(flag: .flagged)
        #expect(flagged.filter(photos).map(\.name) == ["a", "c"])
        #expect(flagged.filter(photos, keeping: [photos[1].id]).map(\.name) == ["a", "b", "c"])
    }

    @Test("Next and previous photo step through the filtered list, skipping photos that don't match")
    func filteredNavigation() {
        let photos = [listed("a", rating: 4), listed("b", rating: 2), listed("c"), listed("d", rating: 5)]
        let fourAndUp = FilterCriteria(rating: 4, includesHigherRatings: true).filter(photos)
        var browse = BrowseState()
        browse.selectedPhoto = photos[0].id
        browse.move(.right, in: fourAndUp, columns: fourAndUp.count)
        #expect(browse.selectedPhoto == photos[3].id)
        // The last photo is the end of the filmstrip.
        browse.move(.right, in: fourAndUp, columns: fourAndUp.count)
        #expect(browse.selectedPhoto == photos[3].id)
        browse.move(.left, in: fourAndUp, columns: fourAndUp.count)
        #expect(browse.selectedPhoto == photos[0].id)
    }

    @Test("A RAW and the JPEG or HEIC of the same name are a stack; the RAW shows the count")
    func stacks() {
        let here = folder("Trip")
        let photos = ["IMG_1.CR3", "IMG_1.JPG", "IMG_2.DNG", "IMG_3.NEF", "img_3.heic", "IMG_3.JPG", "IMG_4.JPG"]
            .map { ListedPhoto(folder: here, photo: FolderContents.Photo(name: $0, isEdited: false)) }
        let marks = StackMark.marks(in: photos)
        #expect(photos.map { marks[$0.id] } == [.first(count: 2), .member, nil, .first(count: 3), .member, .member, nil])
    }

    @Test("A JPEG is unmarked when its RAW is filtered out or in another folder")
    func noStackWithoutRAW() {
        let a = ListedPhoto(folder: folder("A"), photo: FolderContents.Photo(name: "IMG_1.CR3", isEdited: false))
        let b = ListedPhoto(folder: folder("B"), photo: FolderContents.Photo(name: "IMG_1.JPG", isEdited: false))
        let c = ListedPhoto(folder: folder("B"), photo: FolderContents.Photo(name: "IMG_1.HEIC", isEdited: false))
        #expect(StackMark.marks(in: [a, b]).isEmpty)
        #expect(StackMark.marks(in: [b, c]).isEmpty)
    }

    @Test("A collapsed stack shows only its first photo; an open one shows all of them")
    func collapsedStacks() {
        let here = folder("Trip")
        let photos = ["IMG_1.CR3", "IMG_1.JPG", "IMG_2.NEF", "IMG_2.HEIC", "IMG_2.JPG", "IMG_3.JPG"]
            .map { ListedPhoto(folder: here, photo: FolderContents.Photo(name: $0, isEdited: false)) }
        let marks = StackMark.marks(in: photos)
        let second = photos[2].id

        #expect(StackMark.shown(photos, marks: marks, open: []).map(\.name) == ["IMG_1.CR3", "IMG_2.NEF", "IMG_3.JPG"])
        #expect(StackMark.shown(photos, marks: marks, open: [second]).map(\.name)
                == ["IMG_1.CR3", "IMG_2.NEF", "IMG_2.HEIC", "IMG_2.JPG", "IMG_3.JPG"])
        #expect(StackMark.first(of: photos[4].id, in: photos, marks: marks) == second)
        #expect(StackMark.first(of: second, in: photos, marks: marks) == second)
        #expect(StackMark.first(of: photos[5].id, in: photos, marks: marks) == nil)
    }

    @Test("Swiping in Edit reaches the copies of a collapsed stack's photos, but not its JPEG")
    func swipedCopies() {
        let here = folder("Trip")
        var raw = FolderContents.Photo(name: "IMG_1.CR3", isEdited: true)
        raw.copies = [VirtualCopy(recipe: EditRecipe()), VirtualCopy(recipe: EditRecipe())]
        var jpeg = FolderContents.Photo(name: "IMG_1.JPG", isEdited: true)
        jpeg.copies = [VirtualCopy(recipe: EditRecipe())]
        let single = FolderContents.Photo(name: "IMG_2.JPG", isEdited: false)
        let photos = [raw, jpeg, single].flatMap { ListedPhoto.listing($0, in: here) }
        let marks = StackMark.marks(in: photos)

        let swiped = StackMark.shownWithCopies(photos, marks: marks, open: [])
        #expect(swiped.map(\.id) == [photos[0].id, photos[1].id, photos[2].id, photos[5].id])
        #expect(StackMark.shownWithCopies(photos, marks: marks, open: [photos[0].id]).map(\.id) == photos.map(\.id))
    }
}

