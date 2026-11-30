import CoreImage
import Foundation
import ImageIO
import Testing
@testable import ProofKit

struct LensCorrectionsTests {
    @Test("Without its own setting an edit follows the decoder's default, and a photo without a profile never gets one")
    func appliesProfile() {
        let onByDefault = CameraLens(hasProfile: true, profileIsOnByDefault: true)
        let offByDefault = CameraLens(hasProfile: true, profileIsOnByDefault: false)
        let none = CameraLens(name: "Summicron-M 1:2/35 ASPH.")

        let version = EditRecipe.currentProcessVersion
        #expect(LensCorrections().appliesProfile(for: onByDefault, processVersion: version))
        #expect(!LensCorrections().appliesProfile(for: offByDefault, processVersion: version))
        #expect(!LensCorrections(profile: false).appliesProfile(for: onByDefault, processVersion: version))
        #expect(LensCorrections(profile: true).appliesProfile(for: offByDefault, processVersion: version))
        #expect(!LensCorrections(profile: true).appliesProfile(for: none, processVersion: version))
    }

    @Test("The camera's corrections apply by default from process version 3, and only where it asks before that")
    func appliesEmbeddedCorrections() {
        let sony = CameraLens(name: "FE 16-35mm F4 ZA OSS", embedded: EmbeddedLensCorrection(distortion: [0, -700]))
        #expect(sony.hasAnyProfile && !sony.hasProfile)
        #expect(LensCorrections().appliesProfile(for: sony, processVersion: 3))
        #expect(!LensCorrections(profile: false).appliesProfile(for: sony, processVersion: 3))
        // An edit saved at 2 rendered without them, and still does unless the switch was turned on.
        #expect(!LensCorrections().appliesProfile(for: sony, processVersion: 2))
        #expect(LensCorrections(profile: true).appliesProfile(for: sony, processVersion: 2))
        #expect(EditRecipe().processVersion >= CameraLens.embeddedProcessVersion)
    }

    @Test("An edit saved at process version 2 keeps it, so a Sony photo renders without the camera's corrections until they're turned on")
    func migratesProcessVersion2() throws {
        let old = #"{"formatVersion": 3, "processVersion": 2, "lens": {"profile": null}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.processVersion == 2)
        let sony = CameraLens(embedded: EmbeddedLensCorrection(distortion: [0, -700]))
        #expect(!recipe.lens.appliesProfile(for: sony, processVersion: recipe.processVersion))
        let saved = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(recipe))
        #expect(saved.processVersion == 2 && saved.lens.profile == nil)

        var turnedOn = recipe
        turnedOn.lens.profile = true
        let reread = try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(turnedOn))
        #expect(reread.lens.appliesProfile(for: sony, processVersion: reread.processVersion))
    }

    @Test("Apple's profile wins over the camera's corrections, so the two are never applied together")
    func appleWins() {
        var lens = CameraLens(hasProfile: true, profileIsOnByDefault: false, embedded: EmbeddedLensCorrection(vignetting: [0, 8192]))
        #expect(lens.embedded == nil)
        #expect(!LensCorrections().appliesProfile(for: lens, processVersion: 3))
        lens.hasProfile = false
        #expect(lens.embedded == EmbeddedLensCorrection(vignetting: [0, 8192]))
    }

    @Test("A file saved before Lens Corrections keeps the decoder's default and stays neutral; a setting survives a round trip")
    func migratesWithoutLens() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "basic": {"dehaze": 0}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.lens == LensCorrections(profile: nil))
        #expect(recipe.isNeutralButProfile)
        #expect(recipe.processVersion == 1)

        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let lens = try #require(written?["lens"] as? [String: Any])
        #expect(lens["profile"] is NSNull)

        var edited = recipe
        edited.lens.profile = false
        #expect(!edited.isNeutral)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)
    }

    @Test("A lens setting saved before manual corrections has none; manual corrections survive a round trip and write null when off")
    func migratesWithoutManual() throws {
        let old = #"{"formatVersion": 3, "processVersion": 1, "lens": {"profile": null, "chromaticAberration": {"red": 1.001, "blue": 0.999}}}"#
        let recipe = try JSONDecoder().decode(EditRecipe.self, from: Data(old.utf8))
        #expect(recipe.lens.distortion == nil)
        #expect(recipe.lens.vignetting == nil)
        #expect(recipe.processVersion == 1)

        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(recipe)) as? [String: Any]
        let lens = try #require(written?["lens"] as? [String: Any])
        #expect(lens["distortion"] is NSNull)
        #expect(lens["vignetting"] is NSNull)

        var edited = EditRecipe()
        edited.lens.distortion = 12
        edited.lens.vignetting = LensVignetting(amount: 40, midpoint: 30)
        #expect(!edited.isNeutral)
        #expect(try JSONDecoder().decode(EditRecipe.self, from: JSONEncoder().encode(edited)) == edited)
        #expect(LensCorrections(distortion: 0, vignetting: LensVignetting(amount: 0, midpoint: 20)).isNeutral)
    }

    @Test("Show Original keeps the lens corrections, so it frames the same picture")
    func originalKeepsLens() {
        var recipe = EditRecipe()
        recipe.basic.exposure = 1
        recipe.lens.profile = false
        #expect(recipe.original.lens == recipe.lens)
        #expect(recipe.original.basic.isNeutral)
    }

    @Test("The lens name comes from the EXIF lens model, then the auxiliary one; a blank name is none")
    func readsName() {
        let exif: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifLensModel: " Summicron-M 1:2/50 "]]
        #expect(CameraLens.name(in: exif) == "Summicron-M 1:2/50")
        let aux: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifLensModel: ""],
                                    kCGImagePropertyExifAuxDictionary: [kCGImagePropertyExifAuxLensModel: "Super-Elmar-M 1:3.4/21 ASPH."]]
        #expect(CameraLens.name(in: aux) == "Super-Elmar-M 1:3.4/21 ASPH.")
        #expect(CameraLens.name(in: [:]) == nil)
    }

    /// RAW files can't be committed, so this runs only when `PROOF_SAMPLE_DNG` names one.
    @Test("A real RAW photo's lens is read, and a photo without a profile renders the same with it turned on",
          .enabled(if: sampleDNG != nil))
    func sampleLens() async throws {
        let url = try #require(sampleDNG)
        let lens = try #require(CameraLens.of(url))
        #expect(lens.name != nil)
        guard !lens.hasProfile else { return }

        let renderer = try RAWRenderer()
        func pixels(_ recipe: EditRecipe) async throws -> Data? {
            try await renderer.thumbnail(of: url, recipe: recipe, maxPixelSize: 300).dataProvider?.data as Data?
        }
        let plain = try await pixels(EditRecipe())
        #expect(plain != nil)
        #expect(try await pixels(EditRecipe(lens: LensCorrections(profile: true))) == plain)
    }
}
