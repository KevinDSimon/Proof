import CoreGraphics
import Foundation
import ProofKit
@testable import ProofUI
import Testing

@MainActor
struct PhotoCanvasCoordinatorTests {
    /// RAW files can't be committed, so this runs only when `PROOF_SAMPLE_DNG` names one.
    private nonisolated static let sampleDNG = ProcessInfo.processInfo.environment["PROOF_SAMPLE_DNG"].map(URL.init(fileURLWithPath:))

    /// Waits for the coordinator's renders, which run in tasks of their own.
    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !condition() {
            try #require(ContinuousClock.now < deadline, "Timed out waiting for a render")
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test("Zoomed out below the screen-size photo, a sharp region kept from a larger zoom no longer covers new edits (#577)",
          .enabled(if: sampleDNG != nil))
    func zoomingOutDropsDetail() async throws {
        let url = try #require(Self.sampleDNG)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zoom = CanvasZoom()
        let coordinator = PhotoCanvasCoordinator(renderer: try RAWRenderer(), zoom: zoom,
                                                 previews: ThumbnailCache(directory: folder))
        let view = CGSize(width: 3000, height: 2000)
        coordinator.drawableSizeWillChange(view)
        coordinator.show(url, recipe: EditRecipe())
        try await wait { zoom.photoSize != .zero }

        // At 100% a sharp region renders over the screen-size photo.
        coordinator.setViewport(Viewport(scale: 1))
        try await wait { coordinator.shownDetail != nil }

        // Below Fit, as 25% is on a large display, the screen-size photo is sharp enough, so no
        // region renders, and the one from 100% has the old exposure.
        let fit = Viewport.fitScale(photo: zoom.photoSize, view: view)
        coordinator.setViewport(Viewport(scale: fit * 0.8))
        var brighter = EditRecipe()
        brighter.basic.exposure = 1
        coordinator.show(url, recipe: brighter)
        #expect(coordinator.shownDetail == nil)
    }
}
