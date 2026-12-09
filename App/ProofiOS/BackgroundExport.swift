import BackgroundTasks
import os
import ProofUI

/// Keeps an export rendering after the person leaves Proof, as a continued-processing task whose
/// progress the system shows on the Lock Screen and in the Dynamic Island (decision 0052). Where
/// the device can't give a background task the GPU, or the system won't start one, the queue
/// waits in the background and carries on when Proof returns, as before.
@MainActor
final class BackgroundExport {
    private static let log = Logger(subsystem: "Proof", category: "export")
    private let exports: ExportQueue
    /// The task was asked for the export under way, so a refusal isn't asked again as each photo finishes.
    private var hasAsked = false
    /// The identifier of the task asked for the export under way, until it ends.
    private var submitted: String?
    private var submittedWithGPU = false
    private var task: BGContinuedProcessingTask?

    /// Proof is in the background, where the queue waits unless the task has the GPU.
    var isInBackground = false {
        didSet { updatePause() }
    }

    init(exports: ExportQueue) {
        self.exports = exports
        exports.onProgress = { [weak self] in self?.update() }
    }

    private func update() {
        if exports.isRunning {
            if !hasAsked { submit() }
            report()
        } else {
            hasAsked = false
            if submitted != nil { finish() }
        }
    }

    /// Asks for the task while Proof is in front, as the system requires. Each export gets an
    /// identifier of its own, under the wildcard in BGTaskSchedulerPermittedIdentifiers, since an
    /// identifier can be registered only once.
    private func submit() {
        hasAsked = true
        guard let bundle = Bundle.main.bundleIdentifier else { return }
        let identifier = "\(bundle).export.\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            MainActor.assumeIsolated { [weak self] in
                guard let task = task as? BGContinuedProcessingTask else { return }
                self?.began(task, identifier: identifier)
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        // An export already under way doesn't wait for a task that starts later.
        request.strategy = .fail
        let gpu = BGTaskScheduler.supportedResources.contains(.gpu)
        if gpu { request.requiredResources = .gpu }
        submitted = identifier
        submittedWithGPU = gpu
        Task {
            do {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
            } catch {
                // The queue waits in the background instead.
                Self.log.info("Background export refused: \(error.localizedDescription, privacy: .public)")
                if submitted == identifier { reset() }
            }
        }
    }

    private func began(_ task: BGContinuedProcessingTask, identifier: String) {
        // A task for an export that ended before the system started it.
        guard identifier == submitted, exports.isRunning else {
            task.setTaskCompleted(success: true)
            if identifier == submitted { reset() }
            return
        }
        self.task = task
        task.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expired() }
        }
        report()
        updatePause()
    }

    /// The person stopped the export from its Live Activity, or the system ended the task, which
    /// it does when the export seems stalled or the device needs its resources. Either way the
    /// export stops after the photo being rendered, as with Stop in the sheet.
    private func expired() {
        task?.setTaskCompleted(success: false)
        reset()
        exports.cancel()
    }

    private func report() {
        guard let task else { return }
        task.progress.totalUnitCount = Int64(exports.total)
        task.progress.completedUnitCount = Int64(exports.finished)
        task.updateTitle(title, subtitle: subtitle)
    }

    private func finish() {
        report()
        task?.setTaskCompleted(success: exports.failures.isEmpty && !exports.wasCancelled)
        reset()
    }

    private func reset() {
        task = nil
        submitted = nil
        submittedWithGPU = false
        updatePause()
    }

    /// iOS takes the GPU from an app in the background, so without a task that has it the queue
    /// waits between photos there.
    private func updatePause() {
        exports.pause.isPaused = isInBackground && !(task != nil && submittedWithGPU)
    }

    private var title: String {
        exports.total == 1 ? "Exporting 1 Photo" : "Exporting \(exports.total) Photos"
    }

    private var subtitle: String {
        if exports.wasCancelled { return "Stopping after this photo" }
        return "\(exports.finished) of \(exports.total) done"
    }
}
