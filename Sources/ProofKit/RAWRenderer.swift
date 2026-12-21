import CoreImage
import ImageIO
import Metal

public enum RAWRendererError: Error, Equatable {
    case noMetalDevice
    case unsupportedFile(URL)
    case noPhotoOpen
    case renderFailed
}

/// A photo, or the part of it zoom shows, rendered at screen size. The texture is written once by
/// `RAWRenderer` and only read afterwards, which is what makes passing it between threads safe.
public struct RenderedPhoto: @unchecked Sendable {
    public let texture: MTLTexture
    /// The part of the photo the texture holds, from 0 to 1 on each axis from the top left.
    public var region = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// The whole cropped photo's size at full resolution, in pixels.
    public var photoSize: CGSize = .zero
    /// The whole photo before the black-and-white mix, while it is on, so the hue graph keeps
    /// showing the colors Selective Color adjusts. Rendered only when the histogram is measured.
    var colors: CIImage?
}

/// Decodes one RAW file with `CIRAWFilter` and renders it into Metal textures sized for the screen.
/// It is an actor so that decoding and GPU work never run on the main thread.
public actor RAWRenderer {
    public nonisolated let device: MTLDevice
    private let context: CIContext
    private let commandQueue: MTLCommandQueue
    /// The diffusion filter's spread for the canvas's whole-photo renders (#423).
    private let diffusionCache: DiffusionCache
    /// The whole-photo maps of the last zoomed region's edit, for the next region (#282).
    private let regionMaps = BakedMaps()
    private var filter: CIRAWFilter?
    private var openURL: URL?
    /// The open photo's decodes that `thumbnails(of:)` made, newest last, a few hundred pixels each.
    private var thumbnailDecodes: [(key: ThumbnailDecode, image: ThumbnailDecode.Image)] = []
    /// Enough for the previews' two decodes, None's and the stocks', across a few edits.
    static let keptThumbnailDecodes = 6
    /// The open photo's profiles, with what the decoder gives under each, read before any render
    /// changes the filter.
    private var profiles: CameraProfiles?
    /// The decoder version Core Image chose for the open photo, which Apple's profile uses.
    private var defaultDecoder: CIRAWDecoderVersion?
    /// The sensor's size under the profile last rendered, read before any render. The `.dng`
    /// decoders report `nativeSize` already scaled by the last `scaleFactor`, so it isn't read again.
    private var nativeSize = CGSize.zero
    /// The camera white balance under the profile last rendered, read before any render changes the filter's.
    private var asShot = WhiteBalance(temperature: 6500, tint: 0)
    /// The open photo's default sharpening and noise reduction, read before any render changes the filter's.
    private var cameraDetail = CameraDetail(sharpness: 0, luminanceNoiseReduction: 0, detail: 0, colorNoiseReduction: 0)
    /// The open photo's lens profile and its default, read before any render changes the filter's.
    private var cameraLens = CameraLens()
    /// Separate from `context` and without cached intermediates, so thumbnails of many photos
    /// don't fill GPU memory or evict the open photo's decode.
    private lazy var thumbnailContext = CIContext(mtlCommandQueue: commandQueue, options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAh,
        .cacheIntermediates: false,
    ])

    /// For `export` only, with a command queue of its own at low GPU priority, so the canvas's
    /// renders go first while a full-resolution export runs and the interface doesn't stall. It
    /// caches intermediates: without them, the whole-photo maps that clarity, dehaze and highlights
    /// and shadows build were made again for each part of a full-size render, and an M11 photo
    /// with those edits took 7 minutes instead of 20 seconds (#196).
    ///
    /// It may also hold up to `exportMemoryTarget` of intermediates for one render. With Core
    /// Image's default of 256 MB, a full-size render of a 60 MP photo with several tone
    /// adjustments was split into about 128 parts, each building Dehaze's whole-photo maps again,
    /// and the export took 80–130 s instead of 5 (#392, decision 0069).
    private lazy var exportContext = CIContext(mtlDevice: device, options: Self.exportContextOptions(
        memoryTarget: exportMemoryTarget))
    /// `exportContext` with Core Image's default limit, which splits a render into parts when it
    /// needs more. With a memory target Core Image doesn't split a render that needs more than the
    /// target; it fails it (`isMemoryRefusal`), and the export renders again with this context,
    /// made the first time it's needed.
    private var tilingExportContext: CIContext?
    /// The diffusion filter's input and spread for `export`, at any size. Without them Core Image
    /// worked the RAW decode out again for each region of each of the spread's copies, about 40
    /// times over for a 60 MP photo: the export took 34 s instead of 8, and on iPhone failed with
    /// "CIContextRenderDestination error 5" (#413). It renders on a command queue of its own.
    private lazy var exportDiffusionCache = DiffusionCache(context: exportContext,
                                                           commandQueue: device.makeCommandQueue() ?? commandQueue,
                                                           limit: .infinity, exact: true)
    /// The megabytes of intermediates `exportContext` may hold for one render, `nil` for Core
    /// Image's default. Tests set it to compare the two.
    let exportMemoryTarget: Int?

    /// `exportMemoryTarget` unless a test sets another. The edit in #392 needs about 1.5 GB at
    /// full size. A Mac allows a quarter of its memory, up to 4 GB; iPad and iPhone keep Core
    /// Image's default, since an app there has far less memory before the system ends it.
    static var defaultExportMemoryTarget: Int? {
        #if os(macOS)
        min(4096, Int(ProcessInfo.processInfo.physicalMemory / 4 / 1_048_576))
        #else
        nil
        #endif
    }

    private static func exportContextOptions(memoryTarget: Int?) -> [CIContextOption: Any] {
        var options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: true,
            .priorityRequestLow: true,
        ]
        if let memoryTarget { options[.memoryTarget] = memoryTarget }
        return options
    }

    /// For the histogram only. Float, so sparse bins keep their precision; nonisolated, so
    /// measuring never queues behind the next render on the actor. `CIContext` is thread-safe.
    /// Auto and the other measurements of the open photo render through `context` instead: a
    /// context builds its own GPU programs the first time it renders a stage, which took about
    /// 0.9 s on the first Auto of each launch, and its cache keeps each repeat at a few ms (#554).
    private nonisolated let histogramContext: CIContext
    /// Draws the canvas and makes placeholders, on a command queue of its own, so a new photo's
    /// preview or blank frame never waits behind the decode of the photo before it.
    private nonisolated let drawContext: CIContext

    public init(device: MTLDevice? = MTLCreateSystemDefaultDevice()) throws {
        try self.init(device: device, exportMemoryTarget: Self.defaultExportMemoryTarget)
    }

    init(device: MTLDevice?, exportMemoryTarget: Int?) throws {
        guard let device, let commandQueue = device.makeCommandQueue(), let drawQueue = device.makeCommandQueue() else {
            throw RAWRendererError.noMetalDevice
        }
        self.device = device
        self.commandQueue = commandQueue
        self.exportMemoryTarget = exportMemoryTarget
        // Intermediates stay in linear extended sRGB so later tone and color stages don't clip.
        // They are cached so that a slider change reuses the RAW decode instead of repeating it:
        // about 150 ms at scaleFactor 0.25 without the cache. `open` clears the cache.
        context = CIContext(mtlCommandQueue: commandQueue, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: true,
        ])
        diffusionCache = DiffusionCache(context: context, commandQueue: commandQueue)
        histogramContext = CIContext(mtlCommandQueue: commandQueue, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAf,
            .cacheIntermediates: false,
        ])
        drawContext = CIContext(mtlCommandQueue: drawQueue, options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false,
        ])
    }

    /// Opens the file once; later renders reuse the decoder so a resize doesn't re-read the file
    /// from a slow network volume.
    public func open(_ url: URL) throws {
        guard url != openURL else { return }
        // CIRAWFilter(imageURL:) succeeds for any file; an unreadable one shows up as no size.
        guard let filter = CIRAWFilter(imageURL: url), filter.nativeSize != .zero, filter.outputImage != nil else {
            throw RAWRendererError.unsupportedFile(url)
        }
        // Only one photo's decode stays in GPU memory.
        context.clearCaches()
        diffusionCache.clear()
        regionMaps.clear()
        thumbnailDecodes = []
        self.filter = filter
        defaultDecoder = filter.decoderVersion
        profiles = CameraProfiles(of: filter)
        nativeSize = filter.nativeSize
        asShot = WhiteBalance(temperature: Double(filter.neutralTemperature), tint: Double(filter.neutralTint))
        cameraDetail = CameraDetail(of: filter)
        cameraLens = CameraLens(of: filter)
        openURL = url
    }

    /// Frees the open photo's cached decode and intermediates, keeping the photo open. The next
    /// render decodes it again. iPad and iPhone call it when the system warns that memory is low
    /// and when the app goes to the background (#236).
    public func clearCaches() {
        context.clearCaches()
        diffusionCache.clear()
        regionMaps.clear()
        thumbnailDecodes = []
    }

    /// The open photo's filter, set to decode with the profile `recipe` asks for, with the camera's
    /// white balance, detail and lens as that profile reads them. Set before the scale is worked
    /// out, since the embedded profile's frame can be a few pixels larger.
    private func decoder(for recipe: EditRecipe) throws -> CIRAWFilter {
        guard let filter, let profiles else { throw RAWRendererError.noPhotoOpen }
        // A JPEG or HEIC reports no decoder version, and has no profiles to choose between.
        if let defaultDecoder { profiles.select(recipe.profile, on: filter, default: defaultDecoder) }
        if let defaults = profiles.defaults(for: recipe.profile) {
            nativeSize = defaults.nativeSize
            asShot = defaults.asShot
            cameraDetail = defaults.detail
            cameraLens = defaults.lens
        }
        return filter
    }

    /// Renders the open photo with `recipe` applied, scaled to fit `targetSize` (in pixels) and
    /// never larger than the sensor. The texture has the cropped photo's aspect ratio, not the target's.
    /// `lut` is the loaded LUT that `recipe.look` names; without one the look is skipped.
    public func render(fitting targetSize: CGSize, recipe: EditRecipe = EditRecipe(),
                       lut: PreparedLUT? = nil) throws -> RenderedPhoto {
        let filter = try decoder(for: recipe)
        let scale = Self.scaleFactor(
            nativeSize: nativeSize,
            orientation: filter.orientation,
            crop: recipe.crop,
            fitting: targetSize
        )
        return try render(scaleFactor: scale, recipe: recipe, lut: lut)
    }

    /// The straighten angle that levels the horizon in the open photo, from `Horizon`, or `nil`
    /// when none is found. Vision looks at the photo with `recipe` applied, turned and flipped
    /// but not straightened or cropped, at about `targetSize`.
    public func horizonCorrection(fitting targetSize: CGSize, recipe: EditRecipe,
                                  lut: PreparedLUT? = nil) async throws -> Double? {
        let filter = try decoder(for: recipe)
        var recipe = recipe
        recipe.crop = recipe.crop?.turnedOnly
        // A vignette's darkened edges, grain and glow could read as lines or hide them; they
        // aren't part of the scene.
        recipe.removeEffects()
        filter.scaleFactor = Float(Self.scaleFactor(nativeSize: nativeSize, orientation: filter.orientation,
                                                    crop: recipe.crop, fitting: targetSize))
        guard let image = Self.apply(recipe, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens, lut: lut),
              let cgImage = context.createCGImage(image, from: image.extent.integral, format: .RGBA8,
                                                  colorSpace: Self.colorSpace)
        else { throw RAWRendererError.renderFailed }
        return try await Horizon.correction(in: cgImage)
    }

    /// The white balance Auto chooses for the open photo, as cropped in `recipe`, from
    /// `AutoAdjust`. It depends only on the photo and the crop, so choosing it again gives the same.
    public func autoWhiteBalance(recipe: EditRecipe) throws -> WhiteBalance {
        _ = try decoder(for: recipe)
        var measured = Self.measuring(recipe)
        let found = try AutoAdjust.whiteBalance(from: asShot) { whiteBalance in
            measured.basic.temperature = whiteBalance.temperature
            measured.basic.tint = whiteBalance.tint
            return AutoAdjust.cast(of: try samples(of: measured))
        }
        guard let found else { throw RAWRendererError.renderFailed }
        return found
    }

    /// Auto without a film (#520): the white balance, then the Tone sliders for the photo with it.
    /// A photo too dark to tell its color keeps its white balance.
    public func autoAdjustments(recipe: EditRecipe) throws -> AutoAdjust.Adjustments {
        let whiteBalance = try? autoWhiteBalance(recipe: recipe)
        var balanced = recipe
        balanced.setAutoWhiteBalance(whiteBalance)
        return AutoAdjust.Adjustments(whiteBalance: whiteBalance, tone: try autoTone(recipe: balanced))
    }

    /// The white balance that makes `patch` of the open photo neutral gray, for the eyedropper.
    /// `patch` is from 0 to 1 on each axis of the photo as cropped in `recipe`, from the top left.
    /// Found as Auto's is, measuring only the patch. The search starts from the camera's white
    /// balance rather than the current one, which may be far enough off to push a channel of the
    /// patch below zero; so picking the same spot always gives the same result. `nil` when the
    /// patch is too dark to tell its color.
    public func whiteBalance(neutralIn patch: CGRect, recipe: EditRecipe) throws -> WhiteBalance? {
        _ = try decoder(for: recipe)
        var measured = Self.measuring(recipe)
        return try AutoAdjust.whiteBalance(from: asShot) { whiteBalance in
            measured.basic.temperature = whiteBalance.temperature
            measured.basic.tint = whiteBalance.tint
            return AutoAdjust.cast(ofNeutral: try samples(of: measured, in: patch))
        }
    }

    /// Where a new spot at `center` with `radius`, in `Spot`'s coordinates, takes from in the open
    /// photo: a nearby circle like its surroundings and free of detail, from
    /// `SpotRemoval.bestSource`. For a stroke, `path` is its path and `center` its first point,
    /// and the stroke is moved as a whole (`SpotRemoval.bestOffset`). The photo is measured
    /// uncropped, with `recipe`'s spots already healed, so one spot doesn't take another's dust.
    /// `nil` when no area nearby fits on the photo.
    public func spotSource(center: CGPoint, radius: Double, mode: Spot.Mode = .heal, path: [CGPoint] = [],
                           recipe: EditRecipe) throws -> CGPoint? {
        let filter = try decoder(for: recipe)
        var measured = Self.measuring(recipe)
        measured.crop = nil
        measured.spots = recipe.spots
        let photo = Self.photoSize(nativeSize: nativeSize, orientation: filter.orientation, crop: nil)
        guard photo.width > 0, photo.height > 0 else { throw RAWRendererError.renderFailed }
        let long = max(photo.width, photo.height)
        let shape = path.count > 1 ? path : [center]
        // Out to the farthest candidate's ring: 3.4 radii for a circle, 6 for a stroke.
        let reach = radius * (shape.count > 1 ? 8 : 5.4) * long
        // The path's span in pixels of the photo; none for a circle.
        let minX = shape.map(\.x).min()!, maxX = shape.map(\.x).max()!
        let minY = shape.map(\.y).min()!, maxY = shape.map(\.y).max()!
        let span = max((maxX - minX) * photo.width, (maxY - minY) * photo.height)
        // The canvas's scale when the spot is a few pixels across at it, and a long stroke's area
        // isn't too large to measure, so the decode it cached is reused: a new scale decodes the
        // photo again, which takes most of the time. Otherwise out to the farthest candidate's
        // ring is about 160 pixels across, and a stroke's area at most 1200.
        let largest = 1200.0
        let current = CGFloat(filter.scaleFactor)
        let shownRadius = radius * long * current
        if !(4...40).contains(shownRadius) || (span + reach * 2) * current > largest {
            filter.scaleFactor = Float(min(160 / (reach * 2), largest / (span + reach * 2), 1))
        }
        guard let image = Self.apply(measured, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens) else {
            throw RAWRendererError.renderFailed
        }
        let full = image.extent.integral
        let scale = full.width / photo.width
        let left = full.minX + minX * full.width, right = full.minX + maxX * full.width
        let top = full.maxY - minY * full.height, bottom = full.maxY - maxY * full.height
        let extent = CGRect(x: left - reach * scale, y: bottom - reach * scale,
                            width: right - left + reach * scale * 2, height: top - bottom + reach * scale * 2)
            .integral.intersection(full)
        let width = Int(extent.width), height = Int(extent.height)
        guard width > 0, height > 0 else { throw RAWRendererError.renderFailed }
        var bitmap = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &bitmap, rowBytes: width * 4 * MemoryLayout<Float>.size,
                                bounds: extent, format: .RGBAf,
                                colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        // Rows come from the top of `extent` first, as `render(toBitmap:)` writes them.
        let luminance = stride(from: 0, to: bitmap.count, by: 4).map {
            0.2126 * bitmap[$0] + 0.7152 * bitmap[$0 + 1] + 0.0722 * bitmap[$0 + 2]
        }
        let region = CGRect(x: (extent.minX - full.minX) / full.width, y: (full.maxY - extent.maxY) / full.height,
                            width: extent.width / full.width, height: extent.height / full.height)
        guard path.count > 1 else {
            return SpotRemoval.bestSource(center: center, radius: radius, mode: mode, aspect: photo.width / photo.height,
                                          luminance: luminance, width: width, height: height, region: region)
        }
        return SpotRemoval.bestOffset(path: path, radius: radius, mode: mode, aspect: photo.width / photo.height,
                                      luminance: luminance, width: width, height: height, region: region)
            .map { CGPoint(x: center.x + $0.dx, y: center.y + $0.dy) }
    }

    /// A mask of the open photo's main subject, from `SubjectDetection`, for a Subject mask. Vision
    /// looks at the whole uncropped photo with `recipe`'s global adjustments, without its layers,
    /// look or effects, at about `SubjectMask.maxPixelSize` on the long edge. `nil` when it finds
    /// no subject. Only the render runs on the actor; Vision runs beside it.
    public func subjectMask(recipe: EditRecipe) async throws -> SubjectMask? {
        let filter = try decoder(for: recipe)
        var measured = recipe
        measured.crop = nil
        measured.layers = []
        measured.maskOverlay = nil
        measured.look = nil
        measured.removeEffects()
        let size = CGSize(width: SubjectMask.maxPixelSize, height: SubjectMask.maxPixelSize)
        filter.scaleFactor = Float(Self.scaleFactor(nativeSize: nativeSize, orientation: filter.orientation,
                                                    fitting: size))
        guard let image = Self.apply(measured, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens),
              let cgImage = context.createCGImage(image, from: image.extent.integral, format: .RGBA8,
                                                  colorSpace: Self.colorSpace)
        else { throw RAWRendererError.renderFailed }
        return try await SubjectDetection.mask(in: cgImage)
    }

    /// The color of the open photo at `point`, from 0 to 1 of the uncropped photo from the top
    /// left, as luminance and color range masks measure it: linear sRGB, after the global tone
    /// and before any layer, or with a film from process version 12, the light before the film. Averaged over a patch `patch` of the long edge across, so one noisy
    /// pixel doesn't decide it; `nil` off the photo.
    public func maskColor(at point: CGPoint, patch: Double = 0.003, recipe: EditRecipe) throws -> SIMD3<Double>? {
        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
        let filter = try decoder(for: recipe)
        var measured = recipe
        measured.crop = nil
        measured.layers = []
        measured.maskOverlay = nil
        let photo = Self.photoSize(nativeSize: nativeSize, orientation: filter.orientation, crop: nil)
        guard photo.width > 0, photo.height > 0 else { throw RAWRendererError.renderFailed }
        // At the scale the canvas last decoded, which gives a few pixels across the patch and
        // reuses that decode. Changing the scale here left the canvas's next renders empty now
        // and then, and a decoder of its own took almost two seconds a pick.
        let across = max(patch * max(photo.width, photo.height), 1)
        guard let image = Self.apply(measured, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens,
                                     stopsBeforeLayers: true)
        else { throw RAWRendererError.renderFailed }
        let full = image.extent
        // Core Image's y axis points up. A patch narrower than a pixel still gets one.
        let half = max(across * Double(filter.scaleFactor), 1) / 2
        let center = CGPoint(x: full.minX + point.x * full.width, y: full.maxY - point.y * full.height)
        let extent = CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2).integral.intersection(full)
        let width = Int(extent.width), height = Int(extent.height)
        guard !extent.isNull, width > 0, height > 0 else { return nil }
        var bitmap = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &bitmap, rowBytes: width * 4 * MemoryLayout<Float>.size,
                                bounds: extent, format: .RGBAf,
                                colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        var sum = SIMD3<Double>(0, 0, 0)
        for i in stride(from: 0, to: bitmap.count, by: 4) {
            sum += SIMD3(Double(bitmap[i]), Double(bitmap[i + 1]), Double(bitmap[i + 2]))
        }
        return sum / Double(width * height)
    }

    /// The Tone sliders Auto chooses for the open photo, as cropped and white balanced in
    /// `recipe`, from `AutoAdjust`. They don't depend on the Tone sliders already set.
    public func autoTone(recipe: EditRecipe) throws -> AutoAdjust.Tone {
        AutoAdjust.tone(luminances: try samples(of: Self.measuring(recipe)).map(AutoAdjust.luminance))
    }

    /// The Tone sliders Auto sets with a film (#464): Contrast, Highlights, Shadows, Whites and
    /// Blacks for the open photo as the film takes it, decoded without the decoder's tone curve, at
    /// the `exposure` its metering set. The returned Exposure is that one.
    public func autoTone(recipe: EditRecipe, exposure: Double) throws -> AutoAdjust.Tone {
        let sampled = try sampledImage(of: Self.measuring(recipe), decodesFlat: recipe.rendered.decodesFlat)
        return AutoAdjust.tone(luminances: sampled.pixels.map(AutoAdjust.luminance), exposure: exposure)
    }

    /// The Exposure Auto exposure sets for the open photo with `metering` (decision 0068), from
    /// the light as it reaches the film: `recipe`'s profile, white balance, detail, lens
    /// corrections and perspective, at Exposure 0. It meters the whole photo, as Negs does before
    /// its crop, so the crop doesn't change it and choosing it again gives the same. With a film,
    /// the photo is decoded as the film takes it, without the decoder's tone curve (#435). Camera
    /// renders the photo through `recipe`'s film and `lut` instead (`cameraMatchedExposure`).
    public func meteredExposure(recipe: EditRecipe, metering: Metering, lut: PreparedLUT? = nil) throws -> Double {
        if metering == .camera { return try cameraMatchedExposure(recipe: recipe, lut: lut) }
        let input = Self.meteringInput(of: recipe)
        let sampled = try sampledImage(of: input.measured, decodesFlat: input.decodesFlat)
        return metering.exposure(for: sampled.pixels, width: sampled.width, height: sampled.height)
    }

    /// What `meteredExposure` reads of an edit for a metering other than Camera. Two edits with the
    /// same input meter alike on the same photo, so an Exposure metered for one fits the other, as
    /// when choosing a stock takes the one its preview metered (#553).
    public struct MeteringInput: Equatable, Sendable {
        let measured: EditRecipe
        let decodesFlat: Bool
    }

    /// `recipe`'s `MeteringInput`: the photo as it reaches the film, uncropped, decoded flat with a film.
    public static func meteringInput(of recipe: EditRecipe) -> MeteringInput {
        var measured = measuring(recipe)
        measured.crop = nil
        return MeteringInput(measured: measured, decodesFlat: recipe.rendered.decodesFlat)
    }

    /// The Exposure Match Camera Brightness sets for the open photo (decision 0072): the one at
    /// which the whole photo, rendered with `recipe` as the person sees it but uncropped and
    /// without layers or effects, is about as bright as the preview the camera stored in the file.
    /// Throws a `CameraMatch.Refusal` when the preview can't be matched by.
    func cameraMatchedExposure(recipe: EditRecipe, lut: PreparedLUT?) throws -> Double {
        guard let openURL else { throw RAWRendererError.noPhotoOpen }
        let filter = try decoder(for: recipe)
        guard let image = CameraMatch.preview(of: openURL, isRAW: defaultDecoder != nil),
              let preview = CameraMatch.brightness(of: image)
        else { throw CameraMatch.Refusal.noPreview }
        // The preview shows the frame as the camera took it, so the crop's turns are left out too.
        var proxy = recipe
        proxy.crop = nil
        proxy.layers = []
        proxy.maskOverlay = nil
        proxy.removeEffects()
        let size = CGSize(width: CameraMatch.size, height: CameraMatch.size)
        filter.scaleFactor = Float(Self.scaleFactor(nativeSize: nativeSize, orientation: filter.orientation, fitting: size))
        // Each Exposure tried is a gain in linear light on one decode, so the search doesn't
        // decode the file again for each. The decoder's own exposure isn't quite a gain: on the
        // Leica M11 photo a match from the decode at 0 came out up to a tenth of a stop off. So
        // the search runs twice, the second time on a decode at the first one's result.
        var stops = 0.0
        for _ in 0..<2 {
            stops = try cameraMatch(proxy, decodedAt: stops, preview: preview, filter: filter, lut: lut)
        }
        return stops
    }

    /// `cameraMatchedExposure`'s search on one decode of `proxy` at Exposure `base`.
    private func cameraMatch(_ proxy: EditRecipe, decodedAt base: Double, preview: (values: [Double], aspect: Double),
                             filter: CIRAWFilter, lut: PreparedLUT?) throws -> Double {
        var proxy = proxy
        proxy.basic.exposure = base
        guard let raw = Self.apply(proxy, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens,
                                   stopsAfterDecode: true),
              let decodedImage = context.createCGImage(raw, from: raw.extent, format: .RGBAh,
                                                                colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
        else { throw RAWRendererError.renderFailed }
        let decoded = CIImage(cgImage: decodedImage).transformed(by: CGAffineTransform(translationX: raw.extent.minX,
                                                                                       y: raw.extent.minY))
        return try CameraMatch.exposure(preview: preview.values, previewAspect: preview.aspect,
                                        photoAspect: CameraMatch.aspect(Int(raw.extent.width), Int(raw.extent.height))) { stops in
            let exposed = decoded.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: stops - base])
            guard let image = Self.apply(proxy, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens,
                                         lut: lut, decoded: exposed)
            else { throw RAWRendererError.renderFailed }
            let extent = image.extent.integral
            let width = Int(extent.width), height = Int(extent.height)
            guard width > 0, height > 0 else { throw RAWRendererError.renderFailed }
            var bitmap = [Float](repeating: 0, count: width * height * 4)
            context.render(image, toBitmap: &bitmap, rowBytes: width * 4 * MemoryLayout<Float>.size,
                                    bounds: extent, format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            let pixels = stride(from: 0, to: bitmap.count, by: 4).map { SIMD3(bitmap[$0], bitmap[$0 + 1], bitmap[$0 + 2]) }
            return CameraMatch.brightness(of: pixels, width: width, height: height)
        }
    }

    /// The chromatic aberration Remove Chromatic Aberration corrects in the open photo, measured
    /// on the whole uncropped photo with `recipe`'s white balance, detail and lens profile, so the
    /// measurement doesn't depend on the crop or the tone. Only the render runs on the actor; the
    /// measuring runs beside it, so renders of the canvas go on meanwhile.
    public func chromaticAberration(recipe: EditRecipe) async throws -> ChromaticAberration {
        let filter = try decoder(for: recipe)
        var measured = Self.measuring(recipe)
        measured.crop = nil
        // Measured on the photo as the lens drew it, since the correction comes before the
        // manual distortion and vignetting.
        measured.lens.chromaticAberration = nil
        measured.lens.distortion = nil
        measured.lens.vignetting = nil
        measured.transform = PerspectiveTransform()
        let size = CGSize(width: ChromaticAberration.measuringSize, height: ChromaticAberration.measuringSize)
        filter.scaleFactor = Float(Self.scaleFactor(nativeSize: nativeSize, orientation: filter.orientation,
                                                    fitting: size))
        guard let image = Self.apply(measured, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens)
        else { throw RAWRendererError.renderFailed }
        let extent = image.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        guard width > 0, height > 0 else { throw RAWRendererError.renderFailed }
        var bitmap = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &bitmap, rowBytes: width * 4 * MemoryLayout<Float>.size,
                                bounds: extent, format: .RGBAf,
                                colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        return await Task.detached(priority: .userInitiated) { [bitmap] in
            ChromaticAberration.measure(rgba: bitmap, width: width, height: height)
        }.value
    }

    /// The straight edges Upright goes by in the open photo, in pixels of an image of the
    /// returned size: the whole photo as the camera oriented it, with `recipe`'s white balance,
    /// detail and lens corrections, but no perspective correction, crop or tone. Only the render
    /// runs on the actor; the finding runs beside it.
    public func uprightSegments(recipe: EditRecipe) async throws -> (segments: [LineSegment], size: CGSize) {
        let filter = try decoder(for: recipe)
        var measured = Self.measuring(recipe)
        measured.crop = nil
        measured.transform = PerspectiveTransform()
        let size = CGSize(width: LineDetector.measuringSize, height: LineDetector.measuringSize)
        filter.scaleFactor = Float(Self.scaleFactor(nativeSize: nativeSize, orientation: filter.orientation,
                                                    fitting: size))
        guard let image = Self.apply(measured, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens)
        else { throw RAWRendererError.renderFailed }
        let extent = image.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        guard width > 2, height > 2 else { throw RAWRendererError.renderFailed }
        // Gamma-encoded, so an edge counts the same in the shadows as in the highlights.
        var bitmap = [UInt8](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &bitmap, rowBytes: width * 4, bounds: extent, format: .RGBA8,
                                colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let segments = await Task.detached(priority: .userInitiated) { [bitmap] in
            var gray = [Float](repeating: 0, count: width * height)
            for i in 0..<(width * height) {
                gray[i] = (0.2126 * Float(bitmap[4 * i]) + 0.7152 * Float(bitmap[4 * i + 1])
                    + 0.0722 * Float(bitmap[4 * i + 2])) / 255
            }
            return LineDetector.segments(in: gray, width: width, height: height)
        }.value
        return (segments, CGSize(width: width, height: height))
    }

    /// `recipe`'s profile, white balance, detail, lens corrections, perspective and crop with every other adjustment at its default, so
    /// Auto measures the photo itself and not the tone, color or look already applied.
    static func measuring(_ recipe: EditRecipe) -> EditRecipe {
        let recipe = recipe.rendered
        var measured = EditRecipe(profile: recipe.profile)
        measured.basic.whiteBalance = recipe.basic.whiteBalance
        measured.basic.temperature = recipe.basic.temperature
        measured.basic.tint = recipe.basic.tint
        measured.detail = recipe.detail
        measured.lens = recipe.lens
        measured.transform = recipe.transform
        measured.crop = recipe.crop
        return measured
    }

    /// The linear RGB pixels of the open photo with `recipe`, at about `AutoAdjust.sampleSize`.
    /// With `region`, from 0 to 1 on each axis from the top left, only that part, at a scale that
    /// makes it about `AutoAdjust.patchSize` pixels across, up to full resolution.
    private func samples(of recipe: EditRecipe, in region: CGRect? = nil) throws -> [SIMD3<Float>] {
        try sampledImage(of: recipe, in: region).pixels
    }

    /// `samples(of:in:)` with the size of the image they came from, row by row from the top left.
    /// `decodesFlat` decodes it as for a film, without the decoder's tone curve.
    private func sampledImage(of recipe: EditRecipe, in region: CGRect? = nil, decodesFlat: Bool = false) throws
        -> (pixels: [SIMD3<Float>], width: Int, height: Int) {
        let filter = try decoder(for: recipe)
        if let region {
            let photo = Self.photoSize(nativeSize: nativeSize, orientation: filter.orientation, crop: recipe.crop)
            let across = max(region.width * photo.width, region.height * photo.height, 1)
            filter.scaleFactor = Float(min(AutoAdjust.patchSize / across, 1))
        } else {
            let size = CGSize(width: AutoAdjust.sampleSize, height: AutoAdjust.sampleSize)
            filter.scaleFactor = Float(Self.scaleFactor(nativeSize: nativeSize, orientation: filter.orientation,
                                                        crop: recipe.crop, fitting: size))
        }
        guard let image = Self.apply(recipe, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens,
                                     decodesFlat: decodesFlat) else {
            throw RAWRendererError.renderFailed
        }
        var extent = image.extent.integral
        if let region {
            // Core Image's y axis points up. A patch narrower than a pixel still gets one.
            let full = extent
            let x = full.minX + region.midX * full.width, y = full.maxY - region.midY * full.height
            let half = CGSize(width: max(region.width * full.width, 1) / 2, height: max(region.height * full.height, 1) / 2)
            extent = CGRect(x: x - half.width, y: y - half.height, width: half.width * 2, height: half.height * 2)
                .integral.intersection(full)
            guard !extent.isNull else { throw RAWRendererError.renderFailed }
        }
        let width = Int(extent.width), height = Int(extent.height)
        guard width > 0, height > 0 else { throw RAWRendererError.renderFailed }
        var bitmap = [Float](repeating: 0, count: width * height * 4)
        context.render(image, toBitmap: &bitmap, rowBytes: width * 4 * MemoryLayout<Float>.size,
                                bounds: extent, format: .RGBAf,
                                colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        return (stride(from: 0, to: bitmap.count, by: 4).map { SIMD3(bitmap[$0], bitmap[$0 + 1], bitmap[$0 + 2]) },
                width, height)
    }

    /// Renders `region` of the open photo, from 0 to 1 on each axis from the top left, at `scale`
    /// of full resolution, at most 1, for zoom. The caller keeps the region small enough at that
    /// scale to cover about the view, so only the visible part of a large photo is rendered. The
    /// result's region is `region` grown to whole pixels and kept within the photo.
    public func render(region: CGRect, scale: CGFloat, recipe: EditRecipe = EditRecipe(),
                       lut: PreparedLUT? = nil) throws -> RenderedPhoto {
        try render(scaleFactor: min(max(scale, 0.01), 1), region: region, recipe: recipe, lut: lut)
    }

    /// The photo's size with `crop` applied at full resolution, as a render of it with `profile`
    /// reports it. It is read from the file's header with ImageIO, which on a NAS takes about 7 ms
    /// where creating a `CIRAWFilter` takes 110–340 ms; for the Leica DNGs checked, the two give the
    /// same size and orientation. The embedded profile's decoder uses the DNG's DefaultCropSize
    /// instead, a few pixels larger for the Leica M11. Blocks on file I/O; `nil` if the file isn't an image.
    public static func photoSize(of url: URL, crop: Crop?, profile: CameraProfile) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
        let dng = (properties[kCGImagePropertyDNGDictionary] as? [CFString: Any])
            .map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key as String, $0.value) }) }
        let embedded = profile == .embedded ? dng.flatMap(CameraProfiles.embeddedSize) : nil
        return photoSize(nativeSize: embedded ?? CGSize(width: width, height: height), orientation: orientation, crop: crop)
    }

    /// `image`, a small preview such as a cached thumbnail, made into a photo `draw` can show in
    /// place of a render that isn't ready yet. It is drawn into the frame of a photo of
    /// `photoSize`, so the render that replaces it lands in exactly the same place even when the
    /// preview's own shape is slightly different.
    public nonisolated func placeholder(_ image: CGImage, photoSize: CGSize) throws -> RenderedPhoto {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat, width: max(image.width, 1), height: max(image.height, 1), mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw RAWRendererError.renderFailed }
        // Not flipped, like a render's texture.
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: nil)
        destination.colorSpace = Self.colorSpace
        try drawContext.startTask(toRender: CIImage(cgImage: image), to: destination).waitUntilCompleted()
        return RenderedPhoto(texture: texture, photoSize: photoSize)
    }

    /// The cropped photo's size at full resolution, in whole pixels as `applyGeometry` makes it.
    static func photoSize(nativeSize: CGSize, orientation: CGImagePropertyOrientation, crop: Crop?) -> CGSize {
        let oriented = oriented(nativeSize, orientation)
        guard let crop else { return oriented }
        let turned = crop.turnedSize(of: oriented)
        guard crop.hasRectangle else { return turned }
        return CGSize(width: max((crop.width * turned.width).rounded(.down), 1),
                      height: max((crop.height * turned.height).rounded(.down), 1))
    }

    /// Renders at an exact `CIRAWFilter.scaleFactor`. Internal so that only export and timing
    /// tests can ask for full sensor resolution of the whole photo; the app goes through
    /// `render(fitting:)` and `render(region:scale:)`.
    func render(scaleFactor scale: CGFloat, region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                recipe: EditRecipe, lut: PreparedLUT? = nil) throws -> RenderedPhoto {
        let filter = try decoder(for: recipe)
        filter.scaleFactor = Float(scale)
        // A region is rendered only as far as it needs of the spread, so only the whole photo's
        // is kept, and only while a filter is on.
        let isWhole = region == CGRect(x: 0, y: 0, width: 1, height: 1)
        let cache = isWhole ? diffusionCache : nil
        if recipe.rendered.diffusion == nil { diffusionCache.clear() }
        // A region bakes the whole-photo maps once for its edit and scale, so the next region,
        // after a pan, reads them instead of building them from the whole photo again.
        var baker: MapBaker?
        if !isWhole {
            regionMaps.begin(BakedMaps.Key(recipe: recipe, scale: scale))
            baker = MapBaker(context: context, device: device, store: regionMaps)
        }
        guard let whole = Self.apply(recipe, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens, lut: lut,
                                     diffusionCache: cache, baker: baker, keepsDecode: isWhole) else { throw RAWRendererError.renderFailed }

        // The region in Core Image's coordinates, whose y axis points up, in whole pixels.
        let full = whole.extent.integral
        // Edges within a hair of a whole pixel are taken as on it, so a region given in whole pixels
        // isn't grown by a pixel of rounding error; others grow outward to whole pixels.
        func snapped(_ value: CGFloat, _ round: FloatingPointRoundingRule) -> CGFloat {
            abs(value - value.rounded()) < 0.001 ? value.rounded() : value.rounded(round)
        }
        let minX = snapped(full.minX + region.minX * full.width, .down)
        let maxX = snapped(full.minX + region.maxX * full.width, .up)
        let minY = snapped(full.minY + (1 - region.maxY) * full.height, .down)
        let maxY = snapped(full.minY + (1 - region.minY) * full.height, .up)
        let extent = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(full)
        guard !extent.isNull, extent.width >= 1, extent.height >= 1 else { throw RAWRendererError.renderFailed }
        let image = whole.cropped(to: extent)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat,
            width: max(Int(extent.width), 1),
            height: max(Int(extent.height), 1),
            mipmapped: false
        )
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw RAWRendererError.renderFailed
        }

        // Not flipped: row 0 holds the bottom of the photo, which is what
        // `CIImage(mtlTexture:)` expects when `draw` reads it back.
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: nil)
        destination.colorSpace = Self.colorSpace
        let origin = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        try context.startTask(toRender: origin, to: destination).waitUntilCompleted()
        let shown = CGRect(x: (extent.minX - full.minX) / full.width, y: (full.maxY - extent.maxY) / full.height,
                           width: extent.width / full.width, height: extent.height / full.height)
        var colors: CIImage?
        if recipe.rendered.blackAndWhite.isOn {
            var colored = recipe.rendered
            colored.blackAndWhite.isOn = false
            colors = Self.apply(colored, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens, lut: lut,
                                diffusionCache: cache, keepsDecode: isWhole)
        }
        return RenderedPhoto(texture: texture, region: shown,
                             photoSize: Self.photoSize(nativeSize: nativeSize, orientation: filter.orientation,
                                                       crop: recipe.crop),
                             colors: colors)
    }

    /// A thumbnail of `url` with `recipe` applied, at most `maxPixelSize` on the long edge, for
    /// the grid and the filmstrip. It doesn't change the open photo or its cached intermediates.
    public func thumbnail(of url: URL, recipe: EditRecipe, lut: PreparedLUT? = nil, maxPixelSize: Int) throws -> CGImage {
        guard let filter = CIRAWFilter(imageURL: url), filter.nativeSize != .zero else {
            throw RAWRendererError.unsupportedFile(url)
        }
        Self.select(recipe.profile, on: filter)
        let size = CGSize(width: maxPixelSize, height: maxPixelSize)
        filter.scaleFactor = Float(Self.scaleFactor(nativeSize: filter.nativeSize, orientation: filter.orientation,
                                                    crop: recipe.crop, fitting: size))
        let asShot = WhiteBalance(temperature: Double(filter.neutralTemperature), tint: Double(filter.neutralTint))
        guard let image = Self.apply(recipe, to: filter, asShot: asShot, cameraDetail: CameraDetail(of: filter),
                                       cameraLens: CameraLens(of: filter), lut: lut),
              let thumbnail = thumbnailContext.createCGImage(Self.opaque(image), from: Self.opaqueRect(of: image.extent), format: .RGBA8,
                                                             colorSpace: Self.colorSpace)
        else { throw RAWRendererError.renderFailed }
        return thumbnail
    }

    /// The whole pixels of `extent` past its outer partial ones. Scaling a photo to a size in part
    /// pixels leaves its outer two rows partly transparent or lighter, and a thumbnail saved as JPEG,
    /// which has no alpha, showed them as a light rim, most of all on the canvas while the
    /// thumbnail stands in for the render (#473). A thumbnail can lose those rows unseen.
    /// `image` with every pixel made opaque at its own color, for the few near the edge that
    /// `opaqueRect(of:)` keeps but blending left a little transparent, as a film's are.
    static func opaque(_ image: CIImage) -> CIImage {
        image.unpremultiplyingAlpha().settingAlphaOne(in: image.extent)
    }

    static func opaqueRect(of extent: CGRect) -> CGRect {
        let minX = extent.minX.rounded(.up), minY = extent.minY.rounded(.up)
        let inner = CGRect(x: minX, y: minY,
                           width: extent.maxX.rounded(.down) - minX, height: extent.maxY.rounded(.down) - minY)
        let trimmed = inner.insetBy(dx: 2, dy: 2)
        return trimmed.width >= 1 && trimmed.height >= 1 ? trimmed : extent.integral
    }

    /// Thumbnails of `url` with each of `recipes`, decoding the file once for all of them, for
    /// previews that differ only after the decode, such as the Film previews (#388). The decoder
    /// takes its settings, such as white balance and noise reduction, from the first recipe,
    /// except the exposure and the tone curve: the file is decoded once for each exposure among
    /// `recipes`, with and without a film.
    /// When `url` is the open photo, its decoder is used, and decodes are kept until another photo
    /// opens: previews made again after an edit that leaves the decode alone, such as Contrast,
    /// don't decode at all, and one that changes it, such as Exposure, doesn't open the file again.
    /// Opening a 60 MP DNG and decoding it took about 2 s each time the previews were made (#556).
    public func thumbnails(of url: URL, recipes: [EditRecipe], lut: PreparedLUT? = nil, maxPixelSize: Int) throws -> [CGImage] {
        guard let first = recipes.first else { return [] }
        let isOpen = url == openURL
        let filter: CIRAWFilter
        let asShot: WhiteBalance, cameraDetail: CameraDetail, cameraLens: CameraLens
        if isOpen {
            filter = try decoder(for: first)
            (asShot, cameraDetail, cameraLens) = (self.asShot, self.cameraDetail, self.cameraLens)
        } else {
            guard let opened = CIRAWFilter(imageURL: url), opened.nativeSize != .zero else {
                throw RAWRendererError.unsupportedFile(url)
            }
            filter = opened
            Self.select(first.profile, on: filter)
            asShot = WhiteBalance(temperature: Double(filter.neutralTemperature), tint: Double(filter.neutralTint))
            cameraDetail = CameraDetail(of: filter)
            cameraLens = CameraLens(of: filter)
        }
        let size = CGSize(width: maxPixelSize, height: maxPixelSize)
        let scale = Self.scaleFactor(nativeSize: isOpen ? nativeSize : filter.nativeSize, orientation: filter.orientation,
                                     crop: first.crop, fitting: size)
        filter.scaleFactor = Float(scale)
        // The decode, made once into a bitmap that each recipe's render starts from. The decoder
        // takes the exposure, so each exposure has its own: the stocks' previews at the metered
        // one and None's at the photo's own.
        // A film's is decoded without the tone curve, so None's has a decode of its own (#435).
        // The open photo's renders go through its own context, whose GPU programs are already built.
        let renderContext = isOpen ? context : thumbnailContext
        var decodes = isOpen ? thumbnailDecodes : []
        defer { if isOpen { thumbnailDecodes = Array(decodes.suffix(Self.keptThumbnailDecodes)) } }
        var thumbnails: [CGImage] = []
        for recipe in recipes {
            let key = ThumbnailDecode(recipe, scale: scale)
            let decoded: ThumbnailDecode.Image
            if let kept = decodes.first(where: { $0.key == key }) {
                decoded = kept.image
            } else {
                guard let raw = Self.apply(recipe, to: filter, asShot: asShot, cameraDetail: cameraDetail, cameraLens: cameraLens,
                                           stopsAfterDecode: true),
                      let bitmap = renderContext.createCGImage(raw, from: raw.extent, format: .RGBAh,
                                                                  colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!)
                else { throw RAWRendererError.renderFailed }
                decoded = ThumbnailDecode.Image(bitmap: bitmap, origin: raw.extent.origin)
                decodes.append((key, decoded))
            }
            let decodedImage = CIImage(cgImage: decoded.bitmap)
                .transformed(by: CGAffineTransform(translationX: decoded.origin.x, y: decoded.origin.y))
            guard let image = Self.apply(recipe, to: filter, asShot: asShot, cameraDetail: cameraDetail,
                                         cameraLens: cameraLens, lut: lut, decoded: decodedImage),
                  let thumbnail = renderContext.createCGImage(Self.opaque(image), from: Self.opaqueRect(of: image.extent), format: .RGBA8,
                                                                 colorSpace: Self.colorSpace)
            else { throw RAWRendererError.renderFailed }
            thumbnails.append(thumbnail)
        }
        return thumbnails
    }

    /// `url` with `recipe` applied at the size `settings` ask for, in their color space, for
    /// export: the only render of a whole photo at full sensor resolution. Like `thumbnail`, it
    /// decodes the file on its own, without caching, and leaves the open photo alone. The image
    /// has no alpha channel, and 16 bits per channel for TIFF. A border, if the settings have one,
    /// surrounds the photo at that size, or the photo is fitted to the paper of a print.
    public func export(_ url: URL, recipe: EditRecipe, lut: PreparedLUT? = nil, settings: ExportSettings) throws -> CGImage {
        try export(url, recipe: recipe, lut: lut, settings: settings, maxTextureSide: Self.maxTextureSide)
    }

    /// The widest or tallest texture the device makes: 16384 pixels on the GPUs Proof supports,
    /// and 8192 in the iOS simulator, narrower than a 60 MP photo.
    static var maxTextureSide: Int {
        #if targetEnvironment(simulator)
        8192
        #else
        16384
        #endif
    }

    /// `export`, rendering in tiles of at most `maxTextureSide` on a side. Tests pass a small side
    /// to check that tiles give the same pixels as one texture.
    func export(_ url: URL, recipe: EditRecipe, lut: PreparedLUT?, settings: ExportSettings,
                maxTextureSide: Int) throws -> CGImage {
        guard let filter = CIRAWFilter(imageURL: url), filter.nativeSize != .zero else {
            throw RAWRendererError.unsupportedFile(url)
        }
        Self.select(recipe.profile, on: filter)
        // The border's canvas holds the photo at its export size, or fitted to the paper, filled around it (#498, #595).
        let layout = settings.layout(for: Self.photoSize(nativeSize: filter.nativeSize, orientation: filter.orientation,
                                                         crop: recipe.crop))
        var size = layout.photoSize
        // Decoded at the scale that fits, as the canvas is, so a smaller export looks like the canvas
        // at that size and costs a smaller decode.
        var scale = Self.scaleFactor(nativeSize: filter.nativeSize, orientation: filter.orientation,
                                     crop: recipe.crop, fitting: size)
        // Full size is rounded down to whole pixels, which left the scale a hair under 1. The
        // decoder resamples the whole photo for any scale under 1, which made a full-size export with
        // clarity, dehaze and highlights and shadows twice as slow and softer than the canvas at
        // full size; within a pixel of full size it decodes at 1 (decision 0043).
        if scale < 1, (1 - scale) * max(size.width, size.height) < 1 { scale = 1 }
        filter.scaleFactor = Float(scale)
        let asShot = WhiteBalance(temperature: Double(filter.neutralTemperature), tint: Double(filter.neutralTint))
        guard var image = Self.apply(recipe, to: filter, asShot: asShot, cameraDetail: CameraDetail(of: filter),
                                     cameraLens: CameraLens(of: filter), lut: lut, diffusionCache: exportDiffusionCache,
                                     baker: exportMemoryTarget == nil ? MapBaker(context: exportContext, device: device) : nil)
        else { throw RAWRendererError.renderFailed }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        // The decoder's scale lands within a pixel or so of the size asked for; the last step makes it exact.
        let decoded = image.extent.integral.size
        if decoded != size {
            image = image.clampedToExtent()
                .applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: size.height / decoded.height,
                    kCIInputAspectRatioKey: (size.width / decoded.width) / (size.height / decoded.height),
                ])
        }
        // A photo that fills a print it nearly matches is trimmed evenly to the paper (#595).
        if layout.photo.size != size {
            let trimmed = layout.photo.size
            let trimX = ((size.width - trimmed.width) / 2).rounded(.down)
            // Core Image's y axis points up, so the bottom trim is what's left after the top's.
            let trimTop = ((size.height - trimmed.height) / 2).rounded(.down)
            let trimBottom = size.height - trimTop - trimmed.height
            image = image.cropped(to: CGRect(x: trimX, y: trimBottom, width: trimmed.width, height: trimmed.height))
                .transformed(by: CGAffineTransform(translationX: -trimX, y: -trimBottom))
            size = trimmed
        }
        // The intermediates a full-size render caches take several times the photo's own size.
        // Nothing reuses them, so they are freed with the render rather than kept until the
        // context's cache fills (#236).
        defer {
            exportContext.clearCaches()
            tilingExportContext?.clearCaches()
            exportDiffusionCache.clear()
        }
        let bounds = CGRect(origin: .zero, size: size)
        let is16Bit = settings.format.bitsPerChannel == 16
        let colorSpace = settings.colorSpace.cgColorSpace
        let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue | (is16Bit ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let canvas = layout.canvas, origin = layout.photo.origin
        guard let bitmap = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height),
                                     bitsPerComponent: is16Bit ? 16 : 8, bytesPerRow: 0, space: colorSpace,
                                     bitmapInfo: bitmapInfo),
              let data = bitmap.data
        else { throw RAWRendererError.renderFailed }
        if canvas != size {
            bitmap.setFillColor(settings.canvasColor.cgColor)
            bitmap.fill(CGRect(origin: .zero, size: canvas))
        }
        let photoStart = data + Int(origin.y) * bitmap.bytesPerRow + Int(origin.x) * (is16Bit ? 8 : 4)
        // Rendered into one texture the size of the export, not straight into the bitmap: into a
        // bitmap Core Image works in tiles and, for a full edit, builds the whole-photo maps that
        // clarity, dehaze and highlights and shadows use again for each tile, which took minutes (#196).
        // A photo wider or taller than the device's largest texture, as a 60 MP photo is in the
        // iOS simulator, renders in as few tiles as fit; the context's cache keeps those maps
        // between them (#236).
        let width = Int(size.width), height = Int(size.height)
        let bytesPerPixel = is16Bit ? 8 : 4
        for top in stride(from: 0, to: height, by: maxTextureSide) {
            for left in stride(from: 0, to: width, by: maxTextureSide) {
                let tileWidth = min(maxTextureSide, width - left), tileHeight = min(maxTextureSide, height - top)
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: is16Bit ? .rgba16Unorm : .rgba8Unorm, width: tileWidth, height: tileHeight,
                    mipmapped: false)
                descriptor.usage = [.shaderWrite, .renderTarget]
                descriptor.storageMode = .shared
                guard let texture = device.makeTexture(descriptor: descriptor) else { throw RAWRendererError.renderFailed }
                let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: nil)
                destination.colorSpace = colorSpace
                // Flipped, so row 0 holds the top of the tile, as a CGImage does. Core Image's y
                // axis points up, so the tile's bottom edge is measured from the photo's bottom.
                destination.isFlipped = true
                let tile = CGRect(x: left, y: height - top - tileHeight, width: tileWidth, height: tileHeight)
                let shifted = image.cropped(to: bounds.intersection(tile))
                    .transformed(by: CGAffineTransform(translationX: -tile.minX, y: -tile.minY))
                do {
                    try exportContext.startTask(toRender: shifted, to: destination).waitUntilCompleted()
                } catch where exportMemoryTarget != nil && Self.isMemoryRefusal(error) {
                    let tiling = tilingExportContext
                        ?? CIContext(mtlDevice: device, options: Self.exportContextOptions(memoryTarget: nil))
                    tilingExportContext = tiling
                    try tiling.startTask(toRender: shifted, to: destination).waitUntilCompleted()
                }
                texture.getBytes(photoStart + top * bitmap.bytesPerRow + left * bytesPerPixel, bytesPerRow: bitmap.bytesPerRow,
                                 from: MTLRegionMake2D(0, 0, tileWidth, tileHeight), mipmapLevel: 0)
            }
        }
        guard let result = bitmap.makeImage() else { throw RAWRendererError.renderFailed }
        return result
    }

    /// Core Image's refusal of a render that needs more intermediates than the context's memory
    /// target: "Failed to render part of the image because memory requirement of … too big". Apple
    /// doesn't document the code; it was read from the refusal itself. Any other error isn't
    /// retried, so a real failure surfaces at once instead of after a second, slower render.
    static func isMemoryRefusal(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == "CIContextRenderDestination" && error.code == 5
    }

    /// `lut` applied in full to `thumbnail`, a thumbnail of an edit with no look, for previews of
    /// looks. A LUT changes each pixel on its own, so applying it after the crop and to an 8-bit
    /// thumbnail looks the same at this size as step 4 of a full render, without decoding the photo again.
    public func applying(_ lut: PreparedLUT, to thumbnail: CGImage) throws -> CGImage {
        let image = CIImage(cgImage: thumbnail)
        let looked = LUTStage.apply(lut, strength: 1, to: image)
        guard let result = thumbnailContext.createCGImage(looked, from: image.extent, format: .RGBA8,
                                                          colorSpace: Self.colorSpace)
        else { throw RAWRendererError.renderFailed }
        return result
    }

    /// The histogram of a photo from `render(fitting:)`: what the canvas shows, at screen size,
    /// not the full-resolution photo. It reads the finished texture and renders nothing again,
    /// except a small copy in color for the hues while the photo is black and white.
    public nonisolated func histogram(of photo: RenderedPhoto) throws -> Histogram {
        guard let image = CIImage(mtlTexture: photo.texture, options: [.colorSpace: Self.colorSpace]),
              let histogram = Histogram.measure(image, hues: photo.colors, colorSpace: Self.colorSpace, context: histogramContext)
        else { throw RAWRendererError.renderFailed }
        return histogram
    }

    /// A small copy of a photo from `render(fitting:)`, at most `maxPixelSize` on the long edge,
    /// for the navigator. It reads the finished texture and renders nothing again.
    public nonisolated func preview(of photo: RenderedPhoto, maxPixelSize: Int) throws -> CGImage {
        guard let image = CIImage(mtlTexture: photo.texture, options: [.colorSpace: Self.colorSpace]) else {
            throw RAWRendererError.renderFailed
        }
        let scale = min(CGFloat(maxPixelSize) / max(image.extent.width, image.extent.height), 1)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let preview = histogramContext.createCGImage(small, from: small.extent.integral, format: .RGBA8,
                                                           colorSpace: Self.colorSpace)
        else { throw RAWRendererError.renderFailed }
        return preview
    }

    /// The `count` × `count` pixels of a rendered photo centered on `point`, from 0 to 1 on each
    /// axis of the whole photo from the top left, as shown, for the eyedropper's loupe. Pixels
    /// past the photo's edge are clear. `nil` when `point` is outside the part the photo holds.
    public nonisolated func pixels(of photo: RenderedPhoto, around point: CGPoint, count: Int) -> CGImage? {
        guard photo.region.contains(point),
              let image = CIImage(mtlTexture: photo.texture, options: [.colorSpace: Self.colorSpace])
        else { return nil }
        // The texture's row 0 is the photo's bottom, as Core Image's y axis points up.
        let x = (point.x - photo.region.minX) / photo.region.width * image.extent.width
        let y = (1 - (point.y - photo.region.minY) / photo.region.height) * image.extent.height
        let half = CGFloat(count / 2)
        let rect = CGRect(x: x.rounded(.down) - half, y: y.rounded(.down) - half, width: CGFloat(count), height: CGFloat(count))
        return histogramContext.createCGImage(image.cropped(to: rect), from: rect, format: .RGBA8,
                                              colorSpace: Self.colorSpace)
    }

    /// Draws a photo from `render(fitting:)` into `drawable` over `background`: centered and
    /// scaled to fit, or filling `frame`, the whole photo's place in the drawable in pixels from
    /// the top left, as `Viewport` gives it when zoomed. `detail`, from `render(region:scale:)`, is
    /// drawn over its part of the photo, so a zoomed view shows the sharp region where there is
    /// one and the screen-size photo, enlarged, everywhere else. Cheap enough to run in a view's
    /// draw callback while a new render is pending. The crop tool passes `angle`, in degrees
    /// clockwise, to straighten the photo around its center as it is dragged; the photo is scaled
    /// to fit as if upright.
    public nonisolated func draw(
        _ photo: RenderedPhoto?,
        detail: RenderedPhoto? = nil,
        frame: CGRect? = nil,
        into drawable: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        background: CIColor,
        angle: Double = 0
    ) throws {
        let bounds = CGRect(x: 0, y: 0, width: drawable.width, height: drawable.height)
        var composed = CIImage(color: background).cropped(to: bounds)
        if let photo {
            let frame = frame ?? Viewport().frame(photo: photo.photoSize == .zero ? CGSize(width: photo.texture.width,
                                                                                          height: photo.texture.height)
                                                                                : photo.photoSize,
                                                 view: bounds.size)
            var placed = try Self.place(photo, in: frame, bounds: bounds)
            if let detail {
                placed = try Self.place(detail, in: frame, bounds: bounds).composited(over: placed)
            }
            if angle != 0 {
                // Core Image's y axis points up here too, so a clockwise turn is a negative angle.
                let center = CGPoint(x: frame.midX, y: bounds.height - frame.midY)
                placed = placed.transformed(by: CGAffineTransform(translationX: -center.x, y: -center.y)
                    .concatenating(CGAffineTransform(rotationAngle: -angle * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: center.x, y: center.y)))
            }
            composed = placed.composited(over: composed).cropped(to: bounds)
        }

        let destination = CIRenderDestination(mtlTexture: drawable, commandBuffer: commandBuffer)
        destination.colorSpace = Self.colorSpace
        destination.isFlipped = true
        try drawContext.startTask(toRender: composed, to: destination)
    }

    /// `photo`'s texture scaled onto its region of `frame`, in Core Image's coordinates for a
    /// drawable of `bounds`. Enlarged textures are sampled from the nearest pixel, so pixels stay
    /// crisp when zoomed past 100%; at exactly 100% nothing is resampled.
    private static func place(_ photo: RenderedPhoto, in frame: CGRect, bounds: CGRect) throws -> CIImage {
        guard let image = CIImage(mtlTexture: photo.texture, options: [.colorSpace: colorSpace]) else {
            throw RAWRendererError.renderFailed
        }
        let target = CGRect(x: frame.minX + photo.region.minX * frame.width,
                            y: frame.minY + photo.region.minY * frame.height,
                            width: photo.region.width * frame.width, height: photo.region.height * frame.height)
        let scaleX = target.width / image.extent.width
        let scaleY = target.height / image.extent.height
        // A region decoded below full resolution, as iPhone limits zoom (decision 0053), is
        // enlarged smoothly; nearest pixels would show its pixels as blocks no photo has.
        let isFullResolution = photo.photoSize.width > 0
            && image.extent.width >= photo.region.width * photo.photoSize.width * 0.99
        let sampled = scaleX > 1.01 && isFullResolution && photo.region != CGRect(x: 0, y: 0, width: 1, height: 1)
            ? image.samplingNearest() : image
        let placed = CGRect(x: target.minX, y: bounds.height - target.maxY, width: target.width, height: target.height)
        // The edge pixels are repeated outward before scaling and cut back to the photo's frame
        // after, so smooth sampling doesn't blend the edge with the clear space around it. An
        // enlarged thumbnail would otherwise show a soft light rim on the canvas (#473).
        return sampled.clampedToExtent()
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY)
                .concatenating(CGAffineTransform(translationX: placed.minX, y: placed.minY)))
            .cropped(to: placed)
    }

    /// Builds the Core Image graph for `recipe` in the order set out in docs/architecture.md. The
    /// canvas, thumbnails and export all go through here, so they can't drift apart. Stages that
    /// have no controls yet pass the image through; each one is filled in by its own issue.
    /// `asShot` is the camera's white balance, which a filter reused across renders has lost.
    /// `cameraDetail` is its default sharpening and noise reduction, which it has lost too.
    /// `cameraLens` is its lens profile and default, which it has lost too.
    /// `lut` is the loaded LUT that `recipe.look` names; the look is skipped without one.
    /// `filter` must already decode with the profile `recipe` asks for, and `asShot`, `cameraDetail`
    /// and `cameraLens` be what it gave under that profile before anything changed it.
    /// `stopsBeforeLayers` returns the whole photo as the layers start from it, which luminance
    /// and color range masks measure. `diffusionCache` keeps the diffusion filter's spread for
    /// the open photo; it is only for renders of the whole photo with `filter`, as is
    /// `keepsDecode`, which keeps the corrected decode so the next render starts from it.
    static func apply(_ recipe: EditRecipe, to filter: CIRAWFilter, asShot: WhiteBalance,
                      cameraDetail: CameraDetail, cameraLens: CameraLens,
                      lut: PreparedLUT? = nil, stopsBeforeLayers: Bool = false,
                      stopsAfterDecode: Bool = false, decoded decodedRAW: CIImage? = nil,
                      diffusionCache: DiffusionCache? = nil, baker: MapBaker? = nil, decodesFlat: Bool? = nil,
                      keepsDecode: Bool = false) -> CIImage? {
        // Switched-off cards are left out here, so nothing that renders can include them.
        let recipe = recipe.rendered
        // 1. RAW decode in linear light, with the lens profile, then chromatic aberration, lens
        // vignetting, distortion, perspective and spot removal. White
        // balance is in Kelvin and tint; exposure in stops.
        // Before process version 8 sharpening is the decoder's own, applied only above half
        // size; from 8 Proof sharpens after the film (decision 0075). Noise reduction is the
        // decoder's before version 10 (decision 0087).
        let whiteBalance = recipe.basic.whiteBalance(asShot: asShot)
        filter.neutralTemperature = Float(whiteBalance.temperature)
        filter.neutralTint = Float(whiteBalance.tint)
        filter.exposure = Float(recipe.basic.exposure)
        // With a film, without the decoder's tone curve, so the film's own shapes the tones (#435).
        var detail = recipe.detail.decoded(camera: cameraDetail)
        if decodesFlat ?? recipe.decodesFlat, detail.tone != nil { detail.tone = .flat }
        if recipe.sharpensItself { detail.sharpness = Sharpening.decoderAmount(for: filter.decoderVersion) }
        if recipe.reducesNoiseItself {
            detail.luminanceNoiseReduction = 0
            detail.colorNoiseReduction = 0
            detail.detail = cameraDetail.detail
        }
        detail.apply(to: filter)
        // The lens profile corrects distortion and vignetting as the decoder reads the file.
        // A photo without one is left alone.
        if cameraLens.hasProfile { filter.isLensCorrectionEnabled = recipe.lens.appliesProfile(for: cameraLens) }
        // Set again, unchanged: the `.dng` decoders shrink their size by the scale each time they
        // decode, so a second decode at a scale set once came out half as large.
        filter.scaleFactor = filter.scaleFactor
        // `decodedRAW` is this decode made earlier, for renders that share it.
        guard let raw = decodedRAW ?? filter.outputImage else { return nil }
        if stopsAfterDecode { return raw }
        // Noise reduction first, on pixels nothing has moved or resampled. Only for a photo the
        // decoder could smooth: a JPEG or HEIC was smoothed by its camera.
        let smoothed = filter.isColorNoiseReductionSupported || filter.isLuminanceNoiseReductionSupported
            ? NoiseReduction.of(recipe, camera: cameraDetail, decodeScale: filter.scaleFactor)?.apply(to: raw) ?? raw
            : raw
        // Chromatic aberration next, about the center of the whole photo, where the lens's was.
        let aligned = ChromaticAberration.apply(recipe.lens.chromaticAberration, to: smoothed)
        // Manual lens vignetting and distortion, for lenses without a profile. Vignetting first,
        // since the lens's falloff is centered where the sensor recorded it.
        let undistorted = LensDistortion.apply(recipe.lens.distortion,
                                               to: LensVignetting.apply(recipe.lens.vignetting, to: aligned))
        // Then perspective, on lines the lens corrections have made straight, and before the
        // crop's turns, so it stays with the photo as it is turned.
        let corrected = PerspectiveTransform.apply(recipe.transform, to: undistorted)
        // Then spot removal, on the whole photo so a spot can take from outside the crop.
        let spotless = SpotRemoval.apply(recipe.spots, processVersion: recipe.processVersion, to: corrected)
        // Kept at the render's size for the canvas, so a change after this point, such as Bloom
        // or Halation, starts here. Without it, Core Image ran the decoder's own stages again for
        // such a change, which took about 25 ms of a frame at full-screen size (#559).
        let decoded = keepsDecode ? spotless.insertingIntermediate(cache: true) : spotless
        // Then the diffusion filter on the lens, then halation and bloom, light spreading from the
        // highlights as it reached the film, over the whole photo so light from outside the crop
        // still spreads into it. A film that forms its own halation replaces the Effects card's
        // (decision 0066), and a diffusion filter replaces Bloom (decision 0073).
        let diffused = LensDiffusion.apply(recipe.diffusion, to: decoded,
                                           cache: decodedRAW == nil ? diffusionCache.map { ($0, Self.diffusionInput(recipe), filter.scaleFactor) } : nil)
        let formsHalation = recipe.film?.formsHalation ?? false
        let glowing = Glow.apply(halation: formsHalation ? GlowAdjustments() : recipe.halation,
                                 bloom: recipe.rendersBloom ? recipe.bloom : GlowAdjustments(), to: diffused)
        // With a film, from process version 11, Highlights, Shadows and Dehaze change the light
        // before it reaches the film, so Shadows opens what the paper's toe would crush rather
        // than lifting it once crushed (decision 0092). Without a film they come after, as before.
        let lightsScene = recipe.lightsSceneBeforeFilm
        let lit = lightsScene
            ? Dehaze.apply(to: HighlightsShadows.apply(to: glowing, highlights: recipe.basic.highlights,
                                                       shadows: recipe.basic.shadows,
                                                       highlightStrength: HighlightsShadows.beforeFilm, baker: baker),
                           amount: recipe.basic.dehaze, baker: baker)
            : glowing
        // With a film, from process version 12, each layer's Exposure and White Balance change
        // the light too, as the global sliders do, and luminance and color ranges measure that
        // light, which is all there is before the film (decision 0093). The rest of each layer
        // changes the print. The ranges measure the light whether or not a layer is on, so a
        // color picked with no layers (`maskColor`) matches.
        let layersLight = recipe.layersLightSceneBeforeFilm
        if stopsBeforeLayers, layersLight { return lit }
        let exposed = layersLight ? MaskStage.apply(recipe.layers, to: lit, part: .light, baker: baker) : lit
        // Then the film, which sees the light as exposed, halation included, and prints it to
        // the paper's range (decision 0065), with its own halation and grain.
        let printed = FilmStage.apply(recipe.film, processVersion: recipe.processVersion, to: exposed)
        // Then Proof's own sharpening, where Negs' scanner sharpens, so the film's grain and
        // halation are sharpened too, sized on the photo so every render size matches. Only for
        // a photo the decoder could sharpen: a JPEG or HEIC was sharpened by its camera.
        let filmed = filter.isSharpnessSupported
            ? Sharpening.of(recipe, camera: cameraDetail, decodeScale: filter.scaleFactor,
                            photoLongEdge: Float(max(printed.extent.width, printed.extent.height)))?
                .apply(to: printed) ?? printed
            : printed
        // 2. Tone: highlights and shadows first, then texture and clarity, then dehaze, then
        // contrast, whites, blacks and the tone curve as one lookup.
        let shaded = lightsScene ? filmed
            : HighlightsShadows.apply(to: filmed, highlights: recipe.basic.highlights, shadows: recipe.basic.shadows,
                                      baker: baker)
        let detailed = TextureClarity.apply(to: shaded, texture: recipe.basic.texture, clarity: recipe.basic.clarity, baker: baker)
        let dehazed = lightsScene ? detailed : Dehaze.apply(to: detailed, amount: recipe.basic.dehaze, baker: baker)
        let toned = ToneLookup(contrast: recipe.basic.contrast, whites: recipe.basic.whites, blacks: recipe.basic.blacks,
                               curve: recipe.curve)
            .apply(to: dehazed)
        if stopsBeforeLayers { return toned }
        // 3. Layers: each layer's adjustments, blended in by its mask, on the whole photo so a
        // mask stays on what it covers when the crop changes.
        let reference = layersLight ? lit : toned
        let masked = MaskStage.apply(recipe.layers, to: toned, measuring: reference, part: layersLight ? .print : .all,
                                     baker: baker)
        // 4. Color: vibrance, then saturation, then selective color, then the black-and-white
        // mix, so the colors the others shape still set how light each turns out in gray.
        let saturated = ColorAdjustments.apply(to: masked, vibrance: recipe.basic.vibrance, saturation: recipe.basic.saturation)
        let colored = BlackAndWhiteStage.apply(recipe.blackAndWhite,
                                               to: SelectiveColorStage.apply(recipe.selectiveColor, to: saturated))
        // 5. LUT, blended by strength.
        let looked = recipe.look.map { LUTStage.apply(lut, strength: $0.strength, to: colored) } ?? colored
        // The Masks tool's red overlay, over the finished colors so they don't tint it.
        let shown = MaskStage.overlay(recipe.layers, index: recipe.maskOverlay, measuring: reference, on: looked)
        // 6. Turn, flip, straighten and crop.
        let framed = recipe.crop.map { Self.applyGeometry($0, to: shown) } ?? shown
        // 7. Vignette, then grain, on the cropped frame so they follow the crop. A film that
        // forms its own grain replaces the Effects card's.
        let grain = recipe.film?.formsGrain == true ? GrainAdjustments() : recipe.grain
        return Grain.apply(grain, to: Vignette.apply(recipe.vignette, to: framed))
    }

    /// `recipe` with what `apply` does after the diffusion filter put back to the defaults and
    /// the filter's grade at 0, so two recipes that put the same image under the same filter
    /// compare equal. What isn't named here is kept: a part added later can only make the spread
    /// be made again, never let a spread of another image be reused.
    static func diffusionInput(_ recipe: EditRecipe) -> EditRecipe {
        let defaults = EditRecipe()
        var input = recipe
        input.diffusion?.strength = 0
        input.halation = defaults.halation
        input.bloom = defaults.bloom
        // Any film stands for the film's decode without the tone curve (`decodesFlat`), which the
        // spread is made from.
        input.film = recipe.decodesFlat ? Film(.kodakPortra400) : defaults.film
        // From process version 8 sharpening comes after the film, so it doesn't change the spread.
        if recipe.sharpensItself { input.detail.sharpening = defaults.detail.sharpening }
        input.basic.highlights = defaults.basic.highlights
        input.basic.shadows = defaults.basic.shadows
        input.basic.texture = defaults.basic.texture
        input.basic.clarity = defaults.basic.clarity
        input.basic.dehaze = defaults.basic.dehaze
        input.basic.contrast = defaults.basic.contrast
        input.basic.whites = defaults.basic.whites
        input.basic.blacks = defaults.basic.blacks
        input.basic.vibrance = defaults.basic.vibrance
        input.basic.saturation = defaults.basic.saturation
        input.curve = defaults.curve
        input.layers = defaults.layers
        input.maskOverlay = defaults.maskOverlay
        input.selectiveColor = defaults.selectiveColor
        input.blackAndWhite = defaults.blackAndWhite
        input.look = defaults.look
        input.crop = defaults.crop
        input.vignette = defaults.vignette
        input.grain = defaults.grain
        return input
    }

    /// Sets a filter just made, that nothing has changed, to decode with `profile`.
    static func select(_ profile: CameraProfile, on filter: CIRAWFilter) {
        CameraProfiles(of: filter, readingDefaults: false).select(profile, on: filter, default: filter.decoderVersion)
    }

    /// Turns and flips `image`, then straightens and crops it, as `Crop` describes. The result
    /// starts at the origin.
    static func applyGeometry(_ crop: Crop, to image: CIImage) -> CIImage {
        // Core Image's y axis points up, so a clockwise turn on screen is a negative angle.
        var turn = CGAffineTransform(rotationAngle: -Double(crop.rotation) * .pi / 180)
        if crop.flipHorizontal { turn = turn.concatenating(CGAffineTransform(scaleX: -1, y: 1)) }
        if crop.flipVertical { turn = turn.concatenating(CGAffineTransform(scaleX: 1, y: -1)) }
        var turned = image.transformed(by: turn)
        turned = turned.transformed(by: CGAffineTransform(translationX: -turned.extent.minX, y: -turned.extent.minY))
        guard crop.width != 1 || crop.height != 1 || crop.x != 0 || crop.y != 0 || crop.angle != 0 else { return turned }

        let (w, h) = (turned.extent.width, turned.extent.height)
        // The crop's center, from a top-left origin to Core Image's bottom-left one.
        let center = CGPoint(x: (crop.x + crop.width / 2) * w, y: (1 - crop.y - crop.height / 2) * h)
        // Whole pixels, rounded down so the result never outgrows the size it was scaled to fit:
        // Core Image rounds a fractional crop outward, which would show an edge.
        let rect = CGRect(x: -(crop.width * w / 2).rounded(.down), y: -(crop.height * h / 2).rounded(.down),
                          width: max((crop.width * w).rounded(.down), 1), height: max((crop.height * h).rounded(.down), 1))
        // Clamped so the rectangle's edges, which may touch the photo's, don't blend with nothing.
        // Cropped last, at the origin, so the extent is exactly the rectangle's.
        return turned.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -center.x, y: -center.y)
                .concatenating(CGAffineTransform(rotationAngle: -crop.angle * .pi / 180))
                .concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY)))
            .cropped(to: CGRect(origin: .zero, size: rect.size))
    }

    public static let pixelFormat = MTLPixelFormat.bgra8Unorm
    public static let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    /// The `CIRAWFilter.scaleFactor` that fits the photo, cropped by `crop`, inside `targetSize`.
    /// `nativeSize` is the sensor's size before orientation, so portrait photos swap width and height.
    static func scaleFactor(
        nativeSize: CGSize,
        orientation: CGImagePropertyOrientation,
        crop: Crop? = nil,
        fitting targetSize: CGSize
    ) -> CGFloat {
        guard nativeSize.width > 0, nativeSize.height > 0 else { return 1 }
        let oriented = oriented(nativeSize, orientation)
        let shown = crop?.outputSize(of: oriented) ?? oriented
        guard shown.width > 0, shown.height > 0 else { return 1 }
        let scale = min(targetSize.width / shown.width, targetSize.height / shown.height)
        return min(max(scale, 0.01), 1)
    }

    static func oriented(_ nativeSize: CGSize, _ orientation: CGImagePropertyOrientation) -> CGSize {
        let quarterTurn: Set<CGImagePropertyOrientation> = [.left, .leftMirrored, .right, .rightMirrored]
        return quarterTurn.contains(orientation) ? CGSize(width: nativeSize.height, height: nativeSize.width) : nativeSize
    }
}

/// What a decode for `RAWRenderer.thumbnails(of:)` depends on: the settings the decoder takes
/// from the edit, and the scale. Two recipes with the same key decode alike.
struct ThumbnailDecode: Equatable, Sendable {
    /// A decode, as a bitmap and where its extent starts.
    struct Image: Sendable {
        let bitmap: CGImage
        let origin: CGPoint
    }

    let measured: EditRecipe
    let exposure: Double
    let decodesFlat: Bool
    let processVersion: Int
    let scale: CGFloat

    init(_ recipe: EditRecipe, scale: CGFloat) {
        measured = RAWRenderer.measuring(recipe)
        exposure = recipe.rendered.basic.exposure
        decodesFlat = recipe.rendered.decodesFlat
        // Sharpening and noise reduction move out of the decoder at process versions 8 and 10.
        processVersion = recipe.processVersion
        self.scale = scale
    }
}
