import Testing
@testable import XcrewCore

/// How a build log's errors are read: the compiler's excerpt under an error, quoted from the test bed's real logs
/// (Xcode 27.2), is part of that error, its caret line no second one.
@Suite struct BuildLogTests {
    static let typeError = """
        /testbed/field/Modules/Feature/Sources/Greeting.swift:15:29: error: cannot convert value of type 'String' to specified type 'Int'
        13 | }
        14 | \u{20}
        15 | public let typeError: Int = "not a number"
           |                             `- error: cannot convert value of type 'String' to specified type 'Int'
        16 | \u{20}
        """

    static let concurrencyError = """
        /testbed/concurrency/App/App.swift:12:5: error: var 'appCount' is not concurrency-safe because it is nonisolated global shared mutable state [#MutableGlobalVariable]
        10 | }
        11 | \u{20}
        12 | var appCount = 0
           |     |- error: var 'appCount' is not concurrency-safe because it is nonisolated global shared mutable state [#MutableGlobalVariable]
           |     |- note: convert 'appCount' to a 'let' constant to make 'Sendable' shared state immutable
           |     |- note: add '@MainActor' to make var 'appCount' part of global actor 'MainActor'
           |     `- note: disable concurrency-safety checks if accesses are protected by an external synchronization mechanism
        13 | \u{20}
        """

    @Test(arguments: [
        (typeError, "/testbed/field/Modules/Feature/Sources/Greeting.swift", "cannot convert value of type 'String' to specified type 'Int'"),
        (concurrencyError, "/testbed/concurrency/App/App.swift", "var 'appCount' is not concurrency-safe because it is nonisolated global shared mutable state [#MutableGlobalVariable]"),
    ])
    func anErrorsCaretLineIsNoSecondError(log: String, path: String, message: String) {
        let errors = BuildLog.errors(in: log)
        #expect(errors.map(\.message) == [message])
        #expect(errors.map(\.path) == [path])
    }
}
