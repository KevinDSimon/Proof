import Photos
import PhotosUI
import ProofKit
import ProofUI
import SwiftUI
import UIKit

extension LibraryPlatform {
    /// The library's system calls on iPad and iPhone, through UIKit.
    static let iOS = LibraryPlatform(
        // Touch has no modifier keys. A hardware keyboard's can follow with the iPad's selection.
        clickModifiers: { [] },
        beep: { UINotificationFeedbackGenerator().notificationOccurred(.error) },
        // Show in Finder is Mac-only; iOS has no way to select files in the Files app.
        revealFiles: { _ in },
        openFolder: { url in
            guard let filesURL = URL(string: "shareddocuments://" + url.path(percentEncoded: true)) else { return }
            UIApplication.shared.open(filesURL)
        },
        copyString: { UIPasteboard.general.string = $0 },
        // iOS has no mount notifications. Drives that come and go are found when folders are
        // read again on becoming active.
        observe: { handler in
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                   object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler(.becameActive) }
            }
            NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification,
                                                   object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler(.willTerminate) }
            }
        },
        sidewaysDrag: { view, actions in AnyView(view.gesture(SidewaysDrag(actions: actions))) },
        reducesMotion: { UIAccessibility.isReduceMotionEnabled },
        tapSelectsPhoto: { UIDevice.current.userInterfaceIdiom == .phone },
        folderName: { url in
            FolderLocation.filesName(of: url, deviceName: UIDevice.current.userInterfaceIdiom == .pad
                                     ? "On My iPad" : "On My iPhone")
        },
        photosThumbnail: photosThumbnail,
        allowMorePhotos: {
            guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive })
                    as? UIWindowScene,
                  var controller = scene.keyWindow?.rootViewController else { return }
            while let presented = controller.presentedViewController { controller = presented }
            PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
        }
    )

    /// A linked photo's thumbnail from Photos, which may come from iCloud but is never the
    /// original (decision 0062).
    @Sendable private static func photosThumbnail(localIdentifier: String, maxPixelSize: Int) async -> CGImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject
        else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        let side = CGFloat(maxPixelSize)
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFit, options: options) { image, _ in
                continuation.resume(returning: image.flatMap(upright))
            }
        }
    }

    /// The image's pixels turned the way it is shown, since a `CGImage` has no orientation.
    private static func upright(_ image: UIImage) -> CGImage? {
        guard image.imageOrientation != .up else { return image.cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }.cgImage
    }
}
