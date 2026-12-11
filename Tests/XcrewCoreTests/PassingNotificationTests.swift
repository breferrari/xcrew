import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// A test run moved to the background that passed, as Claude Code delivered it in the field (November 4, 2026, xcrew
/// 0.17.0): the task completed, and its notification holds MobileBuildMCP's JSON on one line, every test case with its
/// status. Field shape, names neutralised: 168 tests, all passed.
struct PassingNotificationTests {
    static let bundle = "~/Library/Developer/MobileBuildMCP/workspaces/app-0000/result-bundles/test_sim.xcresult"

    /// One test case as MobileBuildMCP 2.7.1 writes it.
    static func testCase(_ index: Int, _ status: String) -> String {
        #"{"suite":"FeatureTests","test":"test\#(index)","status":"\#(status)","durationMs":\#(index % 7)}"#
    }

    /// A passing run's JSON, its test cases `statuses` in order, counted as `counts` gives.
    static func json(_ statuses: [String], counts: (passed: Int, failed: Int, skipped: Int)) -> String {
        let cases = statuses.enumerated().map { testCase($0.offset, $0.element) }.joined(separator: ",")
        let status = counts.failed == 0 ? "SUCCEEDED" : "FAILED"
        return #"{"schema":"mobilebuildmcp.output.test-result","schemaVersion":"3","didError":false,"error":null,"data":{"summary":{"status":"\#(status)","durationMs":253932,"counts":{"passed":\#(counts.passed),"failed":\#(counts.failed),"skipped":\#(counts.skipped)},"target":"simulator"},"artifacts":{"buildLogPath":"~/Library/Developer/MobileBuildMCP/workspaces/app-0000/logs/test_sim.log","xcresultPath":"\#(bundle)"},"diagnostics":{"warnings":[],"errors":[],"testFailures":[]},"testCases":[\#(cases)]}}"#
    }

    static func notification(_ json: String) -> String {
        "<task-notification>\n<task-id>kub8raxg9</task-id>\n<status>completed</status>\n<summary>MCP task kub8raxg9 (plugin:xcrew:MobileBuildMCP/test_sim) completed.</summary>\n<result>\n\(json)\n</result>\n</task-notification>"
    }

    /// The report of the notification holding `json`.
    static func report(_ json: String) async -> Report {
        await Report.make(kind: .test, notification: notification(json), log: nil, server: .mobileBuildMCP, home: "/home", runner: FakeRunner())
    }

    /// The JSON in the result's notification.
    static func data(of report: Report) throws -> [String: Any] {
        let result = try #require(report.result)
        let body = try #require(result.firstMatch(of: #/<result>\n(.*)\n</result>/#.dotMatchesNewlines())).1
        let json = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        return try #require(json["data"] as? [String: Any])
    }

    /// The field's case: 168 passed tests, each listed. The counts stay, and the passed tests are counted in one line
    /// that says where each test is.
    @Test func aPassingNotificationsJSONLeavesOutItsPassedTests() async throws {
        let data = try Self.data(of: await Self.report(Self.json(Array(repeating: "passed", count: 168), counts: (168, 0, 0))))
        let counts = try #require((data["summary"] as? [String: Any])?["counts"] as? [String: Int])
        #expect(counts == ["passed": 168, "failed": 0, "skipped": 0])
        #expect(data["testCases"] == nil, "\(data)")
        #expect(data["testCasesLeftOut"] as? String == "168 passed tests left out; the counts above are complete, and every test is in \(Self.bundle)")
        #expect((data["artifacts"] as? [String: Any])?["xcresultPath"] as? String == Self.bundle)
    }

    /// A failed and a skipped test stay, in the run's order, with an unknown status kept as not passed.
    @Test func aRunsFailedSkippedAndUnknownTestCasesStay() async throws {
        let statuses = ["passed", "failed", "passed", "skipped", "passed", "expectedFailure"]
        let data = try Self.data(of: await Self.report(Self.json(statuses, counts: (3, 1, 1))))
        let kept = try #require(data["testCases"] as? [[String: Any]])
        #expect(kept.map { $0["test"] as? String } == ["test1", "test3", "test5"])
        #expect(kept.map { $0["status"] as? String } == ["failed", "skipped", "expectedFailure"])
        #expect(data["testCasesLeftOut"] as? String == "3 passed tests left out; the counts above are complete, and every test is in \(Self.bundle)")
    }

    /// A run that names no result bundle has nowhere that holds every test, as its build log doesn't: its passed tests stay.
    @Test func aResultNamingNoBundleKeepsItsPassedTests() async {
        let json = Self.json(["passed", "failed"], counts: (1, 1, 0)).replacingOccurrences(of: #","xcresultPath":"\#(Self.bundle)""#, with: "")
        #expect(await Self.report(json).result == nil)
    }

    /// No passed test listed: nothing to leave out, so the result comes back as it was.
    @Test func aResultWithNoPassedTestCasesIsLeftAsItIs() async {
        let report = await Self.report(Self.json(["failed", "skipped"], counts: (0, 1, 1)))
        #expect(report.result == nil)
    }
}

/// A run's `tests.selected`, which MobileBuildMCP 2.7.1 lists whole for a `-only-testing` or `-skip-testing` selection,
/// matched against its result bundle's test list: the test bed's nested Swift Testing suites, a parameterized test and
/// XCTest, each capture given a selection of its own tests and others.
@Suite(.enabled(if: Testbed.isCheckedOut, "no test bed"))
struct SelectedTestsTests {
    /// The report of `name`'s JSON, its `tests.selected` set to `selected`, completed in the background; its bundle's
    /// test list read when `listed`.
    static func tests(_ name: String, selected: [String], listed: Bool = true) async throws -> [String: Any] {
        var json = try #require(try Raw.capture(name)["structuredContent"] as? [String: Any])
        var data = try #require(json["data"] as? [String: Any])
        var tests = data["tests"] as? [String: Any] ?? [:]
        tests["selected"] = selected
        data["tests"] = tests
        json["data"] = data
        let text = String(decoding: try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
        let listing = listed ? ["xcrun xcresulttool get test-results tests --path \(try Raw.bundle(name)) --compact": CommandResult(status: 0, stdout: try Raw.file("\(name).tests.json"))] : [:]
        let report = await Report.make(kind: .test, notification: PassingNotificationTests.notification(text), log: nil, server: .mobileBuildMCP, home: Captured.home, runner: FakeRunner(responses: listing))
        return try #require(try PassingNotificationTests.data(of: report)["tests"] as? [String: Any])
    }

    /// Nested suites, `Outer/Inner/…` in the bundle, selected as `Inner/…`; a suite selected whole.
    @Test func nestedSwiftTestingSelectorsAreListed() async throws {
        let selected = ["NestedTests/Arithmetic/subtractsNumbers", "NestedTests/Inner/addsNumbers", "NestedTests/Inner/attaches", "NestedTests/Inner/fails", "NestedTests/Inner/flaky", "NestedTests/Inner/passes", "NestedTests/Outer"]
        let tests = try await Self.tests("nested", selected: selected)
        #expect(tests["selected"] as? String == "7 tests selected, each one in the result bundle", "\(tests)")
        #expect(tests["selectedNotInBundle"] == nil)
    }

    /// A parameterized test, `parameterised(value:)` in the bundle, selected by its function's name.
    @Test func aParameterizedSelectorIsListed() async throws {
        let selected = ["KitTests/ShapesTests/fails", "KitTests/ShapesTests/knownIssue", "KitTests/ShapesTests/parameterised", "KitTests/ShapesTests/passes", "KitTests/ShapesTests/skipped", "KitTests/ShapesTests/waits"]
        let tests = try await Self.tests("shapes", selected: selected)
        #expect(tests["selected"] as? String == "6 tests selected, each one in the result bundle", "\(tests)")
    }

    /// XCTest's methods, and a target selected whole.
    @Test func xctestSelectorsAreListed() async throws {
        let tests = try await Self.tests("configurations", selected: ["KitTests/ProbeTests/testFails", "KitTests/ProbeTests/testPasses", "KitTests"])
        #expect(tests["selected"] as? String == "3 tests selected, each one in the result bundle", "\(tests)")
    }

    /// A selected test the bundle doesn't list keeps its name, and a target the run never had too.
    @Test func aSelectedTestTheBundleDoesntListKeepsItsName() async throws {
        let tests = try await Self.tests("nested", selected: ["NestedTests/Inner/passes", "NestedTests/Inner/neverRan", "OtherTests/Inner/passes"])
        #expect(tests["selected"] as? String == "3 tests selected; the result bundle doesn't list the ones under selectedNotInBundle", "\(tests)")
        #expect(tests["selectedNotInBundle"] as? [String] == ["NestedTests/Inner/neverRan", "OtherTests/Inner/passes"])
    }

    /// Without the bundle's list, nothing says which are in it: the selection stays as it came.
    @Test func withoutTheBundlesListTheSelectionStays() async throws {
        let selected = ["NestedTests/Inner/passes", "NestedTests/Inner/neverRan"]
        let tests = try await Self.tests("nested", selected: selected, listed: false)
        #expect(tests["selected"] as? [String] == selected)
    }
}
