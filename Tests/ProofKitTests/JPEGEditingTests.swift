import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ProofKit

/// JPEG and HEIC photos open, edit, save and export through the same pipeline as RAW (#239).
/// `Samples/sample.jpg` is small enough to commit, so these run without `PROOF_SAMPLE_DNG`.
///
/// To record `References/jpeg-edited.png` again after an intended change, run
/// `PROOF_RECORD_REFERENCES=1 swift test --filter JPEGEditingTests`.
struct JPEGEditingTests {
    static let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Samples/sample.jpg")
    static let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("References/jpeg-edited.png")
    static let size = CGSize(width: 400, height: 400)
    static let isRecording = ProcessInfo.processInfo.environment["PROOF_RECORD_REFERENCES"] == "1"
    /// The iOS simulator renders on a software GPU whose pixels differ from a device's by more
    /// than these comparisons allow, so they run only on a real GPU.
    static let comparesPixels: Bool = {
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }()

    @Test("An unedited JPEG renders as the file looks", .enabled(if: comparesPixels))
    func unedited() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(Self.sample)
        let rendered = try await image(renderer.render(fitting: Self.size))
        let file = try #require(CIImage(contentsOf: Self.sample))
        #expect(rendered.extent == file.extent)
        #expect(largestDifference(pixels(rendered), pixels(file)) <= 2)
    }

    @Test("A HEIC opens and renders as the file looks", .enabled(if: comparesPixels))
    func heic() async throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("IMG.HEIC")
        try write(Self.sample, to: url, type: .heic)
        let renderer = try RAWRenderer()
        try await renderer.open(url)
        let rendered = try await image(renderer.render(fitting: Self.size))
        let file = try #require(CIImage(contentsOf: url))
        #expect(rendered.extent == file.extent)
        #expect(largestDifference(pixels(rendered), pixels(file)) <= 2)
    }

    @Test("A JPEG turned by its orientation tag renders upright")
    func orientation() async throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("IMG.JPG")
        try write(Self.sample, to: url, type: .jpeg, orientation: .right)
        let renderer = try RAWRenderer()
        try await renderer.open(url)
        let photo = try await renderer.render(fitting: Self.size)
        #expect(photo.photoSize == CGSize(width: 266, height: 400))
    }

    @Test("White balance starts near 5000 K and is relative to the photo; exposure brightens it")
    func whiteBalanceAndExposure() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(Self.sample)
        let profiles = try #require(CameraProfiles.of(Self.sample))
        let asShot = try #require(profiles.defaults(for: EditRecipe().profile)?.asShot)
        #expect(abs(asShot.temperature - 5000) < 100)
        #expect(!profiles.offersChoice)
        let neutral = try await mean(renderer.render(fitting: Self.size))

        var warmer = EditRecipe()
        warmer.basic.temperature = 6500
        let warm = try await mean(renderer.render(fitting: Self.size, recipe: warmer))
        #expect(warm.x / warm.z > neutral.x / neutral.z)

        let bright = try await mean(renderer.render(fitting: Self.size, recipe: .exposure(1)))
        #expect(bright.y > neutral.y * 1.3)
    }

    @Test("An edited JPEG matches its reference render", .enabled(if: comparesPixels && !isRecording))
    func matchesReference() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(Self.sample)
        let rendered = try await image(renderer.render(fitting: Self.size, recipe: ReferenceRenderTests.edited))
        let expected = try #require(CIImage(contentsOf: Self.reference))
        #expect(rendered.extent == expected.extent)
        guard rendered.extent == expected.extent else { return }
        // Unlike the RAW references, this one runs in CI, whose virtual GPU puts about 0.2% of
        // channels up to 8 steps off where a Mac's GPU stays within 2. A change to the pipeline
        // moves far more than 1%.
        let differences = zip(pixels(rendered), pixels(expected)).map { abs(Int($0) - Int($1)) }
        let largest = differences.max() ?? 0
        let share = Double(differences.filter { $0 > ReferenceRenderTests.tolerance }.count) / Double(differences.count)
        #expect(largest <= 10, "a channel differs by \(largest) steps")
        #expect(share < 0.01,"\(share * 100)% of channels differ by more than \(ReferenceRenderTests.tolerance) steps")
    }

    @Test("Record the JPEG reference render", .enabled(if: isRecording))
    func record() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(Self.sample)
        let rendered = try await image(renderer.render(fitting: Self.size, recipe: ReferenceRenderTests.edited))
        try CIContext().writePNGRepresentation(of: rendered, to: Self.reference, format: .RGBA8,
                                               colorSpace: RAWRenderer.colorSpace)
    }

    @Test("An edit saves to <name>.<extension>.proof beside the JPEG and leaves the JPEG as it was")
    func savesSidecar() throws {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent("IMG.JPG")
        try FileManager.default.copyItem(at: Self.sample, to: url)
        let original = try Data(contentsOf: url)
        try Sidecar.save(.exposure(0.5), for: url, over: nil)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("IMG.JPG.proof").path))
        #expect(try Sidecar.read(for: url)?.recipe == .exposure(0.5))
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("A JPEG exports at the size asked for")
    func exports() async throws {
        let settings = ExportSettings(size: .longEdge, longEdge: 200, colorSpace: .displayP3)
        let exported = try await RAWRenderer().export(Self.sample, recipe: .exposure(0.5), lut: nil, settings: settings)
        #expect(max(exported.width, exported.height) == 200)
    }

    @Test("A JPEG takes no camera crop or perspective from its metadata")
    func noCameraSettings() {
        #expect(CameraSettings(contentsOf: Self.sample) == CameraSettings())
    }

    @Test("JPEG and HEIC photos open in Edit, and only a RAW starts a stack")
    func editableAndStacks() {
        let folder = FileReference(locationID: UUID(), relativePath: [])
        for name in ["IMG.DNG", "IMG.JPG", "IMG.jpeg", "IMG.HEIC", "IMG.heif"] {
            #expect(PhotoReference(folder: folder, name: name).isEditable, "\(name)")
        }
        #expect(PhotoReference(folder: folder, name: "IMG.DNG").isRAW)
        #expect(!PhotoReference(folder: folder, name: "IMG.JPG").isRAW)
    }

    @Test("A JPEG's white balance menu lists only As Shot, Auto and Custom")
    func whiteBalanceMenu() {
        #expect(WhiteBalancePreset.menu(showing: .asShot, isRAW: false) == [.asShot, .auto])
        #expect(WhiteBalancePreset.menu(showing: .custom, isRAW: false) == [.asShot, .auto, .custom])
        #expect(WhiteBalancePreset.menu(showing: .asShot) == WhiteBalancePreset.allCases.filter { $0 != .custom })
    }

    @Test("The iPhone sheets leave out the profile, sharpening and noise reduction for a JPEG")
    func phoneSheets() {
        let recipe = EditRecipe()
        let basic = PhoneToolSection.basic.groups(in: recipe, range: .red, isRAW: false)
        #expect(!basic.contains { $0.controls.contains(.profile) })
        let detail = PhoneToolSection.detail.groups(in: recipe, range: .red, isRAW: false)
        #expect(detail.map(\.title) == ["Presence", "Lens Corrections"])
        #expect(PhoneToolSection.detail.groups(in: recipe, range: .red).count == 4)
    }

    // MARK: - Helpers

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ source: URL, to url: URL, type: UTType,
                       orientation: CGImagePropertyOrientation = .up) throws {
        let image = try #require(CGImageSourceCreateWithURL(source as CFURL, nil)
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func image(_ photo: RenderedPhoto) throws -> CIImage {
        try #require(CIImage(mtlTexture: photo.texture, options: [.colorSpace: RAWRenderer.colorSpace]))
    }

    private func pixels(_ image: CIImage) -> [UInt8] {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        CIContext().render(image, toBitmap: &bytes, rowBytes: width * 4, bounds: image.extent,
                           format: .RGBA8, colorSpace: RAWRenderer.colorSpace)
        return bytes
    }

    private func mean(_ photo: RenderedPhoto) throws -> SIMD3<Double> {
        let bytes = pixels(try image(photo))
        var sum = SIMD3<Double>()
        for index in stride(from: 0, to: bytes.count, by: 4) {
            sum += SIMD3(Double(bytes[index]), Double(bytes[index + 1]), Double(bytes[index + 2]))
        }
        return sum / Double(bytes.count / 4)
    }

    private func largestDifference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        zip(a, b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) }
    }
}
