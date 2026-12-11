import Foundation
import Synchronization
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// Results from MobileBuildMCP 2.7.1 and the Xcode MCP, and `xcresulttool`'s output, in shapes captured against a
/// sample Swift package with machine paths replaced. They're hand-kept: nothing regenerates them, and each stays until a
/// test bed capture replaces it (docs/findings.md, *Hand-kept fixtures*, names which). Real MobileBuildMCP results are in
/// `Raw` and `Field`.
enum Captured {
    static func text(_ name: String) -> String {
        let url = Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Fixtures/Reports")!
        return try! String(contentsOf: url, encoding: .utf8)
    }

    static func output(_ name: String, isError: Bool = false) -> ToolOutput {
        ToolOutput(text: text(name), server: name.hasPrefix("xcode") ? .xcode : .mobileBuildMCP, isError: isError)
    }

    static let home = "/Users/dev"
    static let workspace = "/Users/dev/Library/Developer/MobileBuildMCP/workspaces/sample-0000"
}

@Suite struct SummaryTests {
    @Test func mobileBuildMCPTestRunsGiveCountsOrTheFirstFailingTest() {
    }

    @Test func anXcodeMCPFailedBuildIsAFailureThoughReportedAsANormalResult() {
        #expect(Captured.output("xcodeBuildPassed").summary == .init(ok: true))
        #expect(Captured.output("xcodeBuildFailed").summary == .init(ok: false, detail: "MacroProbe.swift:13 Cannot convert value of type 'String' to specified type 'Int'"))
    }

    @Test func xcodeMCPFailedTestsAreAFailureThoughNotReportedAsOne() {
        #expect(Captured.output("xcodeTestsPassed").summary == .init(ok: true, detail: "5 passed"))
        #expect(Captured.output("xcodeTestsFailed").summary == .init(ok: false, detail: "3 of 5 failed · MacroProbeTests/testMacro()"))
        #expect(Captured.output("xcodeTestsBuildFailed", isError: true).summary == .init(ok: false, detail: "build failed, tests didn't run"))
    }

    @Test func severalBuildErrorsAreCounted() {
        let errors = (1...3).map { #"{"classification":"error","filePath":"/a/View\#($0).swift","lineNumber":\#($0),"message":"problem \#($0)"}"# }
        let text = #"{"buildResult":"The build failed","errors":[\#(errors.joined(separator: ","))]}"#
        #expect(ToolOutput(text: text, server: .xcode).summary == .init(ok: false, detail: "3 errors · View1.swift:1 problem 1"))
    }

    @Test func anUncapturedShapeFallsBackToWhetherTheServerReportedAnError() {
        #expect(ToolOutput(text: "something new", server: .mobileBuildMCP, isError: true).summary == .init(ok: false))
        #expect(ToolOutput(text: "also new", server: .mobileBuildMCP).summary == .init(ok: true))
        #expect(ToolOutput(text: #"{"unexpected":true}"#, server: .xcode).summary == .init(ok: true))
        #expect(ToolOutput(text: #"{"unexpected":true}"#, server: .mobileBuildMCP, isError: true).summary == .init(ok: false))
    }

    @Test func eachServersOutputIsReadOnlyAsThatServers() {
        // MobileBuildMCP's wording in another server's output means nothing.
        #expect(ToolOutput(text: "❌ Build failed", server: .xcode).summary == .init(ok: true))
        #expect(ToolOutput(text: "❌ Build failed", server: .mobileBuildMCP).summary == .init(ok: false))
    }

    @Test func aFieldOfAnotherTypeLosesOnlyItself() {
        let build = #"{"buildResult":"The build failed","errors":[{"classification":"error","filePath":"/a/B.swift","lineNumber":12,"message":5}]}"#
        #expect(ToolOutput(text: build, server: .xcode).failures == [.init(title: "B.swift:12", message: "")])
        let tests = #"{"schema":"mobilebuildmcp.output.test-result","data":{"summary":{"status":"SUCCEEDED","durationMs":"soon","counts":{"passed":3,"failed":0,"skipped":0}}}}"#
        #expect(ToolOutput(text: tests, server: .mobileBuildMCP).summary == .init(ok: true, detail: "3 passed"))
        #expect(ToolOutput(text: tests, server: .mobileBuildMCP).reportedDuration == nil)
    }

    /// A multi-line message is one line in the outcome: its whitespace runs, newlines among them, become one space, so
    /// the band stays one line.
    @Test func aMultiLineDetailIsOneLine() {
        let text = #"{"buildResult":"The build failed","errors":[{"classification":"error","filePath":"/a/B.swift","lineNumber":1,"message":"Unable to run.\n  Reason:\tthe device is busy.\n"}]}"#
        #expect(ToolOutput(text: text, server: .xcode).summary.detail?.hasSuffix("B.swift:1 Unable to run. Reason: the device is busy.") == true, "\(ToolOutput(text: text, server: .xcode).summary.detail ?? "")")
    }

    /// A long detail stays whole: the band and its rows cut to their width, and a toast and a notification apply the
    /// platform's own limits.
    @Test func aLongDetailStaysWhole() {
        let message = String(repeating: "x", count: 200)
        let text = #"{"buildResult":"The build failed","errors":[{"classification":"error","filePath":"/a/B.swift","lineNumber":1,"message":"\#(message)"}]}"#
        let detail = ToolOutput(text: text, server: .xcode).summary.detail ?? ""
        #expect(detail.hasSuffix(" " + message), "\(detail)")
    }

    @Test func eachServerReportsHowLongTheRunItselfTook() {
        #expect(Captured.output("xcodeBuildPassed").reportedDuration == 3_857)
        #expect(Captured.output("xcodeTestsPassed").reportedDuration == nil)
        #expect(ToolOutput(text: "Build succeeded", server: .mobileBuildMCP).reportedDuration == nil)
    }

    @Test func aTestRunSaysHowManyTestsItRan() {
        #expect(Captured.output("xcodeTestsPassed").testTotal == 5)
    }
}

@Suite struct FailureListTests {
    @Test func anXcodeMCPCompileErrorIsListedByFileAndLine() {
        #expect(Captured.output("xcodeBuildFailed").failures == [.init(title: "MacroProbe.swift:13", message: "Cannot convert value of type 'String' to specified type 'Int'")])
    }

    @Test func aTestRunWhoseBuildFailedListsWhyItNeverRan() {
        let failures = Captured.output("mobileTestsBuildFailed").failures
        #expect(failures.map(\.title) == ["Failed to build workspace MacroProbe with scheme MacroProbe-Package."], "the coverage runtime failing to write its profile is not why the run failed")
        #expect(failures.last?.message.hasPrefix("Cannot test target “MacroProbeTests” on “iPhone 16”: Missing test product") == true)
        #expect(Captured.output("mobileTestsBuildFailed").reportedErrors.map { String($0.message.prefix(18)) } == ["Failed to build wo"], "why reads these")
    }

    @Test func theXcodeMCPFailingTestsCarryTheirOwnMessageAndLocation() {
        let expansion = "Issue recorded: Macro expansion did not produce the expected expanded source"
        #expect(Captured.output("xcodeTestsFailed").failures == [
            .init(title: "MacroProbeTests/testMacro()", message: expansion, where: "MacroProbeTests.swift:19", isTest: true),
            .init(title: "MacroProbeTests/testMacroWithStringLiteral()", message: expansion, where: "MacroProbeTests.swift:35", isTest: true),
            .init(title: "PlainTests/testConcatenation()", message: #"XCTAssertEqual failed: ("ab") is not equal to ("ba") - strings join left to right"#, where: "PlainTests.swift:5", isTest: true),
        ])
    }

    /// Only a failing test can later pass: the ledger keeps tests, never compile errors.
    @Test func onlyAFailingTestIsMarkedATest() {
        #expect(Captured.output("xcodeTestsFailed").failures.map(\.isTest) == [true, true, true])
        #expect(ToolOutput(text: "🧪 Test\n\nTest Failures (1):\n\n  ✗ FormatterTests / test_symbol(): failed - deliberate failure\n\n❌ 1 test failed, 0 passed, 0 skipped (⏱️ 30.7s)", server: .mobileBuildMCP).failures.map(\.isTest) == [true])
        #expect(Captured.output("xcodeBuildFailed").failures.allSatisfy { !$0.isTest })
    }

    @Test func aPassingRunHasNoFailures() {
        for name in ["xcodeBuildPassed", "xcodeTestsPassed"] {
            #expect(Captured.output(name).failures.isEmpty, "\(name)")
        }
    }

    @Test func anXCTFailReadsAsItsOwnMessage() {
        let text = "🧪 Test\n\nTest Failures (1):\n\n  ✗ FormatterTests / test_symbol(): failed - deliberate failure\n\n❌ 1 test failed, 0 passed, 0 skipped (⏱️ 30.7s)"
        #expect(ToolOutput(text: text, server: .mobileBuildMCP).failures == [.init(title: "FormatterTests/test_symbol", message: "deliberate failure", isTest: true)])
    }
}

/// A failing run's text as MobileBuildMCP returns it with `showTestTiming` on: every passing test listed.
func failingRunText(passing: Int) -> String {
    (["🧪 Test", "", "Test Failures (1):", "", #"  ✗ FormatterTests / test_symbol(): XCTAssertEqual failed: ("4") is not equal to ("3")"#, "", "Test Results:"]
        + (0..<passing).map { "  ✅ FormatterTests/test_case\($0)() (0.001s)" }
        + ["  ❌ FormatterTests/test_symbol() (0.010s)", "", "❌ 1 test failed, \(passing) passed, 0 skipped (⏱️ 65.0s)", "  └ Files:",
           "     └── ~/Library/Developer/MobileBuildMCP/workspaces/sample-0000/logs/test_sim.log — Build Logs"])
        .joined(separator: "\n")
}

@Suite struct CompactionTests {
    @Test func aFailingRunKeepsItsFailuresAndSummaryAndCountsItsPassingTests() {
        #expect(ToolOutput(text: failingRunText(passing: 40), server: .mobileBuildMCP).compactTestText == [
            "🧪 Test", "", "Test Failures (1):", "", #"  ✗ FormatterTests / test_symbol(): XCTAssertEqual failed: ("4") is not equal to ("3")"#, "",
            "Test Results:", "  (40 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)", "",
            "❌ 1 test failed, 40 passed, 0 skipped (⏱️ 65.0s)", "  └ Files:",
            "     └── ~/Library/Developer/MobileBuildMCP/workspaces/sample-0000/logs/test_sim.log — Build Logs",
        ].joined(separator: "\n"))
    }

    /// MobileBuildMCP's MCP results open with a blank line; the run is shortened all the same.
    @Test func aRunOpeningWithABlankLineIsShortenedToo() {
        #expect(ToolOutput(text: "\n" + failingRunText(passing: 40), server: .mobileBuildMCP).compactTestText?.contains("  (40 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)") == true)
    }

    /// Passing tests are counted whenever the count's sentence is shorter than the lines it replaces: two passing tests
    /// stay listed, their 82 characters against the sentence's 105, and three, 123, are counted. The failing tests' lines
    /// dropped beside them aren't part of the comparison.
    @Test func aListIsCountedWhenItsCountIsShorterThanItsLines() {
        #expect(ToolOutput(text: failingRunText(passing: 1), server: .mobileBuildMCP).compactTestText == nil)
        #expect(ToolOutput(text: failingRunText(passing: 2), server: .mobileBuildMCP).compactTestText == nil)
        #expect(ToolOutput(text: failingRunText(passing: 3), server: .mobileBuildMCP).compactTestText?.contains("Test Results:\n  (3 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)\n\n") == true)
        #expect(ToolOutput(text: failingRunText(passing: 5), server: .mobileBuildMCP).compactTestText?.contains("Test Results:\n  (5 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)\n\n❌ 1 test failed, 5 passed") == true)
        #expect(ToolOutput(text: failingRunText(passing: 0), server: .mobileBuildMCP).compactTestText == nil)
    }

    /// A repeated run's passing test keeps the line that counts its runs; the other passing tests are counted.
    @Test func aRepeatedTestKeepsTheLineCountingItsRuns() {
        let text = failingRunText(passing: 6).replacingOccurrences(of: "  ✅ FormatterTests/test_case0() (0.001s)", with: "  ✅ FormatterTests/test_case0(): passed 5 of 5 runs")
        #expect(ToolOutput(text: text, server: .mobileBuildMCP).compactTestText?.contains("Test Results:\n  (5 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)\n  ✅ FormatterTests/test_case0(): passed 5 of 5 runs\n\n❌ 1 test failed, 6 passed") == true)
        let onlyRepeated = failingRunText(passing: 1).replacingOccurrences(of: "  ✅ FormatterTests/test_case0() (0.001s)", with: "  ✅ FormatterTests/test_case0(): passed 5 of 5 runs")
        #expect(ToolOutput(text: onlyRepeated, server: .mobileBuildMCP).compactTestText == nil)
        #expect(MobileBuildMCPLine.countsRuns("  ✅ FormatterTests/test_case0(): " + MobileBuildMCPLine.passedRuns(5, of: 5)))
    }

    /// An expected failure is listed as passed but not counted as passed in the summary, as in the timing capture: with
    /// no passing test to count, the list stays as written.
    @Test func aListWhoseSummaryCountsNoPassingTestIsLeftAsWritten() {
        let text = failingRunText(passing: 1).replacingOccurrences(of: "1 test failed, 1 passed", with: "1 test failed, 0 passed")
        #expect(ToolOutput(text: text, server: .mobileBuildMCP).compactTestText == nil)
        let repeated = failingRunText(passing: 2).replacingOccurrences(of: "  ✅ FormatterTests/test_case0() (0.001s)", with: "  ✅ FormatterTests/test_case0(): passed 5 of 5 runs")
        #expect(ToolOutput(text: repeated.replacingOccurrences(of: "1 test failed, 2 passed", with: "1 test failed, 1 passed"), server: .mobileBuildMCP).compactTestText == nil)
    }

    @Test func aListClaudeCodeAlreadyCutIsCountedWhole() {
        let cut = failingRunText(passing: 40).replacingOccurrences(of: "  ✅ FormatterTests/test_case20() (0.001s)", with: "\n... [71437 characters truncated] ...\n\nTests/test_case20() (0.001s)")
        let compact = ToolOutput(text: cut, server: .mobileBuildMCP).compactTestText ?? ""
        #expect(compact.contains("Test Results:\n  (40 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)\n\n❌ 1 test failed, 40 passed"))
        #expect(!compact.contains("truncated"))
        #expect(!compact.contains("test_case20"))
        let short = failingRunText(passing: 2).replacingOccurrences(of: "  ✅ FormatterTests/test_case1() (0.001s)", with: "\n... [71437 characters truncated] ...\n\nterTests/test_case38() (0.001s)").replacingOccurrences(of: "1 test failed, 2 passed", with: "1 test failed, 40 passed")
        #expect(ToolOutput(text: short, server: .mobileBuildMCP).compactTestText?.contains("Test Results:\n  (40 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)\n\n❌ 1 test failed, 40 passed") == true)
    }

    /// Claude Code may cut a long result where the list's heading was, along with the failures above it, which xcrew then
    /// writes back from the bundle below the list: the passing tests after the cut are counted all the same.
    @Test func aListWhoseHeadingClaudeCodeCutIsCountedWhole() {
        let text = (["🧪 Test", "", "Warnings (1):", "", "  ⚠ unused variable in /work/App/Sources/Feature/Desig", "", "... [33393 characters truncated] ...", "", "elTests/test_partial() (0.003s)"]
            + (0..<40).map { "  ✅ FormatterTests/test_case\($0)() (0.001s)" }
            + ["  ❌ FormatterTests/test_symbol() (0.010s)", "  ⏭️ FormatterTests/test_skipped() (0.000s)", "      skipped: waiting on the new API", "",
               "Test Failures (1):", "", #"  ✗ FormatterTests / test_symbol(): XCTAssertEqual failed: ("4") is not equal to ("3")"#, "",
               "❌ 1 test failed, 41 passed, 1 skipped (⏱️ 65.0s)"])
            .joined(separator: "\n")
        #expect(ToolOutput(text: text, server: .mobileBuildMCP).compactTestText == [
            "🧪 Test", "", "Warnings (1):", "", "  ⚠ unused variable in /work/App/Sources/Feature/Desig", "", "... [33393 characters truncated] ...", "",
            "Test Results:", "  (41 passing tests left out: the run's result bundle lists them; failing tests are listed in full below)",
            "  ⏭️ FormatterTests/test_skipped() (0.000s)", "      skipped: waiting on the new API", "",
            "Test Failures (1):", "", #"  ✗ FormatterTests / test_symbol(): XCTAssertEqual failed: ("4") is not equal to ("3")"#, "",
            "❌ 1 test failed, 41 passed, 1 skipped (⏱️ 65.0s)",
        ].joined(separator: "\n"))
    }

    @Test func skippedTestsKeepTheirLinesAndReasons() {
        let withSkip = failingRunText(passing: 40).replacingOccurrences(of: "  ❌ FormatterTests/test_symbol() (0.010s)", with: "  ⏭️ FormatterTests/test_skipped() (0.000s)\n      skipped: waiting on the new API\n  ❌ FormatterTests/test_symbol() (0.010s)")
        #expect(ToolOutput(text: withSkip, server: .mobileBuildMCP).compactTestText?.contains("  (40 passing tests left out: the run's result bundle lists them; failing tests are listed in full above)\n  ⏭️ FormatterTests/test_skipped() (0.000s)\n      skipped: waiting on the new API\n\n❌") == true)
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aTestRunWithNoExcerptIsLeftAlone() throws {
        #expect(try Raw.output("serial").mobileText?.withoutExcerpts() == nil)
    }

    /// The coverage runtime's write failure is left out of the shortened text and its count, and is never read as the
    /// lines that go on from an error above it; another of its errors stays.
    @Test func theCoverageRuntimesWriteFailureIsLeftOut() {
        let shortened = Captured.output("mobileTestsBuildFailed").mobileText?.withoutExcerpts()?.text ?? ""
        #expect(shortened.contains("Errors (1):") && !shortened.contains("LLVM Profile Error"))
        let adjoining = "🧪 Test\n\nErrors (2):\n\n  ✗ Build failed: linker error\n  ✗ LLVM Profile Error: Failed to write file \"default.profraw\": Operation not permitted\n"
        #expect(ToolOutput(text: adjoining, server: .mobileBuildMCP).reportedErrors.map(\.detail) == [[]])
        let corrupt = "🧪 Test\n\nErrors (1):\n\n  ✗ LLVM Profile Error: Invalid profile data to merge\n"
        #expect(ToolOutput(text: corrupt, server: .mobileBuildMCP).failures.map(\.title) == ["LLVM Profile Error"])
    }
}

@Suite struct ResultBundleTests {
    @Test func theBundleIsFoundFromEitherShapeOfResult() {
        #expect(ResultBundle.path(in: ToolOutput(text: Captured.text("mobileTestsFailedUnlocated"), server: .mobileBuildMCP), home: Captured.home) == "\(Captured.workspace)/result-bundles/test_sim_1.xcresult")
    }

    /// Swift Testing's `.disabled` writes its reason after `Test skipped: `, which goes as XCTest's prefix does.
    @Test func aSwiftTestingSkipsReasonIsItsOwnToo() {
        let listing = #"{"testNodes":[{"nodeType":"Test Case","nodeIdentifier":"ShapesTests/skipped()","name":"skipped()","result":"Skipped","durationInSeconds":0,"children":[{"nodeType":"Skip Message","name":"Test skipped: skipped on purpose"}]}]}"#
        #expect(ResultBundle.skippedTests(listing: TestList(listing)).map(\.skip.reason) == ["skipped on purpose"])
    }

    /// A test the list counts passed in one target is still failed when another target's test of that id failed.
    @Test func aTestPassedInOneTargetAndFailedInAnotherIsNotPassed() {
        let listing = #"{"testNodes":[{"nodeType":"Unit test bundle","name":"ModuleATests","children":[{"nodeType":"Test Case","nodeIdentifier":"LoginTests/testValidates()","result":"Failed"}]},{"nodeType":"Unit test bundle","name":"ModuleBTests","children":[{"nodeType":"Test Case","nodeIdentifier":"LoginTests/testValidates()","result":"Passed"},{"nodeType":"Test Case","nodeIdentifier":"LoginTests/testLogsIn()","result":"Passed"}]}]}"#
        #expect(ResultBundle.passedTests(listing: TestList(listing)) == [TestID(xcresultID: "LoginTests/testLogsIn()")])
    }

    /// A failing run that also skipped a test reads its test list once, before its failure is looked up: the list holds
    /// the id xcresulttool knows each failed test by, and the skip.
    @Test func aRunsTestListIsReadOnceBeforeItsFailuresAreLookedUp() async throws {
        let text = Captured.text("mobileTestsFailedUnlocated")
            .replacingOccurrences(of: "  ❌ FormatterTests/test_symbol() (4.774s)\n", with: "  ❌ FormatterTests/test_symbol() (4.774s)\n  ⏭️ FormatterTests/test_later() (0.000s)\n")
            .replacingOccurrences(of: "1 passed, 0 skipped", with: "1 passed, 1 skipped")
        let runner = RecordingRunner(FakeRunner())
        _ = await Report.make(kind: .test, output: ToolOutput(text: text, server: .mobileBuildMCP, isError: true), home: Captured.home, runner: runner)
        let details = try #require(runner.asked.firstIndex { $0.contains("test-results test-details") }, "\(runner.asked)")
        let list = try #require(runner.asked.firstIndex { $0.contains("test-results tests ") }, "\(runner.asked)")
        #expect(list < details, "\(runner.asked)")
        #expect(runner.asked.filter { $0.contains("test-results tests ") }.count == 1, "\(runner.asked)")
    }

    /// A skipped line that names no test, with no skip counted, reads no test list: nothing names a skip to explain.
    @Test func aSkippedLineNamingNoTestReadsNoTestList() async {
        let runner = RecordingRunner(FakeRunner())
        let text = MobileText("🧪 Test\n\nTest Results:\n  ⏭️ something odd\n")
        #expect(await FailureNotes.adding(to: text, from: ResultBundle(path: "/b.xcresult", runner: runner), cli: .bare) == nil)
        #expect(runner.asked.isEmpty, "\(runner.asked)")
    }

    /// The captured run's result bundle, where `Captured.text("mobileTestsFailedUnlocated")` names it.
    static let bundle = "\(Captured.workspace)/result-bundles/test_sim_1.xcresult"

    /// A failed `FormatterTests` case of a test list, its one failure's message at `FormatterTests.swift:line`.
    static func failed(_ name: String, _ message: String, _ line: Int) -> String {
        #"{"nodeType":"Test Case","nodeIdentifier":"FormatterTests/\#(name)","name":"\#(name)","result":"Failed","children":[{"nodeType":"Failure Message","name":"\#(message)","sourceLocation":{"filePath":"/Users/dev/App/Tests/FormatterTests.swift","lineNumber":\#(line)}}]}"#
    }

    /// A failing run with a result bundle takes its failed tests from the bundle's test list, each once, with the message
    /// and place its first failure gives, though the text lists fewer. They keep the run's order, the text's: one it
    /// leaves out goes after, and the summary still names the run's first.
    @Test func aRunsFailedTestsAreItsBundlesWhenItHasOne() async throws {
        let listing = #"{"testNodes":[{"nodeType":"Unit test bundle","name":"AppTests","children":["# + Self.failed("test_euro()", "XCTAssertEqual failed: (1) is not equal to (2)", 12) + "," + Self.failed("test_symbol()", "failed - deliberate failure", 7) + "]}]}"
        let runner = FakeRunner(responses: ["xcrun xcresulttool get test-results tests --path \(Self.bundle) --compact": .init(status: 0, stdout: listing)])
        let report = await Report.make(kind: .test, output: Captured.output("mobileTestsFailedUnlocated", isError: true), home: Captured.home, runner: runner)
        #expect(report.failures.map(\.title) == ["FormatterTests/test_symbol", "FormatterTests/test_euro"])
        #expect(report.failures.map(\.message) == ["deliberate failure", "XCTAssertEqual failed: (1) is not equal to (2)"])
        #expect(report.failures.map(\.where) == ["FormatterTests.swift:7", "FormatterTests.swift:12"])
        #expect(report.detail?.hasSuffix("FormatterTests/test_symbol") == true, "\(report.detail ?? "")")
    }

    /// The bundle lists its tests by plan, target and suite, not in the order they failed: a run's failures keep the
    /// text's order, which the summary's first failing test follows, with the bundle's content.
    @Test func aRunsFailuresKeepTheRunsOrderNotTheBundles() async throws {
        let listing = #"{"testNodes":[{"nodeType":"Unit test bundle","name":"AppTests","children":["# + Self.failed("test_euro()", "euro differs", 12) + "," + Self.failed("test_symbol()", "symbol differs", 7) + "]}]}"
        let text = Captured.text("mobileTestsFailedUnlocated")
            .replacingOccurrences(of: "Test Failures (1):\n\n  ✗ FormatterTests / test_symbol(): failed - deliberate failure\n", with: "Test Failures (2):\n\n  ✗ FormatterTests / test_symbol(): failed - deliberate failure\n  ✗ FormatterTests / test_euro(): euro differs\n")
            .replacingOccurrences(of: "  ✅ FormatterTests/test_euro() (0.001s)\n", with: "  ❌ FormatterTests/test_euro() (0.001s)\n")
            .replacingOccurrences(of: "❌ 1 test failed, 1 passed", with: "❌ 2 tests failed, 0 passed")
        let runner = FakeRunner(responses: ["xcrun xcresulttool get test-results tests --path \(Self.bundle) --compact": .init(status: 0, stdout: listing)])
        let report = await Report.make(kind: .test, output: ToolOutput(text: text, server: .mobileBuildMCP, isError: true), home: Captured.home, runner: runner)
        #expect(report.failures.map(\.title) == ["FormatterTests/test_symbol", "FormatterTests/test_euro"])
        #expect(report.failures.map(\.message) == ["symbol differs", "euro differs"])
        #expect(report.detail?.hasSuffix("FormatterTests/test_symbol") == true, "\(report.detail ?? "")")
    }

    /// The summary names the first test still failed, not one the test list counts passed.
    @Test func theSummaryNamesTheFirstTestStillFailed() {
        #expect(Report.naming("1 of 4 failed · ProbeTests/testAFlaky", first: "ProbeTests/testFails", insteadOf: "ProbeTests/testAFlaky") == "1 of 4 failed · ProbeTests/testFails")
        #expect(Report.naming("1 of 4 failed · ProbeTests/testFails", first: "ProbeTests/testFails", insteadOf: "ProbeTests/testFails") == "1 of 4 failed · ProbeTests/testFails")
        #expect(Report.naming("12 passed", first: nil, insteadOf: nil) == "12 passed")
        #expect(Report.naming("1 of 4 failed · ProbeTests/testFlaky", first: nil, insteadOf: "ProbeTests/testFlaky") == "1 of 4 failed")
        #expect(Report.naming("1 of 4 failed", first: nil, insteadOf: nil) == "1 of 4 failed")
    }

    @Test func anAnswerThatIsNoneOfThemGivesNothing() {
        #expect(ResultBundle.sourceLocation(details: "not json") == nil)
        #expect(ResultBundle.crashSummary(log: "not a crash log") == nil)
        #expect(ResultBundle.skippedTests(listing: TestList("not json")).isEmpty)
        #expect(ResultBundle.expectedFailuresNote(summary: #"{"totalTestCount":3,"passedTests":3,"expectedFailures":0}"#) == nil)
        #expect(ResultBundle.expectedFailuresNote(summary: "not json") == nil)
    }
}

@Suite struct FailureNotesTests {
    /// The bundle of the real serial run with `showTestTiming` on (`captures/raw/timing`), answering for its crash, its
    /// failures and its test list as `xcresulttool` answered, with its crash log, or `crashLog`, as its export.
    static func timing(crashLog: String? = nil) throws -> ResultBundle {
        let bundle = try Raw.bundle("timing")
        let export = FileManager.default.temporaryDirectory.appending(path: "xcrew-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        try (crashLog ?? Raw.file("timing.crash.ips")).write(to: export.appending(path: "crash.ips"), atomically: true, encoding: .utf8)
        let xcresulttool = "xcrun xcresulttool"
        var responses: [String: CommandResult] = [
            "\(xcresulttool) export attachments --path \(bundle) --output-path \(export.path) --test-id CrashTests/testOutOfRange() --only-failures": .init(status: 0),
            "\(xcresulttool) get test-results tests --path \(bundle) --compact": .init(status: 0, stdout: try Raw.file("timing.tests.json")),
        ]
        for test in ["CrashTests.testOutOfRange", "ProbeTests.testFails", "ProbeTests.testFlaky", "ProbeTests.testExpectedFailure"] {
            let id = test.replacingOccurrences(of: ".", with: "/") + "()"
            responses["\(xcresulttool) get test-results test-details --test-id \(id) --path \(bundle) --compact"] = .init(status: 0, stdout: try Raw.file("timing.details.\(test).json"))
        }
        return ResultBundle(path: bundle, runner: FakeRunner(responses: responses), exportFolder: { export })
    }

    static let crash = "✗ CrashTests / testOutOfRange(): Crash: xctest at CrashTests.testOutOfRange()\n    ProbeTests.swift:35\n"

    /// A Swift Testing test's display name is its name in a failure line, spaces and all: the nested capture's
    /// `Inner / Adds numbers: Expectation failed: 1 + 1 == 3`, its message from the first `: ` after the name.
    @Test func aDisplayNameWithSpacesIsATestsName() throws {
        let failing = try #require(MobileBuildMCPLine.test(in: "Inner / Adds numbers: Expectation failed: 1 + 1 == 3"))
        #expect(failing.test == TestID(suite: "Inner", name: "Adds numbers"))
        #expect(failing.message == "Expectation failed: 1 + 1 == 3")
    }

    /// A process's own crash under `System Failures` that names no test, as one worded `Test crashed with signal`, is no
    /// test's failure, though a name may now hold spaces.
    @Test func aProcessCrashNamingNoTestIsNoTests() {
        #expect(MobileBuildMCPLine.test(in: "System Failures / xctest (9) encountered an error: Test crashed with signal SIGSEGV") == nil)
    }

    @Test func aFailureGetsTheLocationTheBundleRecorded() async throws {
        let bundle = "\(Captured.workspace)/result-bundles/test_sim_1.xcresult"
        let runner = FakeRunner(responses: [
            "xcrun xcresulttool get test-results test-details --test-id FormatterTests/test_symbol() --path \(bundle) --compact": .init(status: 0, stdout: Captured.text("xcresultFailureDetails")),
        ])
        let added = await FailureNotes.addingText(to: Captured.text("mobileTestsFailedUnlocated"), from: ResultBundle(path: bundle, runner: runner))
        #expect(added.contains("failed - deliberate failure\n    /Users/dev/App/Tests/FormatterTests.swift:7"))
        // The location lands as the failure's own location line, as if the server had written it.
        let model = await FailureNotes.adding(to: MobileText(Captured.text("mobileTestsFailedUnlocated")), from: ResultBundle(path: bundle, runner: runner), cli: .bare)
        let failure = try #require(model?.text.lines.firstIndex { $0.failing?.test == TestID(suite: "FormatterTests", name: "test_symbol") })
        #expect(model?.text.location(after: failure)?.line == "7")
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aCrashGetsItsExceptionAndFramesAndASkipItsReason() async throws {
        let added = await FailureNotes.addingText(to: try Raw.text("timing"), from: try Self.timing())
        let frames = [
            "crashed: EXC_BREAKPOINT (SIGTRAP)",
            "Fatal error: Index out of range",
            "libswiftCore.dylib  closure #1 in closure #1 in _assertionFailure(_:_:file:line:flags:)",
            "libswiftCore.dylib  _assertionFailure(_:_:file:line:flags:)",
            "libswiftCore.dylib  Array._checkSubscript(_:wasNativeTypeChecked:)",
            "libswiftCore.dylib  Array.subscript.getter",
            "FeatureTests  CrashTests.testOutOfRange()",
        ]
        #expect(added.contains(Self.crash + frames.map { "      \($0)\n" }.joined() + "\n"), "\(added)")
        #expect(added.contains("  ⏭️ ProbeTests/testSkipped (0.009s)\n      skipped: waits for the farewell screen"), "\(added)")
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aSkippedTestTheTextLeftOutIsAddedFromTheBundle() async throws {
        let text = try Raw.text("timing").replacingOccurrences(of: "  ⏭️ ProbeTests/testSkipped (0.009s)\n", with: "")
        let added = await FailureNotes.addingText(to: text, from: try Self.timing())
        #expect(added.contains("  ⏭️ ProbeTests/testSkipped() (0.009s)\n      skipped: waits for the farewell screen"), "\(added)")
    }

    /// The Swift runtime's own words for a trap, as the run prints them under Errors, the xctest log's prefix or not:
    /// a precondition or an assertion as much as a fatal error.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aCrashsRuntimeErrorIsReadFromTheRunsErrorsInEachOfSwiftsWords() async throws {
        for said in ["Fatal error: Index out of range", "Precondition failed: the queue is empty", "Assertion failed: no session"] {
            let text = try Raw.text("timing").replacingOccurrences(of: "Fatal error: Index out of range", with: said)
            let added = await FailureNotes.addingText(to: text, from: try Self.timing())
            #expect(added.contains("      crashed: EXC_BREAKPOINT (SIGTRAP)\n      \(said)\n"), "\(added)")
            #expect(added.components(separatedBy: "      \(said)").count == 2, "\(added)")
        }
    }

    /// A repeated test's failures at another place are its own, not another run's: they stay.
    @Test func aRepeatedTestsFailureElsewhereStays() async {
        let text = "\n🧪 Test\n\nTest Failures (3):\n\n  ✗ ProbeTests / testTwice: first assertion\n    /work/App/Tests/ProbeTests.swift:10\n\n  ✗ ProbeTests / testTwice: second assertion\n    /work/App/Tests/ProbeTests.swift:14\n\n  ✗ ProbeTests / testTwice: first assertion\n    /work/App/Tests/ProbeTests.swift:10\n\n❌ 1 test failed, 0 passed, 0 skipped (⏱️ 1.0s)"
        let listing = #"{"testNodes":[{"nodeType":"Test Case","nodeIdentifier":"ProbeTests/testTwice()","result":"Failed","children":[{"nodeType":"Repetition","result":"Failed"},{"nodeType":"Repetition","result":"Failed"}]}]}"#
        let repeated = ResultBundle.repetitions(listing: TestList(listing))
        let added = await FailureNotes.adding(to: MobileText(text), from: ResultBundle(path: "/b.xcresult", runner: FakeRunner()), repetitions: repeated, cli: .bare)?.text.text ?? text
        #expect(added.contains("second assertion\n    /work/App/Tests/ProbeTests.swift:14"), "\(added)")
        #expect(added.components(separatedBy: "first assertion").count == 2, "\(added)")
        #expect(added.contains("Test Failures (2):"), "\(added)")
    }

    /// A nested suite's test's line is its own frame too, `Outer.Inner.test()`, found by the bundle's id for it.
    @Test func aNestedSuitesCrashsLineIsTheTestsOwnFrame() {
        let log = #"{"app_name":"xctest"}\#n{"faultingThread":0,"exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"usedImages":[{"name":"libswiftCore.dylib"},{"name":"Model"},{"name":"NestedTests"}],"threads":[{"frames":[{"imageIndex":0,"symbol":"_assertionFailure(_:_:file:line:flags:)"},{"imageIndex":1,"symbol":"Model.load()","sourceFile":"/work/Packages/Model/Sources/Model.swift","sourceLine":10},{"imageIndex":2,"symbol":"Outer.Inner.test()","sourceFile":"/work/App/Tests/NestedTests.swift","sourceLine":20}]}]}"#
        #expect(ResultBundle.crashReport(log: log, test: TestID(xcresultID: "Outer/Inner/test()"))?.location == "NestedTests.swift:20")
    }

    /// A top-level test's line is its own frame too, its function in its module, `AppTests.seededFailure()`, and not a
    /// helper's whose name ends as its does, `Helpers.reseededFailure()`.
    @Test func aTopLevelTestsCrashsLineIsItsOwnFrame() {
        let log = #"{"app_name":"xctest"}\#n{"faultingThread":0,"exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"usedImages":[{"name":"libswiftCore.dylib"},{"name":"Queue"},{"name":"AppTests"}],"threads":[{"frames":[{"imageIndex":0,"symbol":"_assertionFailure(_:_:file:line:flags:)"},{"imageIndex":1,"symbol":"Queue.pop()","sourceFile":"/work/Packages/Queue/Sources/Queue.swift","sourceLine":40},{"imageIndex":2,"symbol":"Helpers.reseededFailure()","sourceFile":"/work/App/Tests/Helpers.swift","sourceLine":4},{"imageIndex":2,"symbol":"AppTests.seededFailure()","sourceFile":"/work/App/Tests/SeededTests.swift","sourceLine":9}]}]}"#
        #expect(ResultBundle.crashReport(log: log, test: TestID(xcresultID: "seededFailure()"))?.location == "SeededTests.swift:9")
    }

    /// The test's line is its own frame, found by its name, though a dependency built from source trapped first.
    @Test func aCrashsLineIsTheTestsOwnFrame() {
        let log = #"{"app_name":"xctest"}\#n{"faultingThread":0,"exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"usedImages":[{"name":"libswiftCore.dylib"},{"name":"Queue"},{"name":"AppTests"}],"threads":[{"frames":[{"imageIndex":0,"symbol":"_assertionFailure(_:_:file:line:flags:)"},{"imageIndex":1,"symbol":"Queue.pop()","sourceFile":"/work/Packages/Queue/Sources/Queue.swift","sourceLine":40},{"imageIndex":2,"symbol":"QueueTests.testPop()","sourceFile":"/work/App/Tests/QueueTests.swift","sourceLine":12}]}]}"#
        #expect(ResultBundle.crashReport(log: log, test: TestID(suite: "QueueTests", name: "testPop"))?.location == "QueueTests.swift:12")
        #expect(ResultBundle.crashReport(log: log, test: TestID(suite: "QueueTests", name: "testPop"))?.summary.last == "AppTests  QueueTests.testPop()")
    }

    /// A crash log without an exception still heads its frames with the runtime's error.
    /// The real crash log without its exception, as a log may come.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aRuntimeErrorHeadsTheFramesWithoutAnException() async throws {
        let log = try Raw.file("timing.crash.ips")
        let header = try #require(log.firstIndex(of: "\n"))
        var body = try #require(try JSONSerialization.jsonObject(with: Data(log[log.index(after: header)...].utf8)) as? [String: Any])
        body["exception"] = nil
        let withoutException = String(log[...header]) + String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
        let added = await FailureNotes.addingText(to: try Raw.text("timing"), from: try Self.timing(crashLog: withoutException))
        #expect(added.contains(Self.crash + "      Fatal error: Index out of range\n      libswiftCore.dylib"), "\(added)")
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aFailureTheServerLocatedIsNotLookedUp() async throws {
        // Every xcresulttool call would answer "not found"; the text comes back as it was.
        let text = try Raw.text("serial")
        #expect(await FailureNotes.addingText(to: text, from: ResultBundle(path: "/b.xcresult", runner: FakeRunner())) == text)
    }
}

@Suite struct RunLogTests {
    static let preamble = "Command line invocation:\n    /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild -workspace /Users/dev/App/App.xcworkspace -scheme Utility\n\nTarget 'Utility' in project 'Foundation' (no dependencies)\n"
    static let compiling = "SwiftCompile normal arm64 /Users/dev/App/Sources/Utility/CurrencyFormatter.swift (in target 'Utility' from project 'Foundation')\n    cd /Users/dev/App\n"
    static let linking = "Ld /Users/dev/App/Build/Products/Debug-iphonesimulator/Utility.framework/Utility normal (in target 'Utility' from project 'Foundation')\n"
    static let signing = "CodeSign /Users/dev/App/Build/Products/Debug/MockMacros (in target 'MockMacros' from project 'Mocks')\n"
    static let otherTask = "ProcessInfoPlistFile /Users/dev/App/Build/Products/Debug-iphonesimulator/Utility.framework/Info.plist (in target 'Utility' from project 'Foundation')\n"
    static let testBuildDone = "** TEST BUILD SUCCEEDED **\n\n"
    static let testingStarts = "Test Suite 'All tests' started at 2026-10-31 04:19:12.301.\n"
    /// xcodebuild's start of testing, then results, in the order a serial capture holds them. No capture holds the
    /// parallel runner's start of testing; its result lines are xcrew's own fixture's.
    static let tests = testingStarts + "Test case 'CurrencyFormatterTests.test_euroFormat()' passed on 'Clone 1 of iPhone 12 - xctest (26885)' (0.004 seconds)\nTest case 'CurrencyFormatterTests.test_poundFormat()' failed on 'Clone 1 of iPhone 12 - xctest (26885)' (0.020 seconds)\n"

    @Test func whileCompilingThePhaseNamesTheModule() {
        #expect(RunLog.phase(of: Self.preamble + Self.otherTask + Self.compiling, expectedTests: nil) == "compiling Utility")
    }

    @Test func linkingAndSigningAreNamedForTheirModule() {
        #expect(RunLog.phase(of: Self.preamble + Self.compiling + Self.linking, expectedTests: nil) == "linking Utility")
        #expect(RunLog.phase(of: Self.preamble + Self.linking + Self.signing, expectedTests: nil) == "signing MockMacros")
    }

    @Test func anyOtherTaskNamesItsModule() {
        #expect(RunLog.phase(of: Self.preamble + Self.otherTask, expectedTests: nil) == "building Utility")
    }

    @Test func onceTestsRunThePhaseCountsThem() {
        #expect(RunLog.phase(of: Self.preamble + Self.compiling + Self.tests, expectedTests: 959) == "testing 2 of 959")
        #expect(RunLog.phase(of: Self.preamble + Self.compiling + Self.tests, expectedTests: nil) == "testing · 2 done")
        #expect(RunLog.phase(of: Self.preamble + Self.compiling + Self.testingStarts, expectedTests: 959) == "testing 0 of 959")
    }

    /// Once the tests' build is done, the phase is testing, with no count until testing starts; a build's end is not.
    @Test func onceTheTestsBuildIsDoneThePhaseIsTesting() {
        #expect(RunLog.phase(of: Self.preamble + Self.compiling + Self.testBuildDone, expectedTests: 959) == "testing")
        #expect(RunLog.phase(of: Self.preamble + Self.compiling + Self.testBuildDone + Self.tests, expectedTests: 959) == "testing 2 of 959")
        #expect(RunLog.phase(of: Self.preamble + Self.compiling + "** BUILD SUCCEEDED **\n", expectedTests: 959) == "compiling Utility")
    }

    /// A log without xcodebuild's start of testing counts from MobileBuildMCP's `Testing started`, the last resort.
    @Test func withoutXcodebuildsStartTheMarkerStartsTheCount() {
        #expect(RunLog.phase(of: Self.preamble + "Testing started\n", expectedTests: 959) == "testing 0 of 959")
    }

    /// Swift Testing's start of testing starts the count as xcodebuild's does.
    @Test func swiftTestingsStartStartsTheCount() {
        #expect(RunLog.phase(of: Self.preamble + "◇ Test run started.\n✔ Test passes() passed after 0.001 seconds.\n", expectedTests: 5) == "testing 1 of 5")
    }

    /// Swift Testing's result lines as Event.HumanReadableOutputRecorder writes them, each counted as MobileBuildMCP counts it.
    @Test func eachSwiftTestingResultCountsAsMobileBuildMCPCountsIt() {
        #expect(RunLog.testsFinished(in: "✔ Test retries() passed after 0.001 seconds with 1 warning.") == 1)
        #expect(RunLog.testsFinished(in: "✘ Test fails() failed after 0.006 seconds with 2 issues (including 1 known issue).") == 1)
        #expect(RunLog.testsFinished(in: "━ Test knownIssue() passed after 0.001 seconds with 1 known issue.") == 0)
        #expect(RunLog.testsFinished(in: "\u{200B}➜ Test skipped() skipped: \"skipped on purpose\"") == 1)
        #expect(RunLog.testsFinished(in: "➜ Test skipped() skipped.") == 1)
        #expect(RunLog.testsFinished(in: "✔ Test case passing 1 argument value → 1 to parameterised(value:) passed after 0.001 seconds.") == 0)
        #expect(RunLog.testsFinished(in: "✘ Test run with 6 tests in 1 suite failed after 5.023 seconds with 1 issue.") == 0)
        #expect(RunLog.testsFinished(in: "✘ Suite ShapesTests failed after 5.020 seconds with 1 issue.") == 0)
    }

    /// A test's display name is read as its name, never as its result.
    @Test func aSwiftTestingNameIsntReadAsItsResult() {
        #expect(RunLog.testsFinished(in: "✔ Test \"handles a known issue\" passed after 0.001 seconds.") == 1)
        #expect(RunLog.testsFinished(in: "━ Test \"retries when failed after a timeout\" passed after 0.001 seconds with 1 known issue.") == 0)
    }

    /// Swift Testing names a test without its suite, so the same name in two suites is two tests, never a repeat.
    @Test func aSwiftTestingNameInTwoSuitesIsNoRepeat() {
        #expect(RunLog.phase(of: Self.preamble + "◇ Test run started.\n✔ Test decodes() passed after 0.001 seconds.\n✔ Test decodes() passed after 0.001 seconds.\n", expectedTests: 5) == "testing 2 of 5")
    }

    /// A test's start line is no result, whatever its name holds.
    @Test func aStartLineIsNoResultWhateverItsName() {
        #expect(RunLog.testsFinished(in: "◇ Test \"Shows skipped. rows\" started.") == 0)
        #expect(RunLog.testsFinished(in: "◇ Test \"was cancelled after a while\" started.") == 0)
    }

    /// A cancelled test counts as skipped, as MobileBuildMCP counts it.
    @Test func aCancelledTestCountsAsFinished() {
        #expect(RunLog.testsFinished(in: "➜ Test cancels() was cancelled after 0.001 seconds: \"cancelled on purpose\"") == 1)
    }

    /// A skip's comment can run over several lines; its first line counts the test.
    @Test func aSkipWhoseCommentRunsOverLinesCounts() {
        #expect(RunLog.testsFinished(in: "➜ Test skipped() skipped: \"first line\nsecond line\"\n") == 1)
    }

    @Test func moreTestsThanLastTimeDropsTheTotal() {
        #expect(RunLog.phase(of: Self.preamble + Self.tests, expectedTests: 1) == "testing · 2 done")
    }

    @Test func aLogWithNoTaskYetSaysNothing() {
        #expect(RunLog.phase(of: Self.preamble, expectedTests: nil) == nil)
        #expect(RunLog.phase(of: "", expectedTests: nil) == nil)
    }

    @Test func theRunsLogIsTheNewestOfItsToolInThisProjectsWorkspace() throws {
        let home = Project.temporary()
        home.write("old", to: "Library/Developer/MobileBuildMCP/workspaces/App-fc001cdb6ae6/logs/test_sim_1.log")
        home.write("other tool", to: "Library/Developer/MobileBuildMCP/workspaces/App-fc001cdb6ae6/logs/build_sim_2.log")
        home.write("other project", to: "Library/Developer/MobileBuildMCP/workspaces/Other-9999/logs/test_sim_3.log")
        let logs = home.root.appending(path: "Library/Developer/MobileBuildMCP/workspaces/App-fc001cdb6ae6/logs")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: logs.appending(path: "test_sim_1.log").path)
        home.write("new", to: "Library/Developer/MobileBuildMCP/workspaces/App-fc001cdb6ae6/logs/test_sim_4.log")
        let found = RunLog.find(tool: "test_sim", since: Date(timeIntervalSince1970: 2_000), project: URL(fileURLWithPath: "/work/App"), home: home.root)
        #expect(found?.lastPathComponent == "test_sim_4.log")
        #expect(RunLog.find(tool: "test_sim", since: .distantFuture, project: URL(fileURLWithPath: "/work/App"), home: home.root) == nil)
    }
}

@Suite struct ReportTests {
    static func report(_ name: String, kind: Report.Kind = .test, isError: Bool = false, runner: FakeRunner = FakeRunner()) async -> Report {
        await Report.make(kind: kind, output: Captured.output(name, isError: isError), home: Captured.home, runner: runner)
    }

    /// MobileBuildMCP's text when it has no count: "Test succeeded", for a run of no tests and a run it couldn't count alike.
    static let uncounted = "\n🧪 Test\n\n✅ Test succeeded. (⏱️ 3.4s)\n  └ Files:\n     └── ~/Library/Developer/MobileBuildMCP/workspaces/sample-0000/\n         ├── logs/test_sim.log — Build Logs\n         └── result-bundles/test_sim.xcresult — Result Bundle\n"

    static func uncounted(bundleSummary: String?) async -> Report {
        let command = "xcrun xcresulttool get test-results summary --path \(Captured.workspace)/result-bundles/test_sim.xcresult --compact"
        let runner = FakeRunner(responses: bundleSummary.map { [command: .init(status: 0, stdout: $0)] } ?? [:])
        return await Report.make(kind: .test, output: ToolOutput(text: uncounted, server: .mobileBuildMCP), home: Captured.home, runner: runner)
    }

    /// Counts the text couldn't give, as when MobileBuildMCP's own read of the bundle timed out: the bundle has them.
    @Test func anUncountedSuccessTakesItsCountFromTheBundle() async {
        let report = await Self.uncounted(bundleSummary: #"{"totalTestCount":959,"passedTests":959,"failedTests":0,"skippedTests":0}"#)
        #expect(report.ok)
        #expect(report.detail == "959 passed")
        #expect(report.tests == 959)
        #expect(!report.notes.contains(Report.noTestsInBundleNote))
    }

    @Test func anUncountedSuccessWhoseBundleCountsNoneRanNoTests() async {
        let report = await Self.uncounted(bundleSummary: #"{"totalTestCount":0,"passedTests":0,"failedTests":0,"skippedTests":0}"#)
        #expect(!report.ok)
        #expect(report.detail == "no tests ran")
        #expect(report.tests == 0)
        #expect(report.notes.contains(Report.noTestsInBundleNote))
    }

    /// A run of expected failures alone counts them in its total and in none of passed, failed and skipped: tests ran.
    @Test func anUncountedSuccessOfExpectedFailuresRanTests() async {
        let report = await Self.uncounted(bundleSummary: #"{"totalTestCount":3,"passedTests":0,"failedTests":0,"skippedTests":0,"expectedFailures":3}"#)
        #expect(report.detail != "no tests ran")
        #expect(report.tests == 3)
    }

    /// A run the bundle counts no test in ran none of the changed lines: its coverage isn't asked for.
    @Test func anUncountedSuccessWhoseBundleCountsNoneAsksNoCoverage() async {
        let command = "xcrun xcresulttool get test-results summary --path \(Captured.workspace)/result-bundles/test_sim.xcresult --compact"
        let runner = RecordingRunner(FakeRunner(responses: [command: .init(status: 0, stdout: #"{"totalTestCount":0,"passedTests":0,"failedTests":0,"skippedTests":0}"#)]))
        _ = await Report.make(kind: .test, output: ToolOutput(text: Self.uncounted, server: .mobileBuildMCP), home: Captured.home, runner: runner, project: Project.temporary())
        #expect(!runner.asked.contains { $0.contains("xccov") }, "\(runner.asked)")
    }

    @Test func theBundleNoteSaysWhatIsKnown() {
        #expect(Report.noTestsInBundleNote == "xcrew: this test run ran no tests: its result bundle counts 0 tests, though it reports SUCCEEDED. An -only-testing or -skip-testing filter whose target or class names match nothing does this, as do a test plan that skips the tests or leaves their target out and tests compiled out of the build; the result doesn't say which.")
    }

    /// With no bundle summary to read, nothing more is known than the text says: a pass, with no count.
    @Test func anUncountedSuccessWithNoSummaryIsAPassWithNoCount() async {
        let report = await Self.uncounted(bundleSummary: nil)
        #expect(report.ok)
        #expect(report.detail == nil)
        #expect(report.tests == nil)
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aFailingRunCarriesItsFailuresForThePane() async throws {
        let report = await Report.make(kind: .test, output: try Raw.output("serial"), home: Captured.home, runner: FakeRunner())
        #expect(!report.ok)
        #expect(report.failures.map(\.title) == ["ProbeTests/testFails", "ProbeTests/testFlaky"])
    }

    /// A failing test's target, from the test bundle the result bundle files it under: the ledger reads it to tell which
    /// later selection ran the test.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aFailingTestCarriesItsTargetFromTheResultBundle() async throws {
        let runner = FakeRunner(responses: ["xcrun xcresulttool get test-results tests --path \(try Raw.bundle("serial")) --compact": .init(status: 0, stdout: try Raw.file("serial.tests.json"))])
        let report = await Report.make(kind: .test, output: try Raw.output("serial"), home: Captured.home, runner: runner)
        #expect(report.failures.map(\.target) == ["FeatureTests", "FeatureTests"])
    }

    /// A test of the same name in two test bundles has the target it failed in; with both failing, none, rather than a
    /// guess the ledger would trust.
    @Test func aTestNamedTheSameInTwoBundlesHasTheTargetItFailedIn() {
        let bundle = { (name: String, result: String) in #"{"nodeType":"Unit test bundle","name":"\#(name)","children":[{"nodeType":"Test Suite","name":"ViewModelTests","children":[{"nodeType":"Test Case","nodeIdentifier":"ViewModelTests/testLoad()","result":"\#(result)"}]}]}"# }
        let listing = { (bundles: [String]) in #"{"testNodes":[{"nodeType":"Test Plan","children":[\#(bundles.joined(separator: ","))]}]}"# }
        let test = TestID(suite: "ViewModelTests", name: "testLoad")
        #expect(ResultBundle.targets(listing: TestList(listing([bundle("FeatureATests", "Failed"), bundle("FeatureBTests", "Passed")])))[test] == "FeatureATests")
        #expect(ResultBundle.targets(listing: TestList(listing([bundle("FeatureATests", "Passed"), bundle("FeatureBTests", "Failed")])))[test] == "FeatureBTests")
        #expect(ResultBundle.targets(listing: TestList(listing([bundle("FeatureATests", "Failed"), bundle("FeatureBTests", "Failed")])))[test] == nil)
    }

    @Test func theNoTestsNoteSaysWhatIsKnown() {
        #expect(Report.noTestsNote == "xcrew: this test run ran no tests (passed, failed and skipped are all 0), though it reports SUCCEEDED. An -only-testing or -skip-testing filter whose target or class names match nothing does this, as do a test plan that skips the tests or leaves their target out and tests compiled out of the build; the result doesn't say which.")
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aResultClaudeCodeSavedIsReadBackAndShortened() async throws {
        let saved = SavedResultTests.saved(try Raw.json("serial"))
        let notice = "Error: result (121,948 characters) exceeds maximum allowed tokens. Output has been saved to \(saved).\nFormat: JSON"
        let report = await Report.make(kind: .test, output: ToolOutput(text: notice, server: .mobileBuildMCP), home: Captured.home, runner: FakeRunner())
        #expect(!report.ok)
        #expect(report.tests == 4)
        #expect(report.result?.contains("the full result is in \(saved)") == true)
    }

    @Test func theXcodeMCPsResultsAreNotLookedUpInABundle() async {
        let report = await Self.report("xcodeTestsFailed")
        #expect(report.detail == "3 of 5 failed · MacroProbeTests/testMacro()")
        #expect(report.result == nil)
    }
}


@Suite struct TestTimeTests {
    @Test func aTestsTimeIsWrittenAsMobileBuildMCPWritesIt() {
        #expect(FailureNotes.seconds(0) == "0.000")
        #expect(FailureNotes.seconds(0.0045) == "0.005")
        #expect(FailureNotes.seconds(12.3) == "12.300")
    }
}

@Suite struct SkipListedOnceTests {
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aSkippedTestTheTextAlreadyListsGetsItsReasonAndIsNotListedAgain() async throws {
        let added = await FailureNotes.addingText(to: try Raw.text("timing"), from: try FailureNotesTests.timing())
        #expect(added.components(separatedBy: "ProbeTests/testSkipped").count - 1 == 1, "\(added)")
        #expect(added.contains("  ⏭️ ProbeTests/testSkipped (0.009s)\n      skipped: waits for the farewell screen"))
    }
}

@Suite struct LiveCheckFollowUpTests {
    @Test func aListingThatIsNoneGivesNoExpectedFailure() {
        #expect(ResultBundle.expectedFailures(listing: TestList("not json")).isEmpty)
    }

    @Test func theExpectedFailuresNoteNamesTheTests() {
        let summary = #"{"totalTestCount":5,"passedTests":3,"expectedFailures":2}"#
        #expect(ResultBundle.expectedFailuresNote(summary: summary, names: ["A/a()", "B/b()"])
            == "xcrew: 2 tests also ran as expected failures (XCTExpectFailure): A/a() and B/b(). They count as neither passed nor failed in the result: 5 tests ran in all.")
        let many = (1...7).map { "T/t\($0)()" }
        #expect(ResultBundle.expectedFailuresNote(summary: #"{"expectedFailures":7}"#, names: many)?.contains("T/t1(), T/t2(), T/t3(), T/t4(), T/t5(), T/t6() and T/t7(). They count") == true)
    }

    /// A run with both names each by the API it used: XCTest's expected failures and Swift Testing's known issues.
    @Test func aRunWithExpectedFailuresAndKnownIssuesNamesEachByItsAPI() {
        let summary = #"{"totalTestCount":6,"passedTests":3,"expectedFailures":3}"#
        #expect(ResultBundle.expectedFailuresNote(summary: summary, names: ["A/a()"], knownIssues: ["B/b()", "C/c()"])
            == "xcrew: 3 tests also ran expecting a failure: A/a() as an expected failure (XCTExpectFailure), B/b() and C/c() with known issues (withKnownIssue). They count as neither passed nor failed in the result: 6 tests ran in all.")
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aCrashWithoutACrashLogSaysSo() async throws {
        let text = try Raw.text("timing").replacingOccurrences(of: "Crash: xctest at CrashTests.testOutOfRange()", with: "Test crashed with signal trap.")
        let bundle = ResultBundle(path: "/b.xcresult", runner: FakeRunner(), exportFolder: { FileManager.default.temporaryDirectory.appending(path: "xcrew-tests-\(UUID().uuidString)") })
        let added = await FailureNotes.addingText(to: text, from: bundle)
        #expect(added.contains("Test crashed with signal trap.\n      Fatal error: Index out of range\n      \(FailureNotes.noCrashLog)"), "\(added)")
    }

    /// The `timing` capture cut to its crashed test alone, as a run filtered with `-only-testing` to that test gives it:
    /// its other failures and results left out, and its summary counting the one test.
    static func crashedAlone() throws -> String {
        let text = try Raw.text("timing").replacingOccurrences(of: "Crash: xctest at CrashTests.testOutOfRange()", with: "Test crashed with signal trap.")
        let failures = try #require(text.range(of: "\n  ✗ ProbeTests / testFails:"))
        let summary = try #require(text.range(of: "❌ 3 tests failed, 1 passed, 1 skipped"))
        return String(text[..<failures.lowerBound]) + "\n" + "❌ 1 test failed, 0 passed, 0 skipped" + String(text[summary.upperBound...])
    }

    /// The crash's note, under the crash and its error, from `text` and a bundle whose summary is `summary`.
    static func crashNote(_ text: String, summary: String) async -> String {
        let bundle = ResultBundle(path: "/b.xcresult", runner: FakeRunner(responses: ["xcrun xcresulttool get test-results summary --path /b.xcresult --compact": .init(status: 0, stdout: summary)]), exportFolder: { FileManager.default.temporaryDirectory.appending(path: "xcrew-tests-\(UUID().uuidString)") })
        return await FailureNotes.addingText(to: text, from: bundle)
    }

    static let alone = "Test crashed with signal trap.\n      Fatal error: Index out of range\n      no crash log came with this run, though it ran this test alone; under parallel testing each runner is on a clone of the simulator, and `-parallel-testing-enabled NO` in `extraArgs` turns it off"

    /// A crash in a run whose bundle counts that one test: running it alone was done, so the note names what wasn't.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aCrashThatRanAloneWithoutACrashLogNamesParallelTesting() async throws {
        let added = await Self.crashNote(try Self.crashedAlone(), summary: #"{"totalTestCount":1,"passedTests":0,"failedTests":1,"skippedTests":0,"expectedFailures":0}"#)
        #expect(added.contains(Self.alone), "\(added)")
    }

    /// MobileBuildMCP's summary leaves expected failures out, so a crash beside one reads as a run of one test there; the
    /// bundle counts both.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aCrashBesideAnExpectedFailureDidntRunAlone() async throws {
        let added = await Self.crashNote(try Self.crashedAlone(), summary: #"{"totalTestCount":2,"passedTests":0,"failedTests":1,"skippedTests":0,"expectedFailures":1}"#)
        #expect(added.contains("Fatal error: Index out of range\n      \(FailureNotes.noCrashLog)"), "\(added)")
    }

    /// A run that discovered more tests than the bundle counts didn't run its crashed test alone: the crash kept the rest
    /// from running.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aCrashThatKeptOthersFromRunningDidntRunAlone() async throws {
        let text = try Self.crashedAlone().replacingOccurrences(of: "🧪 Test\n", with: "🧪 Test\n\nDiscovered 3 test(s):\n   CrashTests/testOutOfRange\n   CrashTests/testLater\n   CrashTests/testLast\n")
        let added = await Self.crashNote(text, summary: #"{"totalTestCount":1,"passedTests":0,"failedTests":1,"skippedTests":0,"expectedFailures":0}"#)
        #expect(added.contains("Fatal error: Index out of range\n      \(FailureNotes.noCrashLog)"), "\(added)")
    }

    @Test func doctorProblemsSaysWhenThereAreNone() {
        #expect(Doctor.problemsText(lines: []) == ["No problems."])
        #expect(Doctor.problemsText(lines: ["warn  a/b  c"]) == ["warn  a/b  c"])
    }

    /// A warning kept off the prompt, such as the pin's, is named, so "No problems." doesn't contradict the full doctor.
    @Test func doctorProblemsNamesWhatItKeepsOffThePrompt() {
        let kept = "Kept off the prompt: xcode/pin. `/xcrew doctor` shows it."
        #expect(Doctor.problemsText(lines: [], kept: ["xcode/pin"]) == ["No problems.", kept])
        #expect(Doctor.problemsText(lines: ["warn  a/b  c"], kept: ["xcode/pin"]) == ["warn  a/b  c", kept])
        #expect(Doctor.problemsText(lines: [], kept: ["xcode/pin", "xcode/ci"]) == ["No problems.", "Kept off the prompt: xcode/pin and xcode/ci. `/xcrew doctor` shows them."])
    }
}

@Suite struct RunLogWorkspaceTests {
    static let workspaces = "Library/Developer/MobileBuildMCP/workspaces"

    /// MobileBuildMCP's own key: its folder name made safe, then the first 12 hex of the SHA-256 of the root
    /// (`shasum -a 256` of each path).
    @Test func theWorkspaceIsNamedAsMobileBuildMCPNamesIt() {
        #expect(RunLog.workspaceKey(root: "/work/one/App") == "App-720d05200789")
        #expect(RunLog.workspaceKey(root: "/work/My App (2)") == "My-App-2-72c675102e34")
        #expect(RunLog.workspaceKey(root: "/") == "workspace-8a5edab28263")
        // A decomposed accent, as macOS often stores one: MobileBuildMCP's JavaScript keeps the `e` and drops the mark.
        #expect(RunLog.workspaceKey(root: "/work/Cafe\u{301}") == "Cafe-0daa8a117d35")
    }

    /// Two checkouts of folders with one name each have a workspace; only this one's is followed.
    @Test func aCheckoutOfAnotherFolderWithTheSameNameIsNotFollowed() throws {
        let home = Project.temporary()
        home.write("mine", to: "\(Self.workspaces)/App-720d05200789/logs/test_sim_1_pid100_a.log")
        home.write("theirs", to: "\(Self.workspaces)/App-4c3117e2da91/logs/test_sim_2_pid200_b.log")
        try Self.age("App-720d05200789/logs/test_sim_1_pid100_a.log", in: home, to: 2_000)
        let found = RunLog.find(tool: "test_sim", since: Date(timeIntervalSince1970: 1_000), project: URL(fileURLWithPath: "/work/one/App"), home: home.root)
        #expect(found?.lastPathComponent == "test_sim_1_pid100_a.log")
    }

    /// Two sessions in one checkout write into one workspace; each follows only its own server's log.
    @Test func anotherSessionsLogIsNotFollowed() throws {
        let home = Project.temporary()
        home.write("mine", to: "\(Self.workspaces)/App-720d05200789/logs/test_sim_1_pid100_a.log")
        home.write("theirs", to: "\(Self.workspaces)/App-720d05200789/logs/test_sim_2_pid200_b.log")
        try Self.age("App-720d05200789/logs/test_sim_1_pid100_a.log", in: home, to: 2_000)
        let project = URL(fileURLWithPath: "/work/one/App")
        #expect(RunLog.find(tool: "test_sim", since: Date(timeIntervalSince1970: 1_000), project: project, home: home.root, servers: [100])?.lastPathComponent == "test_sim_1_pid100_a.log")
        // Without a session to read servers from, as from a terminal, or with none recognised in it, the newest is the run's.
        #expect(RunLog.find(tool: "test_sim", since: Date(timeIntervalSince1970: 1_000), project: project, home: home.root)?.lastPathComponent == "test_sim_2_pid200_b.log")
        #expect(RunLog.find(tool: "test_sim", since: Date(timeIntervalSince1970: 1_000), project: project, home: home.root, servers: [])?.lastPathComponent == "test_sim_2_pid200_b.log")
    }

    /// Without its config MobileBuildMCP keys the workspace by the real path, as Node's `realpath` gives it, `/private`
    /// included; with it, by the path as found. The expected key comes from `realpath` and `shasum`.
    @Test func aProjectReachedThroughALinkIsFollowedByEitherPath() async throws {
        let home = Project.temporary()
        let real = home.root.appending(path: "real/App")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = home.root.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home.root.appending(path: "real"))
        let realpath = await SystemCommandRunner().run(["/bin/realpath", link.appending(path: "App").path], stdin: nil).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(realpath.hasPrefix("/private/"))
        let hash = await SystemCommandRunner().run(["/usr/bin/shasum", "-a", "256"], stdin: Data(realpath.utf8)).stdout.prefix(12)
        let key = "App-\(hash)"
        home.write("mine", to: "\(Self.workspaces)/\(key)/logs/test_sim_1_pid100_a.log")
        #expect(RunLog.find(tool: "test_sim", since: .distantPast, project: link.appending(path: "App"), home: home.root)?.lastPathComponent == "test_sim_1_pid100_a.log")
    }

    /// MobileBuildMCP's install, from its command on the PATH: `<prefix>/bin/mobilebuildmcp`, beside `<prefix>/libexec`.
    static var mobileBuildMCP: URL? {
        SystemCommandRunner().which("mobilebuildmcp").map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().appending(path: "libexec") }
    }

    /// The key is MobileBuildMCP's own derivation, so it's checked against the installed one wherever MobileBuildMCP
    /// is installed (this Mac, the weekly canary), run with the Node it ships.
    @Test(.enabled(if: mobileBuildMCP != nil))
    func theWorkspaceKeyIsTheInstalledMobileBuildMCPs() async throws {
        let libexec = try #require(Self.mobileBuildMCP)
        let source = libexec.appending(path: "build/utils/workspace-identity.js")
        for root in ["/work/one/App", "/work/My App (2)", "/", "/work/Cafe\u{301}"] {
            let script = "import(process.argv[1]).then(m => console.log(m.workspaceKeyForRoot(process.argv[2])))"
            let ran = await SystemCommandRunner().run([libexec.appending(path: "node-runtime").path, "-e", script, source.path, root], stdin: nil)
            let upstream = ran.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(upstream == RunLog.workspaceKey(root: root), "MobileBuildMCP's workspaceKeyForRoot in build/utils/workspace-identity.js names \(root)'s workspace \(upstream), not \(RunLog.workspaceKey(root: root)): RunLog.workspaceKey has to follow it (\(ran.stderr))")
        }
        let capture = try String(contentsOf: libexec.appending(path: "build/utils/xcodebuild-log-capture.js"), encoding: .utf8)
        #expect(capture.contains("_pid${process.pid}_"), "MobileBuildMCP's build/utils/xcodebuild-log-capture.js no longer names a log with _pid<server pid>_: RunLog.find's session filter has to follow it")
    }

    /// A log's name gives when it was opened, as MobileBuildMCP's own `formatLogTimestamp` writes it, checked against the
    /// installed one wherever MobileBuildMCP is installed. The times: the epoch, 10:00:00.259 UTC on November 2, 2026, and
    /// 23:59:59.999 UTC on December 31, 2099.
    @Test(.enabled(if: mobileBuildMCP != nil))
    func aLogsOpeningTimeIsReadAsTheInstalledMobileBuildMCPNamesIt() async throws {
        let libexec = try #require(Self.mobileBuildMCP)
        let source = libexec.appending(path: "build/utils/log-naming.js")
        for milliseconds in [0, 1_793_613_600_259, 4_102_444_799_999] {
            let script = "import(process.argv[1]).then(m => console.log(m.formatLogTimestamp(new Date(Number(process.argv[2])))))"
            let ran = await SystemCommandRunner().run([libexec.appending(path: "node-runtime").path, "-e", script, source.path, String(milliseconds)], stdin: nil)
            let stamp = ran.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(RunLog.openedAt("test_sim_\(stamp)_pid1_abcd1234.log", tool: "test_sim") == milliseconds, "MobileBuildMCP's formatLogTimestamp in build/utils/log-naming.js names \(milliseconds) ms \(stamp): RunLog.openedAt has to follow it (\(ran.stderr))")
        }
    }

    static func age(_ path: String, in home: Project, to seconds: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: home.root.appending(path: "\(workspaces)/\(path)").path)
    }

    @Test func anotherProjectWhoseNameStartsTheSameIsNotFollowed() {
        let home = Project.temporary()
        home.write("legacy", to: "Library/Developer/MobileBuildMCP/workspaces/App-Legacy-0a1b2c3d4e5f/logs/test_sim_2.log")
        #expect(RunLog.find(tool: "test_sim", since: .distantPast, project: URL(fileURLWithPath: "/work/App"), home: home.root) == nil)
        home.write("mine", to: "Library/Developer/MobileBuildMCP/workspaces/App-fc001cdb6ae6/logs/test_sim_1.log")
        #expect(RunLog.find(tool: "test_sim", since: .distantPast, project: URL(fileURLWithPath: "/work/App"), home: home.root)?.lastPathComponent == "test_sim_1.log")
    }
}

@Suite struct LookupConcurrencyTests {
    /// Answers each xcresulttool call once another is running beside it, the first time, so lookups that run at once
    /// always overlap, with no wait on time; records the most it saw at once. Lookups made one at a time never meet: the
    /// first waits for good, and the test's time limit ends it.
    actor Rendezvous: CommandRunning {
        private var running = 0
        private(set) var mostAtOnce = 0
        private var met = false
        private var waiting: CheckedContinuation<Void, Never>?

        func run(_ argv: [String], stdin: Data?) async -> CommandResult {
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            if !met {
                if running >= 2 {
                    met = true
                    waiting?.resume()
                    waiting = nil
                } else {
                    await withCheckedContinuation { waiting = $0 }
                }
            }
            running -= 1
            return CommandResult(status: 0, stdout: "{}")
        }

        nonisolated func which(_ name: String) -> String? { nil }
    }

    @Test func aRunWithManyFailuresLooksThemUpAFewAtATime() async {
        let failures = (1...10).map { "  ✗ Suite / test_\($0)(): failed\n" }.joined(separator: "\n")
        let text = "🧪 Test\n\nTest Failures (10):\n\n\(failures)\n❌ 10 tests failed, 0 passed, 0 skipped (⏱️ 1.0s)"
        let runner = Rendezvous()
        _ = await FailureNotes.addingText(to: text, from: ResultBundle(path: "/b.xcresult", runner: runner))
        #expect(await runner.mostAtOnce > 1)
        #expect(await runner.mostAtOnce <= FailureNotes.mostAtOnce)
    }
}

@Suite struct RunLogTailTests {
    @Test func aStepBeforeALongStretchWithoutTasksIsFound() throws {
        let project = Project.temporary()
        let warnings = String(repeating: "ld: warning: object file was built for a newer iOS Simulator version\n", count: 2_000)
        project.write("SwiftCompile normal arm64 /w/A.swift (in target 'Early' from project 'App')\nSwiftCompile normal arm64 /w/B.swift (in target 'Payments' from project 'App')\n" + warnings, to: "build.log")
        #expect(RunLog.phase(ofLogAt: project.root.appending(path: "build.log"), expectedTests: nil) == "compiling Payments")
    }

    @Test func aLogWithNoTaskAnywhereSaysNothing() throws {
        let project = Project.temporary()
        project.write(String(repeating: "note: nothing to do\n", count: 5_000), to: "build.log")
        #expect(RunLog.phase(ofLogAt: project.root.appending(path: "build.log"), expectedTests: nil) == nil)
    }
}

extension FailureNotes {
    /// The notes on a text as text, as the assertions above read them.
    static func addingText(to text: String, from bundle: ResultBundle, keepingImagesIn images: URL? = nil) async -> String {
        await adding(to: MobileText(text), from: bundle, keepingImagesIn: images.map { ($0, Date(), 30) }, cli: .bare)?.text.text ?? text
    }
}

/// Each case is a report main's binary wrote differently from a first version of the typed model.
@Suite struct SameAsBeforeTests {
    static let listingPath = "/b.xcresult"

    static func bundle(listing: String) -> ResultBundle {
        ResultBundle(path: listingPath, runner: FakeRunner(responses: [
            "xcrun xcresulttool get test-results tests --path \(listingPath) --compact": .init(status: 0, stdout: listing),
        ]))
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func notesWithNowhereToGoLeaveTheTextAsItWas() async throws {
        // A skipped test the text leaves out goes before the summary line; with none, nothing is added.
        let text = MobileText("🧪 Test\n\nTest Results:\n  ⏭️ OtherTests/test_other() (0.000s)\n")
        #expect(await FailureNotes.adding(to: text, from: Self.bundle(listing: try Raw.file("timing.tests.json")), cli: .bare) == nil)
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aNoteOfSeveralLinesIsReadAsSeveralLines() async throws {
        let listing = try Raw.file("timing.tests.json").replacingOccurrences(of: "waits for the farewell screen", with: #"waits\nsee the ticket"#)
        let text = MobileText(try Raw.text("timing"))
        let added = try #require(await FailureNotes.adding(to: text, from: Self.bundle(listing: listing), cli: .bare)).text
        #expect(added.lines.map(\.text) == MobileText(added.text).lines.map(\.text))
    }

    @Test func anXcodeLineNumberIsWrittenWhateverItsType() {
        let build = { (line: String) in #"{"buildResult":"failed","errors":[{"classification":"error","filePath":"/a/B.swift","lineNumber":\#(line),"message":"problem"}]}"# }
        #expect(ToolOutput(text: build(#""12""#), server: .xcode).failures.first?.title == "B.swift:12")
        #expect(ToolOutput(text: build("12"), server: .xcode).failures.first?.title == "B.swift:12")
        #expect(ToolOutput(text: build("null"), server: .xcode).failures.first?.title == "B.swift:<null>")
    }

    @Test func anXcodeErrorWhoseDataIsNotTextStillSaysWhatFailed() {
        #expect(ToolOutput(text: #"{"type":"error","data":{"message":"Build action failed"}}"#, server: .xcode).summary == .init(ok: false, detail: "build failed, tests didn't run"))
        #expect(ToolOutput(text: #"{"type":"error","data":5}"#, server: .xcode).summary == .init(ok: false, detail: "5"))
    }

    @Test func onlyATestRunsTextIsCompacted() {
        let passing = (1...30).map { "  ✅ Suite/test_\($0)() (0.001s)" }.joined(separator: "\n")
        let text = "🧪 Something else\n\nTest Results:\n\(passing)\n\n❌ 1 test failed, 30 passed, 0 skipped (⏱️ 1.0s)"
        #expect(ToolOutput(text: text, server: .mobileBuildMCP).compactTestText == nil)
    }

    @Test func aDurationTooLargeForAnIntIsLeftOut() {
        let text = #"{"schema":"mobilebuildmcp.output.build-result","data":{"summary":{"status":"SUCCEEDED","durationMs":1e300}}}"#
        #expect(ToolOutput(text: text, server: .mobileBuildMCP).reportedDuration == nil)
    }

    @Test func mobileBuildMCPJSONWithoutItsSchemaStillCountsItsTests() {
        let text = #"{"data":{"summary":{"counts":{"passed":3,"failed":0,"skipped":1}}}}"#
        #expect(ToolOutput(text: text, server: .mobileBuildMCP).testTotal == 4)
    }
}

@Suite struct RepeatedWarningTests {
    static let sending = "passing closure as a 'sending' parameter risks causing data races between code in the current isolation context and concurrent execution of the closure; this is an error in the Swift 6 language mode [#RegionIsolation::SendingClosureRisksDataRace]"

    /// The real build's text with the message of each of its two `sending` warnings from the `from`th on replaced by its own.
    static func distinct(from: Int = 0) throws -> String {
        let parts = try Raw.text("build_sim").components(separatedBy: sending)
        return parts.dropFirst().enumerated().reduce(parts[0]) { text, part in
            text + (part.offset < from ? sending : "another warning \(part.offset)") + part.element
        }
    }

    /// The real build's result, read as its build.
    static func report(_ text: String) async -> Report {
        await Report.make(kind: .build, output: ToolOutput(text: text, server: .mobileBuildMCP), home: Captured.home, runner: FakeRunner())
    }

    static let kit = "/testbed/concurrency/Kit/Kit.swift"
    static let kitMessage = "var 'sharedCount' is not concurrency-safe because it is nonisolated global shared mutable state; this is an error in the Swift 6 language mode [#MutableGlobalVariable]"

    /// The real build's JSON with its first warning written at three lines of its file, each warning's message from the
    /// `from`th on replaced by its own: MobileBuildMCP lists a warning once, and a result that repeats one is made here.
    static func json(from: Int = 3) throws -> String {
        var result = try #require(try Raw.capture("build_sim")["structuredContent"] as? [String: Any])
        var data = try #require(result["data"] as? [String: Any])
        var diagnostics = try #require(data["diagnostics"] as? [String: Any])
        let message = try #require((diagnostics["warnings"] as? [[String: Any]])?.first?["message"] as? String, "the build capture lists no warning")
        diagnostics["warnings"] = (0..<3).map { index in ["message": index < from ? message : "another warning \(index)", "location": "\(kit):\(index + 1)"] }
        data["diagnostics"] = diagnostics
        result["data"] = data
        return String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }

    /// The real build lists its `sending` closure warning twice, in two files: once, with its count and both places.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aRepeatedWarningInTheTextIsListedOnceWithItsCountAndEveryPlace() async throws {
        let text = try Raw.text("build_sim")
        let result = try #require(await Self.report(text).result)
        #expect(result.count < text.count)
        #expect(result.contains("  ⚠ \(Self.sending) (2×, /testbed/concurrency/Kit/Kit.swift:13, /testbed/concurrency/Feature/Feature.swift:6)\n\n  ⚠ sending 'box'"))
    }

    /// The same in its JSON.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aRepeatedWarningInTheJSONIsListedOnceWithItsCountAndEveryPlace() async throws {
        let result = try #require(await Self.report(try Raw.json("build_sim")).result)
        let data = try #require((ResultBundle.parse(result) as? [String: Any])?["data"] as? [String: Any])
        let warnings = try #require((data["diagnostics"] as? [String: Any])?["warnings"] as? [[String: Any]])
        #expect(warnings.count == 6)
        let repeated = warnings.filter { $0["count"] != nil }
        #expect(repeated.count == 1)
        #expect(repeated.first?["message"] as? String == "passing closure as a 'sending' parameter risks causing data races between code in the current isolation context and concurrent execution of the closure; this is an error in the Swift 6 language mode [#RegionIsolation::SendingClosureRisksDataRace]")
        #expect(repeated.first?["count"] as? Int == 2)
        #expect(repeated.first?["location"] as? String == "/testbed/concurrency/Kit/Kit.swift:13, /testbed/concurrency/Feature/Feature.swift:6")
        #expect((data["summary"] as? [String: Any])?["status"] as? String == "SUCCEEDED")
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aWarningRepeatedInOneFileHasItsPathOnce() async throws {
        let result = try #require(await Self.report(try Self.json()).result)
        let warnings = try #require(((ResultBundle.parse(result) as? [String: Any])?["data"] as? [String: Any]).flatMap { ($0["diagnostics"] as? [String: Any])?["warnings"] as? [[String: Any]] })
        #expect(warnings.count == 1)
        #expect(warnings.first?["message"] as? String == Self.kitMessage)
        #expect(warnings.first?["count"] as? Int == 3)
        #expect(warnings.first?["location"] as? String == "/testbed/concurrency/Kit/Kit.swift:1, :2, :3")
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func distinctWarningsInTheTextAreLeftAsTheServerWroteThem() async throws {
        #expect(await Self.report(try Self.distinct()).result == nil)
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func distinctWarningsInTheJSONAreLeftAsTheServerWroteThem() async throws {
        #expect(await Self.report(try Self.json(from: 0)).result == nil)
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aWarningListedOnceInTheTextKeepsItsOwnLinesBesideARepeatedOne() async throws {
        let result = try #require(await Self.report(try Raw.text("build_sim")).result)
        #expect(result.contains("  ⚠ \(Self.kitMessage)\n    /testbed/concurrency/Kit/Kit.swift:1\n\n"))
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aWarningListedOnceInTheJSONKeepsItsOwnLinesBesideARepeatedOne() async throws {
        let json = try #require(await Self.report(try Self.json(from: 2)).result)
        let warnings = try #require(((ResultBundle.parse(json) as? [String: Any])?["data"] as? [String: Any]).flatMap { ($0["diagnostics"] as? [String: Any])?["warnings"] as? [[String: Any]] })
        #expect(warnings.map { $0["location"] as? String } == ["/testbed/concurrency/Kit/Kit.swift:1, :2", "/testbed/concurrency/Kit/Kit.swift:3"])
        #expect(warnings.last?["count"] == nil)
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aPathWithASpaceKeepsItsPlaces() async throws {
        let text = try Raw.text("build_sim").replacingOccurrences(of: "/testbed/concurrency/", with: "/testbed/my concurrency/")
        let result = try #require(await Self.report(text).result)
        #expect(result.contains("(2×, /testbed/my concurrency/Kit/Kit.swift:13, /testbed/my concurrency/Feature/Feature.swift:6)\n\n"))
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aSavedResultTheCollapseBringsUnderTheSavingPointComesBack() async throws {
        let saved = SavedResultTests.saved(try Self.json(), as: "mcp-build_sim-1.txt")
        let notice = "Error: result (121,948 characters) exceeds maximum allowed tokens. Output has been saved to \(saved).\nFormat: JSON"
        let report = await Report.make(kind: .build, output: ToolOutput(text: notice, server: .mobileBuildMCP), home: Captured.home, runner: FakeRunner())
        #expect(report.ok)
        let result = try #require(report.result)
        #expect(result.utf16.count < 50_000)
    }

    /// Warnings left out of the list are counted under its heading, which then counts the warnings it still lists: one
    /// of the test bed's seven.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func theWarningsHeadingCountsTheWarningsItLists() throws {
        let text = try #require(ToolOutput(text: try Raw.text("build_sim"), server: .mobileBuildMCP).mobileText)
        let kept = try #require(text.keepingWarnings({ $0.message.hasPrefix("var 'sharedCount'") }, leftOut: { dropped, _ in "\(dropped) warnings left out" })).text
        #expect(kept.contains("Warnings (1):\n\n  6 warnings left out\n\n  ⚠ var 'sharedCount'"))
    }

    /// With no heading, the count goes after the run's header, not above it.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func withNoHeadingTheCountGoesAfterTheHeader() throws {
        let raw = try Raw.text("build_sim").replacingOccurrences(of: "Warnings (7):\n\n", with: "")
        let text = try #require(ToolOutput(text: raw, server: .mobileBuildMCP).mobileText)
        let kept = try #require(text.keepingWarnings({ $0.message.hasPrefix("var 'sharedCount'") }, leftOut: { dropped, _ in "\(dropped) warnings left out" })).text
        #expect(kept.hasPrefix("\n🔨 Build\n\n  6 warnings left out\n\n"))
    }

    @Test func aColumnStaysWithItsLine() {
        #expect(RepeatedWarnings.locations(["/a/A.swift:4:12", "/a/A.swift:4:30", "/a/A.swift:9"].map(RepeatedWarnings.Location.init)) == "/a/A.swift:4:12, :4:30, :9")
    }

    @Test func aPlaceListedTwiceIsListedOnce() {
        let warning = RepeatedWarnings.Warning(message: "m", location: RepeatedWarnings.Location("/a/A.swift:4"))
        #expect(RepeatedWarnings.grouped([warning, warning])?.first.map(RepeatedWarnings.line) == "m (2×, /a/A.swift:4)")
    }

    @Test func eachFilesPathIsWrittenOnceBeforeItsLines() {
        #expect(RepeatedWarnings.locations(["/a/A.swift:4", "/a/A.swift:5", "/b/B.swift:9", "/a/A.swift:7", "/c/C.swift"].map(RepeatedWarnings.Location.init)) == "/a/A.swift:4, :5, /b/B.swift:9, /a/A.swift:7, /c/C.swift")
    }
}

@Suite struct SavedResultTests {
    /// A result Claude Code saved, at `<config>/projects/<project>/<session>/tool-results/<name>`, `config` in `folder`.
    /// What it holds matters only to a test that reads it back; finding it goes by its path alone.
    static func saved(_ text: String = "{}", as name: String = "mcp-test_sim-1.txt", in folder: String = "claude") -> String {
        let root = Project.temporary()
        let path = "\(folder)/projects/-work-App/0b6e4c1a/tool-results/\(name)"
        root.write(text, to: path)
        return root.root.appending(path: path).path
    }

    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aNoticeInOtherWordsStillLeadsToTheFile() async throws {
        let path = Self.saved(try Raw.json("serial"))
        for notice in ["Result too large; written to \(path) (JSON).", "Saved the full output at \(path)", "Error: output exceeded the limit. See '\(path)'.", "Output has been saved to \(path).\nFormat: JSON", "Output saved to `\(path)`", "Saved: <\(path)>", "Saved to “\(path)”."] {
            #expect(Report.savedPath(notice) == path, "\(notice)")
        }
        let report = await Report.make(kind: .test, output: ToolOutput(text: "Result too large; written to \(path) (JSON).", server: .mobileBuildMCP), home: Captured.home, runner: FakeRunner())
        #expect(report.result?.contains("the full result is in \(path)") == true)
    }

    @Test func aPathToNoFileIsNotASavedResult() {
        #expect(Report.savedPath("Output has been saved to /nowhere/tool-results/mcp-test_sim-1.txt.\nFormat: JSON") == nil)
    }

    @Test func aLongResultThatNamesASavedFileIsNotANotice() {
        let path = Self.saved()
        #expect(Report.savedPath("Output has been saved to \(path).\n" + String(repeating: "✅ FormatterTests/test_case() (0.001s)\n", count: 300)) == nil)
    }

    @Test func aPathOutsideAToolResultsFolderIsNotASavedResult() {
        let folder = Project.temporary()
        folder.write("{}", to: "logs/test_sim.log")
        #expect(Report.savedPath("Output has been saved to \(folder.root.appending(path: "logs/test_sim.log").path).") == nil)
    }

    /// A path with a space in it is cut there, as it always was: the notice doesn't quote its path.
    @Test func aConfigFolderWithParenthesesOrAnApostropheIsFound() {
        let path = Self.saved(in: "o'neil(2)/.claude")
        #expect(Report.savedPath("Output has been saved to \(path).\nFormat: JSON") == path)
    }

    @Test func aProjectsOwnToolResultsFolderIsNotASavedResult() {
        let folder = Project.temporary()
        folder.write("struct Parser {}", to: "App/tool-results/Parser.swift")
        #expect(Report.savedPath("Compiling \(folder.root.appending(path: "App/tool-results/Parser.swift").path)\n❌ Build failed") == nil)
    }

    @Test func aFolderIsNotASavedResult() {
        let path = Self.saved()
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().appending(path: "session-abc")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(Report.savedPath("Output has been saved to \(folder.path).") == nil)
    }
}

/// A test run with `-test-iterations` records each run of each test as a `Repetition`: a test that failed some runs and
/// passed others is flaky; one that failed every run is said to have failed all of them, which so few runs can't call
/// a real failure (docs/findings.md, *Flaky or real*).
@Suite struct RepetitionTests {
    static let listing = """
        {"testNodes":[{"nodeType":"Unit test bundle","name":"AppTests","children":[{"nodeType":"Test Suite","name":"RepetitionTests","children":[
          {"nodeType":"Test Case","nodeIdentifier":"RepetitionTests/testMixed()","name":"testMixed()","result":"Failed","children":[
            {"nodeType":"Repetition","name":"Repetition 1","result":"Passed"},{"nodeType":"Repetition","name":"Repetition 2","result":"Failed"},{"nodeType":"Repetition","name":"Repetition 3","result":"Passed"}]},
          {"nodeType":"Test Case","nodeIdentifier":"RepetitionTests/testAlways()","name":"testAlways()","result":"Failed","children":[
            {"nodeType":"Repetition","name":"Repetition 1","result":"Failed"},{"nodeType":"Repetition","name":"Repetition 2","result":"Failed"},{"nodeType":"Repetition","name":"Repetition 3","result":"Failed"}]},
          {"nodeType":"Test Case","nodeIdentifier":"RepetitionTests/testNever()","name":"testNever()","result":"Passed","children":[
            {"nodeType":"Repetition","name":"Repetition 1","result":"Passed"},{"nodeType":"Repetition","name":"Repetition 2","result":"Passed"},{"nodeType":"Repetition","name":"Repetition 3","result":"Passed"}]},
          {"nodeType":"Test Case","nodeIdentifier":"RepetitionTests/testOnce()","name":"testOnce()","result":"Passed"}]}]}]}
        """

    @Test func eachRepeatedTestCountsItsFailedRuns() {
        let found = ResultBundle.repetitions(listing: TestList(Self.listing))
        #expect(found.map { "\($0.test) \($0.failed)/\($0.runs) \($0.verdict)" } == ["RepetitionTests/testMixed 1/3 flaky", "RepetitionTests/testAlways 3/3 real", "RepetitionTests/testNever 0/3 passed"])
    }

    @Test func theNoteGivesEachTestItsVerdict() {
        let note = ResultBundle.repetitionsNote(ResultBundle.repetitions(listing: TestList(Self.listing)))
        #expect(note == "xcrew: across 3 runs each: RepetitionTests/testMixed is flaky, failing 1 of 3; RepetitionTests/testAlways failed all 3 runs. 1 more passed every run.")
    }

    @Test func aRunWithoutRepetitionsHasNoNote() {
        #expect(ResultBundle.repetitionsNote(ResultBundle.repetitions(listing: TestList(#"{"testNodes":[]}"#))) == nil)
    }
}

/// A run the mod knows was repeated reads each test's runs from the bundle: the verdicts reach Claude, and the counts
/// the mod keeps.
@Suite(.enabled(if: Testbed.isCheckedOut, "no test bed"))
struct RepeatedRunReportTests {
    static let bundle = Raw.passingBundle

    func runner() -> FakeRunner {
        FakeRunner(responses: [
            "xcrun xcresulttool get test-results tests --path \(Self.bundle) --compact": .init(status: 0, stdout: RepetitionTests.listing),
            "xcrun xcresulttool get test-results summary --path \(Self.bundle) --compact": .init(status: 0, stdout: #"{"totalTestCount":4,"passedTests":2,"failedTests":2,"expectedFailures":0}"#),
        ])
    }

    @Test func aRepeatedRunGivesEachTestItsVerdict() async throws {
        let report = await Report.make(kind: .test, output: try Raw.output("swift-testing"), home: Captured.home, runner: runner(), repeated: true)
        #expect(report.notes.contains { $0.contains("RepetitionTests/testMixed is flaky, failing 1 of 3") })
        #expect(report.repeated?.map(\.verdict) == [.flaky, .real, .passed])
    }

    /// The list is asked for only when the run was repeated: every other test run keeps its one fewer call.
    @Test func aRunNotRepeatedReadsNoRepetitions() async throws {
        let report = await Report.make(kind: .test, output: try Raw.output("swift-testing"), home: Captured.home, runner: runner())
        #expect(report.repeated == nil)
        #expect(!report.notes.contains { $0.contains("flaky") })
    }
}

/// What the first reading of repetitions got wrong.
@Suite struct RepetitionEdgeTests {
    func testCase(_ name: String, _ children: String) -> String {
        #"{"nodeType":"Test Case","nodeIdentifier":"S/\#(name)()","name":"\#(name)()","result":"Failed","children":[\#(children)]}"#
    }

    func repetitions(_ results: [String]) -> String {
        results.enumerated().map { #"{"nodeType":"Repetition","name":"Repetition \#($0.offset + 1)","result":"\#($0.element)"}"# }.joined(separator: ",")
    }

    func listing(_ cases: [String]) -> String {
        #"{"testNodes":[{"nodeType":"Test Suite","name":"S","children":[\#(cases.joined(separator: ","))]}]}"#
    }

    /// A skipped run is no pass: a test skipped every run has no verdict, not "passed every run".
    @Test func aSkippedRunIsNoPass() {
        let found = ResultBundle.repetitions(listing: TestList(listing([testCase("testSkipped", repetitions(["Skipped", "Skipped", "Skipped"]))])))
        #expect(found.map(\.verdict) == [.none])
    }

    /// A parameterized Swift Testing test holds its runs under each argument.
    @Test func runsUnderEachArgumentCount() {
        let arguments = #"{"nodeType":"Arguments","name":"1","children":[\#(repetitions(["Passed", "Failed"]))]},{"nodeType":"Arguments","name":"2","children":[\#(repetitions(["Passed", "Passed"]))]}"#
        let found = ResultBundle.repetitions(listing: TestList(listing([testCase("testParameterized", arguments)])))
        #expect(found.map { "\($0.failed)/\($0.runs) \($0.verdict)" } == ["1/4 flaky"])
    }

    /// The note names every test that needs a decision, and counts the ones that passed every run.
    @Test func theNoteNamesEveryDecisionAndCountsThePasses() {
        let cases = (1...8).map { testCase("testFlaky\($0)", repetitions(["Passed", "Failed"])) } + (1...30).map { testCase("testFine\($0)", repetitions(["Passed", "Passed"])) }
        let note = ResultBundle.repetitionsNote(ResultBundle.repetitions(listing: TestList(listing(cases)))) ?? ""
        #expect((1...8).allSatisfy { note.contains("S/testFlaky\($0) is flaky") }, "\(note)")
        #expect(!note.contains("more flaky or failing"), "\(note)")
        #expect(note.contains("30 more passed every run"))
        #expect(!note.contains("testFine"))
    }

    /// A run repeated whose bundle can't be read says it has no verdict, rather than nothing.
    @Test(.enabled(if: Testbed.isCheckedOut, "no test bed"))
    func aRepeatedRunWithoutABundleSaysSo() async throws {
        let report = await Report.make(kind: .test, output: try Raw.output("swift-testing"), home: Captured.home, runner: FakeRunner(), repeated: true)
        #expect(report.notes.contains { $0.contains("no verdict on which tests are flaky") })
    }
}

/// A runner that answers as the one it wraps and keeps each command it was asked, joined by spaces.
final class RecordingRunner: CommandRunning {
    let wrapped: FakeRunner
    private let calls = Mutex<[String]>([])

    init(_ wrapped: FakeRunner) { self.wrapped = wrapped }

    var asked: [String] { calls.withLock { $0 } }

    func run(_ argv: [String], stdin: Data?) async -> CommandResult {
        calls.withLock { $0.append(argv.joined(separator: " ")) }
        return await wrapped.run(argv, stdin: stdin)
    }

    func which(_ name: String) -> String? { wrapped.which(name) }
}

/// The Xcode MCP's `RunProject` answers with `runResult` and `buildErrors`, not a build's `buildResult` and `errors`.
@Suite struct RunProjectReportTests {
    func report(_ name: String, project: Project? = nil) async -> Report {
        await Report.make(kind: .run, output: Captured.output(name), home: Captured.home, runner: FakeRunner(), project: project)
    }

    @Test func aRunThatLaunchedPasses() async {
        #expect(await report("xcodeRunLaunched").ok)
    }

    @Test func aRunWhoseBuildFailedListsTheBuildsErrors() async {
        let report = await report("xcodeRunBuildFailed")
        #expect(!report.ok)
        #expect(report.detail == "Feature.swift:12 Cannot find type 'Thing' in scope")
        #expect(report.failures == [.init(title: "Feature.swift:12", message: "Cannot find type 'Thing' in scope")])
    }

    @Test func aRunThatLaunchedNothingFailsWithItsResult() async {
        let report = await report("xcodeRunLaunchFailed")
        #expect(!report.ok)
        #expect(report.detail == "The app failed to launch after building successfully.")
    }

    /// The launched process decides, not `runResult`'s wording, which a later Xcode may change.
    @Test func aRunPassesByItsLaunchedProcessWhateverItsResultSays() {
        let launched = #"{"buildErrors":[],"processIdentifier":1351,"runResult":"Running."}"#
        let none = #"{"buildErrors":[],"runResult":"The app was launched successfully."}"#
        let null = #"{"buildErrors":[],"processIdentifier":null,"runResult":"The app was launched successfully."}"#
        #expect(ToolOutput(text: launched, server: .xcode).summary == .init(ok: true))
        #expect(ToolOutput(text: none, server: .xcode).summary == .init(ok: false, detail: "The app was launched successfully."))
        #expect(ToolOutput(text: null, server: .xcode).summary == .init(ok: false, detail: "The app was launched successfully."))
    }

    /// A process identifier is a positive number, so a later Xcode sending it as text or as a decimal keeps the pass.
    @Test(arguments: [#""1351""#, "1351.0"])
    func aRunPassesWhateverFormItsProcessIdentifierTakes(identifier: String) {
        let launched = #"{"buildErrors":[],"processIdentifier":\#(identifier),"runResult":"The app was launched successfully."}"#
        #expect(ToolOutput(text: launched, server: .xcode).summary == .init(ok: true))
    }

    /// A value that can't be a process, as a placeholder, names none: the run launched nothing.
    @Test(arguments: [#""""#, "0", "-1", "false", "{}", #"{"pid":1351}"#, #""abc""#])
    func aRunWhoseProcessIdentifierIsNoProcessFails(identifier: String) {
        let unlaunched = #"{"buildErrors":[],"processIdentifier":\#(identifier),"runResult":"The app failed to launch after building successfully."}"#
        #expect(ToolOutput(text: unlaunched, server: .xcode).summary == .init(ok: false, detail: "The app failed to launch after building successfully."))
    }

    /// A run the person cancelled launched nothing, and fails with its result as the reason, which says it was cancelled.
    @Test func aCancelledRunFailsWithItsResult() {
        let cancelled = #"{"buildErrors":[],"runResult":"The run was cancelled."}"#
        #expect(ToolOutput(text: cancelled, server: .xcode).summary == .init(ok: false, detail: "The run was cancelled."))
    }

    @Test func aRunThatLaunchedNothingNamesTheAppsScheme() async {
        let project = AppSchemeTests.project()
        let named = "`App` launches the app."
        #expect(await report("xcodeRunLaunchFailed", project: project).notes.last?.contains(named) == true)
        for name in ["xcodeRunLaunched", "xcodeRunBuildFailed"] {
            #expect(await !report(name, project: project).notes.contains { $0.contains(named) }, "\(name)")
        }
    }

    /// The note follows the verdict: a run that names a process launched, and one with build errors failed to build,
    /// whatever `runResult` says.
    @Test func aRunIsOneThatLaunchedNothingOnlyWithoutAProcessOrBuildErrors() {
        let wording = "The app failed to launch after building successfully."
        let nothing = #"{"buildErrors":[],"runResult":"\#(wording)"}"#
        let launched = #"{"buildErrors":[],"processIdentifier":1351,"runResult":"\#(wording)"}"#
        let unbuilt = #"{"buildErrors":[{"classification":"error","message":"No such module 'Kit'"}],"runResult":"\#(wording)"}"#
        let cancelled = #"{"buildErrors":[],"runResult":"The run was cancelled."}"#
        #expect(ToolOutput(text: nothing, server: .xcode).launchFailedAfterBuild)
        for text in [launched, unbuilt, cancelled] {
            #expect(!ToolOutput(text: text, server: .xcode).launchFailedAfterBuild, "\(text)")
        }
    }
}
