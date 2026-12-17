import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ProofKit

@Suite("File to Archive")
final class ArchiveTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ArchiveTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Folder names

    @Test("Each preset names a group's folder, with the typed name only where the preset has one")
    func presetFolders() {
        let day = ArchiveDay(year: 2024, month: 11, day: 5)
        #expect(ArchivePattern.yearDateName.folder(for: day, precision: .month, name: "Toronto") == ["2024", "2024-11 Toronto"])
        #expect(ArchivePattern.yearDateName.folder(for: day, precision: .day, name: " ") == ["2024", "2024-11-05"])
        #expect(ArchivePattern.yearMonth.folder(for: day, precision: .day, name: "Toronto") == ["2024", "11"])
        #expect(ArchivePattern.dateName.folder(for: day, precision: .month, name: "Toronto") == ["2024-11 Toronto"])
        #expect(ArchivePattern.yearMonthDay.folder(for: day, precision: .month, name: "") == ["2024", "11", "05"])
        #expect(ArchivePattern.dateName.folder(for: day, precision: .day, name: "A/B") == ["2024-11-05 A-B"])
    }

    @Test("Detection picks the pattern most of a mixed archive's folders follow")
    func detectsMixedArchive() throws {
        for path in ["2023/2023-06 Lisbon", "2024/2024-11 Toronto", "2024/2024-12", "2024/Scans",
                     "2022/05", "2022/06", "2021-03 Paris", "Misc"] {
            try makeFolder(path)
        }
        let layout = ArchiveLayout.read(at: root)
        #expect(layout.detected?.pattern == .yearDateName)
        #expect(layout.detected?.count == 3)
        #expect(layout.datePrecision == .month)
        #expect(layout.folders.count == 6)
        #expect(layout.suggestion(for: ArchiveDay(year: 2024, month: 11, day: 20), pattern: .yearDateName)?.path
                == ["2024", "2024-11 Toronto"])
        #expect(layout.suggestion(for: ArchiveDay(year: 2024, month: 10, day: 20), pattern: .yearDateName) == nil)
    }

    @Test("Day folders inside month folders are read as Year › Month › Day")
    func detectsDays() throws {
        for path in ["2024/11/05", "2024/11/06", "2024/12"] { try makeFolder(path) }
        #expect(ArchiveLayout.read(at: root).detected?.pattern == .yearMonthDay)
        #expect(ArchiveLayout.read(at: root).detected?.count == 2)
    }

    // MARK: Destination

    @Test("A recycle bin or the Trash can't be the archive")
    func refusesBins() throws {
        let bin = try makeFolder("#recycle/Albums")
        #expect(ArchiveDestinationCheck.check(bin, layout: ArchiveLayout.read(at: bin)) == .refused)
        #expect(ArchiveDestinationCheck.isInBin(URL(fileURLWithPath: "/Volumes/photo/@Recycle/Albums")))
        #expect(!ArchiveDestinationCheck.isInBin(URL(fileURLWithPath: "/Volumes/photo/Albums")))
    }

    @Test("Any folder outside a bin is used as picked, a year folder or an empty one included")
    func anyFolderIsUsable() throws {
        let year = try makeFolder("Albums/2024")
        let empty = try makeFolder("Empty")
        #expect(ArchiveDestinationCheck.check(year, layout: ArchiveLayout.read(at: year)) == .usable)
        #expect(ArchiveDestinationCheck.check(empty, layout: ArchiveLayout.read(at: empty)) == .usable)
    }

    @Test("A destination whose drive isn't connected is reported as unavailable")
    func unavailable() {
        let gone = URL(fileURLWithPath: "/Volumes/NotConnected-\(UUID().uuidString)/Albums")
        #expect(ArchiveDestinationCheck.check(gone, layout: ArchiveLayout(folders: [])) == .unavailable)
    }

    // MARK: Items and groups

    @Test("A RAW travels with its JPEG twin and both photos' sidecars, whichever is selected")
    func companions() throws {
        let card = try makeFolder("Card")
        try photo("IMG_0001.CR3", in: card, taken: "2024:11:05 10:00:00")
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        for name in ["IMG_0001.xmp", "IMG_0001.CR3.proof", "IMG_0001.JPG.xmp", "IMG_0002.xmp"] { try write(name, in: card) }
        let items = ArchiveItem.items(named: ["IMG_0001.JPG", "IMG_0001.CR3"], in: card)
        #expect(items.count == 1)
        #expect(items[0].name == "IMG_0001.CR3")
        #expect(Set(items[0].files) == ["IMG_0001.CR3", "IMG_0001.JPG", "IMG_0001.CR3.proof", "IMG_0001.xmp", "IMG_0001.JPG.xmp"])
        #expect(items[0].day == ArchiveDay(year: 2024, month: 11, day: 5))
    }

    @Test("Photos split by day, by month, and by trip after a day with none")
    func grouping() {
        let items = ["2024:11:05 10:00:00", "2024:11:06 09:00:00", "2024:11:08 12:00:00", "2024:12:01 08:00:00"]
            .enumerated().map { index, time in item("IMG_\(index).JPG", taken: time) }
        #expect(ArchiveGrouping.day.groups(items).map(\.items.count) == [1, 1, 1, 1])
        #expect(ArchiveGrouping.month.groups(items).map(\.items.count) == [3, 1])
        let trips = ArchiveGrouping.trip.groups(items.reversed())
        #expect(trips.map(\.items.count) == [2, 1, 1])
        #expect(trips[0].first == ArchiveDay(year: 2024, month: 11, day: 5))
        #expect(trips[0].last == ArchiveDay(year: 2024, month: 11, day: 6))
        #expect(ArchiveGroup.merged(Array(trips.prefix(2))).items.count == 3)
    }

    // MARK: Already archived

    @Test("A photo already archived is found after it moved to another album, and the index is kept")
    func alreadyArchived() throws {
        let archive = try makeFolder("Albums")
        let card = try makeFolder("Card")
        try makeFolder("Albums/2024/2024-11 Toronto")
        try photo("IMG_0001.JPG", in: archive.appendingPathComponent("2024/2024-11 Toronto"), taken: "2024:11:05 10:00:00")
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        try photo("IMG_0002.JPG", in: card, taken: "2024:11:05 10:00:00")
        let items = ArchiveItem.items(named: ["IMG_0001.JPG", "IMG_0002.JPG"], in: card)

        var index = ArchiveIndex.read(at: archive)
        let (first, second) = (index.contains(items[0], root: archive), index.contains(items[1], root: archive))
        #expect(first)
        #expect(!second)

        // Moved to another album: still archived, and its capture time is kept from the last read.
        try makeFolder("Albums/2024/Best of")
        try FileManager.default.moveItem(at: archive.appendingPathComponent("2024/2024-11 Toronto/IMG_0001.JPG"),
                                         to: archive.appendingPathComponent("2024/Best of/IMG_0001.JPG"))
        let saved = root.appendingPathComponent("index.json")
        try index.save(to: saved)
        var reread = ArchiveIndex.read(at: archive, keeping: ArchiveIndex.load(from: saved))
        let found = reread.contains(items[0], root: archive)
        #expect(found)
        #expect(reread.count == 1)
    }

    @Test("The same name, taken at another time, is a different photo")
    func sameNameOtherPhoto() throws {
        let archive = try makeFolder("Albums/2019")
        let card = try makeFolder("Card")
        try photo("IMG_0001.JPG", in: archive, taken: "2019:01:01 10:00:00")
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        var index = ArchiveIndex.read(at: root.appendingPathComponent("Albums"))
        let item = try #require(ArchiveItem.items(named: ["IMG_0001.JPG"], in: card).first)
        let found = index.contains(item, root: root.appendingPathComponent("Albums"))
        #expect(!found)
    }

    // MARK: Filing

    @Test("Moving copies and verifies every file before the originals go to the Trash")
    func movesAfterVerifying() async throws {
        let (archive, card) = try (makeFolder("Albums"), makeFolder("Card"))
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        try write("IMG_0001.JPG.proof", in: card)
        let items = ArchiveItem.items(named: ["IMG_0001.JPG"], in: card)
        let trashed = Trashed()
        let filer = ArchiveFiler(trash: { url in trashed.add(url); try FileManager.default.removeItem(at: url) })
        let result = await filer.file([(items, ["2024", "2024-11 Toronto"])], into: archive, removingOriginals: true)
        #expect(result.moved.count == 1)
        #expect(result.folders == [["2024", "2024-11 Toronto"]])
        let filed = archive.appendingPathComponent("2024/2024-11 Toronto")
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: filed.path)) == ["IMG_0001.JPG", "IMG_0001.JPG.proof"])
        #expect(trashed.names == ["IMG_0001.JPG", "IMG_0001.JPG.proof"])
    }

    @Test("With no folders, photos are filed straight into the archive's top folder")
    func filesWithoutFolders() async throws {
        let (archive, card) = try (makeFolder("Albums"), makeFolder("Card"))
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        let items = ArchiveItem.items(named: ["IMG_0001.JPG"], in: card)
        let folder = ArchivePattern.noFolders.folder(for: items[0].day, precision: .day, name: "Toronto")
        #expect(folder.isEmpty)
        let result = await ArchiveFiler().file([(items, folder)], into: archive, removingOriginals: false)
        #expect(result.copied.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.path) == ["IMG_0001.JPG"])
    }

    @Test("No original moves when a companion fails to copy, and nothing is left in the archive")
    func companionFails() async throws {
        let (archive, card) = try (makeFolder("Albums"), makeFolder("Card"))
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        try write("IMG_0001.JPG.xmp", in: card)
        let items = ArchiveItem.items(named: ["IMG_0001.JPG"], in: card)
        let trashed = Trashed()
        let filer = ArchiveFiler(copyFile: { source, destination in
            if source.pathExtension == "xmp" { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.copyItem(at: source, to: destination)
        }, trash: { trashed.add($0) })
        let result = await filer.file([(items, ["2024"])], into: archive, removingOriginals: true)
        #expect(result.left.map(\.reason) == [.notCopied])
        #expect(trashed.names.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.appendingPathComponent("2024").path).isEmpty)
    }

    @Test("A copy that doesn't read back the same leaves the photo where it was")
    func verifyFails() async throws {
        let (archive, card) = try (makeFolder("Albums"), makeFolder("Card"))
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        let items = ArchiveItem.items(named: ["IMG_0001.JPG"], in: card)
        let trashed = Trashed()
        let filer = ArchiveFiler(copyFile: { _, destination in try Data([1, 2, 3]).write(to: destination) },
                                 trash: { trashed.add($0) })
        let result = await filer.file([(items, ["2024"])], into: archive, removingOriginals: true)
        #expect(result.left.map(\.reason) == [.notCopied])
        #expect(trashed.names.isEmpty)
    }

    @Test("An identical file is skipped, and a different file of the same name leaves the photo")
    func nothingOverwritten() async throws {
        let (archive, card) = try (makeFolder("Albums"), makeFolder("Card"))
        try photo("IMG_0001.JPG", in: card, taken: "2024:11:05 10:00:00")
        try write("IMG_0001.JPG.proof", in: card, contents: "edit")
        try write("IMG_0002.JPG", in: card, contents: "two")
        let target = try makeFolder("Albums/2024")
        try FileManager.default.copyItem(at: card.appendingPathComponent("IMG_0001.JPG"), to: target.appendingPathComponent("IMG_0001.JPG"))
        try write("IMG_0002.JPG", in: target, contents: "another")
        let items = ArchiveItem.items(named: ["IMG_0001.JPG"], in: card)
            + [ArchiveItem(folder: card, name: "IMG_0002.JPG", files: ["IMG_0002.JPG"], size: 3, captureTime: nil,
                           day: ArchiveDay(year: 2024, month: 11, day: 5))]
        let result = await ArchiveFiler().file([(items, ["2024"])], into: archive, removingOriginals: false)
        #expect(result.copied.map(\.name) == ["IMG_0001.JPG"])
        #expect(result.left.map(\.reason) == [.nameTaken])
        #expect(try String(contentsOf: target.appendingPathComponent("IMG_0002.JPG"), encoding: .utf8) == "another")
        #expect(FileManager.default.fileExists(atPath: card.appendingPathComponent("IMG_0001.JPG").path))
    }

    // MARK: Helpers

    @discardableResult
    private func makeFolder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ name: String, in folder: URL, contents: String = "sidecar") throws {
        try Data(contents.utf8).write(to: folder.appendingPathComponent(name))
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

    private func item(_ name: String, taken: String) -> ArchiveItem {
        ArchiveItem(folder: root, name: name, files: [name], size: 1, captureTime: taken,
                    day: ArchiveDay(exifTime: taken)!)
    }
}

private final class Trashed: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func add(_ url: URL) { lock.withLock { urls.append(url) } }
    var names: [String] { lock.withLock { urls.map(\.lastPathComponent) } }
}
