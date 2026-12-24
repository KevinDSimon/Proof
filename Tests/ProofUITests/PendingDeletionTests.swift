import Foundation
import ProofKit
@testable import ProofUI
import Testing

@Suite("Delete confirmation")
struct PendingDeletionTests {
    private let folder = FileReference(locationID: UUID(), relativePath: [])
    private let share = FileReference(locationID: UUID(), relativePath: [])

    private func pending(_ names: [String], inShare shared: [String] = [], hidden: Int = 0, copies: Int = 0) -> PendingDeletion {
        PendingDeletion(photos: names.map { PhotoReference(folder: folder, name: $0) } + shared.map { PhotoReference(folder: share, name: $0) },
                        name: (names + shared)[0], hiddenCount: hidden, copyCount: copies, permanentFolders: [share])
    }

    @Test("One photo is named, and its edit, rating and virtual copies are said to go")
    func onePhoto() {
        let one = pending(["L1000957.DNG"], copies: 1)
        #expect(one.title == "Delete “L1000957.DNG”?")
        #expect(one.message == "Its edit, rating and 1 virtual copy go with it. The files move to \(PendingDeletion.trashName).")
    }

    @Test("Photos hidden in collapsed stacks are counted and mentioned")
    func hiddenPhotos() {
        let stack = pending(["A.DNG", "A.JPG", "B.DNG"], hidden: 1)
        #expect(stack.title == "Delete 3 photos?")
        #expect(stack.message.hasPrefix("This includes 1 photo hidden in a collapsed stack. Their edits and ratings go with them."))
    }

    @Test("Without a Trash the message says deletion is permanent, for all photos or for some")
    func permanent() {
        #expect(pending([], inShare: ["A.DNG"]).message.hasSuffix("It will be deleted permanently and can't be recovered."))
        #expect(pending(["A.DNG"], inShare: ["B.DNG"]).message.contains("1 of them will be deleted permanently"))
    }

    @Test("A failure names the photo and the reason, and success says nothing")
    func failures() {
        #expect(PendingDeletion.failureMessage([("A.DNG", "No access.")], sidecarsLeft: [])
                == "“A.DNG” couldn't be deleted. (No access.)")
        #expect(PendingDeletion.failureMessage([], sidecarsLeft: []) == nil)
    }
}
