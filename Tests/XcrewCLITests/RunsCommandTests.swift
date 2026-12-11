import Foundation
import Testing
@testable import XcrewCLI
@testable import XcrewCore
import XcrewTestSupport

/// `xcrew runs`: the other worktrees' runs, as the mod reads them for the band.
@Suite struct RunsCommandTests {
    /// A log written since `--since`, the mod's previous read, is a run going; with no earlier read and no xcodebuild
    /// running, it isn't.
    @Test func anotherWorktreesRunWrittenSinceTheLastReadIsAnsweredAsJSON() async throws {
        let main = Project.temporary()
        let feature = main.root.deletingLastPathComponent().appending(path: "\(main.root.lastPathComponent)-trees/feature").path
        try FileManager.default.createDirectory(atPath: feature, withIntermediateDirectories: true)
        let logs = main.root.appending(path: "home/Library/Developer/MobileBuildMCP/workspaces/\(RunLog.workspaceKey(root: feature))/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try "Test Suite 'All tests' started at 2026-10-31 04:19:12.301.\n".write(to: logs.appending(path: "test_sim_2026-11-01T23-59-00-000Z_pid100_a.log"), atomically: true, encoding: .utf8)
        let runner = FakeRunner(responses: FakeRunner.worktreeResponses(project: main, main: main.root.path, linked: [feature]))
        let text = await Run("runs", "--since", "0", context: .fake(runner, project: main, reading: [URL(fileURLWithPath: feature)])).text
        let runs = try JSONDecoder().decode([OtherRuns.Run].self, from: Data(text.utf8))
        #expect(runs.map(\.worktree) == ["feature"])
        #expect(runs.map(\.tool) == ["test_sim"])
        #expect(await Run("runs", context: .fake(runner, project: main, reading: [URL(fileURLWithPath: feature)])).text == "[]")
    }

    /// Given a run's start and end, `runs --overlapped` names the other worktrees whose run went meanwhile, for the mod
    /// to keep the run out of the usual time.
    @Test func overlappedNamesTheWorktreesWhoseRunWentMeanwhile() async throws {
        let main = Project.temporary()
        let feature = main.root.deletingLastPathComponent().appending(path: "\(main.root.lastPathComponent)-trees/feature").path
        try FileManager.default.createDirectory(atPath: feature, withIntermediateDirectories: true)
        let logs = main.root.appending(path: "home/Library/Developer/MobileBuildMCP/workspaces/\(RunLog.workspaceKey(root: feature))/logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let log = logs.appending(path: "build_sim_2026-11-01T23-59-00-000Z_pid100_a.log")
        try "Build started\n".write(to: log, atomically: true, encoding: .utf8)
        let now = Date(timeIntervalSince1970: 1_793_577_600)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-30)], ofItemAtPath: log.path)
        let runner = FakeRunner(responses: FakeRunner.worktreeResponses(project: main, main: main.root.path, linked: [feature]))
        let since = String(Int(now.addingTimeInterval(-60).timeIntervalSince1970 * 1000)), until = String(Int(now.timeIntervalSince1970 * 1000))
        let text = await Run("runs", "--overlapped", "--since", since, "--until", until, context: .fake(runner, project: main, now: now)).text
        #expect(text == #"["feature"]"#, "\(text)")
    }
}
