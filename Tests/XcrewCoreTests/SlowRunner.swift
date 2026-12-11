import Foundation
import Synchronization
import XcrewCore

/// A runner that takes a moment over each command and keeps the most it ran at once.
final class SlowRunner: CommandRunning {
    private let running = Mutex((now: 0, most: 0))
    var most: Int { running.withLock { $0.most } }
    func run(_ argv: [String], stdin: Data?) async -> CommandResult {
        running.withLock { $0.now += 1; $0.most = max($0.most, $0.now) }
        try? await Task.sleep(for: .milliseconds(5))
        running.withLock { $0.now -= 1 }
        return .notFound
    }
    func which(_ name: String) -> String? { nil }
}
