import CoreGraphics
import Foundation
import QuickLookThumbnailing

/// Photos kept in iCloud that aren't on this device yet (decision 0050). Browsing shows the
/// system's thumbnail for them and never downloads them; opening one downloads that photo only.
public enum CloudDownload {
    /// Downloads the file at `url` through file coordination, as Files does when a file is
    /// opened, and returns when it is on the device. Returns false if it couldn't be downloaded.
    /// The download isn't cancelled if the caller stops waiting. Blocks a background thread.
    /// The original of a linked photo is downloaded from Photos instead, reporting `progress`
    /// (decision 0062); iCloud Drive doesn't report it here.
    public static func download(_ url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async -> Bool {
        if let store = LinkedPhotoStore.store(holding: url) {
            guard let photo = store.link(forOriginal: url) else { return false }
            return await store.download(photo, progress: progress)
        }
        return await Task.detached(priority: .userInitiated) {
            var coordinationError: NSError?
            var isReadable = false
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
                isReadable = isDownloaded(url)
            }
            return coordinationError == nil && isReadable
        }.value
    }

    /// True unless the file is in iCloud with no copy on this device, or is the original of a
    /// linked photo that hasn't been downloaded from Photos. Reads only the file's attributes.
    public static func isDownloaded(_ url: URL) -> Bool {
        if let store = LinkedPhotoStore.store(holding: url) {
            return store.link(forOriginal: url).map(store.isDownloaded) ?? false
        }
        var url = url
        url.removeAllCachedResourceValues()
        let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        return !FolderContents.isInCloud(isUbiquitous: values?.isUbiquitousItem,
                                         status: values?.ubiquitousItemDownloadingStatus)
    }

    /// The thumbnail the system keeps for `url`, which for a file in iCloud comes from iCloud
    /// without downloading the file, and for a linked photo comes from Photos. `nil` if there is none.
    public static func systemThumbnail(of url: URL, maxPixelSize: Int) async -> CGImage? {
        if let store = LinkedPhotoStore.store(holding: url) {
            return await store.thumbnail(forOriginal: url, maxPixelSize: maxPixelSize)
        }
        let side = CGFloat(maxPixelSize)
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                   scale: 1, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}
