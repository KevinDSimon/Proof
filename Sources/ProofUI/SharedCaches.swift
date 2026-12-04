import Foundation
import ProofKit

extension LUTLibrary {
    /// The person's LUTs: in Application Support on the Mac, and on iPad and iPhone in Documents,
    /// where #457 moved them. LUTs can't be added or chosen since #467 (decision 0078), so Files no
    /// longer shows them, but the library stays where it is so edits saved with a LUT find it. The
    /// canvas, thumbnails and the Looks card share it, so a LUT is read and prepared once.
    public static let shared: LUTLibrary = {
        #if os(macOS)
        return LUTLibrary()
        #else
        let directory = URL.documentsDirectory.appendingPathComponent("LUTs")
        moveLibrary(from: .applicationSupportDirectory.appendingPathComponent("Proof/LUTs"), to: directory)
        return LUTLibrary(directory: directory)
        #endif
    }()
}

extension ThumbnailCache {
    /// Its own renderer, so making thumbnails never waits behind, or evicts, the photo in Edit.
    nonisolated private static let renderer = try? RAWRenderer()

    /// The thumbnails the grid, the filmstrip and edited photos share.
    nonisolated public static let shared = ThumbnailCache(renderEdit: { url, edit in
        let lut = await LUTLibrary.shared.lut(for: edit.look)
        return try? await renderer?.thumbnail(of: url, recipe: edit, lut: lut, maxPixelSize: ThumbnailCache.maxPixelSize)
    }, lutVersion: { LUTLibrary.shared.version(of: $0) })
}
