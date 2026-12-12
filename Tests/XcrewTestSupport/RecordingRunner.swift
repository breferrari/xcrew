import Foundation
import Synchronization
import XcrewCore

/// A runner that answers as the one it wraps and keeps each command it was asked, joined by spaces, in order: what a
/// test counts of what xcrew starts.
public final class RecordingRunner: CommandRunning {
    public let wrapped: any CommandRunning
    private let calls = Mutex<[String]>([])

    public init(_ wrapped: any CommandRunning = FakeRunner()) { self.wrapped = wrapped }

    /// Every command asked so far.
    public var asked: [String] { calls.withLock { $0 } }

    public func run(_ argv: [String], stdin: Data?) async -> CommandResult {
        calls.withLock { $0.append(argv.joined(separator: " ")) }
        return await wrapped.run(argv, stdin: stdin)
    }

    public func which(_ name: String) -> String? { wrapped.which(name) }
}
