import CoreGraphics
import Photos
import ProofKit

/// Linking photos from the Photos library through PhotoKit (decision 0062).
enum PhotosLink {
    /// What became of the photos picked to link.
    struct Found: Sendable {
        var photos: [LinkedPhoto] = []
        /// Picked, but outside the photos Proof is allowed to see, or no longer in the library.
        var unavailable = 0
        /// In a format Proof doesn't list, such as PNG or a video.
        var unsupported = 0
        /// Shared from the Photos app, but not found in the library (#351).
        var unmatched = 0
    }

    /// Asks for access to the Photos library the first time; afterwards returns what was allowed.
    static func requestAccess() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Proof hasn't asked for access to the Photos library yet.
    static var isAccessUndetermined: Bool {
        PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined
    }

    /// The photos with `identifiers`, in their order, with the original each uses. Blocks while
    /// PhotoKit reads the library, so call it off the main thread.
    static func photos(for identifiers: [String]) -> Found {
        var assets: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
            assets[asset.localIdentifier] = asset
        }
        let cloud = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: Array(assets.keys))
        var found = Found()
        for identifier in identifiers {
            guard let asset = assets[identifier], case .success(let cloudIdentifier)? = cloud[identifier] else {
                found.unavailable += 1
                continue
            }
            guard let original = LinkedPhoto.original(among: resources(of: asset)) else {
                found.unsupported += 1
                continue
            }
            found.photos.append(LinkedPhoto(localIdentifier: identifier, cloudIdentifier: cloudIdentifier.archivalStringValue,
                                            originalName: original.fileName, creationDate: asset.creationDate))
        }
        return found
    }

    static func resources(of asset: PHAsset) -> [LinkedPhoto.Resource] {
        PHAssetResource.assetResources(for: asset).map { resource in
            let kind: LinkedPhoto.Resource.Kind = switch resource.type {
            case .photo: .photo
            case .alternatePhoto: .alternatePhoto
            default: .other
            }
            // PhotoKit has no documented property for the size; `fileSize` is read where it is there,
            // and Move to Folder checks a copy against it.
            let size = resource.responds(to: NSSelectorFromString("fileSize"))
                ? (resource.value(forKey: "fileSize") as? NSNumber)?.intValue : nil
            return LinkedPhoto.Resource(kind: kind, fileName: resource.filename ?? "", fileSize: size)
        }
    }

    /// The local identifiers of the photos in the library that `shared` are, for those found
    /// (`SharedPhotoMatch`), in their order. Only photos Proof may see are searched. Blocks while
    /// PhotoKit reads the library, so call it off the main thread.
    static func identifiers(matching shared: [SharedPhoto]) -> [String] {
        shared.compactMap { photo in
            guard let date = photo.captureDate else { return nil }
            let options = PHFetchOptions()
            let window = SharedPhotoMatch.window(for: photo)
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                            date.addingTimeInterval(-window) as NSDate, date.addingTimeInterval(window) as NSDate)
            var candidates: [SharedPhotoMatch.Candidate] = []
            PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
                candidates.append(SharedPhotoMatch.Candidate(
                    id: asset.localIdentifier, creationDate: asset.creationDate,
                    fileNames: PHAssetResource.assetResources(for: asset).compactMap(\.filename)))
            }
            return SharedPhotoMatch.match(photo, among: candidates)
        }
    }

    /// The photo on this device: by its local identifier, or by its cloud identifier when it was
    /// linked on another device.
    static func asset(of photo: LinkedPhoto) -> PHAsset? {
        if let asset = PHAsset.fetchAssets(withLocalIdentifiers: [photo.localIdentifier], options: nil).firstObject {
            return asset
        }
        guard let cloudIdentifier = cloudIdentifier(photo.cloudIdentifier),
              case .success(let local)? = PHPhotoLibrary.shared().localIdentifierMappings(for: [cloudIdentifier])[cloudIdentifier]
        else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [local], options: nil).firstObject
    }

    /// A saved cloud identifier as PhotoKit's. The archival form reads identifiers saved before
    /// macOS 27 and iOS 27 through the old `stringValue`, so links made then still resolve.
    static func cloudIdentifier(_ saved: String) -> PHCloudIdentifier? {
        PHCloudIdentifier(archivalStringValue: saved)
    }
}

/// PhotoKit as the source of linked photos' thumbnails and originals. Turning a thumbnail into a
/// `CGImage` needs UIKit or AppKit, so each app makes it (`LibraryPlatform.photosThumbnail`).
struct PhotosLibrarySource: PhotoLibrarySource {
    enum SourceError: Error {
        case notFound
    }

    let makeThumbnail: (@Sendable (_ localIdentifier: String, _ maxPixelSize: Int) async -> CGImage?)?

    func thumbnail(of photo: LinkedPhoto, maxPixelSize: Int) async -> CGImage? {
        guard let makeThumbnail, let asset = PhotosLink.asset(of: photo) else { return nil }
        return await makeThumbnail(asset.localIdentifier, maxPixelSize)
    }

    func writeFile(named name: String, of photo: LinkedPhoto, to url: URL,
                   progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let asset = PhotosLink.asset(of: photo),
              let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.filename == name })
        else { throw SourceError.notFound }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = { progress($0) }
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
    }

    func files(of photo: LinkedPhoto) -> [LinkedPhoto.Resource]? {
        guard let asset = PhotosLink.asset(of: photo) else { return nil }
        return LinkedPhoto.files(among: PhotosLink.resources(of: asset))
    }

    func delete(_ photos: [LinkedPhoto]) async throws {
        let assets = photos.compactMap(PhotosLink.asset(of:))
        guard !assets.isEmpty else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }

    func find(_ photos: [LinkedPhoto]) -> [String: String]? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        var found: [String: String] = [:]
        let byLocal = Dictionary(photos.filter { !$0.localIdentifier.isEmpty }.map { ($0.localIdentifier, $0.cloudIdentifier) },
                                 uniquingKeysWith: { first, _ in first })
        PHAsset.fetchAssets(withLocalIdentifiers: Array(byLocal.keys), options: nil).enumerateObjects { asset, _, _ in
            if let cloud = byLocal[asset.localIdentifier] { found[cloud] = asset.localIdentifier }
        }
        // Keyed by the saved string, not PhotoKit's, so a result always matches the link it came from.
        let unresolved = photos.filter { found[$0.cloudIdentifier] == nil }
            .compactMap { photo in PhotosLink.cloudIdentifier(photo.cloudIdentifier).map { (saved: photo.cloudIdentifier, cloud: $0) } }
        guard !unresolved.isEmpty else { return found }
        let mapped = PHPhotoLibrary.shared().localIdentifierMappings(for: unresolved.map(\.cloud))
        var byMapped: [String: String] = [:]
        for (saved, cloud) in unresolved {
            if case .success(let local)? = mapped[cloud] { byMapped[local] = saved }
        }
        // A mapping can name a photo that has since been deleted, so each is fetched.
        PHAsset.fetchAssets(withLocalIdentifiers: Array(byMapped.keys), options: nil).enumerateObjects { asset, _, _ in
            if let cloud = byMapped[asset.localIdentifier] { found[cloud] = asset.localIdentifier }
        }
        return found
    }
}
