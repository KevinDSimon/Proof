import CoreGraphics
import Foundation
import os
import Testing
@testable import ProofKit

/// Stands in for PhotoKit, counting what is asked of it.
private final class FakeLibrary: PhotoLibrarySource {
    private let counts = OSAllocatedUnfairLock(initialState: (thumbnails: 0, originals: 0))
    let originalBytes: Int

    init(originalBytes: Int = 1000) {
        self.originalBytes = originalBytes
    }

    var thumbnailRequests: Int { counts.withLock(\.thumbnails) }
    var originalRequests: Int { counts.withLock(\.originals) }

    func thumbnail(of photo: LinkedPhoto, maxPixelSize: Int) async -> CGImage? {
        counts.withLock { $0.thumbnails += 1 }
        let context = CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        return context?.makeImage()
    }

    func writeOriginal(of photo: LinkedPhoto, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        counts.withLock { $0.originals += 1 }
        progress(0.5)
        try Data(repeating: 1, count: originalBytes).write(to: url)
        progress(1)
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
                         maxOriginalBytes: maxOriginalBytes)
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

        let sidecars = Set(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sidecars").path))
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
}
