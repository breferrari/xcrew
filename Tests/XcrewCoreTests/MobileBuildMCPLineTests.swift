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

    /// A compiler excerpt line, a line number then ` | `, padded or not, is part of the error above it; an error with
    /// ` | ` in its message, or the xctest log's dated runtime error, which starts with digits, isn't.
    @Test(arguments: [
        ("3 | func log(error: String) { print(value) }", true),
        ("3 | func log(error: Str", true),
        ("12 | let flag = error: true", true),
        (" 12 | func log(error: String)", true),
        ("|                `- error: cannot find 'value' in scope", true),
        ("cannot find 'value' in scope", false),
        ("ld: symbol(s) not found for architecture arm64 | see the log", false),
        ("2026-10-30 18:11:11.785287+0100 xctest[29418:1065289] Swift/ContiguousArrayBuffer.swift:695: Fatal error: Index out of range", false),
    ])
    func anExcerptIsALineNumberAndABar(entry: String, isExcerpt: Bool) {
        #expect(MobileBuildMCPLine.isExcerpt(entry) == isExcerpt)
    }

    /// A build's one error, as MobileBuildMCP lists it with its excerpt line once whole and once cut.
    static let excerptBuild = "\n🔨 Build\n\nErrors (3):\n\n  ✗ cannot find 'value' in scope\n    /work/App/Sources/Log.swift:3\n\n  ✗ 3 | func log(error: String) { print(value) }\n\n  ✗ 3 | func log(error: Str\n\n❌ Build failed. (⏱️ 1.7s)"

    /// A build's one error, listed with its excerpt line once whole and once cut, is one error.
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
        let report = await Report.make(kind: .build, output: output, home: FileManager.default.temporaryDirectory.path, runner: FakeRunner())
        #expect(report.result?.contains("Errors (1):") == true, "\(report.result ?? "")")
        #expect(report.result?.contains("✗ 3 |") == false)
    }
}
