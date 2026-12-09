import Foundation
import Testing
@testable import ProofKit

/// Virtual copies kept in a photo's `.proof` sidecar (#137, decision 0091).
struct VirtualCopyTests {
    let photo: URL

    init() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("VirtualCopyTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        photo = folder.appendingPathComponent("L1000957.DNG")
        try Data("raw".utf8).write(to: photo)
    }

    var sidecarURL: URL { EditRecipe.sidecarURL(for: photo) }

    func edited(exposure: Double) -> EditRecipe {
        var recipe = EditRecipe()
        recipe.basic.exposure = exposure
        return recipe
    }

    @Test("A sidecar written before copies reads with none, and saving it writes no copies field")
    func migration() throws {
        let earlier = #"{ "formatVersion": 3, "processVersion": 10, "basic": { "exposure": 0.5 } }"#
        try Data(earlier.utf8).write(to: sidecarURL)
        let read = try #require(try Sidecar.read(for: photo))
        #expect(read.copies.isEmpty)
        #expect(!read.hasUnrecognizedFields)
        try Sidecar.save(edited(exposure: 0.7), for: photo)
        let json = try String(contentsOf: sidecarURL, encoding: .utf8)
        #expect(!json.contains("copies"))
    }

    @Test("Creating a copy keeps the original's edit, and each is edited without changing the other")
    func createAndEdit() throws {
        try Sidecar.save(edited(exposure: 0.5), for: photo)
        let copy = VirtualCopy(recipe: edited(exposure: 0.5))
        try Sidecar.update(for: photo) { $0.copies.append(copy) }

        try Sidecar.save(edited(exposure: -1), copy: copy.id, for: photo)
        var read = try #require(try Sidecar.read(for: photo))
        #expect(read.recipe == edited(exposure: 0.5))
        #expect(read.recipe(for: copy.id) == edited(exposure: -1))

        try Sidecar.save(edited(exposure: 2), for: photo)
        read = try #require(try Sidecar.read(for: photo))
        #expect(read.recipe == edited(exposure: 2))
        #expect(read.recipe(for: copy.id) == edited(exposure: -1))
    }

    @Test("Two copies saved one after another keep both changes, as each save reads the file first")
    func savesMerge() throws {
        let first = VirtualCopy(recipe: EditRecipe()), second = VirtualCopy(recipe: EditRecipe())
        try Sidecar.update(for: photo) { $0.copies = [first, second] }
        try Sidecar.save(edited(exposure: 1), copy: first.id, for: photo)
        try Sidecar.save(edited(exposure: 2), copy: second.id, for: photo)
        let read = try #require(try Sidecar.read(for: photo))
        #expect(read.copies.map(\.id) == [first.id, second.id])
        #expect(read.recipe(for: first.id) == edited(exposure: 1))
        #expect(read.recipe(for: second.id) == edited(exposure: 2))
    }

    @Test("A sidecar with copies stays when the original's edit is neutral, and goes with the last copy")
    func neutralOriginalKeepsFile() throws {
        let copy = VirtualCopy(recipe: edited(exposure: 1))
        try Sidecar.update(for: photo) { $0.copies.append(copy) }
        #expect(FileManager.default.fileExists(atPath: sidecarURL.path))
        try Sidecar.save(EditRecipe(), for: photo)
        #expect(try Sidecar.read(for: photo)?.copies.map(\.id) == [copy.id])

        let result = try Sidecar.update(for: photo) { $0.copies.removeAll { $0.id == copy.id } }
        #expect(result == nil)
        #expect(!FileManager.default.fileExists(atPath: sidecarURL.path))
    }

    @Test("Deleting a copy removes only its edit, rating and flag")
    func deleteCopy() throws {
        let kept = VirtualCopy(rating: 4, flag: .flagged, recipe: edited(exposure: 1))
        let deleted = VirtualCopy(rating: 2, recipe: edited(exposure: 2))
        try Sidecar.save(edited(exposure: 0.3), for: photo)
        try Sidecar.update(for: photo) { $0.copies += [kept, deleted] }
        try Sidecar.update(for: photo) { $0.copies.removeAll { $0.id == deleted.id } }
        let read = try #require(try Sidecar.read(for: photo))
        #expect(read.recipe == edited(exposure: 0.3))
        #expect(read.copies == [kept])
    }

    @Test("A copy's name, rating and flag are saved with it")
    func copyMetadata() throws {
        var copy = VirtualCopy(recipe: edited(exposure: 1))
        try Sidecar.update(for: photo) { $0.copies.append(copy) }
        copy.name = "Warm"
        copy.metadata = PhotoMetadata(rating: 5, flag: .rejected)
        try Sidecar.update(for: photo) { $0.copies[0] = copy }
        let read = try #require(try Sidecar.read(for: photo)?.copies.first)
        #expect(read == copy)
        #expect(read.metadata == PhotoMetadata(rating: 5, flag: .rejected))
    }

    @Test("A copy is named after its film, or by its place without one, until it is given a name")
    func names() {
        var copy = VirtualCopy(recipe: EditRecipe())
        #expect(copy.displayName(place: 0) == "Copy 2")
        #expect(copy.displayName(place: 2) == "Copy 4")
        copy.recipe.film = Film(.kodakPortra400)
        #expect(copy.displayName(place: 0) == "Kodak Portra 400")
        copy.name = "For print"
        #expect(copy.displayName(place: 0) == "For print")
        copy.name = "  "
        #expect(copy.displayName(place: 0) == "Kodak Portra 400")
    }

    @Test("Copies that can't be read, or repeat an id, are skipped; unrecognized fields in a copy are kept")
    func lenientReading() throws {
        let json = #"""
        { "formatVersion": 3, "processVersion": 10,
          "copies": [
            { "id": "A", "name": null, "rating": 9, "flag": "maybe", "recipe": { "basic": { "exposure": 1 } }, "future": 1 },
            { "name": "No id" },
            { "id": "A", "recipe": {} }
          ] }
        """#
        try Data(json.utf8).write(to: sidecarURL)
        let read = try #require(try Sidecar.read(for: photo))
        #expect(read.copies.map(\.id) == ["A"])
        #expect(read.copies[0].rating == 5)
        #expect(read.copies[0].flag == .unflagged)
        #expect(read.copies[0].recipe.basic.exposure == 1)

        try Sidecar.save(edited(exposure: 2), copy: "A", for: photo)
        let saved = try String(contentsOf: sidecarURL, encoding: .utf8)
        #expect(saved.contains("\"future\""))
        #expect(try Sidecar.read(for: photo)?.recipe(for: "A") == edited(exposure: 2))
    }

    @Test("A folder lists an edited photo's copies, after it, each with its own rating and a stack")
    func listing() throws {
        let copy = VirtualCopy(rating: 3, recipe: edited(exposure: 1))
        try Sidecar.save(edited(exposure: 0.5), for: photo)
        try Sidecar.update(for: photo) { $0.copies.append(copy) }
        let contents = try FolderContents.read(at: photo.deletingLastPathComponent())
        #expect(contents.photos.map(\.copies) == [[copy]])

        let folder = FileReference(locationID: UUID(), relativePath: [])
        let listed = ListedPhoto.photos(of: folder, in: [folder: contents])
        #expect(listed.map(\.id) == [PhotoReference(folder: folder, name: "L1000957.DNG"),
                                     PhotoReference(folder: folder, name: "L1000957.DNG", copy: copy.id)])
        #expect(listed[1].photo.metadata?.rating == 3)
        #expect(listed[1].copyName == "Copy 2")
        #expect(listed[1].id.original == listed[0].id)
        let marks = StackMark.marks(in: listed)
        #expect(marks[listed[0].id] == .first(count: 2))
        #expect(marks[listed[1].id] == .member)
    }

    @Test("A JPEG with copies is a stack of its own, and a RAW+JPEG pair's stack holds the RAW's copies")
    func stacks() {
        let folder = FileReference(locationID: UUID(), relativePath: [])
        let copy = VirtualCopy(recipe: EditRecipe())
        let jpeg = FolderContents.Photo(name: "IMG_1.JPG", isEdited: true, copies: [copy])
        let raw = FolderContents.Photo(name: "L1.DNG", isEdited: true, copies: [copy])
        let pairJPEG = FolderContents.Photo(name: "L1.JPG", isEdited: false)
        let alone = FolderContents.Photo(name: "IMG_2.JPG", isEdited: false)
        let listed = [jpeg, alone, raw, pairJPEG].flatMap { ListedPhoto.listing($0, in: folder) }
        let marks = StackMark.marks(in: listed)
        #expect(listed.map { marks[$0.id] } == [.first(count: 2), .member, nil, .first(count: 3), .member, .member])

        // A copy whose original is filtered out starts no stack.
        #expect(StackMark.marks(in: Array(listed[1...1]) + [listed[1]]).isEmpty)
    }

    @Test("A copy exports with its name after the photo's, numbered when the file exists")
    func exportName() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = URL(fileURLWithPath: "/Photos/L1000725.DNG")
        let name = { PhotoExport.destination(for: photo, copyName: $0, format: .jpeg, in: folder).lastPathComponent }
        #expect(name("Kodak Portra 400") == "L1000725 Kodak Portra 400.jpg")
        try Data().write(to: folder.appendingPathComponent("L1000725 Kodak Portra 400.jpg"))
        #expect(name("Kodak Portra 400") == "L1000725 Kodak Portra 400-2.jpg")
        #expect(name("../B/W: final") == "L1000725 -B-W- final.jpg")
        #expect(name(nil) == "L1000725.jpg")
    }
}
