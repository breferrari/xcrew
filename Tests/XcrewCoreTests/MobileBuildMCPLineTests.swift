import Foundation
import Testing
@testable import XcrewCore
import XcrewTestSupport

/// How MobileBuildMCP's text lines are read.
@Suite struct MobileBuildMCPLineTests {
    /// A repeated run's Test Results line, once `listingRunsOnce` counts its runs, still names the test it lists passed.
    @Test func aRepeatedRunsPassedLineNamesItsTest() {
        #expect(MobileBuildMCPLine.passed("  ✅ ProbeTests/testPasses(): passed 5 of 5 runs") == TestID(suite: "ProbeTests", name: "testPasses"))
        #expect(MobileBuildMCPLine.passed("  ✅ ProbeTests/testPasses (0.000s)") == TestID(suite: "ProbeTests", name: "testPasses"))
    }

    /// A compiler excerpt line, a line number then ` | ` or a bar, padded or not, is an excerpt; an error with
    /// ` | ` in its message, or the xctest log's dated runtime error, which starts with digits, isn't.
    @Test(arguments: [
        ("3 | func log(error: String) { print(value) }", true),
        ("3 | func log(error: Str", true),
        (" 12 | func log(error: String)", true),
        ("   | `- error: cannot find 'value' in scope", true),
        ("|                `- error: cannot find 'value' in scope", true),
        ("cannot find 'value' in scope", false),
        ("ld: symbol(s) not found for architecture arm64 | see the log", false),
        ("3 |error: no space after the bar", false),
        ("2026-10-30 18:11:11.785287+0100 xctest[29418:1065289] Swift/ContiguousArrayBuffer.swift:695: Fatal error: Index out of range", false),
    ])
    func anExcerptLineStartsWithItsLineNumberAndABar(entry: String, isExcerpt: Bool) {
        #expect(MobileBuildMCPLine.isExcerpt(entry) == isExcerpt)
    }

    /// A build's one error, as MobileBuildMCP lists it with its excerpt line once whole and once cut.
    static let excerptBuild = "\n🔨 Build\n\nErrors (3):\n\n  ✗ cannot find 'value' in scope\n    /work/App/Sources/Log.swift:3\n\n  ✗ 3 | func log(error: String) { print(value) }\n\n  ✗ 3 | func log(error: Str\n\n❌ Build failed. (⏱️ 1.7s)"

    /// Its excerpt lines aren't errors of their own: one error, counted once.
    @Test func anErrorsExcerptLinesAreNotErrorsOfTheirOwn() {
        let text = MobileText(Self.excerptBuild)
        let cleaned = text.withoutExcerpts()?.text ?? ""
        #expect(cleaned.contains("Errors (1):"), "\(cleaned)")
        #expect(!cleaned.contains("✗ 3 |"), "\(cleaned)")
        #expect(text.failures == [.init(title: "Log.swift:3", message: "cannot find 'value' in scope")])
    }

    /// The report Claude gets of that build counts its one error.
    @Test func aBuildsReportCountsItsErrorOnceWithItsExcerptLines() async {
        let output = ToolOutput(text: Self.excerptBuild, server: .mobileBuildMCP, isError: true)
        let home = FileManager.default.temporaryDirectory.appending(path: "xcrew-\(UUID().uuidString)").path
        let report = await Report.make(kind: .build, output: output, home: home, runner: FakeRunner())
        #expect(report.result?.contains("Errors (1):") == true, "\(report.result ?? "")")
        #expect(report.result?.contains("✗ 3 |") == false)
    }

    /// A run that reached its tests, or passed, and lists only a warning's excerpt line under Errors, has no error: the
    /// line goes, and the section with it.
    @Test(arguments: [
        "\n🔨 Build\n\nErrors (1):\n\n  ✗ 3 | func log(error: String)\n\n✅ Build succeeded. (⏱️ 1.7s)",
        "\n🧪 Test\n\nErrors (1):\n\n  ✗ 3 | func log(error: String)\n\n❌ 2 tests failed, 5 passed, 0 skipped (⏱️ 4.0s)",
    ])
    func aRunPastItsBuildDropsALoneExcerptLine(text: String) {
        let read = MobileText(text)
        #expect(read.failures.isEmpty)
        #expect(read.withoutExcerpts()?.text.contains("Errors (") == false)
    }

    /// A failed build that lists only an excerpt line, a warning's or a note's, keeps it: it's all the run says of why.
    @Test func aBuildListingOnlyAnExcerptLineKeepsIt() {
        let text = MobileText("\n🔨 Build\n\nErrors (1):\n\n  ✗ 3 | func log(_ error: any Error)\n\n❌ Build failed. (⏱️ 1.7s)")
        #expect(text.withoutExcerpts() == nil)
        #expect(text.failures.count == 1)
        #expect(text.reportedErrors.count == 1)
    }

    /// A failed run's result cut before its verdict line, as Claude Code cuts a long one, keeps a lone excerpt line too:
    /// nothing says the run got past its build.
    @Test func aCutResultKeepsALoneExcerptLine() {
        let text = MobileText("\n🔨 Build\n\nErrors (1):\n\n  ✗ 3 | func log(_ error: any Error)\n\nWarnings (305):\n\n  ⚠ 'old()' is deprecated… [truncated]")
        #expect(text.withoutExcerpts() == nil)
        #expect(text.failures.count == 1)
    }
}
