import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ProofKit

struct SharedPhotosTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SharedPhotosTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func date(_ text: String, zone: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text + zone)!
    }

    // MARK: Opening Proof

    @Test("The iOS app registers the scheme the share extension opens it with")
    func openScheme() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../App/ProofiOS/Info.plist").standardizedFileURL
        let info = try #require(try PropertyListSerialization.propertyList(
            from: Data(contentsOf: plist), format: nil) as? [String: Any])
        let types = try #require(info["CFBundleURLTypes"] as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes.contains(try #require(SharedPhotoInbox.openURL.scheme)))
    }

    // MARK: Reading

    @Test("A shared file's capture time is read with the offset recorded beside it")
    func captureDateWithOffset() throws {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let url = root.appendingPathComponent("IMG_0042.JPG")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let exif: [CFString: Any] = [kCGImagePropertyExifDateTimeOriginal: "2026:11:29 17:21:36",
                                     kCGImagePropertyExifOffsetTimeOriginal: "-08:00",
                                     kCGImagePropertyExifSubsecTimeOriginal: "25"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let shared = SharedPhoto(contentsOf: url, timeZone: TimeZone(identifier: "Europe/Berlin")!)
        #expect(shared.fileName == "IMG_0042.JPG")
        #expect(shared.captureDate == date("2026-11-29T17:21:36.250", zone: "-08:00"))
        #expect(shared.isTimeZoneKnown)
    }

    @Test("A capture time with no offset is taken to be in the device's time zone")
    func captureDateWithoutOffset() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        #expect(SharedPhoto.date("2026:11:29 17:21:36", offset: nil, subseconds: nil, timeZone: berlin)
            == date("2026-11-29T17:21:36.000", zone: "+01:00"))
        #expect(SharedPhoto.date(nil, offset: nil, subseconds: nil, timeZone: berlin) == nil)
    }

    // MARK: Inbox

    @Test("Shared photos left in the inbox are taken out once, in the order they were shared")
    func inbox() throws {
        let first = SharedPhoto(fileName: "A.HEIC", captureDate: Date(timeIntervalSince1970: 100))
        let second = SharedPhoto(fileName: "B.JPG", captureDate: nil)
        try SharedPhotoInbox.add([first], to: root)
        try SharedPhotoInbox.add([second], to: root)
        #expect(SharedPhotoInbox.take(from: root) == [first, second])
        #expect(SharedPhotoInbox.take(from: root).isEmpty)
    }

    // MARK: Matching

    let taken = Date(timeIntervalSince1970: 1_000_000)

    @Test("A shared photo matches the photo taken then with the same name, whatever its extension")
    func matchesByNameAndTime() {
        let shared = SharedPhoto(fileName: "IMG_0042.JPG", captureDate: taken)
        let candidates = [
            SharedPhotoMatch.Candidate(id: "burst-1", creationDate: taken, fileNames: ["IMG_0041.HEIC"]),
            SharedPhotoMatch.Candidate(id: "photo", creationDate: taken.addingTimeInterval(0.5),
                                       fileNames: ["IMG_0042.HEIC", "IMG_0042.DNG"]),
        ]
        #expect(SharedPhotoMatch.match(shared, among: candidates) == "photo")
    }

    @Test("An edited photo, shared under another name, matches the only photo taken then")
    func matchesOnlyPhotoAtThatTime() {
        let shared = SharedPhoto(fileName: "FullSizeRender.jpg", captureDate: taken)
        let one = [SharedPhotoMatch.Candidate(id: "photo", creationDate: taken.addingTimeInterval(1), fileNames: ["L1000725.DNG"])]
        #expect(SharedPhotoMatch.match(shared, among: one) == "photo")
        let two = one + [SharedPhotoMatch.Candidate(id: "other", creationDate: taken, fileNames: ["L1000726.DNG"])]
        #expect(SharedPhotoMatch.match(shared, among: two) == nil)
    }

    @Test("A shared file without its time zone matches the photo of the same name a whole number of time zones away")
    func matchesAcrossTimeZones() {
        // Taken at 12:14 in California; the copy says 12:14 with no zone, read as 12:14 in New York.
        let shared = SharedPhoto(fileName: "IMG_0111.jpeg", captureDate: taken, isTimeZoneKnown: false)
        let candidates = [
            SharedPhotoMatch.Candidate(id: "photo", creationDate: taken.addingTimeInterval(3 * 3600 + 0.4), fileNames: ["IMG_0111.HEIC"]),
            SharedPhotoMatch.Candidate(id: "other", creationDate: taken.addingTimeInterval(3 * 3600), fileNames: ["IMG_0112.HEIC"]),
            SharedPhotoMatch.Candidate(id: "same name, other time", creationDate: taken.addingTimeInterval(5000),
                                       fileNames: ["IMG_0111.DNG"]),
        ]
        #expect(SharedPhotoMatch.match(shared, among: candidates) == "photo")
        // Without a name to go by, a photo hours away can't be told from any other.
        let renamed = SharedPhoto(fileName: "FullSizeRender.jpg", captureDate: taken, isTimeZoneKnown: false)
        #expect(SharedPhotoMatch.match(renamed, among: [candidates[0]]) == nil)
    }

    @Test("A shared photo with no capture time, or taken at another time, matches nothing")
    func noMatch() {
        let candidate = SharedPhotoMatch.Candidate(id: "photo", creationDate: taken, fileNames: ["IMG_0042.HEIC"])
        #expect(SharedPhotoMatch.match(SharedPhoto(fileName: "IMG_0042.HEIC", captureDate: nil), among: [candidate]) == nil)
        #expect(SharedPhotoMatch.match(SharedPhoto(fileName: "IMG_0042.HEIC", captureDate: taken.addingTimeInterval(60)),
                                       among: [candidate]) == nil)
    }
}
