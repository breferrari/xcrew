import Foundation

/// The lines MobileBuildMCP's text output is made of, each shape read here and nowhere else.
/// Its emoji markers are matched by scalar: `⏭️` is `⏭` and a variation selector, one character
/// that a character-level match misses.
enum MobileBuildMCPLine {
    /// `🧪 …`, the first line of a test run's text, whatever follows the marker.
    static func isTestRunHeader(_ line: String) -> Bool {
        line.hasPrefix("🧪")
    }

    /// `🧪 Test`, the header of the test run whose list compaction knows.
    static func isTestHeader(_ line: String) -> Bool {
        line.hasPrefix("🧪 Test")
    }

    enum Heading: Equatable {
        /// `Test Results:`, the list of every test with its outcome.
        case testResults
        /// `Test Failures (2):`, each failing test with its message.
        case testFailures
        /// `Errors (3):`, a failing build's errors.
        case errors
    }

    static func heading(_ line: String) -> Heading? {
        if line == "Test Results:" { return .testResults }
        if line.hasPrefix("Test Failures") { return .testFailures }
        return errorCount(in: line) != nil ? .errors : nil
    }

    /// `❌ Test failed`: a test run that ended before its tests ran.
    static func isTestRunFailure(_ line: String) -> Bool {
        line.contains("❌ Test failed")
    }

    /// `❌ Build failed`.
    static func isBuildFailure(_ line: String) -> Bool {
        line.contains("❌ Build failed")
    }

    /// A Test Results line of a test that failed.
    static func isFailed(_ line: String) -> Bool {
        line.contains("❌")
    }

    /// `✗ <entry>`: a failing test or a compile error, as the Test Failures and Errors sections list them.
    static func entry(_ line: String) -> String? {
        line.firstMatch(of: #/^\s*✗ (.+)$/#).map { String($0.1) }
    }

    /// `⚠ <message> [#Group]`, a compiler warning as the Warnings section lists it.
    static func warning(_ line: String) -> (indent: String, message: String)? {
        line.firstMatch(of: #/^(\s*)⚠ (.+)$/#).map { (String($0.1), String($0.2)) }
    }

    /// `LLVM Profile Error: Failed to write file "default.profraw": …`, the coverage runtime failing to write its profile,
    /// such as in a folder it may not write to: the run goes on, so it is no error of the run's. Its other errors are.
    static func isCoverageRuntime(_ entry: String) -> Bool {
        entry.hasPrefix(#"LLVM Profile Error: Failed to write file ""#) && entry.contains(#".profraw":"#)
    }

    /// A line of the compiler's excerpt of a diagnostic, as an entry of its own: its caret line, `| \`- error: …`, or a
    /// source line, `3 | func log(error: String)`, which MobileBuildMCP lists as an error when its code holds `error: `
    /// (docs/findings.md, *An excerpt line listed as an error*). Either may be padded.
    static func isExcerpt(_ entry: String) -> Bool {
        CompilerExcerpt.isLine(entry[...])
    }

    /// `Suite / test(): message`, the part of a failing test's line after its `✗`. A Swift Testing test is named by its
    /// display name when it has one, spaces and all, `Inner / Adds numbers: message`. A crash the result bundle files under
    /// `System Failures`, as `xctest (<pid>) encountered an error`, is its test's when its message names one; else it's
    /// no test's failure (docs/findings.md, *A crash under System Failures*).
    static func test(in entry: String) -> (test: TestID, message: String)? {
        if let crash = entry.wholeMatch(of: #/System Failures \/ (.+?): (Crash: .*)/#), isProcessCrash(String(crash.1)) {
            return crashedTest(message: String(crash.2)).map { ($0, String(crash.2)) }
        }
        // A process's crash in any other words names no test.
        if let process = entry.firstMatch(of: #/^System Failures \/ (xctest \(\d+\) encountered an error):/#), isProcessCrash(String(process.1)) { return nil }
        return entry.firstMatch(of: #/^(.+?) \/ (.+?): (.*)$/#).map { (TestID(suite: $0.1, name: $0.2), String($0.3)) }
    }

    /// Whether a test case's name is the one the result bundle files a crash under in `System Failures`, its test
    /// process's, `xctest (<pid>) encountered an error`.
    static func isProcessCrash(_ name: String) -> Bool {
        name.wholeMatch(of: #/xctest \(\d+\) encountered an error/#) != nil
    }

    /// A failure's message as written: XCTest words an `XCTFail` as `failed - <message>`.
    static func withoutFailedPrefix(_ message: String) -> String {
        message.replacing(#/^failed\s*-\s*/#, with: "")
    }

    /// The test a crash's message names, the frame it ends on, `Crash: xctest at implicit closure #1 in Suite.test()`, read
    /// through what wraps it: an `@objc` thunk, an async test's `(1) suspend resume partial function for`, an offset
    /// after it, `+ 40`. The frame is a test when it's an XCTest method: no arguments, and a name beginning with `test`, as
    /// XCTest requires. Any other frame, a helper as `Cache.reset()` or `Model.load(from:)`, or a Swift Testing test,
    /// which can take any name, names no test: nil (docs/findings.md, *A crash under System Failures*).
    static func crashedTest(message: String) -> TestID? {
        guard message.hasPrefix("Crash: ") else { return nil }
        var frame = Substring(message)
        for wrapper in [" at ", " in ", " for "] {
            if let last = frame.ranges(of: wrapper).last { frame = frame[last.upperBound...] }
        }
        if frame.hasPrefix("@objc ") { frame = frame.dropFirst("@objc ".count) }
        if let offset = frame.firstMatch(of: #/ \+ \d+$/#) { frame = frame[..<offset.range.lowerBound] }
        guard let parts = frame.wholeMatch(of: #/(?:\S+\.)?([^.\s]+)\.(test[^.\s(]*\(\))/#) else { return nil }
        return TestID(suite: parts.1, name: parts.2)
    }

    /// `    /path/File.swift:12`, the line after a failure, an error or a warning that says where it happened.
    static func location(_ line: String) -> (path: String, line: String)? {
        line.firstMatch(of: #/^\s+(\/.*\S)\s*$/#).flatMap { place(String($0.1)) }
    }

    /// `/path/File.swift:12`, or `:12:5` with a column, which stays with the line; the path may hold spaces.
    static func place(_ text: String) -> (path: String, line: String)? {
        text.firstMatch(of: #/^(.+?):(\d+(?::\d+)?)$/#).map { (String($0.1), String($0.2)) }
    }

    /// `⏭️ Suite/test() (0.000s)`, a skipped test.
    static func skipped(_ line: String) -> TestID? {
        line.firstMatch(of: #/^\s*⏭\x{FE0F}? (\S+?)\/(\S+?) \(/#.matchingSemantics(.unicodeScalar)).map { TestID(suite: $0.1, name: $0.2) }
    }

    /// The line Xcrew adds under a skipped test, saying why it was skipped.
    static func skipReason(_ reason: String) -> String {
        "      skipped: \(reason)"
    }

    static func isSkipReason(_ line: String) -> Bool {
        line.contains(#/^\s+skipped: /#)
    }

    /// Whether a Test Results line is a skipped test's, whatever follows the marker.
    static func isSkipped(_ line: String) -> Bool {
        line.unicodeScalars.contains("⏭")
    }

    /// The test a Test Results line lists as passed, `✅ Suite/test (0.001s)`, or a repeated run's once its runs are
    /// counted, `✅ Suite/test(): passed 5 of 5 runs`.
    static func passed(_ line: String) -> TestID? {
        line.firstMatch(of: #/^\s*✅ (\S+?)\/(\S+?)(?: \(|: )/#).map { TestID(suite: $0.1, name: $0.2) }
    }

    /// `passed 5 of 5 runs`, how a repeated run's passing test is counted once its runs are.
    static func passedRuns(_ passed: Int, of runs: Int) -> String {
        "passed \(passed) of \(runs) runs"
    }

    /// Whether a Test Results line is a repeated test's, its runs counted: `✅ Suite/test(): passed 5 of 5 runs`.
    static func countsRuns(_ line: String) -> Bool {
        line.contains(/: passed \d+ of \d+ runs$/)
    }

    /// `✅ Suite/test() (0.001s)`, a passing test in the Test Results list.
    static func isPassed(_ line: String) -> Bool {
        line.drop { $0 == " " }.hasPrefix("✅")
    }

    /// `✅ Test succeeded.` with no count: what MobileBuildMCP writes for a test run when it has no count, whether no
    /// test ran or it couldn't count them (docs/findings.md, *Test reports from the two servers*).
    static func isUncountedSuccess(_ line: String) -> Bool {
        line.drop { $0 == " " }.hasPrefix("✅ Test succeeded")
    }

    /// `❌ 2 tests failed, 959 passed, 1 skipped (⏱️ 47.4s)`, the run's summary line.
    static func isSummary(_ line: String) -> Bool {
        line.contains(#/^(❌|✅) \d+ tests? /#)
    }

    /// A run's counts, from its summary line, each by its label: a failing run's `❌ 2 tests failed, 1 passed, 1 skipped`
    /// and a passing one's `✅ 1 test passed, 0 failed, 0 skipped` name them in different orders (docs/findings.md, *Test
    /// reports from the two servers*).
    static func counts(in line: String) -> TestCounts? {
        guard let passed = line.firstMatch(of: #/(\d+) (?:tests? )?passed\b/#).flatMap({ Int($0.1) }),
              let failed = line.firstMatch(of: #/(\d+) (?:tests? )?failed\b/#).flatMap({ Int($0.1) }),
              let skipped = line.firstMatch(of: #/(\d+) (?:tests? )?skipped\b/#).flatMap({ Int($0.1) }) else { return nil }
        return TestCounts(passed: passed, failed: failed, skipped: skipped)
    }

    /// `(⏱️ 12.3s)`, how long the run took, in seconds.
    static func duration(in line: String) -> Double? {
        line.firstMatch(of: #/\(⏱️ ([\d.]+)s\)/#).flatMap { Double($0.1) }
    }

    /// `└── ~/Library/…/workspace/`, the folder a failing test run's artifacts are under.
    static func workspaceFolder(_ line: String) -> String? {
        line.firstMatch(of: #/└── (~?\/\S+\/)\s*$/#).map { String($0.1) }
    }

    /// How many tests a filter selected, from the heading of the list MobileBuildMCP writes whatever the run's outcome:
    /// `Discovered 6 test(s):`.
    static func discovered(_ line: String) -> Int? {
        line.wholeMatch(of: #/Discovered (\d+) test\(s\):/#).flatMap { Int($0.1) }
    }

    /// `result-bundles/….xcresult — Result Bundle`, the run's bundle, under the workspace folder.
    static func resultBundle(_ line: String) -> String? {
        line.firstMatch(of: #/(result-bundles\/\S+\.xcresult) — Result Bundle/#).map { String($0.1) }
    }

    /// `….log — Build Logs`: the run's build log, by its full path or under the workspace folder.
    static func buildLog(_ line: String) -> String? {
        guard line.contains(" — Build Logs") else { return nil }
        return line.firstMatch(of: #/(\S+\.log) — Build Logs/#).map { String($0.1) }
    }

    /// `Test Failures (4):`, the head of a failing run's list of failures, and where its count is written.
    static func failureCount(in line: String) -> (range: Range<String.Index>, count: Int)? {
        line.firstMatch(of: #/^Test Failures \((\d+)\):/#).flatMap { match in Int(match.1).map { (match.range, $0) } }
    }

    /// The Swift runtime's message for a trap, from an error the run lists (`App/Queue.swift:12: Fatal error: …`, the
    /// xctest log's prefix or not): a fatal error, a failed precondition or a failed assertion.
    static func runtimeError(_ message: String) -> String? {
        message.firstMatch(of: #/\.swift:\d+: ((?:Fatal error|Precondition failed|Assertion failed): .*)$/#).map { String($0.1) }
    }

    /// The prefix a line of the xctest process's log carries: `2026-10-30 18:11:11.785287+0100 xctest[29418:1065289] `.
    static var xctestPrefix: Regex<Substring> { #/^\d{4}-\d{2}-\d{2} [\d:.]+[+-]\d{4} xctest\[\d+:\d+\] /# }

    /// A Swift runtime error the run lists, with its place, `Swift/ContiguousArrayBuffer.swift:695: Fatal error: …`, and
    /// without the xctest log's prefix when it has one.
    static func placedRuntimeError(_ message: String) -> String? {
        let unprefixed = message.replacing(xctestPrefix, with: "")
        return runtimeError(unprefixed) == nil ? nil : unprefixed
    }

    /// A Swift runtime error the xctest process itself printed, behind its log's prefix, with its place.
    static func xctestRuntimeError(_ message: String) -> String? {
        guard message.firstMatch(of: xctestPrefix) != nil else { return nil }
        return placedRuntimeError(message)
    }

    /// `Errors (3):`, the head of a failing build's error list, and where its count is written.
    static func errorCount(in line: String) -> (range: Range<String.Index>, count: Int)? {
        line.firstMatch(of: #/^Errors \((\d+)\):/#).flatMap { match in Int(match.1).map { (match.range, $0) } }
    }

    /// `Warnings (305):`, the Warnings section's heading, with the count of the warnings it lists.
    static func warningsCount(in line: String) -> Int? {
        line.firstMatch(of: #/^Warnings \((\d+)\):/#).flatMap { Int($0.1) }
    }
}
