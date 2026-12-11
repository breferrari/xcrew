import Foundation

/// Work that waits, for a bounded time, until another piece of work is running beside it, and keeps the most it saw at
/// once: work run one at a time meets no one, and says so when the wait ends.
actor Meeting {
    private var running = 0
    private(set) var mostAtOnce = 0
    private(set) var met = false

    /// Arrives, waits up to `wait` for a second arrival while this one runs, then leaves.
    func arrive(waiting wait: Duration = .seconds(2)) async {
        running += 1
        mostAtOnce = max(mostAtOnce, running)
        if running >= 2 { met = true }
        let start = ContinuousClock.now
        while !met, ContinuousClock.now - start < wait { try? await Task.sleep(for: .milliseconds(10)) }
        running -= 1
    }
}
