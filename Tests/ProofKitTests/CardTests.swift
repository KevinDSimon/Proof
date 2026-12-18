import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ProofKit

@Suite("Memory cards")
final class CardTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CardTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    @Test("A removable drive with a DCIM folder is a card; a fixed drive, or one without DCIM, isn't")
    func detection() throws {
        let card = try makeFolder("EOS_DIGITAL")
        try makeFolder("EOS_DIGITAL/DCIM")
        let stick = try makeFolder("USB")
        let file = try makeFolder("FileNamedDCIM")
        try Data().write(to: file.appendingPathComponent("DCIM"))

        #expect(Card.at(card, isRemovable: true)?.url == card)
        #expect(Card.at(card, isRemovable: false) == nil)
        #expect(Card.at(stick, isRemovable: true) == nil)
        #expect(Card.at(file, isRemovable: true) == nil)
    }

    @Test("A folder on a card is on the card, so it can't be the archive; a folder on a fixed drive isn't")
    func containing() throws {
        let card = try makeFolder("Card")
        let folder = try makeFolder("Card/DCIM/100CANON")
        try makeFolder("Fixed")
        #expect(Card.containing(folder, volume: card, isRemovable: true)?.url == card)
        #expect(Card.containing(folder, volume: card, isRemovable: false) == nil)
        #expect(Card.containing(root, volume: root.appendingPathComponent("Fixed"), isRemovable: true) == nil)
    }

    @Test("A card's photos are read from every DCIM folder, RAW and JPEG pairs as one, nothing outside DCIM")
    func items() throws {
        let card = try makeFolder("Card")
        let first = try makeFolder("Card/DCIM/100CANON")
        let second = try makeFolder("Card/DCIM/101CANON")
        let other = try makeFolder("Card/MISC")
        try photo("IMG_0001.CR3", in: first, taken: "2024:11:05 10:00:00")
        try photo("IMG_0001.JPG", in: first, taken: "2024:11:05 10:00:00")
        try photo("IMG_0002.JPG", in: second, taken: "2024:11:06 10:00:00")
        try photo("IMG_0003.JPG", in: other, taken: "2024:11:06 10:00:00")
        try Data("x".utf8).write(to: first.appendingPathComponent("IMG_0001.MP4"))

        let items = Card.items(in: card)
        #expect(items.map(\.name) == ["IMG_0001.CR3", "IMG_0002.JPG"])
        #expect(items[0].files.sorted() == ["IMG_0001.CR3", "IMG_0001.JPG"])
        // A folder on the card granted instead of the card itself is read as it is.
        #expect(Card.items(in: second).map(\.name) == ["IMG_0002.JPG"])
    }

    @Test("Photos on a card that are already in the archive aren't counted as new")
    func newPhotoCount() throws {
        let card = try makeFolder("Card")
        let dcim = try makeFolder("Card/DCIM/100CANON")
        let archive = try makeFolder("Albums")
        let album = try makeFolder("Albums/2024/2024-11 Toronto")
        for (name, taken) in [("IMG_0001.JPG", "2024:11:05 10:00:00"), ("IMG_0002.JPG", "2024:11:05 11:00:00"),
                              ("IMG_0003.JPG", "2024:11:06 10:00:00")] {
            try photo(name, in: dcim, taken: taken)
        }
        try photo("IMG_0001.JPG", in: album, taken: "2024:11:05 10:00:00")
        // Same name, taken at another time: another photo.
        try photo("IMG_0002.JPG", in: album, taken: "2019:01:01 10:00:00")

        var index = ArchiveIndex.read(at: archive)
        let new = Card.items(in: card).filter { !index.contains($0, root: archive) }
        #expect(new.map(\.name) == ["IMG_0002.JPG", "IMG_0003.JPG"])
    }

    @Test("A card's grant is kept for the card, and a folder on another drive isn't kept")
    func grants() throws {
        let volume = try makeFolder("Card")
        let card = Card(id: "CARD-UUID", name: "Card", url: volume)
        let defaults = try #require(UserDefaults(suiteName: "CardTests-\(UUID().uuidString)"))

        let onCard = CardGrants(system: FakeBookmarks(volume: volume), defaults: defaults)
        #expect(onCard.open(card) == nil)
        #expect(try onCard.grant(card, url: volume.appendingPathComponent("DCIM")) != nil)
        #expect(onCard.open(card)?.lastPathComponent == "DCIM")

        let elsewhere = CardGrants(system: FakeBookmarks(volume: root), defaults: defaults)
        #expect(elsewhere.open(card) == nil)
        #expect(try elsewhere.grant(card, url: root) == nil)
    }

    // MARK: Helpers

    @discardableResult
    private func makeFolder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A small image with an EXIF capture time. A `.CR3` name gets the same bytes; it's never decoded.
    private func photo(_ name: String, in folder: URL, taken: String) throws {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let url = folder.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image,
                                   [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: taken]] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }
}
