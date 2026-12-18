import Foundation

/// A memory card: a removable drive with a `DCIM` folder, as cameras write them (#586). Proof only
/// copies from a card, never writes to it.
public struct Card: Identifiable, Equatable, Sendable {
    /// The volume's UUID, which stays the same each time the card is plugged in, or its path when
    /// the drive has none.
    public var id: String
    public var name: String
    /// The volume's top folder.
    public var url: URL

    public init(id: String, name: String, url: URL) {
        self.id = id
        self.name = name
        self.url = url
    }

    /// The card at `volume`, or `nil` when it isn't a removable drive or has no `DCIM` folder.
    /// The sandbox lets Proof see both before the person allows access, though not the photos.
    /// `isRemovable` is read from the volume when not given.
    public static func at(_ volume: URL, isRemovable: Bool? = nil) -> Card? {
        let values = try? volume.resourceValues(forKeys: [.volumeIsRemovableKey, .volumeUUIDStringKey, .volumeNameKey])
        guard isRemovable ?? values?.volumeIsRemovable ?? false else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: volume.appendingPathComponent("DCIM").path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return Card(id: values?.volumeUUIDString ?? volume.standardizedFileURL.path,
                    name: values?.volumeName ?? volume.lastPathComponent, url: volume)
    }

    /// The card `url` is on, or `nil` when it isn't on one. A folder on a card can't be the archive,
    /// since Proof never writes to a card. `volume` and `isRemovable` are read when not given.
    public static func containing(_ url: URL, volume: URL? = nil, isRemovable: Bool? = nil) -> Card? {
        guard let volume = volume ?? (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume else { return nil }
        return at(volume, isRemovable: isRemovable)
    }

    /// The photos under the card's `DCIM` folder, one item per photo, as File to Archive files them.
    /// `root` is the folder the person allowed: the card, or a folder on it.
    public static func items(in root: URL) -> [ArchiveItem] {
        let dcim = root.appendingPathComponent("DCIM")
        let top = FileManager.default.fileExists(atPath: dcim.path) ? dcim : root
        var names: [URL: [String]] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: top, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return []
        }
        for case let url as URL in enumerator where FolderContents.isPhoto(name: url.lastPathComponent) {
            names[url.deletingLastPathComponent(), default: []].append(url.lastPathComponent)
        }
        return names.keys.sorted { $0.path < $1.path }.flatMap { folder in
            ArchiveItem.items(named: names[folder]!.sorted { FolderContents.photoOrder($0, $1) }, in: folder)
        }
    }
}
