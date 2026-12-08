import Foundation
import Testing
@testable import ProofKit

@MainActor
struct FolderWatcherTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FolderWatcherTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("2025"), withIntermediateDirectories: true)
    }

    /// The first changes the watcher reports after `change` runs, or none after five seconds.
    func changes(watching folder: URL, usesPresenters: Bool = false,
                 after change: () throws -> Void) async throws -> [FolderWatcher.Change] {
        let (stream, continuation) = AsyncStream.makeStream(of: [FolderWatcher.Change].self)
        let watcher = FolderWatcher(folders: [folder], latency: 0.1, usesPresenters: usesPresenters) { continuation.yield($0) }
        try change()
        let timeout = Task { try await Task.sleep(for: .seconds(5)); continuation.finish() }
        defer { timeout.cancel() }
        var iterator = stream.makeAsyncIterator()
        let changes = await iterator.next() ?? []
        withExtendedLifetime(watcher) {}
        return changes
    }

    func path(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    @Test("Refreshing reports every watched folder with its subfolders")
    func refreshReportsEveryFolder() {
        let other = root.appendingPathComponent("2025")
        var reported: [[FolderWatcher.Change]] = []
        let watcher = FolderWatcher(folders: [root, other]) { reported.append($0) }
        watcher.refresh()
        #expect(reported == [[FolderWatcher.Change(folder: root, includesSubfolders: true),
                              FolderWatcher.Change(folder: other, includesSubfolders: true)]])
    }

    @Test("Refreshing with no folders reports nothing")
    func refreshWithoutFolders() {
        var called = false
        let watcher = FolderWatcher(folders: []) { _ in called = true }
        watcher.refresh()
        #expect(!called)
    }

    /// Writes `data` to `url` through a file coordinator, as a Files provider does.
    func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &coordinationError) { url in
            do { try data.write(to: url) } catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    // On CI's iPhone simulator a presenter sometimes reports nothing within the five seconds
    // (#522). The Mac run covers the same presenter code.
    #if !targetEnvironment(simulator)
    @Test("A file presenter reports a photo a provider adds to a watched folder, as on iOS (#325)")
    func presenterReportsNewFile() async throws {
        let changes = try await changes(watching: root, usesPresenters: true) {
            try coordinatedWrite(Data("raw".utf8), to: root.appendingPathComponent("IMG_0004.DNG"))
        }
        #expect(changes.map { path($0.folder) }.contains(path(root)))
    }

    @Test("A file presenter reports a photo added to a subfolder as a change to that subfolder")
    func presenterReportsSubfolder() async throws {
        let subfolder = root.appendingPathComponent("2025")
        let changes = try await changes(watching: root, usesPresenters: true) {
            try coordinatedWrite(Data("raw".utf8), to: subfolder.appendingPathComponent("IMG_0005.DNG"))
        }
        #expect(changes.map { path($0.folder) }.contains(path(subfolder)))
    }
    #endif

    #if os(macOS)
    @Test("A photo added to a subfolder is reported as a change to that subfolder")
    func reportsNewFile() async throws {
        let subfolder = root.appendingPathComponent("2025")
        let changes = try await changes(watching: root) {
            try Data("raw".utf8).write(to: subfolder.appendingPathComponent("L1000957.DNG"))
        }
        #expect(changes.map { path($0.folder) }.contains(path(subfolder)))
    }

    @Test("A new subfolder is reported as a change to its parent")
    func reportsNewFolder() async throws {
        let changes = try await changes(watching: root) {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("2026"),
                                                    withIntermediateDirectories: false)
        }
        #expect(changes.map { path($0.folder) }.contains(path(root)))
    }
    #endif
}
