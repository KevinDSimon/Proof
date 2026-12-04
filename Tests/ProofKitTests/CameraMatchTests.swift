import CoreImage
import Foundation
import Testing
@testable import ProofKit

struct CameraMatchTests {
    /// A photo's brightness from 0.02 to 0.3 in linear light, as an underexposed scene.
    static let scene = (0..<2000).map { 0.02 + 0.28 * Double($0) / 1999 }

    /// `scene` at `stops`, clipped at white, encoded with sRGB's curve as a display shows it.
    static func rendered(_ scene: [Double], at stops: Double) -> [Double] {
        scene.map { value in
            let linear = min(value * pow(2, stops), 1)
            return linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
        }
    }

    @Test("The match finds the Exposure at which the photo's middle tones are as bright as the preview's")
    func findsExposure() throws {
        let preview = Self.rendered(Self.scene, at: 0.7)
        let stops = try CameraMatch.exposure(preview: preview, previewAspect: 1.5, photoAspect: 1.5) {
            Self.rendered(Self.scene, at: $0)
        }
        #expect(abs(stops - 0.7) <= 0.01)
        let darker = try CameraMatch.exposure(preview: Self.rendered(Self.scene, at: -1.2), previewAspect: 1.5,
                                              photoAspect: 1.5) { Self.rendered(Self.scene, at: $0) }
        #expect(abs(darker + 1.2) <= 0.01)
    }

    @Test("A preview framed differently, with too few middle tones, or more than 3 stops away is refused")
    func refusals() {
        let render = { (stops: Double) in Self.rendered(Self.scene, at: stops) }
        #expect(throws: CameraMatch.Refusal.framing) {
            try CameraMatch.exposure(preview: Self.rendered(Self.scene, at: 0), previewAspect: 16 / 9.0,
                                     photoAspect: 1.5, render: render)
        }
        #expect(throws: CameraMatch.Refusal.fewMidtones) {
            try CameraMatch.exposure(preview: [Double](repeating: 0.99, count: 500), previewAspect: 1.5,
                                     photoAspect: 1.5, render: render)
        }
        #expect(throws: CameraMatch.Refusal.outOfRange) {
            try CameraMatch.exposure(preview: Self.rendered(Self.scene, at: -4), previewAspect: 1.5,
                                     photoAspect: 1.5, render: render)
        }
        #expect(CameraMatch.Refusal.noPreview.message == "This photo has no camera preview to match.")
    }

    @Test("A match that raises Exposure stops before it adds more than a percentage point of near white")
    func limitsNearWhite() throws {
        // A tenth of the photo is a bright area that burns out a stop before the rest matches.
        let scene = Self.scene + [Double](repeating: 0.45, count: 222)
        let preview = Self.rendered(Self.scene, at: 2)
        let stops = try CameraMatch.exposure(preview: preview, previewAspect: 1.5, photoAspect: 1.5) {
            Self.rendered(scene, at: $0)
        }
        // The bright area reaches near white, 0.97 encoded, at about 0.93 linear.
        let burnsOut = log2(0.935 / 0.45)
        #expect(stops < 2)
        #expect(abs(stops - burnsOut) <= 0.05, "\(stops)")
    }

    @Test("Choosing a film meters Center-weighted for a fresh photo, and Camera again for another stock while on Camera")
    func meteringOnChoosingFilm() {
        let fresh = EditRecipe()
        #expect(fresh.metering(onChoosing: .kodakPortra400) == .default)
        #expect(fresh.metering(onChoosing: nil) == nil)
        var camera = EditRecipe()
        camera.film = Film.choosing(.kodakPortra400, after: nil)
        camera.basic.setMetered(0.4, by: .camera)
        #expect(camera.metering(onChoosing: .kodakGold200) == .camera)
        #expect(camera.metering(onChoosing: .kodakPortra400) == nil)
        #expect(camera.metering(onChoosing: nil) == nil)
        var matrix = camera
        matrix.basic.setMetered(0.4, by: .matrix)
        #expect(matrix.metering(onChoosing: .kodakGold200) == nil)
    }

    @Test("With Auto off, choosing a stock meters for a photo without a film whatever its Exposure, and for a film at Exposure 0")
    func meteringOnChangingUnmeteredFilm() {
        let filmed = EditRecipe(film: Film(.kodakPortra160))
        #expect(filmed.metering(onChoosing: .kodakPortra400) == .default)
        var turnedOff = filmed
        turnedOff.basic.setMetered(0.8, by: .centerWeighted)
        turnedOff.basic.exposure = 0
        turnedOff.basic.metering = nil
        #expect(turnedOff.metering(onChoosing: .kodakGold200) == .default)
        // An Exposure set without a film, by hand or by Auto Tone, doesn't fit the film's decode (#447)...
        let noFilm = EditRecipe.exposure(0.7)
        #expect(noFilm.metering(onChoosing: .kodakGold200) == .default)
        // ...but one set for a film fits the next, and stays.
        var byHand = filmed
        byHand.basic.exposure = 0.3
        #expect(byHand.metering(onChoosing: .kodakGold200) == nil)
        #expect(byHand.metering(onChoosing: .kodakPortra160) == nil)
    }

    @Test("Camera is saved as \"camera\" and read back")
    func savesCamera() throws {
        var recipe = EditRecipe()
        recipe.basic.setMetered(-0.4, by: .camera)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        #expect((written?["basic"] as? [String: Any])?["metering"] as? String == "camera")
        let read = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(read.basic.metering == .camera && read.basic.exposure == -0.4)
    }

    @Test("A JPEG with no edits matches itself at about Exposure 0, the same each time")
    func sampleJPEGMatchesItself() async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(ExposureMeteringTests.sampleJPEG)
        let stops = try await renderer.meteredExposure(recipe: EditRecipe(), metering: .camera)
        #expect(abs(stops) <= 0.1, "\(stops)")
        #expect(try await renderer.meteredExposure(recipe: EditRecipe(), metering: .camera) == stops)
    }

    @Test("Through a film, the match lands where the decoder's own Exposure is as bright as the preview")
    func sampleJPEGThroughFilm() async throws {
        try await Self.checkMatch(of: ExposureMeteringTests.sampleJPEG, isRAW: false, stock: .kodakPortra400)
    }

    @Test("On a real RAW photo, the match through a film or none lands where its preview's brightness is",
          .enabled(if: sampleDNG != nil))
    func sampleDNGMatches() async throws {
        let url = try #require(sampleDNG)
        for stock in [nil, FilmStock.kodakPortra400, .fujifilmPro400H] {
            try await Self.checkMatch(of: url, isRAW: true, stock: stock)
        }
    }

    /// Matches `url` through `stock`, then renders it with the Exposure set as the slider sets it,
    /// not the search's gain, and compares its middle tones with the preview's.
    static func checkMatch(of url: URL, isRAW: Bool, stock: FilmStock?) async throws {
        let renderer = try RAWRenderer()
        try await renderer.open(url)
        var recipe = EditRecipe()
        recipe.film = stock.map { Film.choosing($0, after: nil) }
        let stops = try await renderer.meteredExposure(recipe: recipe, metering: .camera)
        #expect(abs(stops) < CameraMatch.range)
        recipe.basic.setMetered(stops, by: .camera)
        let photo = try await renderer.render(fitting: CGSize(width: 256, height: 256), recipe: recipe)
        let image = try #require(CIImage(mtlTexture: photo.texture, options: [.colorSpace: RAWRenderer.colorSpace]))
        let rendered = try #require(CIContext().createCGImage(image, from: image.extent))
        let preview = try #require(CameraMatch.preview(of: url, isRAW: isRAW))
        let matched = try #require(CameraMatch.brightness(of: rendered)).values
        let target = try #require(CameraMatch.brightness(of: preview)).values
        let difference = zip(CameraMatch.quantiles(of: matched), CameraMatch.quantiles(of: target))
            .map { $0 - $1 }.reduce(0, +) / Double(CameraMatch.quantiles.count)
        print("Camera match of \(url.lastPathComponent) through \(stock?.rawValue ?? "no film"): \(stops), off by \(difference)")
        #expect(abs(difference) < 0.02, "\(stock?.rawValue ?? "no film"): \(difference)")
    }
}
