import Foundation
import Observation
import ProofKit

/// The LUTs in the person's LUT library. LUTs can't be chosen or imported since #467 (decision
/// 0078), but edits saved with one still render it, so the names are read to say when a saved
/// LUT is missing, and a change to the library makes thumbnails that show LUTs again.
@Observable @MainActor
public final class LookBrowser {
    /// Paths of the LUTs, folders first, each folder followed by its contents.
    public private(set) var names: [String] = LUTLibrary.shared.names()
    /// Counts changes to the library's LUTs, so thumbnails that show looks can be made again.
    public private(set) var generation = 0
    /// Called after the library's LUTs change.
    @ObservationIgnored public var onChange: (() -> Void)?

    /// Reads the library's folder again, which the Finder may have changed.
    public func reload() {
        let names = LUTLibrary.shared.names()
        guard names != self.names else { return }
        self.names = names
        generation += 1
        onChange?()
    }
}
