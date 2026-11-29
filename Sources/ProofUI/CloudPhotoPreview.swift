import ProofKit
import SwiftUI

/// A photo in iCloud while it downloads: the system's thumbnail on the canvas, with a spinner,
/// or a bar where the download reports its progress, as a linked photo's does. Edit's canvas
/// replaces it once the photo is on the device (decisions 0050 and 0062). A linked photo that
/// isn't in this device's Photos library says so instead (#345).
public struct CloudPhotoPreview: View {
    let url: URL
    let backdrop: Color
    let label: String
    let progress: Double?
    let isMissing: Bool
    @State private var image: CGImage?

    public init(url: URL, backdrop: Color, label: String = "Downloading from iCloud…", progress: Double? = nil,
                isMissing: Bool = false) {
        self.url = url
        self.backdrop = backdrop
        self.label = label
        self.progress = progress
        self.isMissing = isMissing
    }

    /// The selected photo in `library` as it downloads.
    public init(library: Library, url: URL) {
        let download = library.selectedDownload
        self.init(url: url, backdrop: library.canvasColor.color, label: download.label, progress: download.progress,
                  isMissing: library.isSelectedPhotoMissing)
    }

    public var body: some View {
        ZStack {
            backdrop
            if isMissing {
                ContentUnavailableView("Not in Photos Library", systemImage: "photo.badge.exclamationmark",
                                       description: Text(LinkedPhotoTile.missingHelp))
            } else {
                preview
            }
        }
    }

    private var preview: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            }
            // A temporary indicator, so it may sit on the photo.
            Group {
                if let progress {
                    ProgressView(label, value: progress)
                        .frame(width: 220)
                } else {
                    ProgressView(label)
                }
            }
                .padding()
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
        }
        .task(id: url) { image = await ThumbnailCache.shared.thumbnail(for: url, edit: nil) }
    }
}

/// How a linked photo that isn't in this device's Photos library looks in the grid and filmstrip.
enum LinkedPhotoTile {
    static let missingHelp = "This photo was added on another device and isn't in the Photos library on this one."

    static func missing(size: Font) -> some View {
        Image(systemName: "photo.badge.exclamationmark")
            .font(size)
            .foregroundStyle(.secondary)
            .help(missingHelp)
            .accessibilityLabel("Not in Photos Library")
    }
}
