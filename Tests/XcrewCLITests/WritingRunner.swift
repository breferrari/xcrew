import Foundation
import XcrewCore
import XcrewTestSupport

/// Answers as its `FakeRunner` does, and does `meanwhile` when asked to run `command`, before answering: what another
/// process does while that command runs.
final class WritingRunner: CommandRunning {
    let fake: FakeRunner
    let command: String
    let meanwhile: @Sendable () -> Void

    init(_ fake: FakeRunner, when command: String, meanwhile: @escaping @Sendable () -> Void) {
        self.fake = fake
        self.command = command
        self.meanwhile = meanwhile
    }

    func run(_ argv: [String], stdin: Data?) async -> CommandResult {
        if argv.joined(separator: " ") == command { meanwhile() }
        return await fake.run(argv, stdin: stdin)
    }

    func which(_ name: String) -> String? {
        fake.which(name)
    }
}
