import Foundation
import Observation
import ProofKit

/// Exports photos one at a time in the background, so browsing and editing carry on (decision
/// 0031). Exports started while others run join the end of the queue. It has a renderer of its
/// own, so a full-resolution render never holds up the canvas; one photo at a time keeps a single
/// full-size render in GPU memory.
@Observable @MainActor
public final class ExportQueue {
    /// The destination last exported to, as a UUID string; empty for Choose Folder.
    public static let destinationKey = "exportDestination"

    /// Where an export goes on iPad and iPhone, chosen with the settings rather than as a folder
    /// beforehand (decision 0048). The photos render into an `ExportStaging` folder first.
    public enum Delivery: String, Sendable {
        /// The share sheet, once every photo is ready.
        case share
        /// Save to Files, once every photo is ready.
        case files
        /// The photo library, each photo as soon as it is ready.
        case photos
    }

    /// A photo as it was when Export was clicked.
    public struct Item: Sendable {
        public let url: URL
        /// The edit Proof has in memory, or `nil` to read the photo's sidecar.
        public let recipe: EditRecipe?
        public let rating: Int
        /// The name of the virtual copy this exports, `nil` for the original (decision 0091).
        public let copyName: String?

        public init(url: URL, recipe: EditRecipe?, rating: Int, copyName: String? = nil) {
            self.url = url
            self.recipe = recipe
            self.rating = rating
            self.copyName = copyName
        }
    }

    public struct Failure: Identifiable {
        public let id = UUID()
        public let name: String
        public let reason: String
    }

    /// A queued photo and how its export is going, for the iOS progress sheet's list.
    public struct Entry: Identifiable {
        public enum State: Equatable {
            case waiting
            case exporting
            case exported
            case failed(reason: String)
            /// Stop was tapped before its turn.
            case stopped
        }

        public let id: Int
        public let url: URL
        /// The edit Proof had in memory when Export was tapped, or `nil` for the photo's sidecar.
        public let recipe: EditRecipe?
        public var copyName: String? = nil
        public internal(set) var state = State.waiting

        public var name: String { copyName.map { "\(url.lastPathComponent) (\($0))" } ?? url.lastPathComponent }
    }

    private struct Job {
        /// The job's index in `entries`.
        let entry: Int
        public let url: URL
        public let recipe: EditRecipe
        public let rating: Int
        public let copyName: String?
        public let settings: ExportSettings
        public let folder: URL
    }

    /// Photos queued since the queue was last cleared, and how many of them are done or failed.
    public private(set) var total = 0
    public private(set) var finished = 0
    /// The name of the photo being exported.
    public private(set) var current: String?
    public private(set) var exported: [URL] = []
    public private(set) var failures: [Failure] = []
    /// Every photo queued since the queue was last cleared, in order.
    public private(set) var entries: [Entry] = []
    public private(set) var wasCancelled = false
    /// Where this export goes on iPad and iPhone; `nil` for a folder.
    public private(set) var delivery: Delivery?
    /// The share sheet or Save to Files has taken the exported photos.
    public var isDelivered = false
    /// Holds the next photo back, as while the iOS app is in the background.
    public let pause = PauseGate()
    /// Called when photos are queued, as each one finishes, and when the queue stops, so the iOS
    /// app can report progress to the system in the background, where its views don't update.
    public var onProgress: (() -> Void)?

    private var jobs: [Job] = []
    private var task: Task<Void, Never>?
    /// Batches whose sidecars are still being read.
    private var reading = 0
    /// Folders chosen in the open panel, whose access lasts until the queue is cleared.
    private var accessedFolders: Set<URL> = []
    private var staging: ExportStaging?
    private let renderer = try? RAWRenderer()

    public init() {}

    public var isRunning: Bool { task != nil || reading > 0 }
    /// The toolbar shows the queue while it runs and until its summary is dismissed.
    public var isVisible: Bool { total > 0 }
    public var fractionDone: Double { total > 0 ? Double(finished) / Double(total) : 0 }
    /// The number of the photo being exported, counting from 1.
    public var position: Int { min(finished + 1, total) }

    /// Queues `items` for `folder`, a folder chosen in the open panel, with `settings`. The
    /// photos' sidecars are read first, so each export has the edit it had when Export was clicked.
    public func start(_ items: [Item], settings: ExportSettings, folder: URL) {
        guard !items.isEmpty else { return }
        if !isRunning { clear() }
        if accessedFolders.insert(folder).inserted { _ = folder.startAccessingSecurityScopedResource() }
        queue(items, settings: settings, folder: folder)
    }

    /// Queues `items` for `delivery` on iPad and iPhone, rendered into a temporary folder that
    /// `clear()` removes. One delivery at a time: the export sheet stays up until it ends.
    public func start(_ items: [Item], settings: ExportSettings, delivery: Delivery) {
        guard !items.isEmpty, !isRunning else { return }
        clear()
        ExportStaging.removeLeftovers()
        do {
            staging = try ExportStaging()
        } catch {
            entries = items.enumerated().map { Entry(id: $0, url: $1.url, recipe: $1.recipe, copyName: $1.copyName) }
            for index in entries.indices { fail(index, reason: error.localizedDescription) }
            total = items.count
            return
        }
        self.delivery = delivery
        queue(items, settings: settings, folder: staging!.folder)
    }

    private func queue(_ items: [Item], settings: ExportSettings, folder: URL) {
        wasCancelled = false
        let first = entries.count
        entries += items.enumerated().map { Entry(id: first + $0, url: $1.url, recipe: $1.recipe, copyName: $1.copyName) }
        total += items.count
        reading += 1
        onProgress?()
        Task {
            let read = await Task.detached(priority: .utility) {
                items.enumerated().map { offset, item in
                    Job(entry: first + offset, url: item.url, recipe: item.recipe ?? (try? Sidecar.read(for: item.url))??.recipe
                                ?? EditRecipe(asShot: CameraSettings(contentsOf: item.url)),
                        rating: item.rating, copyName: item.copyName, settings: settings, folder: folder)
                }
            }.value
            reading -= 1
            if !wasCancelled { jobs += read }
            startWorker()
        }
    }

    private func startWorker() {
        guard task == nil, !jobs.isEmpty else { return }
        task = Task {
            await run()
            task = nil
            current = nil
            onProgress?()
            // Jobs queued after a cancel, while the last render finished.
            startWorker()
        }
    }

    /// Stops after the photo being exported, which can't be stopped once its render starts. Files
    /// already written stay.
    public func cancel() {
        guard isRunning else { return }
        wasCancelled = true
        jobs = []
        for index in entries.indices where entries[index].state == .waiting { entries[index].state = .stopped }
        pause.release()
    }

    /// Dismisses the summary and ends access to the folders exported to.
    public func clear() {
        guard !isRunning else { return }
        total = 0
        finished = 0
        current = nil
        exported = []
        failures = []
        entries = []
        wasCancelled = false
        delivery = nil
        isDelivered = false
        staging?.remove()
        staging = nil
        for folder in accessedFolders { folder.stopAccessingSecurityScopedResource() }
        accessedFolders = []
    }

    private func run() async {
        guard let renderer else {
            for job in jobs { fail(job.entry, reason: "Proof needs a Metal GPU to export.") }
            jobs = []
            return
        }
        if delivery == .photos, await !PhotoLibrary.requestAddAccess() {
            for job in jobs { fail(job.entry, reason: PhotoLibrary.deniedReason) }
            jobs = []
            return
        }
        while !jobs.isEmpty, !wasCancelled {
            await pause.waitWhilePaused()
            guard !jobs.isEmpty, !wasCancelled else { break }
            let job = jobs.removeFirst()
            current = entries[job.entry].name
            entries[job.entry].state = .exporting
            // A photo in iCloud is downloaded first, one at a time, as the queue goes (decision 0050).
            if !CloudDownload.isDownloaded(job.url), await !CloudDownload.download(job.url) {
                fail(job.entry, reason: "It couldn't be downloaded from iCloud.")
                continue
            }
            // iOS takes the GPU from an app in the background, which fails a render in flight;
            // that photo goes back in the queue for when the app returns.
            let pausesBefore = pause.pauses
            let result = await Task.detached(priority: .utility) {
                let lut = await LUTLibrary.shared.lut(for: job.recipe.look)
                let details = PhotoExport.Details(rating: job.rating, description: PhotoDescription.read(for: job.url))
                return try await PhotoExport.export(job.url, recipe: job.recipe, lut: lut, details: details, copyName: job.copyName,
                                                    settings: job.settings, into: job.folder, with: renderer)
            }.result
            switch result {
            case .success(let url) where delivery == .photos:
                do {
                    try await PhotoLibrary.add(url)
                    succeed(job.entry, url)
                } catch {
                    fail(job.entry, reason: "It couldn't be added to Photos. \(error.localizedDescription)")
                }
            case .success(let url): succeed(job.entry, url)
            case .failure where pause.pauses != pausesBefore:
                entries[job.entry].state = .waiting
                jobs.insert(job, at: 0)
            case .failure(let error):
                fail(job.entry, reason: Self.reason(for: error))
            }
        }
    }

    private func succeed(_ entry: Int, _ url: URL) {
        exported.append(url)
        entries[entry].state = .exported
        finished += 1
        onProgress?()
    }

    private func fail(_ entry: Int, reason: String) {
        failures.append(Failure(name: entries[entry].name, reason: reason))
        entries[entry].state = .failed(reason: reason)
        finished += 1
        onProgress?()
    }

    private static func reason(for error: Error) -> String {
        switch error {
        case RAWRendererError.unsupportedFile: "Proof can't read this file."
        case RAWRendererError.renderFailed: "The photo couldn't be rendered."
        default: error.localizedDescription
        }
    }
}
