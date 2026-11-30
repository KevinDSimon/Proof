import CoreGraphics
import Foundation
import os
import Testing
@testable import ProofKit

/// Stands in for PhotoKit, counting what is asked of it.
private final class FakeLibrary: PhotoLibrarySource {
    private let counts = OSAllocatedUnfairLock(initialState: (thumbnails: 0, originals: 0, deletes: [[String]]()))
    /// The person declines the system's alert to delete photos.
    let declinesDelete = OSAllocatedUnfairLock(initialState: false)
    let originalBytes: Int
    enum Held {
        /// Every photo it is asked about, by the local identifier it was linked with.
        case all
        /// Only these, local identifier by cloud identifier.
        case only([String: String])
        /// Proof isn't allowed to see the library.
        case notAllowed
    }

    private let held = OSAllocatedUnfairLock(initialState: Held.all)

    init(originalBytes: Int = 1000) {
        self.originalBytes = originalBytes
    }

    func hold(_ photos: Held) {
        held.withLock { $0 = photos }
    }

    func find(_ linked: [LinkedPhoto]) -> [String: String]? {
        switch held.withLock({ $0 }) {
        case .all: Dictionary(linked.map { ($0.cloudIdentifier, $0.localIdentifier) }, uniquingKeysWith: { a, _ in a })
        case .only(let photos): photos.filter { cloud, _ in linked.contains { $0.cloudIdentifier == cloud } }
        case .notAllowed: nil
        }
    }

    var thumbnailRequests: Int { counts.withLock(\.thumbnails) }
    var originalRequests: Int { counts.withLock(\.originals) }
    /// The cloud identifiers of the photos in each request to delete.
    var deleteRequests: [[String]] { counts.withLock(\.deletes) }

    struct Declined: Error {}

    func delete(_ photos: [LinkedPhoto]) async throws {
        counts.withLock { $0.deletes.append(photos.map(\.cloudIdentifier)) }
        if declinesDelete.withLock({ $0 }) { throw Declined() }
    }

    func thumbnail(of photo: LinkedPhoto, maxPixelSize: Int) async -> CGImage? {
        counts.withLock { $0.thumbnails += 1 }
        let context = CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        return context?.makeImage()
    }

    func writeFile(named name: String, of photo: LinkedPhoto, to url: URL,
                   progress: @escaping @Sendable (Double) -> Void) async throws {
        counts.withLock { $0.originals += 1 }
        if moveFiles.withLock({ $0.failing.contains(name) }) { throw Declined() }
        progress(0.5)
        try Data(repeating: 1, count: originalBytes).write(to: url)
        progress(1)
    }

    /// For Move to Folder: the JPEG paired with a photo's RAW, by cloud identifier; files whose
    /// writing fails; and a size Photos reports in place of the size written.
    let moveFiles = OSAllocatedUnfairLock(initialState: (pairs: [String: String](), failing: Set<String>(), reportedSize: Int?.none))

    func files(of photo: LinkedPhoto) -> [LinkedPhoto.Resource]? {
        let (pairs, _, reported) = moveFiles.withLock { $0 }
        let size = reported ?? originalBytes
        return [LinkedPhoto.Resource(kind: .photo, fileName: photo.originalName, fileSize: size)]
            + (pairs[photo.cloudIdentifier].map { [LinkedPhoto.Resource(kind: .alternatePhoto, fileName: $0, fileSize: size)] } ?? [])
    }
}

struct LinkedPhotosTests {
    let root: URL
    fileprivate let library: FakeLibrary
    let store: LinkedPhotoStore
    let raw = LinkedPhoto(localIdentifier: "A/L0/001", cloudIdentifier: "A1B2:001:AbCd/Ef+g",
                          originalName: "L1000725.DNG", creationDate: Date(timeIntervalSince1970: 200))
    let heic = LinkedPhoto(localIdentifier: "B/L0/001", cloudIdentifier: "C3D4:001:XyZ",
                           originalName: "IMG_0042.HEIC", creationDate: Date(timeIntervalSince1970: 100))

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("LinkedPhotosTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sidecars"), withIntermediateDirectories: true)
        library = FakeLibrary()
        store = Self.makeStore(root: root, library: library)
        store.register()
    }

    private func makeStore(maxOriginalBytes: Int = 1_000_000) -> LinkedPhotoStore {
        Self.makeStore(root: root, library: library, maxOriginalBytes: maxOriginalBytes)
    }

    fileprivate static func makeStore(root: URL, library: FakeLibrary, maxOriginalBytes: Int = 1_000_000) -> LinkedPhotoStore {
        LinkedPhotoStore(storeURL: root.appendingPathComponent("linked.json"),
                         originalsDirectory: root.appendingPathComponent("Originals"),
                         sidecarDirectory: root.appendingPathComponent("Sidecars"), source: library,
                         maxOriginalBytes: maxOriginalBytes, trash: trash(in: root))
    }

    /// Moves a removed sidecar into the test's own Trash folder, never the Mac's.
    fileprivate static func trash(in root: URL) -> @Sendable (URL) throws -> Void {
        { url in
            let trash = root.appendingPathComponent("Trash")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
        }
    }

    // MARK: Naming

    @Test("A linked photo is named by a digest of its cloud identifier with its original's extension")
    func name() {
        #expect(raw.name == LinkedPhoto.key(for: "A1B2:001:AbCd/Ef+g") + ".dng")
        #expect(raw.name.count == 32 + 4)
        #expect(!raw.name.contains("/"))
        #expect(heic.name.hasSuffix(".heic"))
        // Cloud identifiers that differ only in case get different names on disks that ignore case.
        let upper = LinkedPhoto(localIdentifier: "x", cloudIdentifier: "A1B2:001:ABCD/EF+G", originalName: "L1000725.DNG")
        #expect(upper.name.lowercased() != raw.name.lowercased())
    }

    @Test("Sidecars of a linked photo's original are written in the sidecar folder, named by the cloud identifier")
    func sidecarsInSidecarFolder() throws {
        try store.link([raw, heic])
        let original = store.originalURL(of: raw)
        #expect(original.lastPathComponent == "L1000725.DNG")
        #expect(EditRecipe.sidecarURL(for: original) == root.appendingPathComponent("Sidecars/\(raw.name).proof"))

        var recipe = EditRecipe()
        recipe.crop = Crop(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        try Sidecar.save(recipe, for: original, over: nil)
        try XMPSidecar.save(PhotoMetadata(rating: 4, flag: .flagged), for: original)
        try XMPSidecar.save(PhotoMetadata(rating: 2, flag: .unflagged), for: store.originalURL(of: heic))

        let sidecars = Set(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sidecars").path)
            .filter { !$0.hasSuffix(".link") })
        let base = (raw.name as NSString).deletingPathExtension
        #expect(sidecars == [raw.name + ".proof", base + ".xmp", heic.name + ".xmp"])
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Originals").path))
        #expect(try Sidecar.read(for: original)?.recipe == recipe)
    }

    @Test("Sidecars of photos in folders stay beside them")
    func folderSidecarsUnchanged() {
        let photo = root.appendingPathComponent("Shoot/IMG_1.DNG")
        #expect(EditRecipe.sidecarURL(for: photo) == root.appendingPathComponent("Shoot/IMG_1.DNG.proof"))
        #expect(XMPSidecar.newURL(for: photo) == root.appendingPathComponent("Shoot/IMG_1.xmp"))
    }

    // MARK: Which original

    @Test("A RAW+JPEG photo uses its RAW, whichever of the two Photos treats as the main one")
    func rawChosen() {
        let jpegFirst: [LinkedPhoto.Resource] = [.init(kind: .photo, fileName: "L1000725.JPG"),
                                                  .init(kind: .alternatePhoto, fileName: "L1000725.DNG")]
        #expect(LinkedPhoto.original(among: jpegFirst)?.fileName == "L1000725.DNG")
        let rawFirst: [LinkedPhoto.Resource] = [.init(kind: .photo, fileName: "IMG_1.CR3"),
                                                 .init(kind: .alternatePhoto, fileName: "IMG_1.JPG")]
        #expect(LinkedPhoto.original(among: rawFirst)?.fileName == "IMG_1.CR3")
    }

    @Test("A JPEG or HEIC photo uses its original, never an edit made in Photos")
    func originalNotEdit() {
        let edited: [LinkedPhoto.Resource] = [.init(kind: .photo, fileName: "IMG_0042.HEIC"),
                                               .init(kind: .other, fileName: "FullSizeRender.jpg")]
        #expect(LinkedPhoto.original(among: edited)?.fileName == "IMG_0042.HEIC")
        #expect(LinkedPhoto.original(among: [.init(kind: .photo, fileName: "Screenshot.PNG")]) == nil)
    }

    // MARK: Links

    @Test("Linking leaves out photos already linked, lists them oldest first and is kept across launches")
    func linking() throws {
        let first = try store.link([raw])
        let second = try store.link([raw, heic, heic])
        #expect(first == [raw])
        #expect(second == [heic])
        #expect(store.links == [heic, raw])
        #expect(makeStore().links == [heic, raw])
        #expect(store.contents().photos.map(\.name) == [heic.name, raw.name])
    }

    // MARK: Browsing and opening

    @Test("Browsing lists linked photos and shows thumbnails from Photos without asking for an original")
    func browsingNeverRequestsOriginal() async throws {
        try store.link([raw, heic])
        try XMPSidecar.save(PhotoMetadata(rating: 3, flag: .unflagged), for: store.originalURL(of: raw))
        let contents = store.contents()
        #expect(contents.photos.allSatisfy { $0.isInCloud })
        #expect(contents.photos.first { $0.name == raw.name }?.metadata?.rating == 3)

        let urls = store.links.map(store.originalURL(of:))
        #expect(urls.allSatisfy { !CloudDownload.isDownloaded($0) })
        let cache = ThumbnailCache(directory: root.appendingPathComponent("Thumbnails"))
        var images = 0
        for await (_, image) in cache.thumbnails(for: urls) where image != nil { images += 1 }
        #expect(images == 2)
        #expect(library.thumbnailRequests == 2)
        #expect(library.originalRequests == 0)
    }

    @Test("Opening a linked photo downloads its original once, with progress")
    func download() async throws {
        try store.link([raw])
        let url = store.originalURL(of: raw)
        let reported = OSAllocatedUnfairLock(initialState: [Double]())
        #expect(await CloudDownload.download(url) { fraction in reported.withLock { $0.append(fraction) } })
        #expect(reported.withLock { $0 } == [0.5, 1])
        #expect(CloudDownload.isDownloaded(url))
        #expect(store.contents().photos.first?.isInCloud == false)
        #expect(await CloudDownload.download(url))
        #expect(library.originalRequests == 1)
    }

    @Test("Downloaded originals past the size limit are removed, those opened longest ago first")
    func cacheLimit() async throws {
        let store = makeStore(maxOriginalBytes: 2500)
        let third = LinkedPhoto(localIdentifier: "C", cloudIdentifier: "E5F6", originalName: "IMG_9.JPG")
        try store.link([raw, heic, third])
        #expect(await store.download(raw))
        #expect(await store.download(heic))
        // The folder's date marks when it was opened; set them apart, as opening them a minute apart would.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)],
                                              ofItemAtPath: store.originalURL(of: raw).deletingLastPathComponent().path)
        #expect(await store.download(third))
        #expect(!store.isDownloaded(raw))
        #expect(store.isDownloaded(heic))
        #expect(store.isDownloaded(third))
    }

    // MARK: Other devices

    /// Another device signed in to the same iCloud account: its own list of links, empty, and the
    /// same sidecar folder.
    private func otherDevice(_ library: FakeLibrary) -> LinkedPhotoStore {
        LinkedPhotoStore(storeURL: root.appendingPathComponent("other.json"),
                         originalsDirectory: root.appendingPathComponent("Other Originals"),
                         sidecarDirectory: root.appendingPathComponent("Sidecars"), source: library,
                         trash: Self.trash(in: root))
    }

    @Test("Photos linked on one device are listed on another, by their records in the sidecar folder")
    func linkedElsewhere() throws {
        try store.link([raw, heic])
        try XMPSidecar.save(PhotoMetadata(rating: 4, flag: .unflagged), for: store.originalURL(of: raw))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sidecars").path)
        #expect(names.filter { $0.hasSuffix(".link") }.sorted() == [heic, raw].map { $0.key + ".link" }.sorted())

        let library = FakeLibrary()
        library.hold(.only([raw.cloudIdentifier: "Mac/raw", heic.cloudIdentifier: "Mac/heic"]))
        let other = otherDevice(library)
        let contents = other.contents()
        #expect(contents.photos.map(\.name) == [heic.name, raw.name])
        #expect(contents.photos.last?.metadata?.rating == 4)
        #expect(contents.photos.allSatisfy { !$0.isMissing })
        #expect(other.link(named: raw.name)?.originalName == "L1000725.DNG")
        #expect(other.link(named: raw.name)?.localIdentifier == "Mac/raw")
    }

    @Test("Links saved before records were kept get their records when listed")
    func recordsForEarlierLinks() throws {
        try store.link([raw])
        let record = root.appendingPathComponent("Sidecars/\(raw.key).link")
        try FileManager.default.removeItem(at: record)
        _ = makeStore().contents()
        let data = try Data(contentsOf: record)
        #expect(try LinkRecord.decoder.decode(LinkRecord.self, from: data) == LinkRecord(raw))
    }

    @Test("A photo linked on another device that isn't in this library shows as missing, and isn't downloaded")
    func missingPhoto() async throws {
        try store.link([raw, heic])
        let library = FakeLibrary()
        library.hold(.notAllowed)
        let other = otherDevice(library)
        #expect(other.contents().photos.allSatisfy { !$0.isMissing })

        library.hold(.only([heic.cloudIdentifier: "Mac/heic"]))
        let photos = other.contents().photos
        #expect(photos.first { $0.name == raw.name }?.isMissing == true)
        #expect(photos.first { $0.name == heic.name }?.isMissing == false)
        #expect(other.link(named: raw.name).map(other.isMissing) == true)
    }

    // MARK: Removing

    private func sidecarNames() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sidecars").path)
            .filter { !$0.hasSuffix(".link") })
    }

    private func record(of photo: LinkedPhoto) throws -> LinkRecord {
        try LinkRecord.decoder.decode(LinkRecord.self, from: Data(contentsOf: root.appendingPathComponent("Sidecars/\(photo.key).link")))
    }

    @Test("Remove from Proof unlinks the photo and moves its sidecars to the Trash, never deleting it in Photos")
    func removeFromProof() async throws {
        try store.link([raw, heic])
        var recipe = EditRecipe()
        recipe.crop = Crop(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        try Sidecar.save(recipe, for: store.originalURL(of: raw), over: nil)
        try XMPSidecar.save(PhotoMetadata(rating: 4, flag: .flagged), for: store.originalURL(of: raw))
        try XMPSidecar.save(PhotoMetadata(rating: 2, flag: .unflagged), for: store.originalURL(of: heic))
        #expect(await store.download(raw))

        let removal = try store.remove([raw])
        #expect(library.deleteRequests.isEmpty)
        #expect(store.links == [heic])
        #expect(makeStore().links == [heic])
        #expect(try sidecarNames() == [heic.name + ".xmp"])
        let trashed = Set(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Trash").path))
        #expect(trashed == [raw.name + ".proof", raw.key + ".xmp"])
        #expect(!store.isDownloaded(raw))
        #expect(try record(of: raw).isRemoved == true)
        #expect(removal.photos == [raw])
        #expect(store.contents().photos.map(\.name) == [heic.name])
    }

    @Test("Undo puts a removed photo back with its edit and rating")
    func undoRemove() throws {
        try store.link([raw])
        try XMPSidecar.save(PhotoMetadata(rating: 4, flag: .flagged), for: store.originalURL(of: raw))
        let removal = try store.remove([raw])
        try store.restore(removal)
        #expect(store.links == [raw])
        #expect(try record(of: raw).isRemoved == nil)
        #expect(store.contents().photos.first?.metadata?.rating == 4)
        #expect(library.deleteRequests.isEmpty)
    }

    @Test("A photo removed on one device is removed on the others, and can be linked again")
    func removedElsewhere() throws {
        try store.link([raw, heic])
        let other = otherDevice(FakeLibrary())
        #expect(other.contents().photos.count == 2)

        try store.remove([raw])
        #expect(other.contents().photos.map(\.name) == [heic.name])
        #expect(other.links.map(\.cloudIdentifier) == [heic.cloudIdentifier])
        #expect(try record(of: raw).isRemoved == true)

        try other.link([raw])
        #expect(try record(of: raw).isRemoved == nil)
        #expect(store.contents().photos.map(\.name) == [heic.name, raw.name])
    }

    @Test("Delete from Photos deletes the photos there, then removes them from Proof; declining changes nothing")
    func deleteFromPhotos() async throws {
        try store.link([raw, heic])
        library.declinesDelete.withLock { $0 = true }
        await #expect(throws: FakeLibrary.Declined.self) { try await store.deleteFromLibrary([raw]) }
        #expect(store.links == [heic, raw])

        library.declinesDelete.withLock { $0 = false }
        try await store.deleteFromLibrary([raw])
        #expect(library.deleteRequests == [[raw.cloudIdentifier], [raw.cloudIdentifier]])
        #expect(store.links == [heic])
    }

    @Test("A photo missing from the library keeps its sidecars until it is removed, and isn't asked to be deleted")
    func removeMissing() async throws {
        try store.link([raw, heic])
        try XMPSidecar.save(PhotoMetadata(rating: 3, flag: .unflagged), for: store.originalURL(of: raw))
        library.hold(.only([heic.cloudIdentifier: heic.localIdentifier]))
        #expect(store.contents().photos.first { $0.name == raw.name }?.isMissing == true)
        #expect(try sidecarNames() == [raw.key + ".xmp"])

        try await store.deleteFromLibrary([raw])
        #expect(library.deleteRequests.isEmpty)
        #expect(store.links == [heic])
        #expect(try sidecarNames().isEmpty)
    }

    @Test("A link record written before photos could be removed reads as linked")
    func recordWithoutRemoved() throws {
        let json = #"{ "cloudIdentifier" : "C3D4:001:XyZ", "originalName" : "IMG_0042.HEIC" }"#
        let record = try LinkRecord.decoder.decode(LinkRecord.self, from: Data(json.utf8))
        #expect(record.isRemoved == nil)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sidecars"), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: root.appendingPathComponent("Sidecars/\(heic.key).link"))
        #expect(store.contents().photos.map(\.name) == [heic.name])
    }

    // MARK: Moving to a folder

    private func makeFolder() throws -> URL {
        let folder = root.appendingPathComponent("Drive/Shoot")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    @Test("The files a RAW+JPEG pair moves are the RAW then its JPEG; a JPEG alone moves alone")
    func filesToMove() {
        let pair = [LinkedPhoto.Resource(kind: .photo, fileName: "IMG_1.JPG"),
                    LinkedPhoto.Resource(kind: .alternatePhoto, fileName: "IMG_1.DNG"),
                    LinkedPhoto.Resource(kind: .other, fileName: "Adjustments.plist")]
        #expect(LinkedPhoto.files(among: pair).map(\.fileName) == ["IMG_1.DNG", "IMG_1.JPG"])
        let edited = [LinkedPhoto.Resource(kind: .photo, fileName: "IMG_2.HEIC"),
                      LinkedPhoto.Resource(kind: .other, fileName: "FullSizeRender.HEIC")]
        #expect(LinkedPhoto.files(among: edited).map(\.fileName) == ["IMG_2.HEIC"])
    }

    @Test("Move to Folder writes the original with its own name and its sidecars renamed to match, then unlinks it")
    func moveRenamesSidecars() async throws {
        try store.link([raw, heic])
        var recipe = EditRecipe()
        recipe.crop = Crop(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        try Sidecar.save(recipe, for: store.originalURL(of: raw), over: nil)
        try XMPSidecar.save(PhotoMetadata(rating: 4, flag: .flagged), for: store.originalURL(of: raw))
        try XMPSidecar.save(PhotoMetadata(rating: 2, flag: .unflagged), for: store.originalURL(of: heic))
        let folder = try makeFolder()

        let move = try await store.move([raw, heic], to: folder)
        #expect(move.moved == [raw, heic])
        #expect(try names(in: folder) == ["L1000725.DNG", "L1000725.DNG.proof", "L1000725.xmp",
                                          "IMG_0042.HEIC", "IMG_0042.HEIC.xmp"])
        let moved = folder.appendingPathComponent("L1000725.DNG")
        #expect(try Sidecar.read(for: moved)?.recipe == recipe)
        #expect(XMPSidecar.existing(for: moved).flatMap(FolderContents.readSidecar)?.rating == 4)
        #expect(store.links.isEmpty)
        #expect(try record(of: raw).isRemoved == true)
        #expect(try sidecarNames().isEmpty)
        #expect(library.deleteRequests.isEmpty)
    }

    @Test("A RAW+JPEG photo moves both files, which form a stack in the folder")
    func moveWritesPair() async throws {
        library.moveFiles.withLock { $0.pairs[raw.cloudIdentifier] = "L1000725.JPG" }
        try store.link([raw])
        let folder = try makeFolder()
        _ = try await store.move([raw], to: folder)
        #expect(try names(in: folder) == ["L1000725.DNG", "L1000725.JPG"])
        let contents = try FolderContents.read(at: folder)
        #expect(contents.photos.map(\.name) == ["L1000725.DNG", "L1000725.JPG"])
    }

    @Test("A photo whose file name is taken in the folder is skipped, and the file there is left as it was")
    func moveSkipsTakenNames() async throws {
        try store.link([raw, heic])
        let folder = try makeFolder()
        let existing = folder.appendingPathComponent("l1000725.dng")
        try Data("theirs".utf8).write(to: existing)

        let move = try await store.move([raw, heic], to: folder)
        #expect(move.skipped == [raw])
        #expect(move.moved == [heic])
        #expect(try Data(contentsOf: existing) == Data("theirs".utf8))
        #expect(store.links == [raw])
        // Another app's sidecar for the name counts as taken too.
        try FileManager.default.removeItem(at: existing)
        try Data().write(to: folder.appendingPathComponent("L1000725.xmp"))
        #expect(try await store.move([raw], to: folder).skipped == [raw])
    }

    @Test("Two photos with the same file name: the second is skipped")
    func moveSkipsSameNameInMove() async throws {
        let twin = LinkedPhoto(localIdentifier: "C/L0/001", cloudIdentifier: "E5F6:001:Twin",
                               originalName: "L1000725.DNG", creationDate: Date(timeIntervalSince1970: 300))
        try store.link([raw, twin])
        let move = try await store.move([raw, twin], to: try makeFolder())
        #expect(move.moved == [raw])
        #expect(move.skipped == [twin])
    }

    @Test("Nothing is unlinked or left in the folder when a copy fails or its size doesn't match")
    func moveFailureUnlinksNothing() async throws {
        library.moveFiles.withLock {
            $0.pairs[raw.cloudIdentifier] = "L1000725.JPG"
            $0.failing = ["L1000725.JPG"]
        }
        try store.link([raw, heic])
        try XMPSidecar.save(PhotoMetadata(rating: 4, flag: .flagged), for: store.originalURL(of: raw))
        let folder = try makeFolder()

        var move = try await store.move([raw], to: folder)
        #expect(move.failed == [raw])
        #expect(try names(in: folder).isEmpty)
        #expect(store.links == [raw, heic].sorted { $0.creationDate! < $1.creationDate! })
        #expect(try sidecarNames().contains(raw.key + ".xmp"))

        library.moveFiles.withLock { $0.failing = []; $0.reportedSize = 999 }
        move = try await store.move([heic], to: folder)
        #expect(move.failed == [heic])
        #expect(try names(in: folder).isEmpty)
        #expect(store.links.count == 2)
    }

    @Test("Moved photos are deleted from Photos only when asked")
    func deleteMoved() async throws {
        try store.link([raw])
        let move = try await store.move([raw], to: try makeFolder())
        #expect(library.deleteRequests.isEmpty)
        try await store.deleteMovedFromLibrary(move.moved)
        #expect(library.deleteRequests == [[raw.cloudIdentifier]])
    }
}
