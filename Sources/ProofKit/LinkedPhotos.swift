import CoreGraphics
import CryptoKit
import Foundation
import os

/// A photo linked from the Photos library (decision 0062). Proof keeps no copy of it: its edit
/// and rating are ordinary sidecars in Proof's iCloud folder, and its original is downloaded into
/// Caches only when it is opened.
public struct LinkedPhoto: Codable, Hashable, Sendable {
    /// The photo's identifier in the Photos library on this device.
    public var localIdentifier: String
    /// The identifier that is the same on every device signed in to the same iCloud Photos
    /// library (`PHCloudIdentifier`). Sidecars are named by it.
    public var cloudIdentifier: String
    /// The file name of the original Proof uses: the RAW when the photo has one, otherwise the
    /// JPEG or HEIC, as in `L1000725.DNG`.
    public var originalName: String
    /// When the photo was taken, by which linked photos are listed, oldest first, as in Photos.
    public var creationDate: Date?

    public init(localIdentifier: String, cloudIdentifier: String, originalName: String, creationDate: Date? = nil) {
        self.localIdentifier = localIdentifier
        self.cloudIdentifier = cloudIdentifier
        self.originalName = originalName
        self.creationDate = creationDate
    }

    /// The photo's name in Proof, and the name its sidecars are made from: a digest of the cloud
    /// identifier with the original's extension, as in `3f2a….dng`. Cloud identifiers hold
    /// characters such as `/`, and differ only in case, so they can't be file names themselves on
    /// a Mac disk that ignores case.
    public var name: String {
        Self.key(for: cloudIdentifier) + "." + (originalName as NSString).pathExtension.lowercased()
    }

    var key: String { Self.key(for: cloudIdentifier) }

    static func key(for cloudIdentifier: String) -> String {
        SHA256.hash(data: Data(cloudIdentifier.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// One of the files a photo in the Photos library holds, as PhotoKit lists them.
    public struct Resource: Equatable, Sendable {
        public enum Kind: Sendable {
            /// The photo as it was added to the library (`PHAssetResourceType.photo`).
            case photo
            /// The second file of a RAW+JPEG pair, which is the RAW when the JPEG is the main one
            /// (`PHAssetResourceType.alternatePhoto`).
            case alternatePhoto
            /// Anything else: edits made in Photos, Live Photo video, adjustment data.
            case other
        }

        public var kind: Kind
        public var fileName: String

        public init(kind: Kind, fileName: String) {
            self.kind = kind
            self.fileName = fileName
        }
    }

    /// The original Proof uses among a photo's resources: the RAW of a RAW+JPEG pair, otherwise
    /// the photo as added, never an edit made in Photos. `nil` when it is in a format Proof doesn't
    /// list, such as PNG.
    public static func original(among resources: [Resource]) -> Resource? {
        let originals = resources.filter { $0.kind != .other && FolderContents.isPhoto(name: $0.fileName) }
        return originals.first { FolderContents.isRAW(name: $0.fileName) }
            ?? originals.first { $0.kind == .photo }
            ?? originals.first
    }
}

/// What Proof reads from the Photos library. PhotoKit's in the apps; a stand-in in tests.
public protocol PhotoLibrarySource: Sendable {
    /// A thumbnail of the photo, at most `maxPixelSize` on its longer side, which Photos may fetch
    /// from iCloud. Never the original.
    func thumbnail(of photo: LinkedPhoto, maxPixelSize: Int) async -> CGImage?
    /// Writes the photo's original, `photo.originalName`, to `url`, downloading it from iCloud if
    /// needed, and reports progress from 0 to 1.
    func writeOriginal(of photo: LinkedPhoto, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

/// The photos linked from the Photos library, where their sidecars are kept and the originals
/// downloaded when they were opened (decision 0062). The list of links is kept in Application
/// Support on this device.
///
/// A store that is registered takes part in reading and writing files everywhere in Proof: a
/// sidecar for one of its originals is read and written in the sidecar folder rather than beside
/// the original (`SidecarLocation`), and an original that isn't downloaded counts as being in the
/// cloud (`CloudDownload`), so browsing never asks for it.
public final class LinkedPhotoStore: Sendable {
    /// Where linked photos sit in `FolderContents` and `PhotoReference`, as if in a saved folder
    /// of their own that is always available.
    public static let folder = FileReference(locationID: UUID(uuidString: "5E1F0B7A-62C3-4D0E-9A1B-0062F07051B5")!,
                                             relativePath: [])
    /// The default limit for downloaded originals, in bytes: about 50 RAW files from an iPhone
    /// on iOS. The system may also clear Caches when the device runs low on space.
    public static var defaultMaxOriginalBytes: Int {
        #if os(iOS)
        4_000_000_000
        #else
        20_000_000_000
        #endif
    }

    public let originalsDirectory: URL
    public let maxOriginalBytes: Int
    private let storeURL: URL
    private let source: any PhotoLibrarySource
    private let state: OSAllocatedUnfairLock<State>

    private struct State {
        var links: [LinkedPhoto]
        var sidecarDirectory: URL
    }

    /// Reads the links saved at `storeURL`. Sidecars go in `sidecarDirectory` until
    /// `useSidecarDirectory(_:)` says otherwise.
    public init(storeURL: URL, originalsDirectory: URL, sidecarDirectory: URL, source: any PhotoLibrarySource,
                maxOriginalBytes: Int = LinkedPhotoStore.defaultMaxOriginalBytes) {
        self.storeURL = storeURL
        self.originalsDirectory = originalsDirectory
        self.source = source
        self.maxOriginalBytes = maxOriginalBytes
        let links = (try? Data(contentsOf: storeURL)).flatMap { try? JSONDecoder().decode([LinkedPhoto].self, from: $0) }
        state = OSAllocatedUnfairLock(initialState: State(links: links ?? [], sidecarDirectory: sidecarDirectory))
    }

    /// The folder in Proof's iCloud container once it is known, or a folder on this device when
    /// iCloud is off, where linked edits then stay.
    public func useSidecarDirectory(_ url: URL) {
        state.withLock { $0.sidecarDirectory = url }
    }

    public var sidecarDirectory: URL { state.withLock(\.sidecarDirectory) }

    /// The linked photos, oldest first.
    public var links: [LinkedPhoto] { state.withLock(\.links) }

    public func link(named name: String) -> LinkedPhoto? {
        links.first { $0.name == name }
    }

    /// Adds `photos`, leaving out those already linked, and saves the list. Returns those added.
    @discardableResult
    public func link(_ photos: [LinkedPhoto]) throws -> [LinkedPhoto] {
        let (added, all) = state.withLock { state in
            let known = Set(state.links.map(\.cloudIdentifier))
            var seen = Set<String>()
            let added = photos.filter { !known.contains($0.cloudIdentifier) && seen.insert($0.cloudIdentifier).inserted }
            state.links = Self.ordered(state.links + added)
            return (added, state.links)
        }
        guard !added.isEmpty else { return [] }
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: storeURL, options: .atomic)
        return added
    }

    private static func ordered(_ links: [LinkedPhoto]) -> [LinkedPhoto] {
        links.enumerated().sorted { a, b in
            switch (a.element.creationDate, b.element.creationDate) {
            case let (x?, y?) where x != y: x < y
            case (nil, _?): false
            case (_?, nil): true
            default: a.offset < b.offset
            }
        }.map(\.element)
    }

    // MARK: Files

    /// Where the photo's original is kept once downloaded: a folder of its own, so the file keeps
    /// its name for export, and photos with the same name don't meet.
    public func originalURL(of photo: LinkedPhoto) -> URL {
        originalsDirectory.appendingPathComponent(photo.key, isDirectory: true)
            .appendingPathComponent(photo.originalName)
    }

    /// The URL the photo's sidecars are named from, in the sidecar folder: `.proof` and `.xmp`
    /// files follow this name as they would a photo's in a folder (decision 0049).
    public func sidecarPhotoURL(of photo: LinkedPhoto) -> URL {
        sidecarDirectory.appendingPathComponent(photo.name)
    }

    /// For an original in `originalsDirectory`, the URL its sidecars are named from; `nil` for any
    /// other file. Reads nothing from disk.
    public func sidecarPhotoURL(forOriginal url: URL) -> URL? {
        let folder = url.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().standardizedFileURL.path == originalsDirectory.standardizedFileURL.path
        else { return nil }
        return sidecarDirectory.appendingPathComponent(folder.lastPathComponent + "." + url.pathExtension.lowercased())
    }

    /// The linked photo whose original is, or would be, at `url`.
    public func link(forOriginal url: URL) -> LinkedPhoto? {
        guard sidecarPhotoURL(forOriginal: url) != nil else { return nil }
        let key = url.deletingLastPathComponent().lastPathComponent
        return links.first { $0.key == key }
    }

    public func isDownloaded(_ photo: LinkedPhoto) -> Bool {
        FileManager.default.fileExists(atPath: originalURL(of: photo).path)
    }

    /// The linked photos as a folder's contents, in their order: whether each has an edit, its
    /// rating from its XMP sidecar, and whether its original still has to be downloaded. Reads only
    /// the sidecar folder, never Photos. Blocks on file I/O.
    public func contents() -> FolderContents {
        let directory = sidecarDirectory
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var byName: [String: [URL]] = [:]
        for entry in entries { byName[entry.lastPathComponent.lowercased(), default: []].append(entry) }
        let photos = links.map { link in
            let name = link.name
            let xmp = PhotoMetadata.sidecarKeys(for: name, besideRAW: false).flatMap { byName[$0] ?? [] }
            return FolderContents.Photo(name: name, isEdited: byName[(name + ".proof").lowercased()] != nil,
                                        metadata: FolderContents.newestSidecar(of: xmp).flatMap(FolderContents.readSidecar),
                                        isInCloud: !isDownloaded(link))
        }
        return FolderContents(subfolders: [], photos: photos)
    }

    // MARK: Photos

    /// A thumbnail from Photos for the original at `url`, never reading the original itself.
    public func thumbnail(forOriginal url: URL, maxPixelSize: Int) async -> CGImage? {
        guard let photo = link(forOriginal: url) else { return nil }
        return await source.thumbnail(of: photo, maxPixelSize: maxPixelSize)
    }

    /// Downloads the photo's original into `originalsDirectory`, unless it is there already, then
    /// removes the originals opened least recently past `maxOriginalBytes`, never this one.
    /// Returns whether it is on the device.
    public func download(_ photo: LinkedPhoto, progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Bool {
        let url = originalURL(of: photo)
        let folder = url.deletingLastPathComponent()
        let manager = FileManager.default
        if !manager.fileExists(atPath: url.path) {
            // Written beside it under another name first, so a download that fails or is cut short
            // never looks like an original.
            let partial = folder.appendingPathComponent(".download-" + UUID().uuidString)
            do {
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                try await source.writeOriginal(of: photo, to: partial, progress: progress)
                try manager.moveItem(at: partial, to: url)
            } catch {
                try? manager.removeItem(at: partial)
                return manager.fileExists(atPath: url.path)
            }
        }
        // The folder's date marks when the photo was last opened; the original's own stays as it
        // is, since thumbnails are cached by it.
        try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.path)
        trimOriginals(keeping: photo)
        return true
    }

    /// Removes downloaded originals, those opened longest ago first, until they add up to no more
    /// than `maxOriginalBytes`. `kept`'s is never removed. Blocks on file I/O.
    public func trimOriginals(keeping kept: LinkedPhoto? = nil) {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let folders = try? manager.contentsOfDirectory(at: originalsDirectory, includingPropertiesForKeys: keys)
        else { return }
        var entries = folders.map { folder in
            let size = ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
                .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            let date = (try? folder.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return (folder: folder, size: size, date: date)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        entries.sort { $0.date < $1.date }
        for entry in entries where total > maxOriginalBytes && entry.folder.lastPathComponent != kept?.key {
            if (try? manager.removeItem(at: entry.folder)) != nil { total -= entry.size }
        }
    }

    // MARK: Registration

    private static let registered = OSAllocatedUnfairLock(initialState: [LinkedPhotoStore]())

    /// Makes the store take part in sidecar and download handling everywhere in Proof.
    public func register() {
        Self.registered.withLock { $0.append(self) }
    }

    /// The registered store whose originals folder holds `url`.
    static func store(holding url: URL) -> LinkedPhotoStore? {
        registered.withLock { $0 }.first { $0.sidecarPhotoURL(forOriginal: url) != nil }
    }
}

/// Where a photo's sidecars are named from (decision 0062): beside the photo, except for the
/// original of a linked photo, whose sidecars are in Proof's iCloud folder.
enum SidecarLocation {
    static func photoURL(for original: URL) -> URL {
        LinkedPhotoStore.store(holding: original)?.sidecarPhotoURL(forOriginal: original) ?? original
    }
}
