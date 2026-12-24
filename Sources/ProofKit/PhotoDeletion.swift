import Foundation

/// Deletes photos the person confirmed, each with its `.proof` and `.xmp` sidecars (decision 0097).
/// The original goes first: when it can't be removed, its sidecars stay.
public struct PhotoDeletion: Sendable {
    /// Why a photo is still there.
    public enum Reason: Equatable, Sendable {
        /// Its folder turned out to have no Trash. Nothing is deleted permanently unless that was
        /// what the person confirmed, so they are asked again.
        case noTrash
        case failed(String)
    }

    public struct Result: Equatable, Sendable {
        /// The names of the photos deleted.
        public var deleted: [String] = []
        public var left: [Left] = []
        /// Sidecars of deleted photos that couldn't be removed.
        public var sidecarsLeft: [String] = []

        public struct Left: Equatable, Sendable {
            public var name: String
            public var reason: Reason
        }
    }

    public var trash: @Sendable (URL) throws -> Void
    public var remove: @Sendable (URL) throws -> Void

    public init(trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                remove: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        self.trash = trash
        self.remove = remove
    }

    /// Whether files in `folder` can be moved to a Trash, as far as the system says beforehand. On
    /// the Mac, a drive that has never had one gets its hidden Trash folder here, since the system
    /// otherwise says it has none. Blocks on file I/O.
    public static func hasTrash(for folder: URL) -> Bool {
        #if os(macOS)
        let create = true
        #else
        let create = false
        #endif
        return (try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: folder, create: create)) != nil
    }

    /// Deletes the photos named `names` in `folder` with their sidecars: into the Trash, or for
    /// good when `permanently`. Blocks on file I/O.
    public func delete(_ names: [String], in folder: URL, permanently: Bool) -> Result {
        var result = Result()
        let entries: [String]
        do {
            entries = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            result.left = names.map { .init(name: $0, reason: .failed(error.localizedDescription)) }
            return result
        }
        // Which photo an `.xmp` belongs to is judged by the RAW files there before any is deleted,
        // so a RAW's `IMG.xmp` isn't kept for the JPEG it leaves behind (decision 0049).
        let rawNames = entries.filter(FolderContents.isRAW(name:))
        func sidecarKeys(of name: String) -> [String] {
            PhotoMetadata.sidecarKeys(for: name, besideRAW: FolderContents.hasRAW(named: name, among: rawNames))
        }
        var uses: [String: Int] = [:]
        for name in entries where FolderContents.isPhoto(name: name) {
            for key in sidecarKeys(of: name) { uses[key, default: 0] += 1 }
        }
        let sidecars = Dictionary(grouping: entries.filter { $0.lowercased().hasSuffix(".xmp") }) { $0.lowercased() }

        for name in names {
            if let reason = delete(folder.appendingPathComponent(name), permanently: permanently) {
                result.left.append(.init(name: name, reason: reason))
                continue
            }
            result.deleted.append(name)
            var companions = entries.filter { $0 == name + ".proof" }
            for key in sidecarKeys(of: name) {
                if entries.contains(name) { uses[key, default: 1] -= 1 }
                if uses[key, default: 0] == 0 { companions += sidecars[key] ?? [] }
            }
            for companion in companions where delete(folder.appendingPathComponent(companion), permanently: permanently) != nil {
                result.sidecarsLeft.append(companion)
            }
        }
        return result
    }

    /// Deletes one file. Returns why it is still there, or `nil` once it's gone, also when something
    /// else removed it first.
    private func delete(_ url: URL, permanently: Bool) -> Reason? {
        #if os(iOS)
        // iOS moves a file to the Trash through its file provider, which coordinates the move
        // itself: inside another coordinated write the two wait for each other forever.
        if !permanently { return attempt(url, permanently: false) }
        #endif
        var coordinationError: NSError?
        var reason: Reason?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forDeleting,
                                                         error: &coordinationError) { url in
            reason = attempt(url, permanently: permanently)
        }
        return reason ?? coordinationError.map { .failed($0.localizedDescription) }
    }

    private func attempt(_ url: URL, permanently: Bool) -> Reason? {
        do {
            try permanently ? remove(url) : trash(url)
            return nil
        } catch {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            // iOS can report a missing file for one that is there, where the storage says it has a
            // Trash but can't move files to it.
            let hasNoTrash = switch (error as? CocoaError)?.code {
            case .featureUnsupported, .fileNoSuchFile: true
            default: false
            }
            return !permanently && hasNoTrash ? .noTrash : .failed(error.localizedDescription)
        }
    }
}
