import ProofKit
import SwiftUI

/// A photo in iCloud while it downloads: the system's thumbnail on the canvas, with a spinner,
/// or a bar where the download reports its progress, as a linked photo's does. Edit's canvas
/// replaces it once the photo is on the device (decisions 0050 and 0062).
public struct CloudPhotoPreview: View {
    let url: URL
    let backdrop: Color
    let label: String
    let progress: Double?
    @State private var image: CGImage?

    public init(url: URL, backdrop: Color, label: String = "Downloading from iCloud…", progress: Double? = nil) {
        self.url = url
        self.backdrop = backdrop
        self.label = label
        self.progress = progress
    }

    /// The selected photo in `library` as it downloads.
    public init(library: Library, url: URL) {
        let download = library.selectedDownload
        self.init(url: url, backdrop: library.canvasColor.color, label: download.label, progress: download.progress)
    }

    public var body: some View {
        ZStack {
            backdrop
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
