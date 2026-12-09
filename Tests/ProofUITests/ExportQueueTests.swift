import Foundation
import ProofKit
import ProofUI
import Testing

@MainActor
struct ExportQueueTests {
    private let sample = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../ProofKitTests/Samples/sample.jpg").standardizedFileURL

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func waitUntilFinished(_ queue: ExportQueue) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while queue.isRunning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!queue.isRunning)
    }

    @Test("Each queued photo ends exported or failed with its reason, in the order it was queued")
    func entryStates() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let missing = folder.appending(path: "missing.dng")
        let queue = ExportQueue()
        queue.start([ExportQueue.Item(url: missing, recipe: nil, rating: 0),
                     ExportQueue.Item(url: sample, recipe: nil, rating: 0)],
                    settings: ExportSettings(), folder: folder)
        #expect(queue.entries.map(\.state) == [.waiting, .waiting])
        try await waitUntilFinished(queue)

        #expect(queue.entries.map(\.name) == ["missing.dng", "sample.jpg"])
        guard case .failed(let reason) = queue.entries[0].state else {
            Issue.record("The missing photo should fail, not \(queue.entries[0].state)")
            return
        }
        #expect(reason == queue.failures.first?.reason)
        #expect(queue.entries[1].state == .exported)
        #expect(queue.finished == 2)
    }

    @Test("Photos that haven't started when Stop is tapped are marked as not exported")
    func stoppedEntries() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let queue = ExportQueue()
        queue.start(Array(repeating: ExportQueue.Item(url: sample, recipe: nil, rating: 0), count: 3),
                    settings: ExportSettings(), folder: folder)
        queue.cancel()
        try await waitUntilFinished(queue)

        #expect(queue.entries.map(\.state) == [.stopped, .stopped, .stopped])
        queue.clear()
        #expect(queue.entries.isEmpty)
    }

    @Test("Progress is reported when photos are queued, as each one finishes, and when the queue stops")
    func progressReports() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let queue = ExportQueue()
        var reports: [(finished: Int, isRunning: Bool)] = []
        queue.onProgress = { reports.append((queue.finished, queue.isRunning)) }
        queue.start([ExportQueue.Item(url: folder.appending(path: "missing.dng"), recipe: nil, rating: 0),
                     ExportQueue.Item(url: sample, recipe: nil, rating: 0)],
                    settings: ExportSettings(), folder: folder)
        try await waitUntilFinished(queue)

        #expect(reports.map(\.finished) == [0, 1, 2, 2])
        #expect(reports.last?.isRunning == false)
    }
}
