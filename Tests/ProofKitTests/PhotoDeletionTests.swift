import Foundation
import Testing
@testable import ProofKit

/// Every test works in a throwaway folder, with a Trash that is a second throwaway folder.
@Suite("Deleting photos in folders")
final class PhotoDeletionTests {
    private let root: URL, folder: URL, bin: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PhotoDeletionTests-\(UUID().uuidString)")
        folder = root.appendingPathComponent("Photos")
        bin = root.appendingPathComponent("Trash")
        for url in [folder, bin] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func add(_ names: String...) throws {
        for name in names { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
    }

    private func names(in url: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: url.path))
    }

    private var toBin: PhotoDeletion {
        PhotoDeletion(trash: { [bin] in try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) },
                      remove: { _ in Issue.record("Deleted permanently") })
    }

    @Test("A photo moves to the Trash with its .proof and .xmp sidecars, and others stay")
    func movesSidecars() throws {
        try add("A.DNG", "A.DNG.proof", "A.xmp", "B.DNG", "B.DNG.proof", "B.xmp")
        let result = toBin.delete(["A.DNG"], in: folder, permanently: false)
        #expect(result == .init(deleted: ["A.DNG"]))
        #expect(try names(in: folder) == ["B.DNG", "B.DNG.proof", "B.xmp"])
        #expect(try names(in: bin) == ["A.DNG", "A.DNG.proof", "A.xmp"])
    }

    @Test("An .xmp that another photo left in the folder uses stays until that photo goes too")
    func keepsSharedSidecar() throws {
        try add("A.DNG", "A.CR3", "A.xmp", "A.DNG.xmp")
        #expect(toBin.delete(["A.DNG"], in: folder, permanently: false).deleted == ["A.DNG"])
        #expect(try names(in: folder) == ["A.CR3", "A.xmp"])
        #expect(toBin.delete(["A.CR3"], in: folder, permanently: false).deleted == ["A.CR3"])
        #expect(try names(in: folder) == [])
    }

    @Test("Two photos that share an .xmp and are deleted together take it with them")
    func deletesSharedSidecar() throws {
        try add("A.DNG", "A.CR3", "A.XMP")
        _ = toBin.delete(["A.CR3", "A.DNG"], in: folder, permanently: false)
        #expect(try names(in: folder) == [])
    }

    @Test("A RAW and its JPEG each take only their own sidecars")
    func rawAndJPEG() throws {
        try add("A.DNG", "A.JPG", "A.xmp", "A.JPG.xmp", "A.JPG.proof")
        _ = toBin.delete(["A.DNG"], in: folder, permanently: false)
        #expect(try names(in: folder) == ["A.JPG", "A.JPG.xmp", "A.JPG.proof"])
        try add("A.DNG", "A.xmp")
        try FileManager.default.removeItem(at: bin.appendingPathComponent("A.xmp"))
        _ = toBin.delete(["A.JPG"], in: folder, permanently: false)
        #expect(try names(in: folder) == ["A.DNG", "A.xmp"])
    }

    @Test("A photo that can't be deleted stays with its sidecars, and the others are deleted")
    func keepsSidecarsOfFailure() throws {
        try add("A.DNG", "A.DNG.proof", "A.xmp", "B.DNG", "B.xmp")
        let trash = toBin.trash
        let deletion = PhotoDeletion(trash: {
            if $0.lastPathComponent == "A.DNG" { throw CocoaError(.fileWriteNoPermission) }
            try trash($0)
        })
        let result = deletion.delete(["A.DNG", "B.DNG"], in: folder, permanently: false)
        #expect(result.deleted == ["B.DNG"])
        #expect(result.left.map(\.name) == ["A.DNG"])
        #expect(result.left.first?.reason != .noTrash)
        #expect(try names(in: folder) == ["A.DNG", "A.DNG.proof", "A.xmp"])
    }

    @Test("Without a Trash nothing is deleted, unless deleting permanently was confirmed",
          arguments: [CocoaError.Code.featureUnsupported, .fileNoSuchFile])
    func neverFallsBackToPermanent(code: CocoaError.Code) throws {
        try add("A.DNG", "A.xmp")
        let noTrash: @Sendable (URL) throws -> Void = { _ in throw CocoaError(code) }
        let refusing = PhotoDeletion(trash: noTrash, remove: { _ in Issue.record("Deleted permanently") })
        #expect(refusing.delete(["A.DNG"], in: folder, permanently: false).left == [.init(name: "A.DNG", reason: .noTrash)])
        #expect(try names(in: folder) == ["A.DNG", "A.xmp"])
        #expect(PhotoDeletion(trash: noTrash).delete(["A.DNG"], in: folder, permanently: true).deleted == ["A.DNG"])
        #expect(try names(in: folder) == [])
    }

    @Test("A photo already gone counts as deleted, and its sidecars go")
    func alreadyGone() throws {
        try add("A.DNG.proof", "A.xmp")
        #expect(PhotoDeletion().delete(["A.DNG"], in: folder, permanently: true) == .init(deleted: ["A.DNG"]))
        #expect(try names(in: folder) == [])
    }

    @Test("A sidecar that can't be removed is reported")
    func reportsSidecar() throws {
        try add("A.DNG", "A.xmp")
        let deletion = PhotoDeletion(remove: {
            if $0.pathExtension == "xmp" { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: $0)
        })
        let result = deletion.delete(["A.DNG"], in: folder, permanently: true)
        #expect(result.deleted == ["A.DNG"])
        #expect(result.sidecarsLeft == ["A.xmp"])
    }

    // MARK: Which photos go

    private static let shots = FileReference(locationID: UUID(), relativePath: [])

    private static func reference(_ name: String, copy: String? = nil) -> PhotoReference {
        PhotoReference(folder: shots, name: name, copy: copy)
    }

    /// A RAW with a virtual copy and a JPEG, then a photo on its own.
    private static let listed = ListedPhoto.photos(of: shots, in: [shots: FolderContents(subfolders: [], photos: [
        .init(name: "A.DNG", isEdited: true, copies: [VirtualCopy(id: "c", recipe: EditRecipe())]),
        .init(name: "A.JPG", isEdited: false),
        .init(name: "B.DNG", isEdited: false),
    ])])

    private func deleted(_ selected: PhotoReference..., open: Set<PhotoReference> = []) -> [String] {
        StackMark.deleted(with: Set(selected), in: Self.listed, marks: StackMark.marks(in: Self.listed), open: open).map(\.name)
    }

    @Test("The JPEG the filter hides is found for a RAW, but not one in view, nor the RAW of a JPEG")
    func hiddenByFilter() {
        let raw = Self.reference("A.DNG"), jpeg = Self.reference("A.JPG")
        func hidden(_ deleted: [PhotoReference], showing names: [String]) -> [PhotoReference] {
            StackMark.hiddenByFilter(besides: deleted, in: Self.listed, visible: Self.listed.filter { names.contains($0.name) })
        }
        #expect(hidden([raw], showing: ["A.DNG"]) == [jpeg])
        #expect(hidden([raw], showing: ["A.DNG", "A.JPG"]).isEmpty)
        #expect(hidden([Self.reference("B.DNG")], showing: ["B.DNG"]).isEmpty)
        #expect(hidden([jpeg], showing: ["A.JPG"]).isEmpty)
    }

    @Test("A collapsed stack goes whole, and in an open one only the photos selected")
    func stacks() {
        let raw = Self.reference("A.DNG"), jpeg = Self.reference("A.JPG"), other = Self.reference("B.DNG")
        #expect(deleted(raw) == ["A.DNG", "A.JPG"])
        #expect(deleted(raw, open: [raw]) == ["A.DNG"])
        #expect(deleted(jpeg, open: [raw]) == ["A.JPG"])
        #expect(deleted(other) == ["B.DNG"])
        #expect(deleted(raw, Self.reference("A.DNG", copy: "c"), other, open: [raw]) == ["A.DNG", "B.DNG"])
    }

    @Test("A copy selected alone never deletes its photo")
    func copyAlone() {
        #expect(deleted(Self.reference("A.DNG", copy: "c"), open: [Self.reference("A.DNG")]) == [])
    }

    @Test("The next photo is selected, or the one before when the last goes")
    func nextPhoto() {
        let raw = Self.reference("A.DNG"), jpeg = Self.reference("A.JPG"), other = Self.reference("B.DNG")
        var browse = BrowseState()
        browse.selectedPhoto = raw
        #expect(browse.next(afterDeleting: [raw], in: Self.listed) == jpeg)
        #expect(browse.next(afterDeleting: [raw, jpeg], in: Self.listed) == other)
        browse.selectedPhoto = other
        #expect(browse.next(afterDeleting: [other], in: Self.listed) == jpeg)
        #expect(browse.next(afterDeleting: [raw, jpeg, other], in: Self.listed) == nil)
    }
}
