import Foundation
import Testing
@testable import ProofKit

struct LookPreviewRecordTests {
    let url = URL(fileURLWithPath: "/Photos/IMG_1.DNG")

    func recipe(exposure: Double = 0) -> EditRecipe {
        var recipe = EditRecipe()
        recipe.basic.exposure = exposure
        return recipe
    }

    @Test("Previews are made once for a photo and edit, and again when the edit changes")
    func madeOncePerTarget() {
        var record = LookPreviewRecord()
        let made1 = record.begin(LookPreviewTarget(url: url, recipe: recipe()))
        #expect(made1)
        let made2 = record.begin(LookPreviewTarget(url: url, recipe: recipe()))
        #expect(!made2)
        let made3 = record.begin(LookPreviewTarget(url: url, recipe: recipe(exposure: 1)))
        #expect(made3)
        let made4 = record.begin(LookPreviewTarget(url: url, recipe: recipe(exposure: 1)), force: true)
        #expect(made4)
    }

    @Test("Choosing a look doesn't make the previews again")
    func lookIsIgnored() {
        var record = LookPreviewRecord()
        var looked = recipe()
        looked.look = Look(lut: "Warm.cube")
        let made5 = record.begin(LookPreviewTarget(url: url, recipe: recipe()))
        #expect(made5)
        let made6 = record.begin(LookPreviewTarget(url: url, recipe: looked))
        #expect(!made6)
    }

    @Test("Previews are made again after the first render failed")
    func retriedAfterFailure() {
        var record = LookPreviewRecord()
        let target = LookPreviewTarget(url: url, recipe: recipe())
        let made7 = record.begin(target)
        #expect(made7)
        record.failed(target)
        let made8 = record.begin(target)
        #expect(made8)
        let made9 = record.begin(target)
        #expect(!made9)
    }

    @Test("A failed render of an earlier edit doesn't forget the later one")
    func staleFailureKeepsLaterTarget() {
        var record = LookPreviewRecord()
        let first = LookPreviewTarget(url: url, recipe: recipe())
        let second = LookPreviewTarget(url: url, recipe: recipe(exposure: 1))
        let made10 = record.begin(first)
        #expect(made10)
        let made11 = record.begin(second)
        #expect(made11)
        record.failed(first)
        let made12 = record.begin(second)
        #expect(!made12)
    }

    @Test("Previews are made again when the photo's download finishes, with the edit unchanged")
    func madeAgainAfterDownload() {
        var record = LookPreviewRecord()
        let made13 = record.begin(LookPreviewTarget(url: url, recipe: recipe(), isDownloading: true))
        #expect(made13)
        let made14 = record.begin(LookPreviewTarget(url: url, recipe: recipe(), isDownloading: false))
        #expect(made14)
    }
}
