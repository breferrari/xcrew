import Foundation
import Testing
import XcrewCLI
import XcrewCore
import XcrewTestSupport

/// What each command the mod calls starts and reads, counted: every command it runs and every file whose bytes it
/// reads through `Machine.files`, sorted, since a command's checks run together and finish in any order. The project
/// has no git and no Xcode answering, so where a later call waits on an earlier one's answer, this is the least it
/// costs. Each list is the count. A change to one is a change
/// to what xcrew costs, a decision for review, not a test to bring up to date.
@Suite struct CommandCountsTests {
    /// What one run of `argv` started and read, sorted, with the project's folder written `<root>` and the plugin in it.
    func cost(_ argv: String..., stdin: String = "") async -> (started: [String], read: [String]) {
        let runner = RecordingRunner()
        let project = Project.temporary(containing: ["App.xcodeproj"])
        let files = RecordingFiles(RootedFiles(roots: [project.root]))
        let context = CheckContext.fake(recording: runner, project: project, environment: ["XCREW_ROOT": project.root.appending(path: "plugin").path], files: files)
        _ = await Run(argv: argv, context: context, stdin: stdin)
        let root = project.root.path
        return (runner.asked.map { $0.replacingOccurrences(of: root, with: "<root>") }.sorted(), files.read.map { $0.replacingOccurrences(of: root, with: "<root>") }.sorted())
    }

    /// The mod reports after every build and test call: the report reads the server's text and starts nothing.
    @Test func aReportStartsNothing() async {
        let failed = "🔨 Build\n\nErrors (1):\n\n  ✗ cannot find 'total' in scope\n    /work/App/CheckoutView.swift:12\n\n❌ Build failed. (⏱️ 3.2s)"
        let passed = "🧪 Test\n\n✅ Test Run test succeeded for scheme App. (⏱️ 12.0s)\n\nTotal: 40 · Passed: 40 · Failed: 0 · Skipped: 0"
        let build = await cost("report", "--server", "MobileBuildMCP", "--kind", "build", "--error", stdin: failed)
        let test = await cost("report", "--server", "MobileBuildMCP", "--kind", "test", stdin: passed)
        #expect(build.started == [])
        #expect(build.read == [])
        #expect(test.started == [])
        #expect(test.read == [])
    }

    /// The band reads the phase once a second while a run goes: with no log yet, it starts nothing.
    @Test func aPhaseReadStartsNothing() async {
        let phase = await cost("phase", "--tool", "test_sim", "--since", "0")
        #expect(phase.started == [])
        #expect(phase.read == [])
    }

    /// The band reads the other worktrees every 5 seconds, and once more at a run's end with `--overlapped`.
    @Test func aReadOfTheOtherWorktreesListsThemWithGit() async {
        let listed = ["git -C <root> rev-parse --show-prefix", "git -C <root> worktree list --porcelain"]
        #expect(await cost("runs", "--since", "0").started == listed)
        #expect(await cost("runs", "--overlapped", "--since", "0", "--until", "1").started == listed)
    }

    /// Read before and after each test run.
    @Test func theBranchIsTwoGitCalls() async {
        #expect(await cost("project", "--branch").started == ["git -C <root> rev-parse HEAD", "git -C <root> symbolic-ref --short -q HEAD"])
    }

    /// Read before each build and test call.
    @Test func theXcodeRunningIsTwoProcessListings() async {
        #expect(await cost("project", "--xcode").started == ["ps -axo pid=,comm=", "ps -axo pid=,ppid=,etime=,command="])
    }

    /// Read before a scope's second full run.
    @Test func theAffectedTestsStartWithTheCheckoutsTop() async {
        #expect(await cost("affected").started == ["git -C <root> rev-parse --show-toplevel"])
    }

    /// Read at each session start.
    @Test func theDoctorsProblemsAskXcodeTheProcessesAndGit() async {
        let problems = await cost("doctor", "--problems", "--json")
        #expect(problems.started == [
            "git -C <root> rev-parse --path-format=absolute --git-dir --git-common-dir --show-prefix",
            "mdfind kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'",
            "ps -axo pid=,comm=",
            "ps -axo pid=,ppid=,etime=,command=",
            "xcode-select -p",
            "xcrun mcp-server status",
        ])
    }

    /// The SessionStart command hook: git, Xcode and the simulator service, and the routing note.
    @Test func theSessionStartHookReadsGitXcodeAndTheRoutingNote() async {
        let start = await cost("hook", "session-start", stdin: #"{"hook_event_name":"SessionStart"}"#)
        #expect(start.started == [
            "git -C <root> rev-parse --path-format=absolute --git-dir --git-common-dir --show-prefix",
            "git -C <root> rev-parse HEAD",
            "git -C <root> symbolic-ref --short -q HEAD",
            "pgrep -x com.apple.CoreSimulator.CoreSimulatorService",
            "xcode-select -p",
        ])
        #expect(start.read == ["<root>/plugin/context/routing.md"])
    }
}
