import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// The test bed's real build logs, each with one compile error and the compiler's excerpt under it: one error each.
@Suite(.enabled(if: Testbed.isCheckedOut, "no test bed"))
struct BuildLogCaptureTests {
    @Test(arguments: [
        ("field/type-error.log", "cannot convert value of type 'String' to specified type 'Int'"),
        ("concurrency/xcodebuild-errors.log", "var 'appCount' is not concurrency-safe because it is nonisolated global shared mutable state [#MutableGlobalVariable]"),
    ])
    func aRealLogsErrorIsReadOnce(name: String, message: String) throws {
        let url = Testbed.root.appending(path: "captures/\(name)")
        let log = try #require(try? String(contentsOf: url, encoding: .utf8), "the test bed has no captures/\(name)")
        #expect(BuildLog.errors(in: log).map(\.message) == [message])
    }
}
