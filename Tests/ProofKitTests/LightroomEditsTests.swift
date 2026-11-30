import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ProofKit

private let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Samples")

/// A Lightroom Classic sidecar for DSC00166.ARW, written by hand in the layout Lightroom Classic
/// 15 writes (attributes on one `rdf:Description`, tone curves as `rdf:Seq`), until one saved by
/// Lightroom replaces it (#373).
private let lightroomXMP = try! String(contentsOf: samples.appendingPathComponent("lightroom-edited.xmp"), encoding: .utf8)

private func edits(_ xmp: String = lightroomXMP, isRAW: Bool = true, fileName: String = "DSC00166.ARW",
                   orientation: Int = 1) throws -> Result<LightroomEdits, LightroomEdits.Skipped> {
    let metadata = try #require(CGImageMetadataCreateFromXMPData(Data(xmp.utf8) as CFData))
    return LightroomEdits.edits(in: metadata, isRAW: isRAW, fileName: fileName, fileOrientation: orientation)
}

private func imported(_ xmp: String = lightroomXMP, isRAW: Bool = true, fileName: String = "DSC00166.ARW",
                      orientation: Int = 1) throws -> LightroomEdits {
    try edits(xmp, isRAW: isRAW, fileName: fileName, orientation: orientation).get()
}

/// The sample with one attribute changed, added when it isn't there.
private func setting(_ name: String, to value: String, in xmp: String = lightroomXMP) -> String {
    let pattern = #"crs:\#(name)="[^"]*""#
    if xmp.range(of: pattern, options: .regularExpression) != nil {
        return xmp.replacingOccurrences(of: pattern, with: #"crs:\#(name)="\#(value)""#, options: .regularExpression)
    }
    return xmp.replacingOccurrences(of: #"crs:HasSettings="True""#, with: #"crs:HasSettings="True" crs:\#(name)="\#(value)""#)
}

struct LightroomEditsTests {
    @Test("Basic panel values copy across on the same scales")
    func basic() throws {
        let basic = try imported().basic
        #expect(basic.exposure == 0.35)
        #expect(basic.contrast == 12)
        #expect(basic.highlights == -45)
        #expect(basic.shadows == 30)
        #expect(basic.whites == 8)
        #expect(basic.blacks == -14)
        #expect(basic.texture == 10)
        #expect(basic.clarity == 15)
        #expect(basic.dehaze == 5)
        #expect(basic.vibrance == 20)
        #expect(basic.saturation == -5)
    }

    @Test("A custom white balance on a RAW file keeps its Kelvin and tint")
    func customWhiteBalance() throws {
        let basic = try imported().basic
        #expect(basic.whiteBalance == .custom)
        #expect(basic.temperature == 5150)
        #expect(basic.tint == 8)
    }

    @Test("As Shot keeps the camera's white balance")
    func asShotWhiteBalance() throws {
        let basic = try imported(setting("WhiteBalance", to: "As Shot")).basic
        #expect(basic.whiteBalance == .asShot)
        #expect(basic.temperature == nil)
        #expect(basic.tint == nil)
    }

    @Test("A white balance preset keeps Lightroom's values under the preset's name")
    func presetWhiteBalance() throws {
        let basic = try imported(setting("WhiteBalance", to: "Daylight")).basic
        #expect(basic.whiteBalance == .daylight)
        #expect(basic.temperature == 5150)
        #expect(basic.tint == 8)
        #expect(try imported(setting("WhiteBalance", to: "Auto")).basic.whiteBalance == .auto)
    }

    @Test("A JPEG's relative white balance isn't imported and counts as left out")
    func jpegWhiteBalance() throws {
        var xmp = setting("RawFileName", to: "IMG_0001.JPG")
        xmp = setting("IncrementalTemperature", to: "+12", in: xmp)
        let jpeg = try imported(xmp, isRAW: false, fileName: "IMG_0001.JPG")
        #expect(jpeg.basic.whiteBalance == .asShot)
        #expect(jpeg.basic.temperature == nil)
        #expect(jpeg.leftOut)
        #expect(try imported(setting("RawFileName", to: "IMG_0001.JPG"), isRAW: false, fileName: "IMG_0001.JPG").leftOut == false)
    }

    @Test("Values beyond Proof's ranges are clamped")
    func clamped() throws {
        #expect(try imported(setting("Exposure2012", to: "+6.00")).basic.exposure == 5)
        #expect(try imported(setting("Temperature", to: "60000")).basic.temperature == 50000)
    }

    @Test("Color Mixer hue, saturation and luminance become each range's hue, saturation and brightness")
    func colorMixer() throws {
        let color = try imported().selectiveColor
        #expect(color[.orange] == ColorRangeAdjustment(hue: -6, saturation: -12, brightness: 8))
        #expect(color[.green] == ColorRangeAdjustment(hue: 18, saturation: -30, brightness: 0))
        #expect(color[.blue] == ColorRangeAdjustment(hue: -10, saturation: 15, brightness: -20))
        #expect(color[.red].isNeutral)
        #expect(color[.magenta].isNeutral)
    }

    @Test("Black & White takes Lightroom's red, green and blue mix")
    func blackAndWhite() throws {
        var xmp = setting("ConvertToGrayscale", to: "True")
        xmp = setting("GrayMixerRed", to: "+20", in: xmp)
        xmp = setting("GrayMixerGreen", to: "-10", in: xmp)
        xmp = setting("GrayMixerBlue", to: "-30", in: xmp)
        let edits = try imported(xmp)
        #expect(edits.blackAndWhite == BlackAndWhite(isOn: true, red: 20, green: -10, blue: -30))
        #expect(!edits.leftOut)
        #expect(try imported(setting("GrayMixerOrange", to: "+15", in: xmp)).leftOut)
        #expect(try imported().blackAndWhite.isOn == false)
    }

    @Test("Tone curve points from 0 to 255 become points from 0 to 1")
    func toneCurve() throws {
        let curve = try imported().curve
        #expect(curve.rgb == [CurvePoint(0, 0), CurvePoint(64 / 255, 56 / 255), CurvePoint(192 / 255, 204 / 255), CurvePoint(1, 1)])
        #expect(curve.red == ToneCurve.identity)
        #expect(curve.blue == [CurvePoint(0, 10 / 255), CurvePoint(1, 240 / 255)])
        #expect(curve.levels == ChannelLevels())
    }

    @Test("A crop's edges and angle become Proof's rectangle and straighten")
    func crop() throws {
        let crop = try #require(try imported().crop ?? nil)
        #expect(abs(crop.x - 0.1) < 1e-9)
        #expect(abs(crop.y - 0.05) < 1e-9)
        #expect(abs(crop.width - 0.7) < 1e-9)
        #expect(abs(crop.height - 0.9) < 1e-9)
        #expect(crop.angle == -1.5)
        #expect(crop.rotation == 0)
    }

    @Test("Crop edges are measured in the photo as stored, before a portrait photo's orientation turns it")
    func portraitCrop() throws {
        let xmp = lightroomXMP.replacingOccurrences(of: #"tiff:Orientation="1""#, with: #"tiff:Orientation="6""#)
        let crop = try #require(try imported(xmp, orientation: 6).crop ?? nil)
        // Stored top 0.05 to bottom 0.95 runs across the turned photo, right to left.
        #expect(abs(crop.x - 0.05) < 1e-9)
        #expect(abs(crop.width - 0.9) < 1e-9)
        #expect(abs(crop.y - 0.1) < 1e-9)
        #expect(abs(crop.height - 0.7) < 1e-9)
        #expect(crop.rotation == 0)
    }

    @Test("A quarter turn made in Lightroom becomes Proof's rotation")
    func turnedInLightroom() throws {
        let xmp = lightroomXMP.replacingOccurrences(of: #"tiff:Orientation="1""#, with: #"tiff:Orientation="6""#)
        #expect(try #require(try imported(xmp).crop ?? nil).rotation == 90)
    }

    @Test("No crop in Lightroom removes the crop; no crop tags keep the photo's own")
    func noCrop() throws {
        let uncropped = try imported(setting("HasCrop", to: "False"))
        #expect(uncropped.crop == .some(nil))
        let cameraCrop = Crop(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        #expect(uncropped.recipe(from: EditRecipe(crop: cameraCrop)).crop == nil)
        let silent = try imported(lightroomXMP.replacingOccurrences(of: #"crs:HasCrop="True""#, with: ""))
        #expect(silent.crop == nil)
        #expect(silent.recipe(from: EditRecipe(crop: cameraCrop)).crop == cameraCrop)
    }

    @Test("Settings left at their defaults don't count as left out")
    func nothingLeftOut() throws {
        #expect(try imported().leftOut == false)
    }

    @Test("Masks, Color Grading, spot removal and other profiles count as left out", arguments: [
        ("ColorGradeMidtoneSat", "+25"), ("ParametricShadows", "+10"), ("CameraProfile", "Camera Neutral"),
        ("PostCropVignetteAmount", "-20"), ("LensProfileEnable", "1"), ("PerspectiveScale", "90"),
    ])
    func leftOut(name: String, value: String) throws {
        #expect(try imported(setting(name, to: value)).leftOut)
    }

    @Test("A mask or spot removal counts as left out whatever it holds")
    func masksLeftOut() throws {
        let masked = lightroomXMP.replacingOccurrences(of: "<crs:Look>", with: """
            <crs:RetouchAreas><rdf:Seq><rdf:li><rdf:Description crs:SpotType="heal"/></rdf:li></rdf:Seq></crs:RetouchAreas>
            <crs:Look>
            """)
        #expect(try imported(masked).leftOut)
    }

    @Test("A creative profile counts as left out; Adobe Color doesn't")
    func creativeProfile() throws {
        #expect(try imported().leftOut == false)
        #expect(try imported(lightroomXMP.replacingOccurrences(of: #"crs:Name="Adobe Color""#, with: #"crs:Name="Vintage 02""#)).leftOut)
    }

    @Test("Edits from process version 2010 or earlier are skipped")
    func oldProcessVersion() throws {
        #expect(try edits(setting("ProcessVersion", to: "5.7")) == .failure(.oldProcessVersion))
        #expect(try edits(setting("ProcessVersion", to: "6.7")).get().basic.exposure == 0.35)
    }

    @Test("A camera's own crs: tags aren't Lightroom edits")
    func cameraTags() throws {
        let leica = try String(contentsOf: samples.appendingPathComponent("leica-m11-perspective.xmp"), encoding: .utf8)
        #expect(try edits(leica, fileName: "L1000725.DNG") == .failure(.noEdits))
    }

    @Test("A JPEG exported from Lightroom is skipped, since its edits are applied already")
    func export() throws {
        #expect(try edits(isRAW: false, fileName: "DSC00166.jpg") == .failure(.export))
    }

    @Test("The recipe takes Lightroom's Basic, color, curve and crop over the edit the photo opens with")
    func recipe() throws {
        var base = EditRecipe()
        base.basic.exposure = 2
        base.vignette.amount = -30
        let recipe = try imported().recipe(from: base)
        #expect(recipe.basic.exposure == 0.35)
        #expect(recipe.vignette.amount == -30)
        #expect(recipe.selectiveColor[.green].hue == 18)
        #expect(recipe.processVersion == EditRecipe.currentProcessVersion)
    }

    @Test("A RAW photo's edits are read from its .xmp sidecar")
    func readsSidecar() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("DSC00166.ARW")
        try Data("not a real raw file".utf8).write(to: photo)
        #expect(LightroomEdits.read(for: photo) == .failure(.noEdits))
        try Data(lightroomXMP.utf8).write(to: folder.appendingPathComponent("DSC00166.xmp"))
        let edits = try LightroomEdits.read(for: photo).get()
        #expect(edits.basic.exposure == 0.35)
        #expect(!edits.leftOut)
        // Lightroom Classic 15 keeps masks and AI edits in an .acr file.
        try Data().write(to: folder.appendingPathComponent("DSC00166.acr"))
        #expect(try LightroomEdits.read(for: photo).get().leftOut)
    }

    @Test("A JPEG's edits are read from the XMP inside it")
    func readsEmbedded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("IMG_0001.jpg")
        let source = try #require(CGImageSourceCreateWithURL(samples.appendingPathComponent("sample.jpg") as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let xmp = setting("RawFileName", to: "IMG_0001.jpg")
        let metadata = try #require(CGImageMetadataCreateFromXMPData(Data(xmp.utf8) as CFData))
        let destination = try #require(CGImageDestinationCreateWithURL(photo as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImageAndMetadata(destination, image, metadata, nil)
        #expect(CGImageDestinationFinalize(destination))
        let edits = try LightroomEdits.read(for: photo).get()
        #expect(edits.basic.contrast == 12)
        #expect(edits.curve.rgb.count == 4)
    }
}

struct LightroomImportSummaryTests {
    @Test("One photo imported with everything in it shows no alert")
    func oneCleanImport() {
        var summary = LightroomImportSummary()
        summary.imported = 1
        #expect(!summary.needsAlert)
        summary.leftOut = 1
        #expect(summary.needsAlert)
    }

    @Test("The summary counts imported and skipped photos and says why they were skipped")
    func message() {
        var summary = LightroomImportSummary()
        summary.imported = 3
        summary.count(.noEdits)
        summary.count(.noEdits)
        summary.count(.oldProcessVersion)
        summary.count(.export)
        summary.kept = 1
        #expect(summary.needsAlert)
        #expect(summary.skipped == 5)
        #expect(summary.title == "Imported Lightroom Edits for 3 Photos")
        #expect(summary.message.contains("2 photos had no Lightroom edits."))
        #expect(summary.message.contains("Automatically write changes into XMP"))
        #expect(summary.message.contains("1 photo was edited with a Lightroom process version from before 2012"))
        #expect(summary.message.contains("1 photo was exported from Lightroom"))
        #expect(summary.message.contains("1 photo kept its Proof edit."))
        #expect(!summary.message.contains("couldn't be imported"))
    }

    @Test("Nothing imported says so in the title")
    func nothingImported() {
        var summary = LightroomImportSummary()
        summary.count(.noEdits)
        #expect(summary.needsAlert)
        #expect(summary.title == "No Lightroom Edits Imported")
    }
}
