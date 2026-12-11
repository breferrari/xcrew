import Foundation
import Testing

/// Runs the real `scripts/canary-issue.sh`, which opens the issue the weekly canary files, against a stand-in `gh` that
/// keeps each call's arguments: for a run that failed, and for a scheduled run that ended cancelled, as a step hung until
/// GitHub's job limit leaves it (docs/findings.md, *Where the mod's API types come from*).
@Suite struct CanaryIssueScriptTests {
    let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let root = FileManager.default.temporaryDirectory.appending(path: "xcrew-canary-issue-\(UUID().uuidString)")
    static let run = "https://github.com/breferrari/xcrew/actions/runs/1"

    /// The arguments of each `gh` call, for a job that ended `status`, with `written` in the reasons file when given.
    /// The stand-in refuses a call that names a label when `labelMissing`, as `gh` does for a label the repository lacks.
    func calls(_ status: String, reasons written: String? = nil, labelMissing: Bool = false) async throws -> [[String]] {
        try FileManager.default.createDirectory(at: root.appending(path: "bin"), withIntermediateDirectories: true)
        let reasons = root.appending(path: "reasons")
        if let written { try written.write(to: reasons, atomically: true, encoding: .utf8) }
        let gh = root.appending(path: "bin/gh")
        try """
        #!/bin/sh
        n=$(ls "$CALLS" 2>/dev/null | wc -l | tr -d ' ')
        mkdir -p "$CALLS" && printf '%s\\0' "$@" > "$CALLS/$n"
        \(labelMissing ? "case \"$*\" in *--label*) exit 1 ;; esac" : "")
        """.write(to: gh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [repository.appending(path: "scripts/canary-issue.sh").path, status, Self.run, reasons.path]
        process.environment = ["PATH": "\(root.appending(path: "bin").path):/usr/bin:/bin", "CALLS": root.appending(path: "calls").path]
        process.standardInput = FileHandle.nullDevice
        try await ShimTests.runToEnd(process)
        #expect(process.terminationStatus == 0)
        let folder = root.appending(path: "calls")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return try names.sorted { Int($0) ?? 0 < Int($1) ?? 0 }.map { name in
            String(decoding: try Data(contentsOf: folder.appending(path: name)), as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
        }
    }

    /// The value after `flag` in a `gh` call.
    func value(_ flag: String, in call: [String]) -> String? {
        call.firstIndex(of: flag).flatMap { call.index(after: $0) < call.endIndex ? call[call.index(after: $0)] : nil }
    }

    @Test func aFailedRunNamesItsRunAndItsReasons() async throws {
        let calls = try await calls("failure", reasons: "the newest Claude Code dropped a notice\n")
        #expect(calls.count == 1)
        let call = try #require(calls.first)
        #expect(Array(call.prefix(2)) == ["issue", "create"])
        #expect(value("--title", in: call)?.wholeMatch(of: /Canary failed \d{4}-\d{2}-\d{2}/) != nil, "\(call)")
        #expect(value("--label", in: call) == "canary")
        #expect(value("--body", in: call) == "The weekly canary failed against the newest upstream versions: \(Self.run)\n\nthe newest Claude Code dropped a notice")
    }

    @Test func aFailedRunWithoutReasonsStillNamesItsRun() async throws {
        let call = try #require(try await calls("failure").first)
        #expect(value("--body", in: call) == "The weekly canary failed against the newest upstream versions: \(Self.run)")
    }

    /// A cancelled scheduled run most likely hung: what a step that passed left in the reasons file says nothing about it.
    @Test func aCancelledRunSaysAStepMostLikelyHung() async throws {
        let call = try #require(try await calls("cancelled", reasons: "left by a step that passed\n").first)
        #expect(value("--title", in: call)?.wholeMatch(of: /Canary hung \d{4}-\d{2}-\d{2}/) != nil, "\(call)")
        #expect(value("--label", in: call) == "canary")
        #expect(value("--body", in: call) == "The weekly canary was cancelled, most likely at GitHub's job limit: a step waited on something that never came, such as a dialog in a new release. Its log shows which: \(Self.run)\n\nIf someone cancelled it by hand, close this.")
    }

    /// A repository without the `canary` label still gets the issue, without it.
    @Test func withoutTheLabelTheIssueIsOpenedAnyway() async throws {
        let calls = try await calls("failure", labelMissing: true)
        #expect(calls.count == 2)
        let second = try #require(calls.last)
        #expect(value("--label", in: second) == nil)
        #expect(value("--title", in: second) == value("--title", in: calls[0]))
        #expect(value("--body", in: second) == value("--body", in: calls[0]))
    }
}
