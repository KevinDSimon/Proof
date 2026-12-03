/// Makes edits one undo step once the controls are idle, so a burst of key presses is one step.
/// A hold keeps the step open while work that belongs to it is still running, however long it
/// takes, such as metering the Exposure for a film just chosen (decision 0068).
@MainActor
public final class StepCommitter {
    private let delay: Duration
    private var pending: (@MainActor () -> Void)?
    private var timer: Task<Void, Never>?
    private var holds = 0

    public init(delay: Duration = .milliseconds(400)) {
        self.delay = delay
    }

    /// Commits with `commit` once nothing else is scheduled for `delay`, or, while held, when
    /// the last hold ends. A later call replaces it.
    public func schedule(_ commit: @escaping @MainActor () -> Void) {
        timer?.cancel()
        pending = commit
        guard holds == 0 else { return }
        timer = Task { [delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self.commitPending()
        }
    }

    /// Drops the scheduled commit, for a caller that commits itself.
    public func cancel() {
        timer?.cancel()
        pending = nil
    }

    /// Runs `work` with the step held open, then commits what was scheduled before or during it,
    /// unless another hold is still open or the commit was cancelled meanwhile.
    public func holding(during work: () async -> Void) async {
        holds += 1
        timer?.cancel()
        await work()
        holds -= 1
        if holds == 0 { commitPending() }
    }

    private func commitPending() {
        let commit = pending
        pending = nil
        commit?()
    }
}
