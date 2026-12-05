import CoreImage
import Metal

/// Renders the small whole-photo maps that Highlights and Shadows, Clarity and Dehaze build, once,
/// before the full-size render that reads them. Core Image splits a render that needs more than
/// its memory limit into parts, and each part built every map again from the whole photo above
/// it: on iPad and iPhone, which keep Core Image's default limit, a full-size export of an edit
/// with those sliders took minutes (#413). A baked map is a texture, so a part reads it instead.
/// Only export on iPad and iPhone bakes. The canvas renders in one part, and so does a Mac export,
/// with its memory target (decision 0069); there a bake only renders everything above the map
/// again, which made an edit with a film 2–4 times slower.
struct MapBaker {
    let context: CIContext
    let device: MTLDevice

    /// `map`, which starts at the origin, rendered into a texture in the working space with full
    /// floats: with half floats, Dehaze's haze color, which every pixel is measured against,
    /// moved most of a photo by a level or two. `map` itself when it can't be rendered, so a
    /// failure costs only time.
    func bake(_ map: CIImage) -> CIImage {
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

extension Optional where Wrapped == MapBaker {
    /// `map` baked, or as it is without a baker.
    func bake(_ map: CIImage) -> CIImage { self?.bake(map) ?? map }
}
