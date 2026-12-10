import CoreGraphics
import CryptoKit
import Foundation
import os

/// A photo linked from the Photos library (decision 0062). Proof keeps no copy of it: its edit
/// and rating are ordinary sidecars in Proof's iCloud folder, and its original is downloaded into
/// Caches only when it is opened.
public struct LinkedPhoto: Codable, Hashable, Sendable {
    /// The photo's identifier in the Photos library on this device. Empty for a photo linked on
    /// another device until it is found in this one's library.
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
        /// The file's size in bytes, when Photos says.
        public var fileSize: Int?

        public init(kind: Kind, fileName: String, fileSize: Int? = nil) {
            self.kind = kind
            self.fileName = fileName
            self.fileSize = fileSize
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

    /// The files Move to Folder writes: the original, then for a RAW+JPEG pair its JPEG or HEIC,
    /// which form a stack in the folder (decision 0049). Empty when there is no original.
    public static func files(among resources: [Resource]) -> [Resource] {
        guard let original = original(among: resources) else { return [] }
        let pair = resources.first {
            $0 != original && ($0.kind == .photo || $0.kind == .alternatePhoto)
                && FolderContents.isPhoto(name: $0.fileName) && !FolderContents.isRAW(name: $0.fileName)
        }
        return FolderContents.isRAW(name: original.fileName) ? [original] + (pair.map { [$0] } ?? []) : [original]
    }
}

/// What Proof reads from the Photos library. PhotoKit's in the apps; a stand-in in tests.
public protocol PhotoLibrarySource: Sendable {
    /// A thumbnail of the photo, at most `maxPixelSize` on its longer side, which Photos may fetch
    /// from iCloud. Never the original.
    func thumbnail(of photo: LinkedPhoto, maxPixelSize: Int) async -> CGImage?
    /// Writes the photo's file of that name, such as its original, `photo.originalName`, to `url`,
    /// downloading it from iCloud if needed, and reports progress from 0 to 1.
    func writeFile(named name: String, of photo: LinkedPhoto, to url: URL,
                   progress: @escaping @Sendable (Double) -> Void) async throws
    /// The files of the photo that Move to Folder writes (`LinkedPhoto.files(among:)`). `nil` when
    /// the photo isn't in this device's library. Blocks while the library is read.
    func files(of photo: LinkedPhoto) -> [LinkedPhoto.Resource]?
    /// The local identifier of each of `photos` in this device's library, by cloud identifier,
    /// for those found there. `nil` while Proof isn't allowed to see the library, when no photo
    /// can be said to be missing. Blocks while the library is read.
    func find(_ photos: [LinkedPhoto]) -> [String: String]?
    /// Deletes those of `photos` found in this device's library, after the system's own alert,
    /// into Recently Deleted. Throws when the person doesn't allow it.
    func delete(_ photos: [LinkedPhoto]) async throws
}

/// What the sidecar folder keeps of a linked photo, so every device signed in to the same iCloud
/// account lists it (#345): `<key>.link`, beside its sidecars. The local identifier differs on
/// each device, so it isn't kept. A photo removed from Proof keeps its record, marked removed, so
/// other devices remove it too rather than write its record again (#347).
struct LinkRecord: Codable, Equatable {
    static let pathExtension = "link"

    var cloudIdentifier: String
    var originalName: String
    var creationDate: Date?
    var isRemoved: Bool?

    init(_ photo: LinkedPhoto, isRemoved: Bool? = nil) {
        cloudIdentifier = photo.cloudIdentifier
        originalName = photo.originalName
        creationDate = photo.creationDate
        self.isRemoved = isRemoved
    }

    private enum CodingKeys: String, CodingKey {
        case cloudIdentifier, originalName, creationDate
        case isRemoved = "removed"
    }

    var photo: LinkedPhoto {
        LinkedPhoto(localIdentifier: "", cloudIdentifier: cloudIdentifier, originalName: originalName,
                    creationDate: creationDate)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// The photos linked from the Photos library, where their sidecars are kept and the originals
/// downloaded when they were opened (decision 0062). The list of links is kept in Application
/// Support on this device, and each link also as a `LinkRecord` in the sidecar folder, which is
/// how photos linked on another device are found.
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
    private let trash: @Sendable (URL) throws -> Void
    private let state: OSAllocatedUnfairLock<State>

    private struct State {
        var links: [LinkedPhoto]
        var sidecarDirectory: URL
        /// Cloud identifiers of links not found in this device's library when last listed.
        var missing: Set<String> = []
    }

    /// Reads the links saved at `storeURL`. Sidecars go in `sidecarDirectory` until
    /// `useSidecarDirectory(_:)` says otherwise.
    /// `trash` moves a removed photo's sidecar to the Trash; tests keep theirs out of it.
    public init(storeURL: URL, originalsDirectory: URL, sidecarDirectory: URL, source: any PhotoLibrarySource,
                maxOriginalBytes: Int = LinkedPhotoStore.defaultMaxOriginalBytes,
                trash: @escaping @Sendable (URL) throws -> Void = LinkedPhotoStore.moveToTrash) {
        self.storeURL = storeURL
        self.trash = trash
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
        try save(all)
        try FileManager.default.createDirectory(at: sidecarDirectory, withIntermediateDirectories: true)
        for photo in added { try writeRecord(of: photo) }
        state.withLock { $0.missing.subtract(added.map(\.cloudIdentifier)) }
        return added
    }

    /// Whether the photo was linked on another device and isn't in this device's library, as when
    /// it was deleted from Photos there, or this device uses another library.
    public func isMissing(_ photo: LinkedPhoto) -> Bool {
        state.withLock { $0.missing.contains(photo.cloudIdentifier) }
    }

    private func save(_ links: [LinkedPhoto]) throws {
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(links).write(to: storeURL, options: .atomic)
    }

    // MARK: Removing

    /// What `remove(_:)` took away, which `restore(_:)` puts back.
    public struct Removal: Sendable {
        public let photos: [LinkedPhoto]
        /// The contents of each photo's sidecars, by file name, as they were when removed.
        let sidecars: [String: Data]
    }

    /// Unlinks `photos`, marks their records removed so other devices unlink them too, and moves
    /// their sidecars to the Trash. Nothing is changed in Photos. Blocks on file I/O.
    @discardableResult
    public func remove(_ photos: [LinkedPhoto]) throws -> Removal {
        let removed = Set(photos.map(\.cloudIdentifier))
        let remaining = state.withLock { state in
            state.links.removeAll { removed.contains($0.cloudIdentifier) }
            state.missing.subtract(removed)
            return state.links
        }
        try save(remaining)
        let manager = FileManager.default
        let entries = (try? manager.contentsOfDirectory(at: sidecarDirectory, includingPropertiesForKeys: nil)) ?? []
        var sidecars: [String: Data] = [:]
        for photo in photos {
            try writeRecord(of: photo, isRemoved: true)
            let names = Set(Self.sidecarNames(of: photo))
            for entry in entries where names.contains(entry.lastPathComponent.lowercased()) {
                if let data = Self.read(entry) { sidecars[entry.lastPathComponent] = data }
                try trash(entry)
            }
            try? manager.removeItem(at: originalURL(of: photo).deletingLastPathComponent())
        }
        return Removal(photos: photos, sidecars: sidecars)
    }

    /// Deletes `photos` from Photos after the system's own alert, then removes them from Proof as
    /// `remove(_:)` does. When the person doesn't allow it, throws and changes nothing. Photos
    /// already missing from this device's library are only removed from Proof.
    public func deleteFromLibrary(_ photos: [LinkedPhoto]) async throws {
        let present = photos.filter { !isMissing($0) }
        if !present.isEmpty { try await source.delete(present) }
        try remove(photos)
    }

    /// Undo for `remove(_:)`: links the photos again and writes back their records and sidecars,
    /// never over a sidecar written since. Blocks on file I/O.
    public func restore(_ removal: Removal) throws {
        let all = state.withLock { state in
            let known = Set(state.links.map(\.cloudIdentifier))
            state.links = Self.ordered(state.links + removal.photos.filter { !known.contains($0.cloudIdentifier) })
            return state.links
        }
        try save(all)
        let manager = FileManager.default
        try manager.createDirectory(at: sidecarDirectory, withIntermediateDirectories: true)
        for photo in removal.photos { try writeRecord(of: photo) }
        for (name, data) in removal.sidecars {
            let url = sidecarDirectory.appendingPathComponent(name)
            guard !manager.fileExists(atPath: url.path) else { continue }
            try Self.write(data, to: url)
        }
    }

    /// The names of the photo's `.proof` and `.xmp` sidecars, lowercased.
    private static func sidecarNames(of photo: LinkedPhoto) -> [String] {
        [(photo.name + ".proof").lowercased()] + PhotoMetadata.sidecarKeys(for: photo.name, besideRAW: false)
    }

    /// Moves the file to the Trash with `NSFileCoordinator`, or deletes it where there is no
    /// Trash to move it to.
    @Sendable public static func moveToTrash(_ url: URL) throws {
        var coordinationError: NSError?
        var trashError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting,
                                                         error: &coordinationError) { url in
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch CocoaError.fileNoSuchFile {
            } catch {
                do { try FileManager.default.removeItem(at: url) } catch { trashError = error }
            }
        }
        if let error = coordinationError ?? trashError { throw error }
    }

    // MARK: Moving

    /// What `move(_:to:progress:)` did with each photo.
    public struct Move: Sendable {
        /// Written to the folder with their edits and ratings, and unlinked.
        public var moved: [LinkedPhoto] = []
        /// Left linked because a file of a name the move needs is in the folder already.
        public var skipped: [LinkedPhoto] = []
        /// Left linked because a file couldn't be fetched, written or checked.
        public var failed: [LinkedPhoto] = []
    }

    /// Move to Folder (Mac): writes each photo's original, and the JPEG or HEIC of a RAW+JPEG pair,
    /// to `folder` under their own names, with the `.proof` and `.xmp` sidecars renamed to match
    /// (decision 0049). A file already in the folder is never overwritten: a photo that would
    /// need one of its names is skipped. Each file is checked against the size Photos gives
    /// before the photo is unlinked as `remove(_:)` does; a photo that fails leaves nothing in
    /// the folder and stays linked. Photos is unchanged. Throws only when unlinking fails.
    public func move(_ photos: [LinkedPhoto], to folder: URL,
                     progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Move {
        let manager = FileManager.default
        var result = Move()
        // Lowercased, as the folder's disk may ignore case.
        var taken = Set(((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
        let sidecars = (try? manager.contentsOfDirectory(at: sidecarDirectory, includingPropertiesForKeys: nil)) ?? []
        for (index, photo) in photos.enumerated() {
            let done = Double(index) / Double(photos.count)
            guard let files = source.files(of: photo), let original = files.first else {
                result.failed.append(photo)
                continue
            }
            let names = Self.namesTaken(byMoving: files.map(\.fileName))
            guard taken.isDisjoint(with: names) else {
                result.skipped.append(photo)
                continue
            }
            let written = await write(files, of: photo, to: folder) { fraction in
                progress(done + fraction / Double(photos.count))
            }
            guard written != nil,
                  copySidecars(of: photo, among: sidecars, to: folder.appendingPathComponent(original.fileName))
            else {
                for url in written ?? [] { try? manager.removeItem(at: url) }
                result.failed.append(photo)
                continue
            }
            taken.formUnion(names)
            result.moved.append(photo)
        }
        progress(1)
        if !result.moved.isEmpty { try remove(result.moved) }
        return result
    }

    /// Deletes photos already moved to a folder from Photos, after the system's own alert, into
    /// Recently Deleted. Throws when the person doesn't allow it.
    public func deleteMovedFromLibrary(_ photos: [LinkedPhoto]) async throws {
        try await source.delete(photos)
    }

    /// Every name in a folder, lowercased, that moving files of these names would write or that
    /// another app's sidecar for them would have, so no existing file is overwritten or taken up.
    static func namesTaken(byMoving fileNames: [String]) -> Set<String> {
        Set(fileNames.flatMap { name in
            [name.lowercased(), (name + ".proof").lowercased()] + PhotoMetadata.sidecarKeys(for: name, besideRAW: false)
        })
    }

    /// Writes each file beside its final name first, so a copy cut short never looks like a photo,
    /// checks its size, then gives every file its name. Returns the files written, or `nil` with
    /// nothing left in the folder when one fails.
    private func write(_ files: [LinkedPhoto.Resource], of photo: LinkedPhoto, to folder: URL,
                       progress: @escaping @Sendable (Double) -> Void) async -> [URL]? {
        let manager = FileManager.default
        var partials: [(partial: URL, final: URL)] = []
        func discard() { for file in partials { try? manager.removeItem(at: file.partial) } }
        for (index, file) in files.enumerated() {
            let partial = folder.appendingPathComponent(".proof-move-" + UUID().uuidString)
            partials.append((partial, folder.appendingPathComponent(file.fileName)))
            do {
                try await source.writeFile(named: file.fileName, of: photo, to: partial) { fraction in
                    progress((Double(index) + fraction) / Double(files.count))
                }
            } catch {
                discard()
                return nil
            }
            let size = (try? partial.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size > 0, file.fileSize.map({ $0 == size }) ?? true else {
                discard()
                return nil
            }
        }
        var named: [URL] = []
        for file in partials {
            // Moving never replaces a file, so one that appeared since the folder was listed stays.
            guard (try? manager.moveItem(at: file.partial, to: file.final)) != nil else {
                discard()
                for url in named { try? manager.removeItem(at: url) }
                return nil
            }
            named.append(file.final)
        }
        return named
    }

    /// Copies the photo's `.proof` and newest `.xmp` sidecar beside `original` in its folder, named
    /// for it, with `NSFileCoordinator`. Returns whether every sidecar it has was copied.
    private func copySidecars(of photo: LinkedPhoto, among entries: [URL], to original: URL) -> Bool {
        let proof = entries.first { $0.lastPathComponent.lowercased() == (photo.name + ".proof").lowercased() }
        let xmpNames = Set(PhotoMetadata.sidecarKeys(for: photo.name, besideRAW: false))
        let xmp = FolderContents.newestSidecar(of: entries.filter { xmpNames.contains($0.lastPathComponent.lowercased()) })
        let copies = [(proof, original.deletingLastPathComponent().appendingPathComponent(original.lastPathComponent + ".proof")),
                      (xmp, XMPSidecar.newURL(for: original))]
        var written: [URL] = []
        for case let (sidecar?, destination) in copies {
            guard let data = Self.read(sidecar), (try? Self.write(data, to: destination)) != nil else {
                for url in written { try? FileManager.default.removeItem(at: url) }
                return false
            }
            written.append(destination)
        }
        return true
    }

    // MARK: Records

    private func recordURL(of photo: LinkedPhoto, in directory: URL) -> URL {
        directory.appendingPathComponent(photo.key + "." + LinkRecord.pathExtension)
    }

    /// Writes the photo's `LinkRecord`.
    private func writeRecord(of photo: LinkedPhoto, isRemoved: Bool? = nil) throws {
        try Self.write(LinkRecord.encoder.encode(LinkRecord(photo, isRemoved: isRemoved)),
                       to: recordURL(of: photo, in: sidecarDirectory))
    }

    private static func readRecord(at url: URL) -> LinkRecord? {
        read(url).flatMap { try? LinkRecord.decoder.decode(LinkRecord.self, from: $0) }
    }

    /// Writes a file in the sidecar folder with `NSFileCoordinator`, as a sidecar is written.
    private static func write(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing,
                                                         error: &coordinationError) { url in
            do { try data.write(to: url, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    private static func read(_ url: URL) -> Data? {
        var data: Data?
        var error: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &error) { url in
            data = try? Data(contentsOf: url)
        }
        return data
    }

    /// Adds the photos whose records another device wrote to the sidecar folder, unlinks those
    /// another device removed, and writes the records of links made here that have none, such as
    /// those linked before records were kept.
    /// A file iCloud hasn't brought to this device yet is asked for, and read on a later listing.
    /// Blocks on file I/O.
    private func readRecords(in entries: [URL], directory: URL) {
        let manager = FileManager.default
        var records: [String: LinkRecord] = [:]
        for entry in entries {
            let name = entry.lastPathComponent
            // iOS shows a file in iCloud that isn't on the device as `.<name>.icloud`. Every file in
            // the folder is small, so all of them are fetched, sidecars too.
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                let fetched = directory.appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                try? manager.startDownloadingUbiquitousItem(at: fetched)
                continue
            }
            guard entry.pathExtension == LinkRecord.pathExtension, let record = Self.readRecord(at: entry) else { continue }
            records[entry.deletingPathExtension().lastPathComponent] = record
        }
        let found = records
        let (unrecorded, removed, all) = state.withLock { state in
            let removed = state.links.filter { found[$0.key]?.isRemoved == true }
            state.links.removeAll { found[$0.key]?.isRemoved == true }
            let known = Set(state.links.map(\.cloudIdentifier))
            let added = found.values.filter { $0.isRemoved != true && !known.contains($0.cloudIdentifier) }.map(\.photo)
            if !added.isEmpty { state.links = Self.ordered(state.links + added) }
            return (state.links.filter { found[$0.key] == nil }, removed, state.links)
        }
        for photo in unrecorded { try? writeRecord(of: photo) }
        if !removed.isEmpty {
            try? save(all)
            for photo in removed { try? manager.removeItem(at: originalURL(of: photo).deletingLastPathComponent()) }
        }
    }

    /// Asks Photos which links are in this device's library, keeps the local identifier of those
    /// linked on another device, and notes the rest as missing.
    private func findInLibrary() {
        let links = links
        guard !links.isEmpty, let found = source.find(links) else { return }
        state.withLock { state in
            state.missing = Set(links.map(\.cloudIdentifier).filter { found[$0] == nil })
            for index in state.links.indices {
                if let local = found[state.links[index].cloudIdentifier] { state.links[index].localIdentifier = local }
            }
        }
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
    /// rating from its XMP sidecar, whether its original still has to be downloaded, and whether
    /// it is missing from this device's library. Photos linked on another device are added from
    /// their records. Asks Photos only which photos it has, never for an original. Blocks on file
    /// I/O and on Photos.
    public func contents() -> FolderContents {
        let directory = sidecarDirectory
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        readRecords(in: entries, directory: directory)
        findInLibrary()
        let missing = state.withLock(\.missing)
        var byName: [String: [URL]] = [:]
        for entry in entries { byName[entry.lastPathComponent.lowercased(), default: []].append(entry) }
        let photos = links.map { link in
            let name = link.name
            let xmp = PhotoMetadata.sidecarKeys(for: name, besideRAW: false).flatMap { byName[$0] ?? [] }
            let sidecar = byName[(name + ".proof").lowercased()]?.first
            return FolderContents.Photo(name: name, isEdited: sidecar != nil,
                                        metadata: FolderContents.newestSidecar(of: xmp).flatMap(FolderContents.readSidecar),
                                        isInCloud: !isDownloaded(link), isMissing: missing.contains(link.cloudIdentifier),
                                        copies: sidecar.map { FolderContents.copies(of: $0.deletingPathExtension()) } ?? [])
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
                try await source.writeFile(named: photo.originalName, of: photo, to: partial, progress: progress)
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
