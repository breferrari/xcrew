import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// A test run moved to the background that passed, as Claude Code delivered it in the field (November 4, 2026, xcrew
/// 0.17.0): the task completed, and its notification holds MobileBuildMCP's JSON on one line, every test case with its
/// status. Field shape, names neutralised: 168 tests, all passed.
struct PassingNotificationTests {
    static let bundle = "~/Library/Developer/MobileBuildMCP/workspaces/app-0000/result-bundles/test_sim.xcresult"

    /// `bundle` under the home the reports are made with.
    static let bundleAtHome = "/home/Library/Developer/MobileBuildMCP/workspaces/app-0000/result-bundles/test_sim.xcresult"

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

    /// The field's case: 168 passed tests, each listed. The counts stay, and the passed tests are left out in one line
    /// that says where each test is.
    @Test func aPassingNotificationsJSONLeavesOutItsPassedTests() async throws {
        let data = try Self.data(of: await Self.report(Self.json(Array(repeating: "passed", count: 168), counts: (168, 0, 0))))
        let counts = try #require((data["summary"] as? [String: Any])?["counts"] as? [String: Int])
        #expect(counts == ["passed": 168, "failed": 0, "skipped": 0])
        #expect(data["testCases"] == nil, "\(data)")
        #expect(data["testCasesLeftOut"] as? String == "passed tests left out to keep this result short; the counts above are complete, and every test is in \(Self.bundleAtHome)")
        #expect((data["artifacts"] as? [String: Any])?["xcresultPath"] as? String == Self.bundle)
    }

    /// The field's run as a whole: the report has its verdict, duration and test count and no note to add, and the result
    /// keeps the notification's own lines around what the same run gives in the foreground: the summary, both paths and
    /// the diagnostics.
    @Test func aPassingNotificationKeepsItsSummaryPathsAndDuration() async throws {
        let json = Self.json(Array(repeating: "passed", count: 168), counts: (168, 0, 0))
        let report = await Self.report(json)
        #expect(report.ok)
        #expect(report.durationMs == 253_932)
        #expect(report.tests == 168)
        #expect(report.notes.isEmpty, "\(report.notes)")
        let result = try #require(report.result)
        #expect(result.hasPrefix("<task-notification>\n<task-id>kub8raxg9</task-id>\n<status>completed</status>\n<summary>MCP task kub8raxg9 (plugin:xcrew:MobileBuildMCP/test_sim) completed.</summary>\n<result>\n"), "\(result)")
        #expect(result.hasSuffix("\n</result>\n</task-notification>"), "\(result)")
        let foreground = await Report.make(kind: .test, output: ToolOutput(text: json, server: .mobileBuildMCP), home: "/home", runner: FakeRunner())
        let body = try #require(result.firstMatch(of: #/<result>\n(.*)\n</result>/#.dotMatchesNewlines())).1
        #expect(String(body) == foreground.result, "\(body)")
        let data = try Self.data(of: report)
        let summary = try #require(data["summary"] as? [String: Any])
        #expect(summary["status"] as? String == "SUCCEEDED")
        #expect(summary["durationMs"] as? Int == 253_932)
        #expect(summary["target"] as? String == "simulator")
        let artifacts = try #require(data["artifacts"] as? [String: String])
        #expect(artifacts == ["buildLogPath": "~/Library/Developer/MobileBuildMCP/workspaces/app-0000/logs/test_sim.log", "xcresultPath": Self.bundle])
        #expect(data["diagnostics"] != nil, "\(data)")
    }

    /// A failed and a skipped test stay, in the run's order, with an unknown status kept as not passed.
    @Test func aRunsFailedSkippedAndUnknownTestCasesStay() async throws {
        let statuses = ["passed", "failed", "passed", "skipped", "passed", "expectedFailure"]
        let data = try Self.data(of: await Self.report(Self.json(statuses, counts: (3, 1, 1))))
        let kept = try #require(data["testCases"] as? [[String: Any]])
        #expect(kept.map { $0["test"] as? String } == ["test1", "test3", "test5"])
        #expect(kept.map { $0["status"] as? String } == ["failed", "skipped", "expectedFailure"])
        #expect(data["testCasesLeftOut"] as? String == "passed tests left out to keep this result short; the counts above are complete, and every test is in \(Self.bundleAtHome)")
    }

    /// A run that names no result bundle points to its build log, where xcodebuild writes each test case's outcome.
    @Test func aResultNamingNoBundlePointsToItsLog() async throws {
        let json = Self.json(["passed", "failed"], counts: (1, 1, 0)).replacingOccurrences(of: #","xcresultPath":"\#(Self.bundle)""#, with: "")
        let data = try Self.data(of: await Self.report(json))
        #expect(data["testCasesLeftOut"] as? String == "passed tests left out to keep this result short; the counts above are complete, and every test is in /home/Library/Developer/MobileBuildMCP/workspaces/app-0000/logs/test_sim.log")
    }

    /// A selection, which MobileBuildMCP names from a scan of the sources, passes through as it came (#624).
    @Test func aRunsSelectionStaysAsItCame() async throws {
        let json = Self.json(["passed", "failed"], counts: (1, 1, 0)).replacingOccurrences(of: #""testCases":"#, with: #""tests":{"selected":["AppTests/Global/addsNumbers","AppTests/MathTests/divides"]},"testCases":"#)
        let data = try Self.data(of: await Self.report(json))
        #expect(data["tests"] as? [String: [String]] == ["selected": ["AppTests/Global/addsNumbers", "AppTests/MathTests/divides"]])
    }

    /// No passed test listed: nothing to leave out, so the result comes back as it was.
    @Test func aResultWithNoPassedTestCasesIsLeftAsItIs() async {
        let report = await Self.report(Self.json(["failed", "skipped"], counts: (0, 1, 1)))
        #expect(report.result == nil)
    }
}
