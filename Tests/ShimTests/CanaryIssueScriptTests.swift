import Foundation
import Testing

/// Runs the real `scripts/canary-issue.sh`, which writes the title and body of the issue the weekly canary opens: for a
/// run that failed, and for a scheduled run that ended cancelled, which only a step hung until GitHub's job limit does
/// (docs/findings.md, *Where the mod's API types come from*).
@Suite struct CanaryIssueScriptTests {
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let reasons = FileManager.default.temporaryDirectory.appending(path: "xcrew-canary-issue-\(UUID().uuidString)/reasons")
    static let run = "https://github.com/breferrari/xcrew/actions/runs/1"

    /// The issue's title, then its body, for a job that ended `status`, with `written` in the reasons file when given.
    func issue(_ status: String, reasons written: String? = nil) async throws -> (title: String, body: String) {
        try FileManager.default.createDirectory(at: reasons.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let written { try written.write(to: reasons, atomically: true, encoding: .utf8) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [repository.appending(path: "scripts/canary-issue.sh").path, status, Self.run, reasons.path]
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        try await ShimTests.runToEnd(process)
        #expect(process.terminationStatus == 0)
        let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(lines.first ?? ""), lines.count > 1 ? String(lines[1]) : "")
    }

    @Test func aFailedRunNamesItsRunAndItsReasons() async throws {
        let failed = try await issue("failure", reasons: "the newest Claude Code dropped a notice\n")
        #expect(failed.title == "Canary failed")
        #expect(failed.body == "The weekly canary failed against the newest upstream versions: \(Self.run)\n\nthe newest Claude Code dropped a notice\n")
    }

    @Test func aFailedRunWithoutReasonsStillNamesItsRun() async throws {
        let failed = try await issue("failure")
        #expect(failed.title == "Canary failed")
        #expect(failed.body == "The weekly canary failed against the newest upstream versions: \(Self.run)\n")
    }

    /// A cancelled scheduled run hung: what a step that passed left in the reasons file says nothing about it.
    @Test func aCancelledRunSaysAStepHung() async throws {
        let hung = try await issue("cancelled", reasons: "left by a step that passed\n")
        #expect(hung.title == "Canary hung")
        #expect(hung.body == "The weekly canary was cancelled at GitHub's job limit: a step waited on something that never came, such as a dialog in a new release. Its log shows which: \(Self.run)\n")
    }
}
