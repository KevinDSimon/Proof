import CoreImage
import Metal

/// Renders the small whole-photo maps that Highlights and Shadows, Clarity and Dehaze build, once,
/// before the full-size render that reads them. Core Image splits a render that needs more than
/// its memory limit into parts, and each part built every map again from the whole photo above
/// it: on iPad and iPhone, which keep Core Image's default limit, a full-size export of an edit
/// with those sliders took minutes (#413). A baked map is a texture, so a part reads it instead.
/// Export on iPad and iPhone bakes, and so do zoomed regions, which keep the maps in `store` for
/// the next region of the same edit. The canvas's fit render runs in one part, and so does a Mac
/// export, with its memory target (decision 0069); there a bake only renders everything above the
/// map again, which made an edit with a film 2–4 times slower.
struct MapBaker {
    let context: CIContext
    let device: MTLDevice
    /// The maps of an earlier render of the same edit at the same scale, given back in the order
    /// they were baked, or kept for the next.
    var store: BakedMaps? = nil

    /// `map`, which starts at the origin, rendered into a texture in the working space with full
    /// floats: with half floats, Dehaze's haze color, which every pixel is measured against,
    /// moved most of a photo by a level or two. `map` itself when it can't be rendered, so a
    /// failure costs only time.
    func bake(_ map: CIImage) -> CIImage {
        if let store {
            if let kept = store.next() { return kept }
            let baked = render(map)
            store.keep(baked)
            return baked
        }
        return render(map)
    }

    private func render(_ map: CIImage) -> CIImage {
        let extent = map.extent
        guard extent.origin == .zero, extent == extent.integral, extent.width >= 1, extent.height >= 1 else { return map }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: Int(extent.width),
                                                                  height: Int(extent.height), mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return map }
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: nil)
        destination.colorSpace = Self.workingSpace
        guard (try? context.startTask(toRender: map, to: destination).waitUntilCompleted()) != nil,
              let baked = CIImage(mtlTexture: texture, options: [.colorSpace: Self.workingSpace])
        else { return map }
        return baked
    }

    private static let workingSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
}

/// The whole-photo maps baked for a zoomed region. A region at 100% cut from a 60 MP photo built
/// them from the whole photo at full size each time, 4–7 s on an M2, so a pan past the region's
/// margin waited that long again (#282). Kept for one edit at one scale; an edit builds its maps
/// in the same order each time, so they're given back in that order.
final class BakedMaps {
    struct Key: Equatable {
        let recipe: EditRecipe
        let scale: CGFloat
    }

    private var key: Key?
    private var maps: [CIImage] = []
    private var given = 0

    /// Starts a render of `key`: keeps the maps if it's the edit and scale they were baked for.
    func begin(_ key: Key) {
        if key != self.key {
            self.key = key
            maps = []
        }
        given = 0
    }

    func clear() {
        key = nil
        maps = []
        given = 0
    }

    fileprivate func next() -> CIImage? {
        guard given < maps.count else { return nil }
        defer { given += 1 }
        return maps[given]
    }

    fileprivate func keep(_ map: CIImage) {
        maps.append(map)
        given = maps.count
    }
}

extension Optional where Wrapped == MapBaker {
    /// `map` baked, or as it is without a baker.
    func bake(_ map: CIImage) -> CIImage { self?.bake(map) ?? map }
}
