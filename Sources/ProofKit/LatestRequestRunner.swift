/// Runs one piece of work at a time, for work whose result only fits the latest request, such as
/// metering the Exposure for the stock just chosen while the person steps through stocks. A
/// request made while work runs replaces any other waiting and runs once that work finishes.
/// Work that reports its result no longer fit, as when the stock changed while it ran, runs again
/// for the same request when nothing newer waits, up to `maximumRetries` times in a row.
@MainActor
public final class LatestRequestRunner<Request: Sendable> {
    public private(set) var isRunning = false
    private var waiting: Request?
    let maximumRetries: Int

    public init(maximumRetries: Int = 2) {
        self.maximumRetries = maximumRetries
    }

    /// Runs `work` for `request`, then for whatever was requested meanwhile, returning when
    /// nothing is left. While other work runs, it leaves `request` waiting and returns at once.
    /// `work` returns whether its result was dropped and should run again.
    public func run(_ request: Request, _ work: (Request) async -> Bool) async {
        guard !isRunning else {
            waiting = request
            return
        }
        isRunning = true
        defer { isRunning = false }
        var next: Request? = request
        var retries = 0
        while let current = next {
            waiting = nil
            let dropped = await work(current)
            if let newer = waiting {
                next = newer
                retries = 0
            } else if dropped, retries < maximumRetries {
                next = current
                retries += 1
            } else {
                next = nil
            }
        }
    }
}
