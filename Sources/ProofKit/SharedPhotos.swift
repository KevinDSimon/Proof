import Foundation
import ImageIO

/// A photo shared to Proof from the Photos app's share sheet (#351). The share extension gets a
/// copy of the photo's file, not the photo itself, so it keeps only what finds the photo again in
/// the library: the file's name and when it was taken. The copy isn't kept.
public struct SharedPhoto: Codable, Equatable, Sendable {
    public var fileName: String
    /// When the photo was taken, from its EXIF capture time and the time zone recorded with it.
    /// `nil` when the file has no capture time.
    public var captureDate: Date?
    /// Whether the file recorded the time zone it was taken in. A copy the share sheet makes may
    /// leave it out, and then `captureDate` assumes this device's, which may be hours off.
    public var isTimeZoneKnown: Bool

    public init(fileName: String, captureDate: Date?, isTimeZoneKnown: Bool = true) {
        self.fileName = fileName
        self.captureDate = captureDate
        self.isTimeZoneKnown = isTimeZoneKnown
    }

    /// Reads the shared file's name and capture time. A capture time without a recorded offset is
    /// taken to be in `timeZone`, where the photo was most likely taken. Blocks on file I/O.
    public init(contentsOf url: URL, timeZone: TimeZone = .current) {
        let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String
        self.init(fileName: url.lastPathComponent,
                  captureDate: Self.date(exif[kCGImagePropertyExifDateTimeOriginal] as? String, offset: offset,
                                         subseconds: exif[kCGImagePropertyExifSubsecTimeOriginal] as? String,
                                         timeZone: timeZone),
                  isTimeZoneKnown: offset.flatMap(Self.timeZone(offset:)) != nil)
    }

    /// An EXIF time such as `2026:11:29 17:21:36`, with its offset such as `-08:00` when there is one.
    static func date(_ text: String?, offset: String?, subseconds: String?, timeZone: TimeZone) -> Date? {
        guard let text else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.timeZone = offset.flatMap(Self.timeZone(offset:)) ?? timeZone
        guard let date = formatter.date(from: text) else { return nil }
        let fraction = subseconds.flatMap { Double("0." + $0) } ?? 0
        return date.addingTimeInterval(fraction)
    }

    private static func timeZone(offset: String) -> TimeZone? {
        let parts = offset.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard let sign = offset.first, sign == "+" || sign == "-", parts.count == 2 else { return nil }
        let seconds = (parts[0] * 3600 + parts[1] * 60) * (sign == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds)
    }
}

/// Where the share extension leaves shared photos for Proof to link the next time it is opened: a
/// folder in the App Group both share, with one file for each share so two never write over each
/// other.
public enum SharedPhotoInbox {
    public static let appGroup = "group.com.kevinsimon.proof"

    /// Opens Proof once photos are in the inbox (#519). The iOS app's Info.plist registers the
    /// scheme.
    public static let openURL = URL(string: "proofphoto://shared")!

    /// The inbox in the App Group's container, or `nil` where the group isn't available.
    public static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Shared Photos", isDirectory: true)
    }

    /// Leaves `photos` in the inbox at `directory`.
    public static func add(_ photos: [SharedPhoto], to directory: URL) throws {
        guard !photos.isEmpty else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Named by when it was shared, so the inbox lists shares in order by name alone.
        let stamp = String(format: "%.6f", Date().timeIntervalSince1970)
        let url = directory.appendingPathComponent(stamp + "-" + UUID().uuidString + ".json")
        try JSONEncoder().encode(photos).write(to: url, options: .atomic)
    }

    /// The photos waiting in the inbox at `directory`, oldest share first, which are removed from
    /// it. A share that can't be read is removed too, as nothing could be done with it.
    public static func take(from directory: URL) -> [SharedPhoto] {
        let manager = FileManager.default
        let files = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let shares = files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var photos: [SharedPhoto] = []
        for share in shares {
            if let data = try? Data(contentsOf: share), let read = try? JSONDecoder().decode([SharedPhoto].self, from: data) {
                photos += read
            }
            try? manager.removeItem(at: share)
        }
        return photos
    }
}

/// Finds which photo in the library a shared photo is (#351).
public enum SharedPhotoMatch {
    /// A photo in the library taken about when the shared photo was.
    public struct Candidate: Equatable, Sendable {
        public var id: String
        public var creationDate: Date?
        /// The names of the photo's original files, such as `IMG_0042.HEIC` and `IMG_0042.DNG`.
        public var fileNames: [String]

        public init(id: String, creationDate: Date?, fileNames: [String]) {
            self.id = id
            self.creationDate = creationDate
            self.fileNames = fileNames
        }
    }

    /// How far apart the shared file's capture time and the library's creation date may be. Photos
    /// rounds or adjusts them slightly, and burst photos are a fraction of a second apart, which
    /// their names tell apart.
    public static let tolerance: TimeInterval = 2

    /// How far from the shared photo's capture time to search the library: `tolerance`, or when its
    /// time zone isn't known, the widest gap between two time zones as well.
    public static func window(for photo: SharedPhoto) -> TimeInterval {
        photo.isTimeZoneKnown ? tolerance : 26 * 3600 + tolerance
    }

    /// The candidate that is the shared photo: the one taken within `tolerance` of it whose file has
    /// the same name, ignoring the extension and case, since the share sheet may hand over a JPEG of
    /// a HEIC or RAW photo. When no name matches, the only photo taken then, as an edited photo is
    /// shared as `FullSizeRender.jpg`. When the shared file's time zone isn't known, its time may be
    /// off by a whole number of quarter hours, up to a day, and only a photo of the same name taken
    /// that far apart matches. `nil` when it can't be told which one it is.
    public static func match(_ photo: SharedPhoto, among candidates: [Candidate]) -> String? {
        guard let date = photo.captureDate else { return nil }
        let window = window(for: photo)
        let near = candidates.filter { candidate in
            guard let created = candidate.creationDate else { return false }
            let gap = created.timeIntervalSince(date)
            guard abs(gap) <= window else { return false }
            return photo.isTimeZoneKnown || abs(gap - (gap / 900).rounded() * 900) <= tolerance
        }
        let stem = stem(of: photo.fileName)
        let named = near.filter { $0.fileNames.contains { self.stem(of: $0) == stem } }
        if named.count == 1 { return named[0].id }
        if named.isEmpty, near.count == 1, photo.isTimeZoneKnown { return near[0].id }
        return nil
    }

    private static func stem(of name: String) -> String {
        (name as NSString).deletingPathExtension.lowercased()
    }
}
