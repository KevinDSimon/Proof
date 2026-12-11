import CoreGraphics
import Foundation
import Observation
import ProofKit

/// Small previews of the photo in Edit on each film stock and on none, for the iPhone's Film
/// sheet (#388) and the Mac and iPad film picker (#402). Each is a render of the edit with that stock in place of its film, since the
/// film stage sits in the middle of the pipeline, before tone, and can't be added to a finished
/// preview as a look can. The file is decoded once for each Exposure among them, and those decodes are kept while the photo stays open. They're kept until the photo or the rest of its edit changes; choosing
/// another stock keeps them.
@Observable @MainActor
public final class FilmPreviews {
    /// Long edge of a preview, in pixels: sharp in a strip tile on a 3x display.
    public static let previewSize = 240

    /// The previews by stock, `nil` for None.
    public private(set) var images: [FilmStock?: CGImage] = [:]

    /// A renderer of its own, for callers that have none to share.
    @ObservationIgnored private lazy var ownRenderer = try? RAWRenderer()
    @ObservationIgnored private var previewed = FilmPreviewRecord()
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    /// The Exposure the stocks' previews were metered at, and the photo and edit it was metered for.
    @ObservationIgnored private var metered: (url: URL, input: RAWRenderer.MeteringInput, stops: Double)?

    /// The Exposure the previews metered, if it was metered on `url` as `recipe` would be with
    /// `.default`, so choosing a stock can take it instead of metering again (#553).
    public func meteredExposure(on url: URL, for recipe: EditRecipe) -> Double? {
        guard let metered, metered.url == url, metered.input == RAWRenderer.meteringInput(of: recipe) else { return nil }
        return metered.stops
    }

    public init() {}

    /// Makes the previews of `target`, unless they already show it. The previous previews stay
    /// until new ones replace them, except for another photo's. `renderer` is the canvas's, whose
    /// open photo and built GPU programs the previews share instead of decoding the file a second
    /// time, which took about 1.4 s for a 60 MP DNG and held a second decode in memory (#556).
    /// `isCurrent` says whether the photo is still the one in Edit, so the previews never open
    /// a photo stepped past on the canvas's renderer.
    public func makePreviews(of target: FilmPreviewTarget, with renderer: RAWRenderer? = nil,
                             isCurrent: @escaping @MainActor () -> Bool = { true }) {
        let photoChanged = previewed.target?.url != target.url
        guard previewed.begin(target) else { return }
        if photoChanged { images = [:] }
        previewTask?.cancel()
        let renderer = renderer ?? ownRenderer
        previewTask = Task {
            // While a slider is dragged, wait for it to rest.
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard let renderer else { return }
            guard isCurrent() else {
                previewed.failed(target)
                return
            }
            let lut: PreparedLUT? = if let look = target.look { await LUTLibrary.shared.lut(named: look.lut) } else { nil }
            let stocks = [nil] + target.stocks.map(Optional.some)
            // Opened, so the previews keep its decoder and decodes from one time to the next.
            try? await renderer.open(target.url)
            // A small render of its own, as choosing the stock would meter.
            var metered: Double?
            if target.metersStocks {
                metered = try? await renderer.meteredExposure(recipe: target.meteringRecipe, metering: .default)
                if let metered {
                    self.metered = (target.url, RAWRenderer.meteringInput(of: target.meteringRecipe), metered)
                }
            }
            // They differ only in the film and the Exposure, so the file is decoded once for each
            // exposure: None's at the photo's own, and the stocks' at the metered one.
            let images = try? await renderer.thumbnails(of: target.url, recipes: stocks.map { target.recipe(for: $0, metered: metered) },
                                                        lut: lut, maxPixelSize: Self.previewSize)
            guard !Task.isCancelled else { return }
            guard let images else {
                // Such as a photo whose download hasn't finished: try again when asked next.
                previewed.failed(target)
                return
            }
            // Merged, so a group shown before keeps its previews while another group's are made.
            self.images.merge(zip(stocks, images)) { $1 }
        }
    }
}
