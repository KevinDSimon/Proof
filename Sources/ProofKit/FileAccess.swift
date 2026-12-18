import Foundation

/// A folder or file the person granted access to, remembered across launches.
/// The identifier never changes, including when the location is relinked, so anything
/// that refers to a location by `id` stays attached to it.
public struct SavedLocation: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var bookmark: Data
    /// Where the location was the last time it resolved. Shown while it is missing.
    public var lastKnownURL: URL
    /// The volume it lives on. `nil` or `/` means the startup disk.
    public var volumeURL: URL?
    /// Whether the grant lets Proof write sidecars here. Locations saved before Proof wrote
    /// anything have read-only grants and need to be granted once more (decision 0007).
    public var canWrite: Bool

    public init(id: UUID, name: String, bookmark: Data, lastKnownURL: URL, volumeURL: URL?, canWrite: Bool) {
        self.id = id
        self.name = name
        self.bookmark = bookmark
        self.lastKnownURL = lastKnownURL
        self.volumeURL = volumeURL
        self.canWrite = canWrite
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        bookmark = try c.decode(Data.self, forKey: .bookmark)
        lastKnownURL = try c.decode(URL.self, forKey: .lastKnownURL)
        volumeURL = try c.decodeIfPresent(URL.self, forKey: .volumeURL)
        canWrite = try c.decodeIfPresent(Bool.self, forKey: .canWrite) ?? false
    }
}

public enum FileAccessError: Error, LocalizedError, Equatable {
    /// A write grant was offered for a different folder than the saved location.
    case notTheSavedLocation(name: String)

    public var errorDescription: String? {
        switch self {
        case .notTheSavedLocation(let name): "Choose the folder “\(name)” to let Proof save in it."
        }
    }
}

/// Whether a saved location can be read right now.
public enum LocationStatus: Equatable, Sendable {
    case available(URL)
    /// Its volume, such as a NAS share, isn't mounted. Nothing is wrong with the grant.
    case offline
    /// The grant no longer leads anywhere. The location is kept so it can be relinked.
    case missing
}

/// A file inside a saved location, stored as the location's identifier and a relative path,
/// so it keeps working after the location is moved, renamed or relinked.
public struct FileReference: Codable, Hashable, Sendable {
    public var locationID: UUID
    /// Path components below the location; empty when the location is the file itself.
    public var relativePath: [String]

    public init(locationID: UUID, relativePath: [String]) {
        self.locationID = locationID
        self.relativePath = relativePath
    }

    /// Whether `other` is this file or folder, or inside it.
    /// The subfolder of this folder named `name`.
    public func subfolder(_ name: String) -> FileReference {
        FileReference(locationID: locationID, relativePath: relativePath + [name])
    }

    public func contains(_ other: FileReference) -> Bool {
        other.locationID == locationID && other.relativePath.starts(with: relativePath)
    }
}

/// How grants are turned into bookmarks and back. The Mac uses security-scoped bookmarks;
/// the iOS app can supply one for folders picked in the Files app.
public protocol BookmarkSystem {
    func bookmarkData(for url: URL) throws -> Data
    func resolve(_ data: Data) throws -> (url: URL, isStale: Bool)
    func startAccessing(_ url: URL) -> Bool
    func stopAccessing(_ url: URL)
    func volumeURL(of url: URL) -> URL?
    func exists(_ url: URL) -> Bool
}

/// Bookmarks from Foundation. Security-scoped on the Mac, where the sandbox requires it.
public struct SystemBookmarks: BookmarkSystem {
    let securityScoped: Bool

    public init(securityScoped: Bool = true) {
        self.securityScoped = securityScoped
    }

    public func bookmarkData(for url: URL) throws -> Data {
        // A URL from an Open dialog only grants access while it is held.
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        return try url.bookmarkData(options: creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    public func resolve(_ data: Data) throws -> (url: URL, isStale: Bool) {
        var isStale = false
        // Without mounting, an unmounted NAS fails fast instead of stalling the launch.
        let url = try URL(resolvingBookmarkData: data, options: resolutionOptions,
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        return (url, isStale)
    }

    public func startAccessing(_ url: URL) -> Bool {
        securityScoped ? url.startAccessingSecurityScopedResource() : true
    }

    public func stopAccessing(_ url: URL) {
        if securityScoped { url.stopAccessingSecurityScopedResource() }
    }

    public func volumeURL(of url: URL) -> URL? {
        try? url.resourceValues(forKeys: [.volumeURLKey]).volume
    }

    public func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private var creationOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        securityScoped ? [.withSecurityScope] : []
        #else
        []
        #endif
    }

    private var resolutionOptions: URL.BookmarkResolutionOptions {
        #if os(macOS)
        securityScoped ? [.withSecurityScope, .withoutUI, .withoutMounting] : [.withoutUI, .withoutMounting]
        #else
        [.withoutUI, .withoutMounting]
        #endif
    }
}

/// The one place that grants, stores and resolves access to folders and files.
/// Nothing else creates or resolves bookmarks. Removing a location only forgets the grant;
/// it never touches photos, sidecars or edits on disk.
@MainActor
public final class FileAccess {
    public private(set) var locations: [SavedLocation]

    private let storeURL: URL
    private let system: any BookmarkSystem
    /// Resolved locations whose access is held, so their files stay readable.
    private var accessed: [UUID: URL] = [:]

    /// Loads the saved locations from `storeURL`, a JSON file that is created on first save.
    public init(storeURL: URL, system: any BookmarkSystem = SystemBookmarks()) throws {
        self.storeURL = storeURL
        self.system = system
        if FileManager.default.fileExists(atPath: storeURL.path) {
            locations = try JSONDecoder().decode([SavedLocation].self, from: Data(contentsOf: storeURL))
        } else {
            locations = []
        }
    }

    /// Saves a grant for `url`. If a saved location already is or contains `url`,
    /// that location is returned and no second grant is made.
    @discardableResult
    public func add(_ url: URL) throws -> SavedLocation {
        if let existing = location(containing: url) { return existing }
        let location = SavedLocation(
            id: UUID(),
            name: url.lastPathComponent,
            bookmark: try system.bookmarkData(for: url),
            lastKnownURL: url,
            volumeURL: system.volumeURL(of: url),
            canWrite: true
        )
        locations.append(location)
        try save()
        return location
    }

    /// Saves grants for several folders chosen together, as the Files picker on iPad and iPhone
    /// allows. Outer folders are saved first, so a chosen folder inside another one makes no
    /// second grant. Returns the location for each URL, in the order given.
    @discardableResult
    public func add(_ urls: [URL]) throws -> [SavedLocation] {
        for url in urls.sorted(by: { Self.components(of: $0).count < Self.components(of: $1).count }) {
            try add(url)
        }
        return try urls.map { try add($0) }
    }

    /// Forgets a location's grant. Files on disk are left as they are.
    public func remove(_ id: UUID) throws {
        endAccess(id)
        locations.removeAll { $0.id == id }
        try save()
    }

    /// Points a missing location at a new folder or file, keeping its identifier.
    public func relink(_ id: UUID, to url: URL) throws {
        guard let index = locations.firstIndex(where: { $0.id == id }) else { return }
        endAccess(id)
        locations[index].bookmark = try system.bookmarkData(for: url)
        locations[index].lastKnownURL = url
        locations[index].name = url.lastPathComponent
        locations[index].volumeURL = system.volumeURL(of: url)
        locations[index].canWrite = true
        try save()
    }

    /// Replaces a read-only grant with a read-write one. `url` must be the location itself, as
    /// chosen again by the person; any other folder is refused and nothing changes. A location
    /// that is a single photo is granted through the folder it sits in, and becomes that folder,
    /// so its sidecars can be written (decision 0008). References to the photo stay valid.
    public func grantWriteAccess(_ id: UUID, with url: URL) throws {
        guard let index = locations.firstIndex(where: { $0.id == id }) else { return }
        let target = Self.writeGrantFolder(for: accessed[id] ?? locations[index].lastKnownURL)
        guard Self.components(of: url) == Self.components(of: target) else {
            throw FileAccessError.notTheSavedLocation(name: target.lastPathComponent)
        }
        endAccess(id)
        locations[index].bookmark = try system.bookmarkData(for: url)
        locations[index].lastKnownURL = url
        locations[index].name = url.lastPathComponent
        locations[index].canWrite = true
        try save()
    }

    /// The folder the person grants to make `location` writable: the location itself, or for a
    /// single photo, its folder.
    public static func writeGrantFolder(for location: URL) -> URL {
        let isDirectory = (try? location.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory
        return isDirectory == false ? location.deletingLastPathComponent() : location
    }

    /// Whether Proof may write next to `url`, such as a sidecar beside a photo. Never for a
    /// location that is a single photo: the sandbox allows writing beside it only through its folder.
    public func canWrite(to url: URL) -> Bool {
        guard let location = location(containing: url), location.canWrite else { return false }
        return Self.writeGrantFolder(for: location.lastKnownURL) == location.lastKnownURL
    }

    /// Resolves a location and holds access to it. A location that moved or was renamed
    /// is followed and its bookmark refreshed.
    public func resolve(_ id: UUID) -> LocationStatus {
        if let url = accessed[id] { return .available(url) }
        guard let index = locations.firstIndex(where: { $0.id == id }) else { return .missing }
        let location = locations[index]

        guard let (url, isStale) = try? system.resolve(location.bookmark), system.exists(url) else {
            return isOffline(location) ? .offline : .missing
        }
        guard system.startAccessing(url) else { return .missing }
        accessed[id] = url

        if isStale || url.standardizedFileURL != location.lastKnownURL.standardizedFileURL {
            if isStale, let fresh = try? system.bookmarkData(for: url) {
                locations[index].bookmark = fresh
            }
            locations[index].lastKnownURL = url
            locations[index].name = url.lastPathComponent
            try? save()
        }
        return .available(url)
    }

    /// Resolves a location again after a drive or network share connects or disconnects. Access
    /// held to a location that is no longer there is released first, so it can become `offline`.
    public func recheck(_ id: UUID) -> LocationStatus {
        if let url = accessed[id], !system.exists(url) { endAccess(id) }
        return resolve(id)
    }

    /// The saved location that is or contains `url`. When saved locations are nested,
    /// the innermost one wins.
    public func location(containing url: URL) -> SavedLocation? {
        let target = Self.components(of: url)
        return locations
            .filter { target.starts(with: Self.components(of: $0.lastKnownURL)) }
            .max { Self.components(of: $0.lastKnownURL).count < Self.components(of: $1.lastKnownURL).count }
    }

    /// A reference to `url` that survives the location moving. `nil` if no saved location contains it.
    public func reference(for url: URL) -> FileReference? {
        guard let location = location(containing: url) else { return nil }
        let relative = Self.components(of: url).dropFirst(Self.components(of: location.lastKnownURL).count)
        return FileReference(locationID: location.id, relativePath: Array(relative))
    }

    /// The current URL for a reference, resolving its location. `nil` if the location
    /// isn't available or the file is no longer inside it.
    public func url(for reference: FileReference) -> URL? {
        guard case .available(let root) = resolve(reference.locationID) else { return nil }
        let url = reference.relativePath.reduce(root) { $0.appendingPathComponent($1) }
        return system.exists(url) ? url : nil
    }

    /// A grant for a folder Proof writes to but doesn't show in the sidebar, such as an export
    /// destination (decision 0032). The caller stores it; it isn't a saved location.
    public func folderBookmark(for url: URL) throws -> Data {
        try system.bookmarkData(for: url)
    }

    /// Resolves a grant from `folderBookmark(for:)`, without holding access to it. `fresh` is a
    /// new bookmark to store when the old one is stale. `nil` when the folder isn't there.
    public func resolveFolderBookmark(_ data: Data) -> (url: URL, fresh: Data?)? {
        guard let (url, isStale) = try? system.resolve(data), system.exists(url) else { return nil }
        return (url, isStale ? try? system.bookmarkData(for: url) : nil)
    }

    private func endAccess(_ id: UUID) {
        if let url = accessed.removeValue(forKey: id) { system.stopAccessing(url) }
    }

    /// A location on another volume whose volume isn't mounted is offline rather than missing.
    private func isOffline(_ location: SavedLocation) -> Bool {
        guard let volume = location.volumeURL, volume.path != "/" else { return false }
        return !system.exists(volume)
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(locations).write(to: storeURL, options: .atomic)
    }

    /// Path components with symlinks resolved, so `/var` and `/private/var` compare equal.
    private static func components(of url: URL) -> [String] {
        url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
    }
}

/// The memory cards the person let Proof read (#586), by card. Kept apart from the saved locations:
/// a card isn't a folder in the sidebar, and its grant is used only while the card is plugged in.
public struct CardGrants {
    let system: any BookmarkSystem
    let defaults: UserDefaults
    static let key = "cardBookmarks"

    public init(system: any BookmarkSystem = SystemBookmarks(), defaults: UserDefaults = .standard) {
        self.system = system
        self.defaults = defaults
    }

    /// The folder granted on the card, with its access started, or `nil` when none was granted.
    /// A grant for another card that took the same name doesn't resolve onto this one.
    public func open(_ card: Card) -> URL? {
        guard let data = stored[card.id], let url = try? system.resolve(data).url,
              isOn(card, url), system.startAccessing(url) else { return nil }
        return url
    }

    /// Keeps the grant for `url`, chosen in the folder picker, and starts its access. `nil` when
    /// `url` isn't on the card.
    public func grant(_ card: Card, url: URL) throws -> URL? {
        guard isOn(card, url) else { return nil }
        var grants = stored
        grants[card.id] = try system.bookmarkData(for: url)
        defaults.set(grants, forKey: Self.key)
        return system.startAccessing(url) ? url : nil
    }

    public func close(_ url: URL) {
        system.stopAccessing(url)
    }

    private var stored: [String: Data] {
        defaults.dictionary(forKey: Self.key) as? [String: Data] ?? [:]
    }

    private func isOn(_ card: Card, _ url: URL) -> Bool {
        system.volumeURL(of: url)?.standardizedFileURL == card.url.standardizedFileURL
    }
}
