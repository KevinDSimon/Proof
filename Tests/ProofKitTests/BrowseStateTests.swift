import Foundation
import Testing
@testable import ProofKit

struct BrowseStateTests {
    let folder = FileReference(locationID: UUID(), relativePath: ["Trip"])
    var photos: [ListedPhoto] {
        (1...7).map { ListedPhoto(folder: folder, photo: FolderContents.Photo(name: "IMG_\($0).DNG", isEdited: false)) }
    }

    func ref(_ number: Int) -> PhotoReference {
        PhotoReference(folder: folder, name: "IMG_\(number).DNG")
    }

    @Test("Edit needs a selected photo, and Done returns to Browse with the same photo selected")
    func editAndDone() {
        var state = BrowseState()
        state.edit()
        #expect(state.mode == .browsing)

        state.selectedPhoto = ref(3)
        state.edit()
        #expect(state.mode == .editing)

        state.finishEditing()
        #expect(state.mode == .browsing)
        #expect(state.selectedPhoto == ref(3))
    }

    @Test("A JPEG or HEIC photo opens in Edit, as a RAW does")
    func jpegOpensInEdit() {
        for name in ["IMG_1.JPG", "IMG_1.heic"] {
            var state = BrowseState()
            state.selectedPhoto = PhotoReference(folder: folder, name: name)
            state.edit()
            #expect(state.mode == .editing)
        }
    }

    @Test("Deselecting in Browse clears every selected photo, and a later ⇧-click starts a new range")
    func deselectEverything() {
        var state = BrowseState(selectedPhoto: ref(2))
        state.selectAll(photos)
        state.selectedPhoto = nil
        #expect(state.selectedPhotos.isEmpty)
        #expect(state.mode == .browsing)

        state.extend(to: ref(5), in: photos)
        #expect(state.selectedPhotos == [ref(5)])
    }

    @Test("Backslash's original shows only in Edit, and ends when leaving the photo or Edit")
    func showOriginal() {
        var state = BrowseState(selectedPhoto: ref(3))
        state.toggleOriginal()
        #expect(!state.isShowingOriginal)

        state.edit()
        state.toggleOriginal()
        #expect(state.isShowingOriginal)
        state.toggleOriginal()
        #expect(!state.isShowingOriginal)

        state.toggleOriginal()
        state.selectedPhoto = ref(3)
        #expect(state.isShowingOriginal)
        state.selectedPhoto = ref(4)
        #expect(!state.isShowingOriginal)

        state.toggleOriginal()
        state.finishEditing()
        #expect(!state.isShowingOriginal)

        state.edit()
        state.toggleOriginal()
        state.showEdited()
        #expect(!state.isShowingOriginal)
    }

    @Test("A photo the filter hides is deselected, which leaves Edit")
    func keepOnlyShownPhotos() {
        var state = BrowseState(selectedPhoto: ref(3))
        state.edit()
        state.keep(only: photos)
        #expect(state.mode == .editing)

        state.keep(only: Array(photos.prefix(2)))
        #expect(state.selectedPhoto == nil)
        #expect(state.mode == .browsing)
    }

    @Test("The position counts from 1 among the shown photos")
    func position() {
        #expect(BrowseState(selectedPhoto: ref(3)).position(in: photos) == 3)
        #expect(BrowseState(selectedPhoto: PhotoReference(folder: folder, name: "other.DNG")).position(in: photos) == nil)
        #expect(BrowseState().position(in: photos) == nil)
    }

    @Test("Arrow keys move through a grid of rows and stop at its edges")
    func moveInGrid() {
        // Three columns:  1 2 3 / 4 5 6 / 7
        var state = BrowseState()
        state.move(.down, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(1))

        state.move(.left, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(1))
        state.move(.up, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(1))

        state.move(.down, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(4))
        state.move(.right, in: photos, columns: 3)
        state.move(.right, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(6))
        state.move(.right, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(6))

        state.move(.down, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(6))
        state.move(.left, in: photos, columns: 3)
        state.move(.left, in: photos, columns: 3)
        state.move(.down, in: photos, columns: 3)
        #expect(state.selectedPhoto == ref(7))
    }

    @Test("In a single row, as in the filmstrip, left and right step through the photos and stop at the ends")
    func moveInSingleRow() {
        var state = BrowseState(selectedPhoto: ref(1))
        state.move(.left, in: photos, columns: photos.count)
        #expect(state.selectedPhoto == ref(1))
        state.move(.right, in: photos, columns: photos.count)
        #expect(state.selectedPhoto == ref(2))

        state.selectedPhoto = ref(7)
        state.move(.right, in: photos, columns: photos.count)
        #expect(state.selectedPhoto == ref(7))
        state.move(.left, in: photos, columns: photos.count)
        #expect(state.selectedPhoto == ref(6))
    }

    @Test("A tap in the iPhone grid selects one photo, a second tap deselects it, and Back from Edit keeps it selected")
    func phoneTapToSelect() {
        var state = BrowseState()
        state.tapToSelect(ref(2))
        #expect(state.selectedPhoto == ref(2))
        #expect(state.selectedPhotos == [ref(2)])
        #expect(state.mode == .browsing)

        // Another photo replaces it rather than adding to it.
        state.tapToSelect(ref(5))
        #expect(state.selectedPhotos == [ref(5)])

        // Edit from the toolbar, then Back.
        state.edit()
        #expect(state.mode == .editing)
        state.toggleOriginal()
        state.finishEditing()
        #expect(state.mode == .browsing)
        #expect(state.selectedPhoto == ref(5))
        #expect(!state.isShowingOriginal)

        state.tapToSelect(ref(5))
        #expect(state.selectedPhoto == nil)
        #expect(state.selectedPhotos.isEmpty)
    }

    @Test("On iPhone, a double-tap selects a photo on the first tap and opens Edit on the second")
    func phoneDoubleTapToEdit() {
        var press = DoublePress<PhotoReference>(interval: 0.35)
        var state = BrowseState()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        // What the grid does with each tap outside Select.
        func tap(_ photo: PhotoReference, at seconds: TimeInterval) {
            if press.press(photo, at: start.addingTimeInterval(seconds)) {
                state.doubleTapToEdit(photo)
            } else {
                state.tapToSelect(photo)
            }
        }

        tap(ref(2), at: 0)
        #expect(state.selectedPhoto == ref(2))
        #expect(state.mode == .browsing)
        tap(ref(2), at: 0.2)
        #expect(state.selectedPhotos == [ref(2)])
        #expect(state.mode == .editing)

        // Starting from the photo already selected, the first tap deselects it and the second
        // selects it again and opens it.
        state.finishEditing()
        tap(ref(2), at: 1)
        #expect(state.selectedPhoto == nil)
        tap(ref(2), at: 1.2)
        #expect(state.selectedPhoto == ref(2))
        #expect(state.mode == .editing)

        // Two taps far apart stay single taps: select, then deselect.
        state.finishEditing()
        state.selectedPhoto = nil
        tap(ref(4), at: 2)
        tap(ref(4), at: 3)
        #expect(state.selectedPhoto == nil)
        #expect(state.mode == .browsing)

        // From several selected photos, a double-tap leaves only the tapped one, in Edit.
        state.selectedPhoto = ref(1)
        state.toggle(ref(3), in: photos)
        tap(ref(3), at: 4)
        tap(ref(3), at: 4.2)
        #expect(state.selectedPhotos == [ref(3)])
        #expect(state.mode == .editing)
    }

    @Test("A double-tap on a photo Proof can't edit leaves it selected in Browse")
    func phoneDoubleTapOnUneditable() {
        var state = BrowseState()
        let image = PhotoReference(folder: folder, name: "IMG_1.PNG")
        state.tapToSelect(image)
        state.doubleTapToEdit(image)
        #expect(state.selectedPhoto == image)
        #expect(state.mode == .browsing)
    }

    @Test("A tap on one of several selected photos selects only it rather than deselecting it")
    func phoneTapInMultipleSelection() {
        var state = BrowseState(selectedPhoto: ref(2))
        state.toggle(ref(3), in: photos)
        #expect(state.selectedPhotos.count == 2)
        state.tapToSelect(ref(2))
        #expect(state.selectedPhotos == [ref(2)])
    }

    @Test("Photos with the same name in different folders are told apart")
    func sameNameInTwoFolders() {
        let other = FileReference(locationID: folder.locationID, relativePath: ["Other"])
        let twin = ListedPhoto(folder: other, photo: FolderContents.Photo(name: "IMG_1.DNG", isEdited: false))
        let shown = [photos[0], twin]
        var state = BrowseState(selectedPhoto: twin.id)
        #expect(state.position(in: shown) == 2)
        state.move(.left, in: shown, columns: 2)
        #expect(state.selectedPhoto == ref(1))
        state.keep(only: [twin])
        #expect(state.selectedPhoto == nil)
    }

    @Test("⌘-click adds and removes photos, keeping the photo Edit shows")
    func toggleSelection() {
        var state = BrowseState(selectedPhoto: ref(2))
        state.toggle(ref(5), in: photos)
        state.toggle(ref(4), in: photos)
        #expect(state.selectedPhotos == [ref(2), ref(4), ref(5)])
        #expect(state.selectedPhoto == ref(2))
        #expect(state.hasMultipleSelection)
        #expect(state.selected(in: photos) == [ref(2), ref(4), ref(5)])

        state.toggle(ref(4), in: photos)
        #expect(state.selectedPhotos == [ref(2), ref(5)])
    }

    @Test("Removing the photo Edit shows moves it to the nearest selected photo after it")
    func toggleOffPrimary() {
        var state = BrowseState(selectedPhoto: ref(3))
        state.edit()
        state.toggle(ref(1), in: photos)
        state.toggle(ref(6), in: photos)
        state.toggle(ref(3), in: photos)
        #expect(state.selectedPhoto == ref(6))
        state.toggle(ref(6), in: photos)
        #expect(state.selectedPhoto == ref(1))
        #expect(state.mode == .editing)

        state.toggle(ref(1), in: photos)
        #expect(state.selectedPhoto == nil)
        #expect(state.selectedPhotos.isEmpty)
        #expect(state.mode == .browsing)
    }

    @Test("⌘-click with nothing selected selects that photo")
    func toggleFromNothing() {
        var state = BrowseState()
        state.toggle(ref(4), in: photos)
        #expect(state.selectedPhoto == ref(4))
        #expect(state.selectedPhotos == [ref(4)])
    }

    @Test("⇧-click selects a range from the last click, and a second ⇧-click replaces the range")
    func extendSelection() {
        var state = BrowseState(selectedPhoto: ref(3))
        state.extend(to: ref(6), in: photos)
        #expect(state.selectedPhotos == [ref(3), ref(4), ref(5), ref(6)])
        #expect(state.selectedPhoto == ref(3))

        state.extend(to: ref(1), in: photos)
        #expect(state.selectedPhotos == [ref(1), ref(2), ref(3)])

        // A ⌘-click sets a new anchor; the next range adds to what was selected then.
        state.toggle(ref(6), in: photos)
        state.extend(to: ref(7), in: photos)
        #expect(state.selectedPhotos == [ref(1), ref(2), ref(3), ref(6), ref(7)])
    }

    @Test("⇧-click with nothing selected selects only that photo")
    func extendFromNothing() {
        var state = BrowseState()
        state.extend(to: ref(5), in: photos)
        #expect(state.selectedPhotos == [ref(5)])
        #expect(state.selectedPhoto == ref(5))
    }

    @Test("A plain click and the arrow keys select a single photo again")
    func singleSelectionAgain() {
        var state = BrowseState(selectedPhoto: ref(1))
        state.selectAll(photos)
        #expect(state.selectedPhotos.count == 7)
        #expect(state.selectedPhoto == ref(1))

        state.move(.right, in: photos, columns: 3)
        #expect(state.selectedPhotos == [ref(2)])

        state.selectAll(photos)
        state.selectedPhoto = ref(5)
        #expect(state.selectedPhotos == [ref(5)])

        state.selectAll(photos)
        state.selectOnlyCurrent()
        #expect(state.selectedPhotos == [ref(5)])
    }

    @Test("⌘A with nothing selected makes the first photo the one Edit shows")
    func selectAllFromNothing() {
        var state = BrowseState()
        state.selectAll(photos)
        #expect(state.selectedPhoto == ref(1))
        state.selectAll([])
        #expect(state.selectedPhotos.count == 7)
    }

    @Test("Photos the filter hides are deselected, and the first one left takes over Edit")
    func keepOnlyShownInSelection() {
        var state = BrowseState(selectedPhoto: ref(2))
        state.edit()
        state.toggle(ref(4), in: photos)
        state.toggle(ref(6), in: photos)
        state.keep(only: photos.filter { $0.id != ref(2) && $0.id != ref(6) })
        #expect(state.selectedPhotos == [ref(4)])
        #expect(state.selectedPhoto == ref(4))
        #expect(state.mode == .editing)
    }

    @Test("A drag from an unselected photo selects the photos it crosses, and moving back deselects them again")
    func dragSelects() {
        var state = BrowseState()
        state.toggle(ref(1), in: photos)
        state.beginDragSelection(at: ref(3))
        state.dragSelection(to: ref(5), in: photos)
        #expect(state.selectedPhotos == [ref(1), ref(3), ref(4), ref(5)])
        state.dragSelection(to: ref(4), in: photos)
        #expect(state.selectedPhotos == [ref(1), ref(3), ref(4)])
        state.dragSelection(to: ref(2), in: photos)
        #expect(state.selectedPhotos == [ref(1), ref(2), ref(3)])
        #expect(state.selectedPhoto == ref(1))
    }

    @Test("A drag from a selected photo deselects the photos it crosses, and deselecting all clears the selection")
    func dragDeselects() {
        var state = BrowseState()
        state.selectAll(photos)
        state.beginDragSelection(at: ref(1))
        state.dragSelection(to: ref(3), in: photos)
        #expect(state.selectedPhotos == [ref(4), ref(5), ref(6), ref(7)])
        #expect(state.selectedPhoto == ref(4))
        state.dragSelection(to: ref(7), in: photos)
        #expect(state.selectedPhotos.isEmpty)
        #expect(state.selectedPhoto == nil)
        state.dragSelection(to: ref(2), in: photos)
        #expect(state.selectedPhotos == [ref(3), ref(4), ref(5), ref(6), ref(7)])
    }
}
